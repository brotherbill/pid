import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class FakeLocator implements ExecutableLocator {
  FakeLocator(this.paths);

  final Map<String, String?> paths;
  final List<String> commands = <String>[];

  @override
  Future<String?> locate(String command) async {
    commands.add(command);
    return paths[command];
  }
}

class FakeRunner implements CommandRunner {
  FakeRunner({
    this.extensions = VsCodeIntegration.requiredExtensions,
    this.launchExitCode = 0,
  });

  final List<String> extensions;
  final int launchExitCode;
  final List<List<String>> invocations = <List<String>>[];

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    invocations.add(<String>[executable, ...arguments]);
    if (arguments.contains('--list-extensions')) {
      return ProcessResult(1, 0, extensions.join('\n'), '');
    }
    if (arguments.contains('--new-window')) {
      return ProcessResult(
        2,
        launchExitCode,
        '',
        launchExitCode == 0 ? '' : 'cannot launch',
      );
    }
    return ProcessResult(3, 0, '', '');
  }
}

class WhereRunner implements CommandRunner {
  WhereRunner({
    this.exitCode = 0,
    this.output = 'C:\\VS Code\\bin\\code\nC:\\VS Code\\bin\\code.cmd\n',
  });

  final int exitCode;
  final String output;
  final List<List<String>> invocations = <List<String>>[];

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    invocations.add(<String>[executable, ...arguments]);
    return ProcessResult(4, exitCode, output, '');
  }
}

const ToolStatus linuxReadyTools = ToolStatus(
  codePath: '/usr/bin/code',
  compilerPath: '/usr/bin/dmd',
  debuggerPath: '/usr/bin/gdb',
  debuggerReady: true,
  missingExtensions: <String>[],
  platform: ToolPlatform.linux,
);

void main() {
  late RepositoryFixture fixture;
  late Project project;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    final Directory directory = await Directory(
      p.join(fixture.path, 'dev', 'hello_world'),
    ).create(recursive: true);
    await Directory(p.join(directory.path, 'src')).create();
    await File(p.join(directory.path, 'src', 'app.d'))
        .writeAsString('void main()\n{\n}\n');
    project = Project(
      id: 'project-1',
      name: 'hello_world',
      originLessonId: 'c01_p001_a_hello_world',
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: directory,
    );
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test(
    'generated configuration targets the actual project and tools',
    () async {
      final VsCodeIntegration integration = VsCodeIntegration(
        platform: ToolPlatform.windows,
      );
      const ToolStatus tools = ToolStatus(
        codePath: r'C:\VS Code\bin\code.cmd',
        compilerPath: r'C:\D\dmd.exe',
        debuggerReady: true,
        missingExtensions: <String>[],
      );

      await integration.generateConfiguration(project, tools);

      final Map<String, Object?> tasks = jsonDecode(
        await File(p.join(project.directory.path, '.vscode', 'tasks.json'))
            .readAsString(),
      ) as Map<String, Object?>;
      final Map<String, Object?> launch = jsonDecode(
        await File(p.join(project.directory.path, '.vscode', 'launch.json'))
            .readAsString(),
      ) as Map<String, Object?>;
      final Map<String, Object?> task =
          (tasks['tasks']! as List<Object?>).single as Map<String, Object?>;
      final Map<String, Object?> configuration =
          (launch['configurations']! as List<Object?>).single
              as Map<String, Object?>;

      expect(task['command'], r'C:\D\dmd.exe');
      expect(task['args'], contains(r'-of=${workspaceFolder}\hello_world.exe'));
      expect(configuration['program'], r'${workspaceFolder}\hello_world.exe');
      expect(configuration['type'], 'cppvsdbg');
      expect(configuration['preLaunchTask'], 'Build hello_world');
    },
  );

  test('Windows executable discovery skips extensionless shims', () async {
    final WhereRunner runner = WhereRunner();
    final WindowsExecutableLocator locator = WindowsExecutableLocator(
      runner: runner,
    );

    expect(await locator.locate('code'), r'C:\VS Code\bin\code.cmd');
    expect(runner.invocations.single, <String>['where.exe', 'code']);
  });

  test('Windows discovery preserves supported candidate ordering', () async {
    for (final String extension in <String>['.exe', '.cmd', '.bat']) {
      final WindowsExecutableLocator locator = WindowsExecutableLocator(
        runner: WhereRunner(
          output:
              'C:\\Tools\\first\n'
              'C:\\Tools\\chosen$extension\n'
              'C:\\Tools\\later.exe\n',
        ),
      );

      expect(await locator.locate('tool'), 'C:\\Tools\\chosen$extension');
    }

    final WindowsExecutableLocator firstSupported = WindowsExecutableLocator(
      runner: WhereRunner(
        output:
            'C:\\Tools\\first.bat\n'
            'C:\\Tools\\second.cmd\n'
            'C:\\Tools\\third.exe\n',
      ),
    );
    expect(await firstSupported.locate('tool'), r'C:\Tools\first.bat');
  });

  test('missing compiler debugger extensions are reported', () async {
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: FakeLocator(<String, String?>{
        'code': r'C:\VS Code\bin\code.cmd',
        'dmd': null,
      }),
      runner: FakeRunner(extensions: const <String>[]),
      platform: ToolPlatform.windows,
    );

    final ToolStatus status = await integration.inspectTools();

    expect(status.isReady, isFalse);
    expect(status.problemMessage, contains('DMD compiler'));
    expect(status.problemMessage, contains('Windows debugger'));
    expect(status.problemMessage, contains('webfreak.code-d'));
  });

  test('configuration refuses unavailable tools', () async {
    const ToolStatus tools = ToolStatus(
      codePath: null,
      compilerPath: null,
      debuggerReady: false,
      missingExtensions: VsCodeIntegration.requiredExtensions,
    );

    await expectLater(
      VsCodeIntegration(platform: ToolPlatform.windows)
          .generateConfiguration(project, tools),
      throwsA(isA<PidException>()),
    );
    expect(
      await Directory(p.join(project.directory.path, '.vscode')).exists(),
      isFalse,
    );
  });

  test(
    'VS Code launch failures are actionable and preserve generated config',
    () async {
      final FakeRunner runner = FakeRunner(launchExitCode: 1);
      final VsCodeIntegration integration = VsCodeIntegration(
        locator: FakeLocator(<String, String?>{
          'code': r'C:\VS Code\bin\code.cmd',
          'dmd': r'C:\D\dmd.exe',
        }),
        runner: runner,
        platform: ToolPlatform.windows,
      );

      await expectLater(
        integration.launch(project),
        throwsA(
          isA<PidException>().having(
            (PidException error) => error.toString(),
            'message',
            contains('cannot launch'),
          ),
        ),
      );
      expect(
        runner.invocations.any(
          (List<String> invocation) => invocation.contains('--new-window'),
        ),
        isTrue,
      );
      expect(
        await File(p.join(project.directory.path, '.vscode', 'launch.json'))
            .exists(),
        isTrue,
      );
    },
  );

  test('Windows inspection does not require or locate GDB', () async {
    final FakeLocator locator = FakeLocator(<String, String?>{
      'code': r'C:\VS Code\bin\code.exe',
      'dmd': r'C:\D\dmd.exe',
      'gdb': r'C:\unexpected\gdb.exe',
    });
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: locator,
      runner: FakeRunner(),
      platform: ToolPlatform.windows,
    );

    final ToolStatus status = await integration.inspectTools();

    expect(status.isReady, isTrue);
    expect(status.debuggerPath, isNull);
    expect(locator.commands, <String>['code', 'dmd']);
  });

  test('Windows code.cmd launch continues to use the shell', () async {
    final RecordingShellRunner runner = RecordingShellRunner();
    final VsCodeIntegration integration = VsCodeIntegration(
      runner: runner,
      platform: ToolPlatform.windows,
    );
    await integration.launch(
      project,
      tools: const ToolStatus(
        codePath: r'C:\VS Code\bin\code.cmd',
        compilerPath: r'C:\D\dmd.exe',
        debuggerReady: true,
        missingExtensions: <String>[],
      ),
    );

    expect(runner.shellMode, isTrue);
    expect(runner.executable, r'C:\VS Code\bin\code.cmd');
  });

  test(
    'Linux configuration compiles the selected source and configures GDB',
    () async {
      final VsCodeIntegration integration = VsCodeIntegration(
        platform: ToolPlatform.linux,
      );

      await integration.generateConfiguration(project, linuxReadyTools);

      final File tasksFile = File(
        p.join(project.directory.path, '.vscode', 'tasks.json'),
      );
      final File launchFile = File(
        p.join(project.directory.path, '.vscode', 'launch.json'),
      );
      final String tasksText = await tasksFile.readAsString();
      final String launchText = await launchFile.readAsString();
      final Map<String, Object?> tasks =
          jsonDecode(tasksText) as Map<String, Object?>;
      final Map<String, Object?> launch =
          jsonDecode(launchText) as Map<String, Object?>;
      final Map<String, Object?> task =
          (tasks['tasks']! as List<Object?>).single as Map<String, Object?>;
      final Map<String, Object?> taskOptions =
          task['options']! as Map<String, Object?>;
      final List<String> taskArguments = (task['args']! as List<Object?>)
          .cast<String>();
      final Map<String, Object?> configuration =
          (launch['configurations']! as List<Object?>).single
              as Map<String, Object?>;

      expect(task['type'], 'process');
      expect(task['command'], '/usr/bin/dmd');
      expect(
        taskArguments,
        <String>[
          '-g',
          '-debug',
          r'-of=${workspaceFolder}/hello_world',
          r'${workspaceFolder}/src/app.d',
        ],
      );
      expect(taskOptions['cwd'], r'${workspaceFolder}');
      expect(configuration['type'], 'cppdbg');
      expect(configuration['request'], 'launch');
      expect(configuration['program'], r'${workspaceFolder}/hello_world');
      expect(configuration['cwd'], r'${workspaceFolder}');
      expect(configuration['MIMode'], 'gdb');
      expect(configuration['miDebuggerPath'], '/usr/bin/gdb');
      expect(configuration['preLaunchTask'], 'Build hello_world');
      expect(configuration['externalConsole'], isFalse);

      final List<String> expandedArguments = taskArguments
          .map(
            (String argument) => argument.replaceAll(
              r'${workspaceFolder}',
              project.directory.path,
            ),
          )
          .toList();
      final ProcessResult compilation = await Process.run(
        task['command']! as String,
        expandedArguments,
        workingDirectory: project.directory.path,
      );
      expect(
        compilation.exitCode,
        0,
        reason: '${compilation.stdout}${compilation.stderr}',
      );
      expect(
        await File(p.join(project.directory.path, 'hello_world')).exists(),
        isTrue,
      );

      await integration.generateConfiguration(project, linuxReadyTools);
      expect(await tasksFile.readAsString(), tasksText);
      expect(await launchFile.readAsString(), launchText);
    },
    skip: !Platform.isLinux,
  );

  test('Linux launch opens the selected project directory and source', () async {
    final FakeRunner runner = FakeRunner();
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: FakeLocator(<String, String?>{'code': '/usr/bin/code'}),
      runner: runner,
      platform: ToolPlatform.linux,
    );

    await integration.launch(project, tools: linuxReadyTools);

    expect(runner.invocations, <List<String>>[
      <String>[
      '/usr/bin/code',
        '--new-window',
        project.directory.path,
        '--goto',
        project.sourceFile.path,
      ],
    ]);
  });

  test(
    'unchanged Linux configuration is not rewritten or replaced',
    () async {
      if (!Platform.isLinux) {
        return;
      }

      final VsCodeIntegration integration = VsCodeIntegration(
        platform: ToolPlatform.linux,
      );
      await integration.generateConfiguration(project, linuxReadyTools);

      final File tasks = File(
        p.join(project.directory.path, '.vscode', 'tasks.json'),
      );
      final File launch = File(
        p.join(project.directory.path, '.vscode', 'launch.json'),
      );
      final Map<String, Object?> tasksJson =
          jsonDecode(await tasks.readAsString()) as Map<String, Object?>;
      final Map<String, Object?> launchJson =
          jsonDecode(await launch.readAsString()) as Map<String, Object?>;
      expect(tasksJson, <String, Object?>{
        'version': '2.0.0',
        'tasks': <Object?>[
          <String, Object?>{
            'label': 'Build hello_world',
            'type': 'process',
            'command': '/usr/bin/dmd',
            'args': <Object?>[
              '-g',
              '-debug',
              r'-of=${workspaceFolder}/hello_world',
              r'${workspaceFolder}/src/app.d',
            ],
            'options': <String, Object?>{'cwd': r'${workspaceFolder}'},
            'problemMatcher': <Object?>[],
            'group': <String, Object?>{'kind': 'build', 'isDefault': true},
          },
        ],
      });
      expect(launchJson, <String, Object?>{
        'version': '0.2.0',
        'configurations': <Object?>[
          <String, Object?>{
            'name': 'Debug hello_world',
            'type': 'cppdbg',
            'request': 'launch',
            'program': r'${workspaceFolder}/hello_world',
            'args': <Object?>[],
            'stopAtEntry': false,
            'cwd': r'${workspaceFolder}',
            'environment': <Object?>[],
            'externalConsole': false,
            'MIMode': 'gdb',
            'miDebuggerPath': '/usr/bin/gdb',
            'preLaunchTask': 'Build hello_world',
          },
        ],
      });

      final String tasksBefore = await tasks.readAsString();
      final String launchBefore = await launch.readAsString();

      final File tasksSnapshot = File(
        p.join(project.directory.path, '.vscode', 'tasks.before-red.json'),
      );
      final File launchSnapshot = File(
        p.join(project.directory.path, '.vscode', 'launch.before-red.json'),
      );
      final ProcessResult tasksLink = await Process.run(
        'ln',
        <String>['-T', tasks.path, tasksSnapshot.path],
      );
      final ProcessResult launchLink = await Process.run(
        'ln',
        <String>['-T', launch.path, launchSnapshot.path],
      );
      final ProcessResult tasksReadOnly = await Process.run(
        'chmod',
        <String>['0444', tasks.path],
      );
      final ProcessResult launchReadOnly = await Process.run(
        'chmod',
        <String>['0444', launch.path],
      );
      expect(tasksLink.exitCode, 0);
      expect(launchLink.exitCode, 0);
      expect(tasksReadOnly.exitCode, 0);
      expect(launchReadOnly.exitCode, 0);
      expect(
        await FileSystemEntity.identical(tasks.path, tasksSnapshot.path),
        isTrue,
      );
      expect(
        await FileSystemEntity.identical(launch.path, launchSnapshot.path),
        isTrue,
      );

      await integration.generateConfiguration(project, linuxReadyTools);

      expect(
        await FileSystemEntity.identical(tasks.path, tasksSnapshot.path),
        isTrue,
        reason: 'tasks.json must retain its existing inode',
      );
      expect(
        await FileSystemEntity.identical(launch.path, launchSnapshot.path),
        isTrue,
        reason: 'launch.json must retain its existing inode',
      );
      expect(await tasks.readAsString(), tasksBefore);
      expect(await launch.readAsString(), launchBefore);
    },
  );

  test('Linux tool inspection requires DMD, GDB, and both extensions', () async {
    final FakeLocator locator = FakeLocator(<String, String?>{
      'code': '/usr/bin/code',
      'dmd': '/usr/bin/dmd',
      'gdb': '/usr/bin/gdb',
    });
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: locator,
      runner: FakeRunner(),
      platform: ToolPlatform.linux,
    );

    final ToolStatus status = await integration.inspectTools();

    expect(status.isReady, isTrue);
    expect(status.compilerPath, '/usr/bin/dmd');
    expect(status.debuggerPath, '/usr/bin/gdb');
    expect(locator.commands, <String>['code', 'dmd', 'gdb']);
  });

  test('Linux missing prerequisites are reported clearly', () async {
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: FakeLocator(<String, String?>{
        'code': '/usr/bin/code',
        'dmd': null,
        'gdb': null,
      }),
      runner: FakeRunner(extensions: const <String>[]),
      platform: ToolPlatform.linux,
    );

    final ToolStatus status = await integration.inspectTools();

    expect(status.isReady, isFalse);
    expect(status.problemMessage, contains('DMD compiler'));
    expect(status.problemMessage, contains('GDB debugger'));
    expect(status.problemMessage, contains('ms-vscode.cpptools'));
    expect(status.problemMessage, contains('webfreak.code-d'));
  });

  test('Linux rejects project names that escape the workspace', () async {
    final Project invalidProject = Project(
      id: project.id,
      name: '../escape',
      originLessonId: project.originLessonId,
      createdAt: project.createdAt,
      kind: project.kind,
      directory: project.directory,
    );
    final VsCodeIntegration integration = VsCodeIntegration(
      platform: ToolPlatform.linux,
    );

    await expectLater(
      integration.generateConfiguration(invalidProject, linuxReadyTools),
      throwsA(
        isA<PidException>().having(
          (PidException error) => error.toString(),
          'message',
          contains('Invalid Linux project path'),
        ),
      ),
    );
    expect(
      await Directory(p.join(project.directory.path, '.vscode')).exists(),
      isFalse,
    );
  });

  test('Linux rejects projects without src/app.d', () async {
    final Directory invalidDirectory = await Directory(
      p.join(fixture.path, 'dev', 'missing_source'),
    ).create(recursive: true);
    final Project invalidProject = Project(
      id: 'missing-source',
      name: 'missing_source',
      originLessonId: project.originLessonId,
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: invalidDirectory,
    );
    final VsCodeIntegration integration = VsCodeIntegration(
      platform: ToolPlatform.linux,
    );

    await expectLater(
      integration.generateConfiguration(invalidProject, linuxReadyTools),
      throwsA(
        isA<PidException>().having(
          (PidException error) => error.toString(),
          'message',
          contains('src/app.d'),
        ),
      ),
    );
    expect(
      await Directory(p.join(invalidDirectory.path, '.vscode')).exists(),
      isFalse,
    );
  });
}

class RecordingShellRunner implements CommandRunner {
  String? executable;
  bool? shellMode;

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    this.executable = executable;
    shellMode = runInShell;
    return ProcessResult(5, 0, '', '');
  }
}
