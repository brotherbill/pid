import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';
import 'custom_lesson_store.dart';

enum PidTheme { sun, moon }

abstract interface class SettingsRepository {
  Future<String> loadSelectedChapter();
  Future<void> saveSelectedChapter(String chapter);
  Future<CustomLessonSort> loadCustomLessonSort();
  Future<void> saveCustomLessonSort(CustomLessonSort sort);
  Future<CustomLessonSort> loadCustomProjectSort();
  Future<void> saveCustomProjectSort(CustomLessonSort sort);
  Future<bool> loadShowOriginalEditingReminder();
  Future<void> saveShowOriginalEditingReminder(bool show);
  Future<PidTheme> loadPidTheme();
  Future<void> savePidTheme(PidTheme theme);
}

abstract interface class LearningAreaSettingsRepository {
  Future<String> loadLearningArea();
  Future<void> saveLearningArea(String area);
}

abstract interface class ChapterTitleSettingsRepository {
  Future<Map<int, String>> loadMyLearningChapterTitles();
  Future<void> saveMyLearningChapterTitles(Map<int, String> titles);
}

abstract interface class MyLearningChapterSettingsRepository {
  Future<String> loadMyLearningChapter();
  Future<void> saveMyLearningChapter(String chapter);
}

class FileSettingsRepository
    implements
        SettingsRepository,
        LearningAreaSettingsRepository,
        ChapterTitleSettingsRepository,
        MyLearningChapterSettingsRepository {
  static const String pidLessonsArea = 'pidLessons';
  static const String myLessonsArea = 'myLessons';
  static const String myLearningChapterKey = 'myLearningChapter';
  static const String myLearningChapterTitlesKey = 'myLearningChapterTitles';
  static final Map<String, Future<void>> _ordinaryWriteTails =
      <String, Future<void>>{};

  static const String validationMessage =
      'Chapter numbers must be whole numbers from 01 through 90.';

  FileSettingsRepository(
    this.file, {
    Future<File> Function(File source, String destination)? replaceFile,
    Future<void> Function(File backup)? deletePublishedBackup,
    Future<File> Function(File backup, String destination)?
    publishRecoveredBackup,
  }) : _replaceFile =
           replaceFile ??
           ((File source, String destination) => source.rename(destination)),
       _deletePublishedBackup =
           deletePublishedBackup ?? ((File backup) => backup.delete()),
       _publishRecoveredBackup =
           publishRecoveredBackup ??
           ((File backup, String destination) => backup.rename(destination));

  final File file;
  final Future<File> Function(File source, String destination) _replaceFile;
  final Future<void> Function(File backup) _deletePublishedBackup;
  final Future<File> Function(File backup, String destination)
  _publishRecoveredBackup;

  static Map<int, String> defaultMyLearningChapterTitles() => <int, String>{
    for (var chapter = 91; chapter <= 99; chapter++)
      chapter: 'Unknown Title $chapter',
  };

  static bool isValidMyLearningChapterTitle(String title) =>
      title.length >= 3 &&
      title.length <= 40 &&
      !title.contains('  ') &&
      !title.contains('--') &&
      RegExp(r'^[A-Za-z](?:[A-Za-z0-9 -]*[A-Za-z0-9])?$').hasMatch(title);

  @override
  Future<String> loadLearningArea() async {
    final Map<String, Object?> settings = await _readSettings();
    final Object? value = settings['learningArea'];
    if (value == null) {
      return pidLessonsArea;
    }
    if (value == pidLessonsArea || value == myLessonsArea) {
      return value as String;
    }
    throw const PidException(
      'The selected learning area in Settings is invalid.',
      'Expected "pidLessons" or "myLessons". Preserve Settings for diagnosis.',
    );
  }

  @override
  Future<void> saveLearningArea(String area) {
    if (area != pidLessonsArea && area != myLessonsArea) {
      throw const PidException('The learning area is invalid.');
    }
    return _updateSettings(
      'learningArea',
      area,
      'PiD could not save the selected learning area.',
    );
  }

  @override
  Future<String> loadMyLearningChapter() async {
    final Map<String, Object?> settings = await _readSettings();
    final Object? value = settings[myLearningChapterKey];
    if (value == null) {
      return '01';
    }
    final String? canonical = value is String
        ? canonicalizeMyLearningChapter(value)
        : null;
    if (canonical == null) {
      throw const PidException(
        'The selected My Learning chapter in Settings is invalid.',
      );
    }
    return canonical;
  }

  @override
  Future<void> saveMyLearningChapter(String chapter) async {
    final String? canonical = canonicalizeMyLearningChapter(chapter);
    if (canonical == null) {
      throw const PidException(
        'Chapter numbers must be whole numbers from 01 through 99.',
      );
    }
    await _updateSettings(
      myLearningChapterKey,
      canonical,
      'PiD could not save the selected My Learning chapter.',
    );
  }

  @override
  Future<Map<int, String>> loadMyLearningChapterTitles() async {
    final Map<String, Object?> settings = await _readSettings();
    final Object? stored = settings[myLearningChapterTitlesKey];
    final Map<int, String> defaults = defaultMyLearningChapterTitles();
    if (stored == null) {
      await _updateSettings(myLearningChapterTitlesKey, <String, String>{
        for (final entry in defaults.entries) '${entry.key}': entry.value,
      }, 'PiD could not initialize My Learning chapter titles.');
      return defaults;
    }
    if (stored is! Map<String, Object?>) {
      throw const PidException(
        'My Learning chapter titles in Settings are invalid.',
      );
    }
    final Map<String, Object?> values = stored;
    final Map<int, String> titles = <int, String>{};
    var initializedMissing = false;
    for (var chapter = 91; chapter <= 99; chapter++) {
      final Object? value = values['$chapter'];
      if (value == null) {
        titles[chapter] = defaults[chapter]!;
        initializedMissing = true;
      } else if (value is String) {
        titles[chapter] = value;
      } else {
        throw PidException(
          'My Learning Chapter $chapter title in Settings is invalid.',
        );
      }
    }
    if (initializedMissing) {
      await _updateSettings(myLearningChapterTitlesKey, <String, String>{
        for (var chapter = 91; chapter <= 99; chapter++)
          '$chapter': titles[chapter]!,
      }, 'PiD could not initialize missing My Learning chapter titles.');
    }
    return titles;
  }

  @override
  Future<void> saveMyLearningChapterTitles(Map<int, String> titles) async {
    if (titles.keys.length != 9 ||
        !titles.keys.every((int chapter) => chapter >= 91 && chapter <= 99)) {
      throw const PidException(
        'All nine My Learning chapter titles are required.',
      );
    }
    for (var chapter = 91; chapter <= 99; chapter++) {
      final String? title = titles[chapter];
      if (title == null || !isValidMyLearningChapterTitle(title)) {
        throw PidException(
          'Chapter $chapter title must contain between 3 and 40 characters.',
        );
      }
    }
    await _updateSettings(myLearningChapterTitlesKey, <String, String>{
      for (var chapter = 91; chapter <= 99; chapter++)
        '$chapter': titles[chapter]!,
    }, 'PiD could not save My Learning chapter titles.');
  }

  @override
  Future<String> loadSelectedChapter() async {
    final Map<String, Object?> settings = await _readSettings();
    final Object? chapter = settings['selectedChapter'];
    if (chapter is String) {
      final String? canonical = canonicalizeChapter(chapter);
      if (canonical != null) {
        return canonical;
      }
    }
    return '01';
  }

  @override
  Future<void> saveSelectedChapter(String chapter) async {
    final String? canonical = canonicalizeChapter(chapter);
    if (canonical == null) {
      throw const PidException(validationMessage);
    }

    await _updateSettings(
      'selectedChapter',
      canonical,
      'PiD could not save the selected chapter.',
    );
  }

  @override
  Future<CustomLessonSort> loadCustomLessonSort() async =>
      _sortFromSettings(await _readSettings(), 'customLessonSort');

  @override
  Future<void> saveCustomLessonSort(CustomLessonSort sort) => _updateSettings(
    'customLessonSort',
    sort.name,
    'PiD could not save the custom lesson sort preference.',
  );

  @override
  Future<CustomLessonSort> loadCustomProjectSort() async =>
      _sortFromSettings(await _readSettings(), 'customProjectSort');

  @override
  Future<void> saveCustomProjectSort(CustomLessonSort sort) => _updateSettings(
    'customProjectSort',
    sort.name,
    'PiD could not save the custom project sort preference.',
  );

  @override
  Future<bool> loadShowOriginalEditingReminder() async {
    final Object? value =
        (await _readSettings())['showOriginalEditingReminder'];
    return value is bool ? value : true;
  }

  @override
  Future<void> saveShowOriginalEditingReminder(bool show) => _updateSettings(
    'showOriginalEditingReminder',
    show,
    'PiD could not save the Original editing reminder preference.',
  );

  @override
  Future<PidTheme> loadPidTheme() async {
    final Object? value = (await _readSettings())['pidTheme'];
    return value is String && value == PidTheme.moon.name
        ? PidTheme.moon
        : PidTheme.sun;
  }

  @override
  Future<void> savePidTheme(PidTheme theme) => _updateSettings(
    'pidTheme',
    theme.name,
    'PiD could not save the PiD theme preference.',
  );

  Future<void> writeFactoryFreshDefaults() async {
    await file.parent.create(recursive: true);
    final File temporary = File('${file.path}.tmp');
    try {
      if (await temporary.exists()) {
        await temporary.delete();
      }
      await temporary.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(factoryFreshDefaults)}\n',
        flush: true,
      );
      await temporary.rename(file.path);
    } catch (error) {
      if (await temporary.exists()) {
        await temporary.delete();
      }
      throw PidException(
        'PiD could not restore Factory Fresh Settings.',
        error.toString(),
      );
    }
  }

  Future<bool> containsFactoryFreshDefaults() async {
    if (!await file.exists()) {
      return false;
    }
    final Object? decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map<String, Object?>) {
      return false;
    }
    return factoryFreshDefaults.entries.every(
          (MapEntry<String, Object?> entry) =>
              decoded[entry.key] == entry.value,
        ) &&
        decoded.length == factoryFreshDefaults.length;
  }

  static const Map<String, Object?> factoryFreshDefaults = <String, Object?>{
    'selectedChapter': '01',
    'customLessonSort': 'name',
    'customProjectSort': 'name',
    'showOriginalEditingReminder': true,
    'pidTheme': 'sun',
  };

  CustomLessonSort _sortFromSettings(
    Map<String, Object?> settings,
    String key,
  ) {
    final Object? raw = settings[key];
    final String? value = raw is String ? raw : null;
    return CustomLessonSort.values.firstWhere(
      (CustomLessonSort sort) => sort.name == value,
      orElse: () => CustomLessonSort.name,
    );
  }

  Future<Map<String, Object?>> _readSettings() async {
    final FileSystemEntityType liveType = await _typeOf(file);
    if (liveType == FileSystemEntityType.file) {
      try {
        return await _readValidSettings(file);
      } on FormatException {
        return _serializeOrdinaryWrite(_readSettingsWithRecovery);
      }
    }
    if (liveType == FileSystemEntityType.notFound) {
      return _serializeOrdinaryWrite(_readSettingsWithRecovery);
    }
    throw PidException('PiD Settings path is not a regular file.', file.path);
  }

  Future<Map<String, Object?>> _readSettingsWithRecovery() async {
    try {
      final FileSystemEntityType liveType = await _typeOf(file);
      if (liveType == FileSystemEntityType.file) {
        try {
          return await _readValidSettings(file);
        } on FormatException {
          // A valid backup is recovery authority for invalid live data.
        }
      } else if (liveType != FileSystemEntityType.notFound) {
        throw PidException(
          'PiD Settings path is not a regular file.',
          file.path,
        );
      }

      final File backup = File('${file.path}.bak');
      final FileSystemEntityType backupType = await _typeOf(backup);
      if (backupType == FileSystemEntityType.file) {
        Map<String, Object?> recovered;
        try {
          recovered = await _readValidSettings(backup);
        } on FormatException {
          throw PidException(
            'PiD settings could not be recovered.',
            'The Settings backup is invalid: ${backup.path}',
          );
        }
        if (liveType == FileSystemEntityType.file) {
          final File corrupt = File('${file.path}.corrupt');
          if (await _typeOf(corrupt) != FileSystemEntityType.notFound) {
            throw PidException(
              'PiD settings recovery is ambiguous.',
              corrupt.path,
            );
          }
          await file.rename(corrupt.path);
        }
        await _publishRecoveredBackup(backup, file.path);
        return recovered;
      } else if (backupType != FileSystemEntityType.notFound) {
        throw PidException(
          'PiD Settings backup path is not a regular file.',
          backup.path,
        );
      }

      final File temporary = File('${file.path}.tmp');
      final File corrupt = File('${file.path}.corrupt');
      final FileSystemEntityType temporaryType = await _typeOf(temporary);
      final FileSystemEntityType corruptType = await _typeOf(corrupt);
      if (liveType != FileSystemEntityType.notFound ||
          temporaryType != FileSystemEntityType.notFound ||
          corruptType != FileSystemEntityType.notFound) {
        throw PidException(
          'PiD settings could not be recovered.',
          'Preserve the Settings recovery artifacts in ${file.parent.path}.',
        );
      }
      return <String, Object?>{};
    } on PidException {
      rethrow;
    } catch (error) {
      throw PidException('PiD settings could not be read.', error.toString());
    }
  }

  Future<Map<String, Object?>> _readValidSettings(File source) async {
    if (await _typeOf(source) != FileSystemEntityType.file) {
      throw FileSystemException('Settings file is missing.', source.path);
    }
    final Object? decoded = jsonDecode(await source.readAsString());
    if (decoded is Map<String, Object?>) {
      return Map<String, Object?>.from(decoded);
    }
    throw const FormatException('Settings root is not an object.');
  }

  Future<T> _serializeOrdinaryWrite<T>(Future<T> Function() action) async {
    final String key = p.normalize(p.absolute(file.path));
    final Completer<void> release = Completer<void>();
    final Future<void> previous =
        _ordinaryWriteTails[key] ?? Future<void>.value();
    final Future<void> tail = previous.then((_) => release.future);
    _ordinaryWriteTails[key] = tail;
    await previous;
    try {
      return await action();
    } finally {
      release.complete();
      if (identical(_ordinaryWriteTails[key], tail)) {
        _ordinaryWriteTails.remove(key);
      }
    }
  }

  Future<FileSystemEntityType> _typeOf(FileSystemEntity entity) =>
      FileSystemEntity.type(entity.path, followLinks: false);

  Future<void> _updateSettings(
    String key,
    Object? value,
    String failureMessage,
  ) async {
    try {
      await _serializeOrdinaryWrite(() async {
        final Map<String, Object?> settings = await _readSettingsWithRecovery();
        settings[key] = value;
        final String contents = const JsonEncoder.withIndent('  ')
            .convert(settings);
        jsonDecode(contents);

        await file.parent.create(recursive: true);
        final File temporary = File('${file.path}.tmp');
        final File backup = File('${file.path}.bak');
        final FileSystemEntityType temporaryType = await _typeOf(temporary);
        if (temporaryType == FileSystemEntityType.file) {
          await temporary.delete();
        } else if (temporaryType != FileSystemEntityType.notFound) {
          throw PidException(
            'PiD Settings temporary path is not a regular file.',
            temporary.path,
          );
        }
        await temporary.writeAsString(contents, flush: true);
        final Object? prepared = jsonDecode(await temporary.readAsString());
        if (prepared is! Map<String, Object?>) {
          throw const FormatException(
            'Prepared Settings root is not an object.',
          );
        }

        final FileSystemEntityType liveType = await _typeOf(file);
        if (liveType == FileSystemEntityType.file) {
          final FileSystemEntityType backupType = await _typeOf(backup);
          if (backupType != FileSystemEntityType.notFound &&
              backupType != FileSystemEntityType.file) {
            throw PidException(
              'PiD Settings backup path is not a regular file.',
              backup.path,
            );
          }
          await file.copy(backup.path);
          await _readValidSettings(backup);
        } else if (liveType != FileSystemEntityType.notFound) {
          throw PidException(
            'PiD Settings path is not a regular file.',
            file.path,
          );
        }
        await _replaceFile(temporary, file.path);
        if (await _typeOf(backup) == FileSystemEntityType.file) {
          try {
            await _deletePublishedBackup(backup);
          } on FileSystemException {
            // Publication is authoritative; cleanup evidence remains usable.
          }
        }
      });
    } catch (error) {
      if (error is PidException) {
        rethrow;
      }
      throw PidException(failureMessage, error.toString());
    }
  }

  static bool isValidChapter(String chapter) {
    return canonicalizeChapter(chapter) != null;
  }

  static String? canonicalizeChapter(String chapter) {
    return _canonicalizeChapterRange(chapter, 90);
  }

  static String? canonicalizeMyLearningChapter(String chapter) {
    return _canonicalizeChapterRange(chapter, 99);
  }

  static String? _canonicalizeChapterRange(String chapter, int maximum) {
    if (!RegExp(r'^\d+$').hasMatch(chapter)) {
      return null;
    }
    final int? number = int.tryParse(chapter);
    if (number == null || number < 1 || number > maximum) {
      return null;
    }
    return number.toString().padLeft(2, '0');
  }

  factory FileSettingsRepository.forCurrentUser({
    Map<String, String>? environment,
    bool? isWindows,
  }) {
    final Map<String, String> resolvedEnvironment =
        environment ?? Platform.environment;
    if (isWindows == null && !Platform.isWindows && !Platform.isLinux) {
      throw const PidException(
        'This operating system is not supported by PiD.',
        'PiD currently supports Windows and Linux.',
      );
    }
    final bool windows = isWindows ?? Platform.isWindows;
    final String basePath;
    if (windows) {
      basePath =
          resolvedEnvironment['LOCALAPPDATA'] ??
          p.join(Directory.systemTemp.path, 'pid-user-settings');
    } else {
      final String? xdgConfigHome = resolvedEnvironment['XDG_CONFIG_HOME'];
      if (xdgConfigHome != null &&
          xdgConfigHome.isNotEmpty &&
          p.isAbsolute(xdgConfigHome)) {
        basePath = xdgConfigHome;
      } else {
        final String? home = resolvedEnvironment['HOME'];
        if (home == null || home.isEmpty || !p.isAbsolute(home)) {
          throw const PidException(
            'PiD settings storage could not be located.',
            'Set XDG_CONFIG_HOME to an absolute path, or set HOME to an absolute path.',
          );
        }
        if (FileSystemEntity.typeSync(home) == FileSystemEntityType.file) {
          throw const PidException(
            'PiD settings storage is not usable.',
            'HOME must be a directory or a path that can be created as a directory.',
          );
        }
        basePath = p.join(home, '.config');
      }
      if (FileSystemEntity.typeSync(basePath) == FileSystemEntityType.file) {
        throw const PidException(
          'PiD settings storage is not usable.',
          'The Linux configuration path must be a directory or a path that can be created as a directory.',
        );
      }
    }
    const String applicationDirectory = 'PiD';
    return FileSettingsRepository(
      File(p.join(basePath, applicationDirectory, 'settings.json')),
    );
  }
}
