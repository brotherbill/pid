import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';

class LessonRepository {
  LessonRepository(this.repositoryRoot);

  static final RegExp _lessonPattern = RegExp(
    r'^c(\d{2})_p(\d+)_([A-Za-z])_(.+)$',
  );

  final String repositoryRoot;

  Directory get chapterDirectory =>
      Directory(p.join(repositoryRoot, 'chapter'));

  String classifyAuthoritativePath(String relativePath) {
    final String normalized = relativePath.replaceAll('\\', '/').toLowerCase();
    final List<String> parts = normalized.split('/');
    final String basename = parts.last;
    if (parts.any(
      (String part) =>
          part == '.vscode' ||
          part == 'build' ||
          part == 'obj' ||
          part == 'bin' ||
          part == '.cache' ||
          part == 'cache' ||
          part == '.git',
    )) {
      return 'excluded';
    }
    if (basename.startsWith('.pid-') ||
        basename.endsWith('.tmp') ||
        basename.endsWith('.temp') ||
        basename.endsWith('.bak') ||
        basename.endsWith('.swp') ||
        basename.endsWith('~') ||
        basename.endsWith('.exe') ||
        basename.endsWith('.dll') ||
        basename.endsWith('.so') ||
        basename.endsWith('.dylib') ||
        basename.endsWith('.obj') ||
        basename.endsWith('.o') ||
        basename.endsWith('.pdb') ||
        basename.endsWith('.ilk') ||
        basename.endsWith('.class') ||
        basename.endsWith('.pyc')) {
      return 'excluded';
    }
    final int dot = basename.lastIndexOf('.');
    if (dot < 0) {
      return 'included';
    }
    final String extension = basename.substring(dot);
    if (<String>{
      '.d',
      '.md',
      '.txt',
      '.json',
      '.sdl',
      '.yaml',
      '.yml',
      '.toml',
      '.ini',
      '.cfg',
      '.conf',
      '.xml',
      '.csv',
    }.contains(extension)) {
      return 'included';
    }
    throw UnsupportedError(
      'Unsupported authoritative file category: $relativePath',
    );
  }

  String readChapterTitle(String chapter) {
    final File file = File(
      p.join(chapterDirectory.path, 'c$chapter', 'title.txt'),
    );
    if (!file.existsSync()) {
      return '';
    }
    final List<int> bytes = file.readAsBytesSync();
    String decoded = utf8.decode(bytes);
    if (decoded.startsWith('\ufeff')) {
      decoded = decoded.substring(1);
    }
    final int lf = decoded.indexOf('\n');
    if (lf < 0) {
      return decoded;
    }
    final String retained = decoded.substring(0, lf);
    return retained.endsWith('\r')
        ? retained.substring(0, retained.length - 1)
        : retained;
  }

  List<Lesson> discoverLessons(String chapter) {
    final Directory chapterRoot = Directory(
      p.join(chapterDirectory.path, 'c$chapter'),
    );
    if (!chapterRoot.existsSync()) {
      return <Lesson>[];
    }

    final List<Lesson> lessons = <Lesson>[];
    for (final FileSystemEntity entity in chapterRoot.listSync(
      followLinks: false,
    )) {
      if (entity is! Directory) {
        continue;
      }

      final RegExpMatch? match = _lessonPattern.firstMatch(
        p.basename(entity.path),
      );
      if (match == null || match.group(1) != chapter) {
        continue;
      }

      lessons.add(
        Lesson(
          id: p.basename(entity.path),
          chapter: match.group(1)!,
          page: int.parse(match.group(2)!),
          projectLetter: match.group(3)!.toLowerCase(),
          title: match.group(4)!,
          directory: entity,
        ),
      );
    }

    lessons.sort((Lesson left, Lesson right) {
      final int pageComparison = left.page.compareTo(right.page);
      if (pageComparison != 0) {
        return pageComparison;
      }

      final int letterComparison = left.projectLetter.compareTo(
        right.projectLetter,
      );
      if (letterComparison != 0) {
        return letterComparison;
      }

      return left.id.compareTo(right.id);
    });

    return lessons;
  }

  List<Lesson> filterLessons(List<Lesson> lessons, String filter) {
    final List<String> terms = _words(filter);
    if (terms.isEmpty) {
      return List<Lesson>.of(lessons);
    }

    return lessons.where((Lesson lesson) {
      final String searchable = <String>[
        lesson.id,
        lesson.displayName,
        'chapter ${lesson.chapter}',
        'page ${lesson.page}',
        'project ${lesson.projectLetter}',
      ].join(' ').replaceAll('_', ' ').toLowerCase();

      return terms.every(searchable.contains);
    }).toList();
  }

  List<String> _words(String value) {
    return value
        .replaceAll('_', ' ')
        .trim()
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((String word) => word.isNotEmpty)
        .toList();
  }
}
