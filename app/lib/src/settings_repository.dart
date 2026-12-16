import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';

abstract interface class SettingsRepository {
  Future<String> loadSelectedChapter();
  Future<void> saveSelectedChapter(String chapter);
}

class FileSettingsRepository implements SettingsRepository {
  static const String validationMessage =
      'Chapter numbers must be whole numbers from 00 through 90.';

  FileSettingsRepository(this.file);

  final File file;

  @override
  Future<String> loadSelectedChapter() async {
    if (!await file.exists()) {
      return '01';
    }

    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        final Object? chapter = decoded['selectedChapter'];
        if (chapter is String) {
          final String? canonical = canonicalizeChapter(chapter);
          if (canonical != null) {
            return canonical;
          }
        }
      }
    } on FormatException {
      throw const PidException(
        'PiD settings could not be read.',
        'Fix or remove the settings file, then restart PiD.',
      );
    } catch (error) {
      throw PidException('PiD settings could not be read.', error.toString());
    }

    return '01';
  }

  @override
  Future<void> saveSelectedChapter(String chapter) async {
    final String? canonical = canonicalizeChapter(chapter);
    if (canonical == null) {
      throw const PidException(validationMessage);
    }

    try {
      await file.parent.create(recursive: true);
      final File temporary = File('${file.path}.tmp');
      final File backup = File('${file.path}.bak');
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ')
            .convert(<String, Object?>{'selectedChapter': canonical}),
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
      throw PidException(
        'PiD could not save the selected chapter.',
        error.toString(),
      );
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

  factory FileSettingsRepository.forCurrentUser() {
    final String? localAppData = Platform.environment['LOCALAPPDATA'];
    final String basePath =
        localAppData ?? p.join(Directory.systemTemp.path, 'pid-user-settings');
    return FileSettingsRepository(
      File(p.join(basePath, 'PiD', 'settings.json')),
    );
  }
}
