import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'build_identity.dart';

enum BuildMode { development, release }

enum BuildTarget { windows, linux }

class BuildAllocationError implements Exception {
  const BuildAllocationError(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() {
    if (cause == null) {
      return 'Build allocation error: $message';
    }
    return 'Build allocation error: $message ($cause)';
  }
}

class BuildAllocation {
  const BuildAllocation({
    required this.identity,
    required this.target,
    required this.mode,
  });

  final BuildIdentity identity;
  final BuildTarget target;
  final BuildMode mode;
}

class BuildNumberAllocator {
  BuildNumberAllocator({
    required this.repositoryRoot,
    required this.counterFile,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;

  final Directory repositoryRoot;
  final File counterFile;
  final DateTime Function() clock;

  Future<BuildAllocation> allocate({
    BuildMode mode = BuildMode.development,
    BuildTarget target = BuildTarget.linux,
  }) {
    return _RepositoryLock(counterFile.path).run(() async {
      final DateTime allocatedAt = clock().toLocal();
      final int next = await _persistNextNumber();
      return BuildAllocation(
        identity: BuildIdentity.capture(number: next, clock: () => allocatedAt),
        target: target,
        mode: mode,
      );
    });
  }

  Future<int> _persistNextNumber() async {
    try {
      if (!counterFile.parent.existsSync()) {
        throw BuildAllocationError(
          'counter directory does not exist: ${counterFile.parent.path}',
        );
      }

      await _recoverInterruptedWrite();
      final int current = await _readCounter();
      final int next = current + 1;
      final File temporary = File('${counterFile.path}.next');
      final File backup = File('${counterFile.path}.previous');
      await temporary.writeAsString(next.toString(), flush: true);

      final bool hadCounter = counterFile.existsSync();
      if (hadCounter) {
        await counterFile.rename(backup.path);
      }

      try {
        await temporary.rename(counterFile.path);
      } catch (_) {
        if (!counterFile.existsSync() && hadCounter && backup.existsSync()) {
          await backup.rename(counterFile.path);
        }
        rethrow;
      }

      if (backup.existsSync()) {
        await backup.delete();
      }
      return next;
    } on BuildAllocationError {
      rethrow;
    } catch (error) {
      throw BuildAllocationError('could not persist build number', error);
    }
  }

  Future<int> _readCounter() async {
    if (!counterFile.existsSync()) {
      return 0;
    }
    final String text = (await counterFile.readAsString()).trim();
    if (!RegExp(r'^[0-9]+$').hasMatch(text)) {
      throw BuildAllocationError(
        'authoritative counter is malformed: ${counterFile.path}',
      );
    }
    final int? value = int.tryParse(text);
    if (value == null || value < 0) {
      throw BuildAllocationError(
        'authoritative counter is invalid: ${counterFile.path}',
      );
    }
    return value;
  }

  Future<void> _recoverInterruptedWrite() async {
    final File temporary = File('${counterFile.path}.next');
    final File backup = File('${counterFile.path}.previous');
    if (backup.existsSync()) {
      if (counterFile.existsSync()) {
        await backup.delete();
      } else {
        await backup.rename(counterFile.path);
      }
    }
    if (temporary.existsSync()) {
      await temporary.delete();
    }
  }
}

class _RepositoryLock {
  _RepositoryLock(String counterPath)
    : _file = File('$counterPath.lock'),
      _key = File('$counterPath.lock').absolute.path;

  static final Map<String, Future<void>> _tails = <String, Future<void>>{};

  final File _file;
  final String _key;

  Future<T> run<T>(Future<T> Function() action) async {
    final Completer<void> release = Completer<void>();
    final Future<void> previous = _tails[_key] ?? Future<void>.value();
    final Future<void> tail = previous.then((_) => release.future);
    _tails[_key] = tail;

    await previous;
    RandomAccessFile? lockFile;
    try {
      lockFile = await _file.open(mode: FileMode.append);
      await lockFile.lock(FileLock.exclusive);
      return await action();
    } finally {
      try {
        if (lockFile != null) {
          await lockFile.unlock();
          await lockFile.close();
        }
      } finally {
        release.complete();
        if (identical(_tails[_key], tail)) {
          _tails.remove(_key);
        }
      }
    }
  }
}

class BuildCommand {
  const BuildCommand({
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
  });

  final String executable;
  final List<String> arguments;
  final String workingDirectory;
}

class BuildCommandResult {
  const BuildCommandResult({required this.exitCode});

  final int exitCode;
}

class LinuxBuildWorkspace {
  const LinuxBuildWorkspace({required this.root, required this.app});

  final Directory root;
  final Directory app;
}

class BuildProvisioningError implements Exception {
  const BuildProvisioningError(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() {
    if (cause == null) {
      return 'Build provisioning error: $message';
    }
    return 'Build provisioning error: $message ($cause)';
  }
}

abstract interface class BuildCommandRunner {
  Future<BuildCommandResult> run(BuildCommand command);
}

abstract interface class LinuxBuildProvisioner {
  Future<LinuxBuildWorkspace> provision({required Directory repositoryRoot});
}

class ProcessBuildCommandRunner implements BuildCommandRunner {
  const ProcessBuildCommandRunner();

  @override
  Future<BuildCommandResult> run(BuildCommand command) async {
    final Process process = await Process.start(
      command.executable,
      command.arguments,
      workingDirectory: command.workingDirectory,
      mode: ProcessStartMode.inheritStdio,
    );
    return BuildCommandResult(exitCode: await process.exitCode);
  }
}

class FlutterLinuxBuildProvisioner implements LinuxBuildProvisioner {
  FlutterLinuxBuildProvisioner({
    BuildCommandRunner? commandRunner,
    Directory? temporaryRoot,
  }) : commandRunner = commandRunner ?? const ProcessBuildCommandRunner(),
       temporaryRoot = temporaryRoot ?? Directory.systemTemp;

  final BuildCommandRunner commandRunner;
  final Directory temporaryRoot;

  @override
  Future<LinuxBuildWorkspace> provision({
    required Directory repositoryRoot,
  }) async {
    Directory? workspace;
    try {
      workspace = await temporaryRoot.createTemp('pid-linux-build-');
      if (p.isWithin(
            p.canonicalize(repositoryRoot.absolute.path),
            p.canonicalize(workspace.absolute.path),
          ) ||
          p.equals(
            p.canonicalize(repositoryRoot.absolute.path),
            p.canonicalize(workspace.absolute.path),
          )) {
        throw BuildProvisioningError(
          'temporary Linux workspace must be outside the repository',
        );
      }
      final Directory app = Directory('${workspace.path}/app');
      final BuildCommandResult creation = await commandRunner.run(
        BuildCommand(
          executable: 'flutter',
          arguments: <String>[
            'create',
            '--platforms=linux',
            '--project-name',
            'pid',
            app.path,
          ],
          workingDirectory: repositoryRoot.path,
        ),
      );
      if (creation.exitCode != 0) {
        throw BuildProvisioningError(
          'Flutter Linux scaffolding failed with exit code '
          '${creation.exitCode}',
        );
      }

      await _copyAuthoritativeApp(Directory('${repositoryRoot.path}/app'), app);
      _validate(app);
      return LinuxBuildWorkspace(root: workspace, app: app);
    } on BuildProvisioningError {
      rethrow;
    } catch (error) {
      throw BuildProvisioningError(
        'could not provision isolated Linux workspace',
        error,
      );
    }
  }

  Future<void> _copyAuthoritativeApp(Directory source, Directory target) async {
    if (!source.existsSync()) {
      throw BuildProvisioningError(
        'authoritative application directory is missing: ${source.path}',
      );
    }

    for (final FileSystemEntity entity in source.listSync()) {
      final String name = entity.uri.pathSegments
          .where((String segment) => segment.isNotEmpty)
          .last;
      if (const <String>{
        '.dart_tool',
        'build',
        'linux',
        '.flutter-plugins-dependencies',
      }.contains(name)) {
        continue;
      }
      final String destination = '${target.path}/$name';
      if (entity is File) {
        await Directory(target.path).create(recursive: true);
        await entity.copy(destination);
      } else if (entity is Directory) {
        await _copyDirectory(entity, Directory(destination));
      } else if (entity is Link) {
        final Link copied = Link(destination);
        if (copied.existsSync()) {
          await copied.delete();
        }
        await copied.create(entity.targetSync());
      }
    }
  }

  Future<void> _copyDirectory(Directory source, Directory target) async {
    await target.create(recursive: true);
    for (final FileSystemEntity entity in source.listSync()) {
      final String name = entity.uri.pathSegments
          .where((String segment) => segment.isNotEmpty)
          .last;
      final String destination = '${target.path}/$name';
      if (entity is File) {
        await entity.copy(destination);
      } else if (entity is Directory) {
        await _copyDirectory(entity, Directory(destination));
      } else if (entity is Link) {
        await Link(destination).create(entity.targetSync());
      }
    }
  }

  void _validate(Directory app) {
    final List<String> required = <String>[
      'pubspec.yaml',
      'lib/main.dart',
      'linux/CMakeLists.txt',
      'linux/runner/main.cc',
      'linux/runner/my_application.cc',
    ];
    for (final String relative in required) {
      if (!File('${app.path}/$relative').existsSync()) {
        throw BuildProvisioningError(
          'Linux workspace is incomplete; missing $relative',
        );
      }
    }
  }
}

class BuildResult {
  const BuildResult({
    required this.identity,
    required this.target,
    required this.mode,
    required this.exitCode,
    required this.buildWorkingDirectory,
    required this.executablePath,
  });

  final BuildIdentity identity;
  final BuildTarget target;
  final BuildMode mode;
  final int exitCode;
  final String buildWorkingDirectory;
  final String executablePath;
}

class BuildTool {
  BuildTool({
    required this.repositoryRoot,
    File? counterFile,
    DateTime Function()? clock,
    BuildCommandRunner? commandRunner,
    LinuxBuildProvisioner? linuxProvisioner,
  }) : counterFile =
           counterFile ?? File('${repositoryRoot.path}/.pid-build-number'),
       allocator = BuildNumberAllocator(
         repositoryRoot: repositoryRoot,
         counterFile:
             counterFile ?? File('${repositoryRoot.path}/.pid-build-number'),
         clock: clock,
       ),
       commandRunner = commandRunner ?? const ProcessBuildCommandRunner(),
       linuxProvisioner =
           linuxProvisioner ??
           FlutterLinuxBuildProvisioner(
             commandRunner: commandRunner,
             temporaryRoot: Directory.systemTemp,
           );

  final Directory repositoryRoot;
  final File counterFile;
  final BuildNumberAllocator allocator;
  final BuildCommandRunner commandRunner;
  final LinuxBuildProvisioner linuxProvisioner;

  Future<BuildResult> build({
    required BuildTarget target,
    required BuildMode mode,
  }) async {
    LinuxBuildWorkspace? linuxWorkspace;
    if (target == BuildTarget.linux) {
      linuxWorkspace = await linuxProvisioner.provision(
        repositoryRoot: repositoryRoot,
      );
    }
    final String workingDirectory =
        linuxWorkspace?.app.path ?? '${repositoryRoot.path}/app';
    final BuildAllocation allocation = await allocator.allocate(
      target: target,
      mode: mode,
    );
    final BuildIdentity identity = allocation.identity;
    final BuildCommandResult commandResult = await commandRunner.run(
      BuildCommand(
        executable: 'flutter',
        arguments: <String>[
          'build',
          target.name,
          mode == BuildMode.release ? '--release' : '--debug',
          '--build-number=${identity.numberValue}',
          '--dart-define=PID_BUILD_NUMBER=${identity.numberText}',
          '--dart-define=PID_BUILD_TIMESTAMP=${identity.timestampText}',
        ],
        workingDirectory: workingDirectory,
      ),
    );
    return BuildResult(
      identity: identity,
      target: target,
      mode: mode,
      exitCode: commandResult.exitCode,
      buildWorkingDirectory: workingDirectory,
      executablePath: _executablePath(target, mode, workingDirectory),
    );
  }

  String _executablePath(
    BuildTarget target,
    BuildMode mode,
    String workingDirectory,
  ) {
    if (target == BuildTarget.windows) {
      final String configuration = mode == BuildMode.release
          ? 'Release'
          : 'Debug';
      return '$workingDirectory/build/windows/x64/runner/$configuration/pid.exe';
    }
    final String configuration = mode == BuildMode.release
        ? 'release'
        : 'debug';
    return '$workingDirectory/build/linux/x64/$configuration/bundle/pid';
  }
}
