import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/models.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/vscode_integration.dart';

class ActivityRunner implements CommandRunner {
  ActivityRunner({
    required this.processJson,
    this.processExitCode = 0,
    this.statusExitCode = 0,
    this.statusOutput = 'window [1] (other - Visual Studio Code)',
  });

  final String processJson;
  final int processExitCode;
  final int statusExitCode;
  final String statusOutput;

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    if (executable == 'powershell.exe') {
      return ProcessResult(1, processExitCode, processJson, '');
    }
    return ProcessResult(2, statusExitCode, statusOutput, '');
  }
}

class CodeLocator implements ExecutableLocator {
  @override
  Future<String?> locate(String command) async => r'C:\VS Code\code.cmd';
}

void main() {
  late Project project;

  setUp(() {
    project = Project(
      id: 'id',
      name: 'c01_p001_a_hello_world',
      originLessonId: 'c01_p001_a_hello_world',
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: Directory(
        p.join(r'C:\dev\repos\pid\dev', 'c01_p001_a_hello_world'),
      ),
    );
  });

  test('live project command line is active', () async {
    final WindowsProjectActivityMonitor monitor = WindowsProjectActivityMonitor(
      locator: CodeLocator(),
      runner: ActivityRunner(
        processJson: jsonEncode(<Object?>[
          <String, Object?>{
            'Name': 'Code.exe',
            'CommandLine': 'code.exe ${project.directory.path}',
          },
        ]),
      ),
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
  });

  test('successful unrelated VS Code status is inactive', () async {
    final WindowsProjectActivityMonitor monitor = WindowsProjectActivityMonitor(
      locator: CodeLocator(),
      runner: ActivityRunner(
        processJson: '[{"Name":"Code.exe","CommandLine":null}]',
      ),
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
  });

  test('unreadable live VS Code state is unknown', () async {
    final WindowsProjectActivityMonitor monitor = WindowsProjectActivityMonitor(
      locator: CodeLocator(),
      runner: ActivityRunner(
        processJson: '[{"Name":"Code.exe","CommandLine":null}]',
        statusExitCode: 1,
      ),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
  });
}
