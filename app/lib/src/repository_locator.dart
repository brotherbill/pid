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
    Map<String, String>? environment,
  }) {
    final Map<String, String> resolvedEnvironment =
        environment ?? Platform.environment;
    final String? mode = resolvedEnvironment['PID_WORKSPACE_MODE'];
    if (mode != null && mode != 'development' && mode != 'installed') {
      throw const PidException(
        'Invalid PID_WORKSPACE_MODE.',
        'Use "development" or "installed", or leave it unset for development.',
      );
    }
    final bool windows = isWindows ?? Platform.isWindows;
    if (mode == 'installed' && windows) {
      throw const PidException(
        'Installed workspace mode is not available on Windows.',
      );
    }
    final String? home =
        homeDirectory ?? resolvedEnvironment[windows ? 'USERPROFILE' : 'HOME'];
    if (home == null || home.isEmpty) {
      throw PidException(
        'The current user home directory could not be determined.',
        windows
            ? 'Set USERPROFILE to the current Windows user profile.'
            : 'Set HOME to the current user home directory.',
      );
    }

    if (mode == 'installed') {
      try {
        return _locateInstalled(home);
      } on FileSystemException catch (error) {
        throw PidException(
          'The PiD checkout could not be inspected.',
          error.toString(),
        );
      }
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

  String _locateInstalled(String home) {
    if (!p.posix.isAbsolute(home) ||
        FileSystemEntity.typeSync(home, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const PidException(
        'The current user home directory is invalid.',
        'HOME must name an existing absolute directory.',
      );
    }
    final String parent = p.posix.join(home, 'dev');
    final String required = p.posix.join(parent, 'pid');
    final FileSystemEntityType parentType = FileSystemEntity.typeSync(
      parent,
      followLinks: false,
    );
    if (parentType != FileSystemEntityType.notFound &&
        parentType != FileSystemEntityType.directory) {
      throw PidException(
        'The existing PiD checkout location needs attention.',
        '$parent must be a directory, not a file or symbolic link. '
            'Nothing was modified.',
      );
    }

    final FileSystemEntityType rootType = FileSystemEntity.typeSync(
      required,
      followLinks: false,
    );
    if (rootType == FileSystemEntityType.notFound) {
      throw const PidException(
        'PiD Repository Required',
        'PiD requires a local repository at ~/dev/pid.\n\n'
            'Clone the PiD repository before launching PiD:\n\n'
            'mkdir -p "\$HOME/dev" &&\n'
            'git clone https://github.com/brotherbill/pid.git "\$HOME/dev/pid"\n\n'
            'Restart PiD after cloning.',
      );
    }
    if (rootType != FileSystemEntityType.directory) {
      throw PidException(
        'The existing PiD checkout needs attention.',
        '$required must be a directory, not a file or symbolic link. '
            'Nothing was modified.',
      );
    }

    final List<String> invalid = <String>[];
    final FileSystemEntityType appType = FileSystemEntity.typeSync(
      p.posix.join(required, 'app'),
      followLinks: false,
    );
    if (appType != FileSystemEntityType.directory ||
        FileSystemEntity.typeSync(
              p.posix.join(required, 'app', 'pubspec.yaml'),
              followLinks: false,
            ) !=
            FileSystemEntityType.file) {
      invalid.add('app/pubspec.yaml');
    }
    for (final String directory in <String>['chapter', 'dev']) {
      if (FileSystemEntity.typeSync(
            p.posix.join(required, directory),
            followLinks: false,
          ) !=
          FileSystemEntityType.directory) {
        invalid.add('$directory/');
      }
    }
    final FileSystemEntityType gitType = FileSystemEntity.typeSync(
      p.posix.join(required, '.git'),
      followLinks: false,
    );
    if (gitType != FileSystemEntityType.directory &&
        gitType != FileSystemEntityType.file) {
      invalid.add('.git');
    }
    if (invalid.isNotEmpty) {
      throw PidException(
        'The existing PiD checkout needs attention.',
        'Required location: $required\n'
            'Missing or invalid: ${invalid.join(', ')}\n'
            'Preserve the existing directory and resolve these issues manually. '
            'Nothing was modified.',
      );
    }
    return required;
  }
}
