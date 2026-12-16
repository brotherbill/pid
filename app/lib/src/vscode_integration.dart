import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';
import 'models.dart';

abstract interface class CommandRunner {
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  });
}

class ProcessCommandRunner implements CommandRunner {
  const ProcessCommandRunner();

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) {
    return Process.run(executable, arguments, runInShell: runInShell);
  }
}

abstract interface class ExecutableLocator {
  Future<String?> locate(String command);
}

class WindowsExecutableLocator implements ExecutableLocator {
  WindowsExecutableLocator({CommandRunner? runner})
    : _runner = runner ?? const ProcessCommandRunner();

  final CommandRunner _runner;

  @override
  Future<String?> locate(String command) async {
    try {
      final ProcessResult result = await _runner.run('where.exe', <String>[
        command,
      ]);
      if (result.exitCode != 0) {
        return null;
      }
      final String output = result.stdout.toString();
      final Iterable<String> lines = const LineSplitter()
          .convert(output)
          .map((String line) => line.trim())
          .where((String line) => line.isNotEmpty);
      final List<String> candidates = lines.toList();
      final Iterable<String> executable = candidates.where((String path) {
        final String extension = p.extension(path).toLowerCase();
        return extension == '.exe' ||
            extension == '.cmd' ||
            extension == '.bat';
      });
      return executable.isEmpty
          ? (candidates.isEmpty ? null : candidates.first)
          : executable.first;
    } on ProcessException {
      return null;
    }
  }
}

class VsCodeIntegration {
  VsCodeIntegration({ExecutableLocator? locator, CommandRunner? runner})
    : _locator = locator ?? WindowsExecutableLocator(runner: runner),
      _runner = runner ?? const ProcessCommandRunner();

  static const List<String> requiredExtensions = <String>[
    'ms-vscode.cpptools',
    'webfreak.code-d',
  ];

  final ExecutableLocator _locator;
  final CommandRunner _runner;

  Future<ToolStatus> inspectTools() async {
    final List<String?> paths = await Future.wait(<Future<String?>>[
      _locator.locate('code'),
      _locator.locate('dmd'),
    ]);
    final String? codePath = paths[0];
    final String? compilerPath = paths[1];
    final List<String> missingExtensions = <String>[];
    bool debuggerReady = false;

    if (codePath != null) {
      try {
        final ProcessResult result = await _runner.run(codePath, <String>[
          '--list-extensions',
        ], runInShell: p.extension(codePath).toLowerCase() == '.cmd');
        final Set<String> installed = result.exitCode == 0
            ? const LineSplitter()
                  .convert(result.stdout.toString())
                  .map((String value) => value.trim().toLowerCase())
                  .where((String value) => value.isNotEmpty)
                  .toSet()
            : <String>{};
        missingExtensions.addAll(
          requiredExtensions.where(
            (String extension) => !installed.contains(extension),
          ),
        );
        debuggerReady = installed.contains('ms-vscode.cpptools');
      } on ProcessException catch (error) {
        throw PidException(
          'VS Code extensions could not be checked.',
          error.toString(),
        );
      }
    }

    return ToolStatus(
      codePath: codePath,
      compilerPath: compilerPath,
      debuggerReady: debuggerReady,
      missingExtensions: missingExtensions,
    );
  }

  Future<void> generateConfiguration(Project project, ToolStatus tools) async {
    if (!tools.isReady) {
      throw PidException(
        'VS Code cannot be configured yet.',
        tools.problemMessage,
      );
    }
    if (!await project.sourceFile.exists()) {
      throw PidException(
        'The selected project does not contain src\\app.d.',
        project.directory.path,
      );
    }

    try {
      final Directory vscode = await Directory(
        p.join(project.directory.path, '.vscode'),
      ).create(recursive: true);
      final String executable = '${project.name}.exe';
      final Map<String, Object?> tasks = <String, Object?>{
        'version': '2.0.0',
        'tasks': <Object?>[
          <String, Object?>{
            'label': 'Build ${project.name}',
            'type': 'process',
            'command': tools.compilerPath,
            'args': <Object?>[
              '-g',
              '-debug',
              '-of=\${workspaceFolder}\\$executable',
              '\${workspaceFolder}\\src\\app.d',
            ],
            'options': <String, Object?>{'cwd': '\${workspaceFolder}'},
            'problemMatcher': <Object?>[],
            'group': <String, Object?>{'kind': 'build', 'isDefault': true},
          },
        ],
      };
      final Map<String, Object?> launch = <String, Object?>{
        'version': '0.2.0',
        'configurations': <Object?>[
          <String, Object?>{
            'name': 'Debug ${project.name}',
            'type': 'cppvsdbg',
            'request': 'launch',
            'program': '\${workspaceFolder}\\$executable',
            'args': <Object?>[],
            'stopAtEntry': false,
            'cwd': '\${workspaceFolder}',
            'environment': <Object?>[],
            'console': 'integratedTerminal',
            'preLaunchTask': 'Build ${project.name}',
          },
        ],
      };

      await _writeJson(File(p.join(vscode.path, 'tasks.json')), tasks);
      await _writeJson(File(p.join(vscode.path, 'launch.json')), launch);
    } catch (error) {
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'VS Code configuration could not be generated.',
        error.toString(),
      );
    }
  }

  Future<void> launch(Project project, {ToolStatus? tools}) async {
    final ToolStatus resolvedTools = tools ?? await inspectTools();
    await generateConfiguration(project, resolvedTools);

    final String codePath = resolvedTools.codePath!;
    try {
      final ProcessResult result = await _runner.run(codePath, <String>[
        '--new-window',
        project.directory.path,
        '--goto',
        project.sourceFile.path,
      ], runInShell: p.extension(codePath).toLowerCase() == '.cmd');
      if (result.exitCode != 0) {
        final String detail = '${result.stdout}${result.stderr}'.trim();
        throw PidException(
          'VS Code could not open the selected project.',
          detail.isEmpty
              ? 'VS Code exited with code ${result.exitCode}.'
              : detail,
        );
      }
    } on ProcessException catch (error) {
      throw PidException('VS Code could not be started.', error.toString());
    }
  }

  Future<void> _writeJson(File file, Object? value) async {
    final String json = const JsonEncoder.withIndent('  ').convert(value);
    await file.writeAsString('$json\n', flush: true);
  }
}
