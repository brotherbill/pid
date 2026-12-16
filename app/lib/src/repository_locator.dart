import 'dart:io';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';

class RepositoryLocator {
  const RepositoryLocator();

  String locate() {
    final List<String> starts = <String>[
      Directory.current.path,
      p.dirname(Platform.resolvedExecutable),
    ];

    for (final String start in starts) {
      Directory current = Directory(start);
      for (int level = 0; level < 12; level++) {
        final bool hasChapter = Directory(p.join(current.path, 'chapter'))
            .existsSync();
        final bool hasDev = Directory(p.join(current.path, 'dev')).existsSync();
        final bool hasApp = File(p.join(current.path, 'app', 'pubspec.yaml'))
            .existsSync();
        if (hasChapter && hasDev && hasApp) {
          return p.normalize(current.path);
        }

        final String parentPath = p.dirname(current.path);
        if (parentPath == current.path) {
          break;
        }
        current = Directory(parentPath);
      }
    }

    throw const PidException(
      'The PiD repository root could not be located.',
      'Run PiD from its Flutter build under the repository, or keep app/, chapter/, and dev/ together.',
    );
  }
}
