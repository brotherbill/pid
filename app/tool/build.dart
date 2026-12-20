import 'dart:io';

import 'package:pid/src/build_repository.dart';

Never _usage() {
  stderr.writeln(
    'Usage: dart app/tool/build.dart <windows|linux> <development|release>',
  );
  exit(64);
}

Future<void> main(List<String> arguments) async {
  if (arguments.length != 2) {
    _usage();
  }

  final BuildTarget? target = BuildTarget.values
      .cast<BuildTarget?>()
      .firstWhere(
        (BuildTarget? value) => value?.name == arguments[0],
        orElse: () => null,
      );
  final BuildMode? mode = BuildMode.values.cast<BuildMode?>().firstWhere(
    (BuildMode? value) => value?.name == arguments[1],
    orElse: () => null,
  );
  if (target == null || mode == null) {
    _usage();
  }

  Directory repositoryRoot = Directory.current;
  if (!File('${repositoryRoot.path}/app/pubspec.yaml').existsSync()) {
    if (File('${repositoryRoot.path}/pubspec.yaml').existsSync() &&
        File('${repositoryRoot.parent.path}/.pid-build-number').existsSync()) {
      repositoryRoot = repositoryRoot.parent;
    } else {
      stderr.writeln(
        'Build tooling must run from the PiD repository root or app directory.',
      );
      exit(64);
    }
  }

  if (!File('${repositoryRoot.path}/app/pubspec.yaml').existsSync()) {
    stderr.writeln('Unable to locate the PiD application.');
    exit(64);
  }

  try {
    final BuildTool tool = BuildTool(repositoryRoot: repositoryRoot);
    final BuildResult result = await tool.build(target: target, mode: mode);
    stdout.writeln(
      'Allocated ${result.identity.displayText}; '
      'target=${result.target.name}; mode=${result.mode.name}',
    );
    stdout.writeln('Flutter build exit code: ${result.exitCode}');
    stdout.writeln('Build workspace: ${result.buildWorkingDirectory}');
    stdout.writeln('Expected executable: ${result.executablePath}');
    exitCode = result.exitCode;
  } catch (error) {
    stderr.writeln('Build failed before completion: $error');
    exitCode = 1;
  }
}
