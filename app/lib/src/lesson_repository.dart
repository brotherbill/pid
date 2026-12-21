import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import 'models.dart';

class LessonRepository {
  LessonRepository(this.repositoryRoot);

  static const int inventorySchemaVersion = 1;
  static const Duration inventoryRevalidationInterval = Duration(days: 1);
  static final RegExp _lessonPattern = RegExp(
    r'^c(\d{2})_p(\d+)_([A-Za-z])_(.+)$',
  );

  final String repositoryRoot;

  Directory get chapterDirectory =>
      Directory(p.join(repositoryRoot, 'chapter'));
  Directory get originalInventoryCacheDirectory =>
      Directory(p.join(repositoryRoot, 'dev', '.pid-original-inventory'));

  String classifyOriginalInventoryPath(String relativePath) {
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
      'Unsupported Original inventory file category: $relativePath',
    );
  }

  Future<Map<String, Object?>> inventoryOriginalProjects() async {
    final List<String> chapters = await _inventoryChapters();
    final List<Map<String, Object?>> files = <Map<String, Object?>>[];
    final List<String> directories = <String>[];
    for (final String chapter in chapters) {
      final Map<String, Object?> entry = await _inventoryChapter(chapter);
      files.addAll(
        (entry['files'] as List<Object?>).cast<Map<String, Object?>>(),
      );
      directories.addAll(
        (entry['directories'] as List<Object?>).cast<String>(),
      );
    }
    return <String, Object?>{
      'schemaVersion': inventorySchemaVersion,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'chapterOrder': chapters,
      'chapterCount': chapters.length,
      'completedChapters': chapters,
      'directories': directories,
      'files': files,
    };
  }

  Future<Map<String, Object?>> diffOriginalInventories(
    Map<String, Object?> before,
    Map<String, Object?> after,
  ) async {
    final Map<String, Map<String, Object?>> beforeFiles = _inventoryFilesByPath(
      before,
    );
    final Map<String, Map<String, Object?>> afterFiles = _inventoryFilesByPath(
      after,
    );
    final List<String> added =
        afterFiles.keys
            .where((String path) => !beforeFiles.containsKey(path))
            .toList()
          ..sort();
    final List<String> deleted =
        beforeFiles.keys
            .where((String path) => !afterFiles.containsKey(path))
            .toList()
          ..sort();
    final List<String> edited =
        beforeFiles.keys
            .where(
              (String path) =>
                  afterFiles.containsKey(path) &&
                  beforeFiles[path]!['sha256'] != afterFiles[path]!['sha256'],
            )
            .toList()
          ..sort();
    final Map<String, String> renamed = <String, String>{};
    for (final String removed in List<String>.of(deleted)) {
      final String? hash = beforeFiles[removed]?['sha256'] as String?;
      final String? destination = added.cast<String?>().firstWhere(
        (String? candidate) =>
            candidate != null && afterFiles[candidate]!['sha256'] == hash,
        orElse: () => null,
      );
      if (destination != null) {
        renamed[removed] = destination;
        deleted.remove(removed);
        added.remove(destination);
      }
    }
    return <String, Object?>{
      'added': added,
      'edited': edited,
      'deleted': deleted,
      'renamed': renamed,
    };
  }

  Future<void> writeOriginalInventoryChapter(
    Directory cacheRoot,
    Map<String, Object?> inventory, {
    required String chapter,
  }) async {
    final Map<String, Object?> complete = _chapterFromInventory(
      inventory,
      chapter,
    );
    await _writeOriginalInventoryAtomically(
      File(p.join(cacheRoot.path, 'c$chapter.json')),
      complete,
    );
  }

  Future<void> writeCompletedOriginalInventory(
    Directory cacheRoot, {
    required String chapter,
    required DateTime generatedAt,
  }) async {
    final Map<String, Object?> entry = await _inventoryChapter(chapter);
    entry['generatedAt'] = generatedAt.toUtc().toIso8601String();
    await _writeOriginalInventoryAtomically(
      File(p.join(cacheRoot.path, 'c$chapter.json')),
      entry,
    );
  }

  Future<void> persistOriginalInventory(
    Directory cacheRoot,
    Map<String, Object?> inventory,
  ) async {
    for (final String chapter
        in (inventory['chapterOrder'] as List<Object?>).cast<String>()) {
      await writeOriginalInventoryChapter(
        cacheRoot,
        inventory,
        chapter: chapter,
      );
    }
  }

  Future<Map<String, Object?>> resumeOriginalInventory(
    Directory cacheRoot, {
    int maxChapters = 1,
    DateTime? revalidateAt,
  }) async {
    final List<String> chapters = await _inventoryChapters();
    final List<String> completed = <String>[];
    final List<String> failed = <String>[];
    for (final String chapter in chapters) {
      if (completed.length >= maxChapters) {
        break;
      }
      final File cache = File(p.join(cacheRoot.path, 'c$chapter.json'));
      final Map<String, Object?>? cached = await _readChapterCache(cache);
      if (cached != null &&
          cached['chapter'] == chapter &&
          cached['schemaVersion'] == inventorySchemaVersion &&
          cached['complete'] == true) {
        final bool stale =
            revalidateAt != null &&
            originalInventoryRevalidationEligible(
              generatedAt: DateTime.parse(cached['generatedAt'] as String),
              now: revalidateAt,
            );
        if (!stale) {
          continue;
        }
      }
      try {
        await writeCompletedOriginalInventory(
          cacheRoot,
          chapter: chapter,
          generatedAt: DateTime.now().toUtc(),
        );
        completed.add(chapter);
      } catch (_) {
        failed.add(chapter);
      }
    }
    return <String, Object?>{
      'schemaVersion': inventorySchemaVersion,
      'completedChapter': completed.isEmpty ? null : completed.last,
      'scannedChapters': completed,
      'failedChapters': failed,
    };
  }

  bool originalInventoryRevalidationEligible({
    required DateTime generatedAt,
    required DateTime now,
  }) =>
      now.toUtc().difference(generatedAt.toUtc()) >=
      inventoryRevalidationInterval;

  Future<Map<String, Object?>> scanOriginalInventory({
    Directory? cacheRoot,
    DateTime? now,
    int? maxChapters,
    void Function(String chapter)? onChapterScanned,
    Future<Map<String, Object?>> Function(String chapter)? scanChapter,
  }) async {
    final List<String> chapters = await _inventoryChapters();
    final List<String> completed = <String>[];
    final List<String> failed = <String>[];
    final List<Map<String, Object?>> allFiles = <Map<String, Object?>>[];
    final List<String> allDirectories = <String>[];
    final DateTime effectiveNow = now ?? DateTime.now().toUtc();
    for (final String chapter in chapters) {
      if (maxChapters != null && completed.length >= maxChapters) {
        break;
      }
      if (cacheRoot != null) {
        final File cache = File(p.join(cacheRoot.path, 'c$chapter.json'));
        final Map<String, Object?>? cached = await _readChapterCache(cache);
        if (cached != null &&
            !originalInventoryRevalidationEligible(
              generatedAt: DateTime.parse(cached['generatedAt'] as String),
              now: effectiveNow,
            )) {
          completed.add(chapter);
          allFiles.addAll(
            (cached['files'] as List<Object?>).cast<Map<String, Object?>>(),
          );
          continue;
        }
      }
      try {
        final Map<String, Object?> entry = scanChapter == null
            ? await _inventoryChapter(chapter)
            : await scanChapter(chapter);
        entry['generatedAt'] ??= effectiveNow.toIso8601String();
        completed.add(chapter);
        allFiles.addAll(
          (entry['files'] as List<Object?>? ?? <Object?>[])
              .cast<Map<String, Object?>>(),
        );
        allDirectories.addAll(
          (entry['directories'] as List<Object?>? ?? <Object?>[])
              .cast<String>(),
        );
        onChapterScanned?.call(chapter);
      } catch (_) {
        failed.add(chapter);
      }
    }
    return <String, Object?>{
      'schemaVersion': inventorySchemaVersion,
      'generatedAt': effectiveNow.toIso8601String(),
      'chapterOrder': completed,
      'chapterCount': completed.length,
      'completedChapters': completed,
      'failedChapters': failed,
      'directories': allDirectories,
      'files': allFiles,
    };
  }

  Future<Map<String, Object?>> recoverOriginalInventory(
    Directory cacheRoot, {
    required String chapter,
  }) async {
    final File cache = File(p.join(cacheRoot.path, 'c$chapter.json'));
    if (await _validChapterCache(cache, chapter)) {
      return <String, Object?>{'rebuiltChapter': null, 'compatible': true};
    }
    await writeCompletedOriginalInventory(
      cacheRoot,
      chapter: chapter,
      generatedAt: DateTime.now().toUtc(),
    );
    return <String, Object?>{'rebuiltChapter': chapter, 'compatible': true};
  }

  Future<List<String>> _inventoryChapters() async {
    final RegExp chapterPattern = RegExp(r'^c(\d{2})$');
    final List<String> chapters = <String>[];
    if (!await chapterDirectory.exists()) {
      return chapters;
    }
    await for (final FileSystemEntity entity in chapterDirectory.list(
      followLinks: false,
    )) {
      if (entity is! Directory) {
        continue;
      }
      final RegExpMatch? match = chapterPattern.firstMatch(
        p.basename(entity.path),
      );
      if (match != null) {
        chapters.add(match.group(1)!);
      }
    }
    chapters.sort(
      (String left, String right) =>
          int.parse(left).compareTo(int.parse(right)),
    );
    return chapters;
  }

  Future<Map<String, Object?>> _inventoryChapter(String chapter) async {
    final Directory chapterRoot = Directory(
      p.join(chapterDirectory.path, 'c$chapter'),
    );
    final List<Map<String, Object?>> files = <Map<String, Object?>>[];
    final List<String> directories = <String>[];
    final List<Directory> projectDirectories = <Directory>[];
    await for (final FileSystemEntity entity in chapterRoot.list(
      followLinks: false,
    )) {
      if (entity is Directory &&
          _lessonPattern.firstMatch(p.basename(entity.path))?.group(1) ==
              chapter) {
        projectDirectories.add(entity);
      }
    }
    projectDirectories.sort(
      (Directory left, Directory right) =>
          p.basename(left.path).compareTo(p.basename(right.path)),
    );
    for (final Directory project in projectDirectories) {
      directories.add(p.relative(project.path, from: chapterDirectory.path));
      await for (final FileSystemEntity entity in project.list(
        recursive: true,
        followLinks: false,
      )) {
        final String relative = p
            .relative(entity.path, from: chapterDirectory.path)
            .replaceAll('\\', '/');
        if (entity is Link) {
          continue;
        }
        if (entity is Directory) {
          directories.add(relative);
          continue;
        }
        if (entity is! File) {
          continue;
        }
        if (classifyOriginalInventoryPath(relative) != 'included') {
          continue;
        }
        final FileStat stat = await entity.stat();
        final List<int> bytes = await entity.readAsBytes();
        files.add(<String, Object?>{
          'chapter': chapter,
          'project': p.basename(project.path),
          'path': relative,
          'filename': p.basename(entity.path),
          'size': stat.size,
          'modifiedAt': stat.modified.toUtc().toIso8601String(),
          'createdAt': stat.changed.toUtc().toIso8601String(),
          'sha256': sha256.convert(bytes).toString(),
        });
      }
    }
    files.sort(
      (Map<String, Object?> left, Map<String, Object?> right) =>
          (left['path'] as String).compareTo(right['path'] as String),
    );
    directories.sort();
    return <String, Object?>{
      'schemaVersion': inventorySchemaVersion,
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'chapter': chapter,
      'complete': true,
      'directories': directories,
      'files': files,
    };
  }

  Future<String?> latestCompletedOriginalInventoryChapter(
    Directory cacheRoot,
  ) async {
    String? latest;
    int latestGeneration = -1;
    for (final String chapter in await _inventoryChapters()) {
      final Map<String, Object?>? cached = await _readChapterCache(
        File(p.join(cacheRoot.path, 'c$chapter.json')),
      );
      if (cached == null) {
        continue;
      }
      final int generation = int.parse(chapter);
      if (generation > latestGeneration) {
        latest = chapter;
        latestGeneration = generation;
      }
    }
    return latest;
  }

  Map<String, Object?> _chapterFromInventory(
    Map<String, Object?> inventory,
    String chapter,
  ) {
    return <String, Object?>{
      'schemaVersion': inventorySchemaVersion,
      'generatedAt':
          inventory['generatedAt'] ?? DateTime.now().toUtc().toIso8601String(),
      'chapter': chapter,
      'complete': true,
      'directories': (inventory['directories'] as List<Object?>? ?? <Object?>[])
          .cast<String>()
          .where((String path) => path.startsWith('c$chapter/'))
          .toList(),
      'files': (inventory['files'] as List<Object?>? ?? <Object?>[])
          .cast<Map<String, Object?>>()
          .where((Map<String, Object?> file) => file['chapter'] == chapter)
          .toList(),
    };
  }

  Map<String, Map<String, Object?>> _inventoryFilesByPath(
    Map<String, Object?> inventory,
  ) => <String, Map<String, Object?>>{
    for (final Map<String, Object?> file
        in (inventory['files'] as List<Object?>).cast<Map<String, Object?>>())
      file['path'] as String: file,
  };

  Future<void> _writeOriginalInventoryAtomically(
    File destination,
    Map<String, Object?> value,
  ) async {
    await destination.parent.create(recursive: true);
    final File temporary = File('${destination.path}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(value)}\n',
      flush: true,
    );
    final File backup = File('${destination.path}.bak');
    var destinationMoved = false;
    if (await backup.exists()) {
      await backup.delete();
    }
    if (await destination.exists()) {
      await destination.rename(backup.path);
      destinationMoved = true;
    }
    try {
      await temporary.rename(destination.path);
      if (destinationMoved) {
        await backup.delete();
      }
    } catch (_) {
      if (destinationMoved && !await destination.exists()) {
        await backup.rename(destination.path);
      }
      if (await temporary.exists()) {
        await temporary.delete();
      }
      rethrow;
    }
  }

  Future<bool> _validChapterCache(File cache, String chapter) async {
    final Map<String, Object?>? value = await _readChapterCache(cache);
    return value != null &&
        value['chapter'] == chapter &&
        value['schemaVersion'] == inventorySchemaVersion &&
        value['complete'] == true;
  }

  Future<Map<String, Object?>?> _readChapterCache(File cache) async {
    if (!await cache.exists()) {
      return null;
    }
    try {
      final Object? value = jsonDecode(await cache.readAsString());
      if (value is! Map<String, Object?>) {
        return null;
      }
      if (value['schemaVersion'] is! int ||
          value['chapter'] is! String ||
          value['complete'] != true ||
          value['generatedAt'] is! String ||
          value['files'] is! List) {
        return null;
      }
      return value;
    } catch (_) {
      return null;
    }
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
