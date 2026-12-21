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

class FileSettingsRepository implements SettingsRepository {
  static const String validationMessage =
      'Chapter numbers must be whole numbers from 00 through 90.';

  FileSettingsRepository(this.file);

  final File file;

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
    final Object? value = (await _readSettings())['showOriginalEditingReminder'];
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
      (MapEntry<String, Object?> entry) => decoded[entry.key] == entry.value,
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
    if (!await file.exists()) {
      return <String, Object?>{};
    }
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        return Map<String, Object?>.from(decoded);
      }
      throw const FormatException('Settings root is not an object.');
    } on FormatException {
      throw const PidException(
        'PiD settings could not be read.',
        'Fix or remove the settings file, then restart PiD.',
      );
    } catch (error) {
      throw PidException('PiD settings could not be read.', error.toString());
    }
  }

  Future<void> _updateSettings(
    String key,
    Object? value,
    String failureMessage,
  ) async {
    try {
      final Map<String, Object?> settings = await _readSettings();
      settings[key] = value;
      await file.parent.create(recursive: true);
      final File temporary = File('${file.path}.tmp');
      final File backup = File('${file.path}.bak');
      if (await temporary.exists()) {
        await temporary.delete();
      }
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ').convert(settings),
        flush: true,
      );
      if (await backup.exists()) {
        await backup.delete();
      }
      if (await file.exists()) {
        await file.rename(backup.path);
      }
      try {
        await temporary.rename(file.path);
        if (await backup.exists()) {
          await backup.delete();
        }
      } catch (_) {
        if (!await file.exists() && await backup.exists()) {
          await backup.rename(file.path);
        }
        rethrow;
      }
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
    if (!RegExp(r'^\d+$').hasMatch(chapter)) {
      return null;
    }
    final int? number = int.tryParse(chapter);
    if (number == null || number < 0 || number > 90) {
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
