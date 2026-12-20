import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pid/src/build_identity.dart';
import 'package:pid/src/build_repository.dart';

class _RecordingCommandRunner implements BuildCommandRunner {
  final List<BuildCommand> commands = <BuildCommand>[];
  Object? failure;
  int exitCode = 0;

  @override
  Future<BuildCommandResult> run(BuildCommand command) async {
    commands.add(command);
    if (failure != null) {
      throw failure!;
    }
    return BuildCommandResult(exitCode: exitCode);
  }
}

class _RecordingLinuxProvisioner implements LinuxBuildProvisioner {
  _RecordingLinuxProvisioner(this.workspaceRoot);

  final Directory workspaceRoot;
  int calls = 0;

  @override
  Future<LinuxBuildWorkspace> provision({
    required Directory repositoryRoot,
  }) async {
    calls++;
    final Directory app = Directory('${workspaceRoot.path}/app')
      ..createSync(recursive: true);
    return LinuxBuildWorkspace(root: workspaceRoot, app: app);
  }
}

void main() {
  late Directory repository;
  late File counter;
  late _RecordingCommandRunner runner;
  late _RecordingLinuxProvisioner provisioner;
  late BuildTool tool;

  setUp(() {
    repository = Directory.systemTemp.createTempSync('pid-build-tool-');
    counter = File('${repository.path}/.pid-build-number');
    runner = _RecordingCommandRunner();
    provisioner = _RecordingLinuxProvisioner(repository);
    tool = BuildTool(
      repositoryRoot: repository,
      counterFile: counter,
      clock: () => DateTime(2026, 12, 20, 6, 45, 32),
      commandRunner: runner,
      linuxProvisioner: provisioner,
    );
  });

  tearDown(() {
    repository.deleteSync(recursive: true);
  });

  group('BUILD-TOOL-RED command integration', () {
    test('BUILD-TOOL-RED-01 supplies allocated identity to Flutter', () async {
      final BuildResult result = await tool.build(
        target: BuildTarget.linux,
        mode: BuildMode.release,
      );

      expect(result.exitCode, 0);
      expect(result.identity.numberText, '000001');
      expect(runner.commands, hasLength(1));
      expect(runner.commands.single.executable, 'flutter');
      expect(
        runner.commands.single.arguments,
        containsAllInOrder(<String>[
          'build',
          'linux',
          '--release',
          '--build-number=1',
          '--dart-define=PID_BUILD_NUMBER=000001',
          '--dart-define=PID_BUILD_TIMESTAMP=12/20/26 06:45:32',
        ]),
      );
    });

    test(
      'BUILD-TOOL-RED-02 dirty development worktrees are accepted',
      () async {
        File('${repository.path}/learner.d').writeAsStringSync('changed');

        final BuildResult result = await tool.build(
          target: BuildTarget.windows,
          mode: BuildMode.development,
        );

        expect(result.exitCode, 0);
        expect(
          File('${repository.path}/learner.d').readAsStringSync(),
          'changed',
        );
      },
    );

    test('BUILD-TOOL-RED-03 tool performs no Git mutations', () async {
      await tool.build(target: BuildTarget.windows, mode: BuildMode.release);

      expect(
        runner.commands.where(
          (BuildCommand command) => command.executable == 'git',
        ),
        isEmpty,
      );
      expect(runner.commands, hasLength(1));
    });

    test('BUILD-TOOL-RED-04 failed compilation consumes its number', () async {
      runner.exitCode = 7;
      final BuildResult failed = await tool.build(
        target: BuildTarget.linux,
        mode: BuildMode.release,
      );

      runner.exitCode = 0;
      final BuildResult next = await tool.build(
        target: BuildTarget.linux,
        mode: BuildMode.release,
      );

      expect(failed.exitCode, 7);
      expect(failed.identity.number, 1);
      expect(next.identity.number, 2);
      expect(await counter.readAsString(), '2');
    });

    test('BUILD-TOOL-RED-05 interrupted compilation never reuses', () async {
      runner.failure = const FileSystemException('interrupted');

      await expectLater(
        tool.build(target: BuildTarget.windows, mode: BuildMode.development),
        throwsA(isA<FileSystemException>()),
      );

      runner.failure = null;
      final BuildResult next = await tool.build(
        target: BuildTarget.windows,
        mode: BuildMode.development,
      );
      expect(next.identity.number, 2);
    });

    test(
      'BUILD-TOOL-RED-06 persistence failure prevents compilation',
      () async {
        Directory(counter.path).createSync();

        await expectLater(
          tool.build(target: BuildTarget.linux, mode: BuildMode.release),
          throwsA(isA<BuildAllocationError>()),
        );
        expect(runner.commands, isEmpty);
      },
    );

    test(
      'BUILD-TOOL-RED-07 direct Flutter builds lack authoritative identity',
      () {
        expect(
          () => BuildIdentity.fromValues(number: '', timestamp: ''),
          throwsA(isA<BuildIdentityError>()),
        );
      },
    );

    test(
      'BUILD-TOOL-RED-08 Windows does not provision Linux scaffolding',
      () async {
        await tool.build(target: BuildTarget.windows, mode: BuildMode.release);

        expect(provisioner.calls, 0);
        expect(
          runner.commands.single.workingDirectory,
          '${repository.path}/app',
        );
      },
    );
  });
}
