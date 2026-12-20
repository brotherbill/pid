import 'dart:io';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';

class RepositoryLocator {
  const RepositoryLocator();

  String requiredPath({
    required String homeDirectory,
    required bool isWindows,
  }) {
    final p.Context path = isWindows ? p.windows : p.posix;
    return path.normalize(path.join(homeDirectory, 'dev', 'repos', 'pid'));
  }

  String locate({
    String? homeDirectory,
    bool? isWindows,
    String? currentDirectory,
    String? executablePath,
  }) {
    final bool windows = isWindows ?? Platform.isWindows;
    final String? home =
        homeDirectory ?? Platform.environment[windows ? 'USERPROFILE' : 'HOME'];
    if (home == null || home.isEmpty) {
      throw PidException(
        'The current user home directory could not be determined.',
        windows
            ? 'Set USERPROFILE to the current Windows user profile.'
            : 'Set HOME to the current user home directory.',
      );
    }

    final String required = requiredPath(
      homeDirectory: home,
      isWindows: windows,
    );
    final p.Context path = windows ? p.windows : p.posix;
    final List<String> missing = <String>[];
    if (!Directory(required).existsSync()) {
      missing.add('required repository directory');
    } else {
      if (!File(path.join(required, 'app', 'pubspec.yaml')).existsSync()) {
        missing.add('app/pubspec.yaml');
      }
      if (!Directory(path.join(required, 'chapter')).existsSync()) {
        missing.add('chapter/');
      }
      if (!Directory(path.join(required, 'dev')).existsSync()) {
        missing.add('dev/');
      }
    }

    if (missing.isNotEmpty) {
      throw PidException(
        'The required PiD repository is unavailable.',
        'Required location: $required\n'
            'Missing structure: ${missing.join(', ')}\n'
            'Create or repair this repository location manually. PiD will not clone, '
            'relocate, or update it automatically.',
      );
    }

    return required;
  }
}
