import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pid/src/build_repository.dart';

class _CommandRunner implements BuildCommandRunner {
  _CommandRunner(this.events, {this.beforeCreate, this.beforeBuild});

  final List<String> events;
  final List<BuildCommand> commands = <BuildCommand>[];
  final void Function()? beforeCreate;
  final void Function()? beforeBuild;
  int createExitCode = 0;
  int buildExitCode = 0;

  @override
  Future<BuildCommandResult> run(BuildCommand command) async {
    commands.add(command);
    if (command.arguments.first == 'create') {
      beforeCreate?.call();
      events.add('provision');
      if (createExitCode != 0) {
        return BuildCommandResult(exitCode: createExitCode);
      }
      final String app = command.arguments.last;
      File('$app/linux/CMakeLists.txt').createSync(recursive: true);
      File('$app/linux/runner/main.cc').createSync(recursive: true);
      File('$app/linux/runner/my_application.cc').createSync(recursive: true);
    } else {
      beforeBuild?.call();
      events.add('build');
      return BuildCommandResult(exitCode: buildExitCode);
    }
    return BuildCommandResult(exitCode: createExitCode);
  }
}

class _FailingProvisioner implements LinuxBuildProvisioner {
  @override
  Future<LinuxBuildWorkspace> provision({required Directory repositoryRoot}) {
    throw const BuildProvisioningError('expected provisioning failure');
  }
}

void main() {
  late Directory repository;
  late Directory temporaryRoot;
  late File counter;

  setUp(() {
    repository = Directory.systemTemp.createTempSync('pid-linux-repo-');
    temporaryRoot = Directory.systemTemp.createTempSync(
      'pid-linux-workspaces-',
    );
    counter = File('${repository.path}/.pid-build-number')
      ..writeAsStringSync('0');
    final Directory app = Directory('${repository.path}/app')
      ..createSync(recursive: true);
    Directory('${app.path}/lib').createSync(recursive: true);
    File('${app.path}/pubspec.yaml').writeAsStringSync('name: pid\n');
    File('${app.path}/lib/main.dart')
        .writeAsStringSync('const String source = "working tree";\n');
  });

  tearDown(() {
    repository.deleteSync(recursive: true);
    temporaryRoot.deleteSync(recursive: true);
  });

  FlutterLinuxBuildProvisioner provisioner(_CommandRunner runner) {
    return FlutterLinuxBuildProvisioner(
      commandRunner: runner,
      temporaryRoot: temporaryRoot,
    );
  }

  BuildTool tool(_CommandRunner runner, {LinuxBuildProvisioner? override}) {
    return BuildTool(
      repositoryRoot: repository,
      counterFile: counter,
      clock: () => DateTime(2026, 12, 20, 6, 45, 32),
      commandRunner: runner,
      linuxProvisioner: override ?? provisioner(runner),
    );
  }

  test('provisioning failure consumes no build number', () async {
    final _CommandRunner runner = _CommandRunner(<String>[]);
    final BuildTool subject = tool(runner, override: _FailingProvisioner());

    await expectLater(
      subject.build(target: BuildTarget.linux, mode: BuildMode.release),
      throwsA(isA<BuildProvisioningError>()),
    );
    expect(counter.readAsStringSync(), '0');
    expect(runner.commands, isEmpty);
  });

  test(
    'successful provisioning completes before allocation and build',
    () async {
      final List<String> events = <String>[];
      final _CommandRunner runner = _CommandRunner(
        events,
        beforeCreate: () => expect(counter.readAsStringSync(), '0'),
        beforeBuild: () => expect(counter.readAsStringSync(), '1'),
      );
      final BuildTool subject = tool(runner);

      await subject.build(target: BuildTarget.linux, mode: BuildMode.release);

      expect(events, <String>['provision', 'build']);
      expect(counter.readAsStringSync(), '1');
    },
  );

  test('workspace copies current authoritative source, not Git HEAD', () async {
    final _CommandRunner runner = _CommandRunner(<String>[]);

    final LinuxBuildWorkspace workspace = await provisioner(runner)
        .provision(repositoryRoot: repository);

    expect(
      File('${workspace.app.path}/lib/main.dart').readAsStringSync(),
      'const String source = "working tree";\n',
    );
    expect(Directory('${repository.path}/app/linux').existsSync(), isFalse);
  });

  test('provisioned build uses unchanged identity arguments', () async {
    final _CommandRunner runner = _CommandRunner(<String>[]);
    final BuildTool subject = tool(runner);

    final BuildResult result = await subject.build(
      target: BuildTarget.linux,
      mode: BuildMode.release,
    );

    final BuildCommand build = runner.commands.singleWhere(
      (BuildCommand command) => command.arguments.first == 'build',
    );
    expect(
      build.arguments,
      containsAllInOrder(<String>[
        '--build-number=1',
        '--dart-define=PID_BUILD_NUMBER=000001',
        '--dart-define=PID_BUILD_TIMESTAMP=12/20/26 06:45:32',
      ]),
    );
    expect(build.workingDirectory, isNot('${repository.path}/app'));
    expect(
      result.executablePath,
      endsWith('/build/linux/x64/release/bundle/pid'),
    );
  });

  test('generated scaffolding and output stay outside repository', () async {
    final _CommandRunner runner = _CommandRunner(<String>[]);

    final LinuxBuildWorkspace workspace = await provisioner(runner)
        .provision(repositoryRoot: repository);

    expect(workspace.root.path, startsWith(temporaryRoot.path));
    expect(workspace.root.path, isNot(startsWith(repository.path)));
    expect(Directory('${repository.path}/app/linux').existsSync(), isFalse);
    expect(Directory('${repository.path}/app/build').existsSync(), isFalse);
  });

  test('failed scaffold command fails before allocation', () async {
    final _CommandRunner runner = _CommandRunner(<String>[])
      ..createExitCode = 23;
    final BuildTool subject = tool(runner);

    await expectLater(
      subject.build(target: BuildTarget.linux, mode: BuildMode.release),
      throwsA(isA<BuildProvisioningError>()),
    );
    expect(counter.readAsStringSync(), '0');
  });

  test(
    'temporary workspace inside repository is rejected before allocation',
    () async {
      final Directory insideRepository = Directory('${repository.path}/temp')
        ..createSync();
      final _CommandRunner runner = _CommandRunner(<String>[]);
      final BuildTool subject = BuildTool(
        repositoryRoot: repository,
        counterFile: counter,
        commandRunner: runner,
        linuxProvisioner: FlutterLinuxBuildProvisioner(
          commandRunner: runner,
          temporaryRoot: insideRepository,
        ),
      );

      await expectLater(
        subject.build(target: BuildTarget.linux, mode: BuildMode.release),
        throwsA(isA<BuildProvisioningError>()),
      );
      expect(runner.commands, isEmpty);
      expect(counter.readAsStringSync(), '0');
    },
  );

  test('failed compilation consumes its provisioned allocation', () async {
    final _CommandRunner runner = _CommandRunner(<String>[])..buildExitCode = 7;
    final BuildTool subject = tool(runner);

    final BuildResult failed = await subject.build(
      target: BuildTarget.linux,
      mode: BuildMode.release,
    );
    runner.buildExitCode = 0;
    final BuildResult next = await subject.build(
      target: BuildTarget.linux,
      mode: BuildMode.release,
    );

    expect(failed.exitCode, 7);
    expect(failed.identity.number, 1);
    expect(next.identity.number, 2);
    expect(counter.readAsStringSync(), '2');
  });
}
