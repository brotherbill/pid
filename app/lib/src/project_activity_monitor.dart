import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'vscode_integration.dart';

abstract interface class ProjectActivityMonitor {
  Future<ProjectActivityState> inspect(Project project);
}

class WindowsProjectActivityMonitor implements ProjectActivityMonitor {
  WindowsProjectActivityMonitor({
    ExecutableLocator? locator,
    CommandRunner? runner,
  }) : _locator = locator ?? WindowsExecutableLocator(runner: runner),
       _runner = runner ?? const ProcessCommandRunner();

  final ExecutableLocator _locator;
  final CommandRunner _runner;

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    final ProcessResult processes = await _runner.run(
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'& { $items = @(Get-CimInstance Win32_Process | Select-Object Name,CommandLine); $items | ConvertTo-Json -Compress }',
      ],
    );
    if (processes.exitCode != 0) {
      return ProjectActivityState.unknown;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(processes.stdout.toString());
    } on FormatException {
      return ProjectActivityState.unknown;
    }

    final List<Map<String, Object?>> rows = decoded is List
        ? decoded.whereType<Map<String, Object?>>().toList()
        : decoded is Map<String, Object?>
        ? <Map<String, Object?>>[decoded]
        : <Map<String, Object?>>[];
    if (decoded != null && rows.isEmpty) {
      return ProjectActivityState.unknown;
    }

    final String projectPath = _normalize(project.directory.path);
    final String executablePath = _normalize(
      '${project.directory.path}${Platform.pathSeparator}${project.name}.exe',
    );
    bool vsCodeRunning = false;
    for (final Map<String, Object?> row in rows) {
      final String processName = (row['Name']?.toString() ?? '').toLowerCase();
      final String commandLine = _normalize(
        row['CommandLine']?.toString() ?? '',
      );
      if (processName == 'code.exe') {
        vsCodeRunning = true;
      }
      if (commandLine.contains(projectPath) ||
          commandLine.contains(executablePath)) {
        return ProjectActivityState.active;
      }
    }

    if (!vsCodeRunning) {
      return ProjectActivityState.inactive;
    }

    final String? codePath = await _locator.locate('code');
    if (codePath == null) {
      return ProjectActivityState.unknown;
    }
    try {
      final ProcessResult status = await _runner.run(codePath, <String>[
        '--status',
      ], runInShell: codePath.toLowerCase().endsWith('.cmd'));
      if (status.exitCode != 0) {
        return ProjectActivityState.unknown;
      }
      final String output = _normalize(status.stdout.toString());
      if (output.contains(_normalize(project.name))) {
        return ProjectActivityState.active;
      }
      return ProjectActivityState.inactive;
    } on ProcessException {
      return ProjectActivityState.unknown;
    }
  }

  String _normalize(String value) {
    return value.replaceAll('/', '\\').toLowerCase();
  }
}
