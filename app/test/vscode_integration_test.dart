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

  @override
  Future<String?> locate(String command) async => paths[command];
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
  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    return ProcessResult(
      4,
      0,
      'C:\\VS Code\\bin\\code\nC:\\VS Code\\bin\\code.cmd\n',
      '',
    );
  }
}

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
      final VsCodeIntegration integration = VsCodeIntegration();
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
    final WindowsExecutableLocator locator = WindowsExecutableLocator(
      runner: WhereRunner(),
    );

    expect(await locator.locate('code'), r'C:\VS Code\bin\code.cmd');
  });

  test('missing compiler debugger extensions are reported', () async {
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: FakeLocator(<String, String?>{
        'code': r'C:\VS Code\bin\code.cmd',
        'dmd': null,
      }),
      runner: FakeRunner(extensions: const <String>[]),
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
      VsCodeIntegration().generateConfiguration(project, tools),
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
}
