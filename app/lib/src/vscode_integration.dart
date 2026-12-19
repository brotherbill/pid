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

class LinuxExecutableLocator implements ExecutableLocator {
  LinuxExecutableLocator({Map<String, String>? environment})
    : _environment = environment ?? Platform.environment;

  final Map<String, String> _environment;

  @override
  Future<String?> locate(String command) async {
    if (p.basename(command) != command) {
      return null;
    }
    final String? path = _environment['PATH'];
    if (path == null || path.isEmpty) {
      return null;
    }

    for (final String directory in path.split(':')) {
      if (directory.isEmpty || !p.isAbsolute(directory)) {
        continue;
      }
      final String candidate = p.normalize(p.join(directory, command));
      try {
        if (await FileSystemEntity.type(candidate, followLinks: true) !=
            FileSystemEntityType.file) {
          continue;
        }
        final FileStat stat = await File(candidate).stat();
        if (stat.mode & 0x049 != 0) {
          return candidate;
        }
      } on FileSystemException {
        continue;
      }
    }
    return null;
  }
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
  VsCodeIntegration({
    ExecutableLocator? locator,
    CommandRunner? runner,
    ToolPlatform? platform,
  }) : _platform = platform ?? VsCodeIntegration._currentPlatform(),
       _locator =
           locator ??
           VsCodeIntegration._createLocator(
             platform ?? VsCodeIntegration._currentPlatform(),
             runner: runner,
           ),
       _runner = runner ?? const ProcessCommandRunner();

  static const List<String> requiredExtensions = <String>[
    'ms-vscode.cpptools',
    'webfreak.code-d',
  ];

  final ToolPlatform _platform;
  final ExecutableLocator _locator;
  final CommandRunner _runner;

  ToolPlatform get platform => _platform;

  Future<ToolStatus> inspectTools() async {
    final List<String?> paths = await Future.wait(<Future<String?>>[
      _locator.locate('code'),
      _locator.locate('dmd'),
      if (_platform == ToolPlatform.linux) _locator.locate('gdb'),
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
      debuggerPath: _platform == ToolPlatform.linux ? paths[2] : null,
      platform: _platform,
    );
  }

  Future<void> generateConfiguration(Project project, ToolStatus tools) async {
    if (!tools.isReady) {
      throw PidException(
        'VS Code cannot be configured yet.',
        tools.problemMessage,
      );
    }
    if (tools.platform == ToolPlatform.linux) {
      await _generateLinuxConfiguration(project, tools);
      return;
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

  Future<void> _generateLinuxConfiguration(
    Project project,
    ToolStatus tools,
  ) async {
    final String name = project.name;
    if (name.isEmpty ||
        name == '.' ||
        name == '..' ||
        p.posix.basename(name) != name ||
        name.contains(r'${') ||
        name.contains('\u0000')) {
      throw const PidException('Invalid Linux project path.');
    }

    if (await FileSystemEntity.type(project.sourceFile.path) !=
        FileSystemEntityType.file) {
      throw PidException(
        'The selected project does not contain src/app.d.',
        project.directory.path,
      );
    }

    final String root;
    final String source;
    try {
      root = p.posix.normalize(
        await project.directory.resolveSymbolicLinks(),
      );
      source = p.posix.normalize(
        await project.sourceFile.resolveSymbolicLinks(),
      );
    } on FileSystemException catch (error) {
      throw PidException('Invalid Linux project path.', error.toString());
    }
    if (!p.posix.isAbsolute(root) ||
        !await Directory(root).exists() ||
        source != p.posix.join(root, 'src', 'app.d')) {
      throw const PidException('Invalid Linux project path.');
    }

    final Directory vscode = Directory(p.posix.join(root, '.vscode'));
    try {
      if (await FileSystemEntity.type(
            vscode.path,
            followLinks: false,
          ) ==
          FileSystemEntityType.link) {
        throw const PidException('Invalid Linux project path.');
      }
      await vscode.create(recursive: true);
      if (p.posix.normalize(await vscode.resolveSymbolicLinks()) !=
          p.posix.join(root, '.vscode')) {
        throw const PidException('Invalid Linux project path.');
      }

      final String output = r'${workspaceFolder}/' + name;
      final String sourcePath = r'${workspaceFolder}/src/app.d';
      final String buildTask = 'Build $name';
      final Map<String, Object?> tasks = <String, Object?>{
        'version': '2.0.0',
        'tasks': <Object?>[
          <String, Object?>{
            'label': buildTask,
            'type': 'process',
            'command': tools.compilerPath,
            'args': <Object?>['-g', '-debug', '-of=$output', sourcePath],
            'options': <String, Object?>{'cwd': r'${workspaceFolder}'},
            'problemMatcher': <Object?>[],
            'group': <String, Object?>{'kind': 'build', 'isDefault': true},
          },
        ],
      };
      final Map<String, Object?> launch = <String, Object?>{
        'version': '0.2.0',
        'configurations': <Object?>[
          <String, Object?>{
            'name': 'Debug $name',
            'type': 'cppdbg',
            'request': 'launch',
            'program': output,
            'args': <Object?>[],
            'stopAtEntry': false,
            'cwd': r'${workspaceFolder}',
            'environment': <Object?>[],
            'externalConsole': false,
            'MIMode': 'gdb',
            'miDebuggerPath': tools.debuggerPath,
            'preLaunchTask': buildTask,
          },
        ],
      };

      await _writeJson(File(p.posix.join(vscode.path, 'tasks.json')), tasks);
      await _writeJson(File(p.posix.join(vscode.path, 'launch.json')), launch);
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

  static ToolPlatform _currentPlatform() {
    if (Platform.isWindows) {
      return ToolPlatform.windows;
    }
    if (Platform.isLinux) {
      return ToolPlatform.linux;
    }
    throw const PidException(
      'This operating system is not supported by PiD.',
      'PiD currently supports Windows and Linux.',
    );
  }

  static ExecutableLocator _createLocator(
    ToolPlatform platform, {
    CommandRunner? runner,
  }) {
    return switch (platform) {
      ToolPlatform.windows => WindowsExecutableLocator(runner: runner),
      ToolPlatform.linux => LinuxExecutableLocator(),
    };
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
