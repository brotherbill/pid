import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/settings_repository.dart';

void main() {
  group('Linux settings path', () {
    test('uses an absolute XDG_CONFIG_HOME', () {
      final String xdg = p.join(Directory.systemTemp.path, 'xdg config');
      final FileSettingsRepository repository =
          FileSettingsRepository.forCurrentUser(
            environment: <String, String>{
              'XDG_CONFIG_HOME': xdg,
              'HOME': '/ignored',
            },
            isWindows: false,
          );

      expect(repository.file.path, p.join(xdg, 'PiD', 'settings.json'));
    });

    test('falls back to HOME/.config for unset, empty, or relative XDG', () {
      final String home = p.join(Directory.systemTemp.path, 'home');
      for (final String? xdg in <String?>[null, '', 'relative/config']) {
        final Map<String, String> environment = <String, String>{'HOME': home};
        if (xdg != null) {
          environment['XDG_CONFIG_HOME'] = xdg;
        }

        final FileSettingsRepository repository =
            FileSettingsRepository.forCurrentUser(
              environment: environment,
              isWindows: false,
            );

        expect(
          repository.file.path,
          p.join(home, '.config', 'PiD', 'settings.json'),
        );
      }
    });

    test('fails clearly when HOME is missing or unusable', () {
      for (final Map<String, String> environment in <Map<String, String>>[
        <String, String>{},
        <String, String>{'HOME': ''},
        <String, String>{'HOME': 'relative/home'},
      ]) {
        expect(
          () => FileSettingsRepository.forCurrentUser(
            environment: environment,
            isWindows: false,
          ),
          throwsA(isA<PidException>()),
        );
      }
    });

    test('fails clearly when HOME names a file', () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'pid-unusable-home-',
      );
      addTearDown(() => root.delete(recursive: true));
      final File home = File(p.join(root.path, 'home-file'));
      await home.writeAsString('not a directory');

      expect(
        () => FileSettingsRepository.forCurrentUser(
          environment: <String, String>{'HOME': home.path},
          isWindows: false,
        ),
        throwsA(isA<PidException>()),
      );
    });

    test('persists settings across repository restarts without loss', () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'pid-settings-',
      );
      addTearDown(() => root.delete(recursive: true));
      final Map<String, String> environment = <String, String>{
        'XDG_CONFIG_HOME': root.path,
      };
      final FileSettingsRepository first =
          FileSettingsRepository.forCurrentUser(
            environment: environment,
            isWindows: false,
          );

      await first.saveSelectedChapter('8');
      await first.saveCustomLessonSort(CustomLessonSort.mostRecent);
      final FileSettingsRepository reopened =
          FileSettingsRepository.forCurrentUser(
            environment: environment,
            isWindows: false,
          );

      expect(await reopened.loadSelectedChapter(), '08');
      expect(
        await reopened.loadCustomLessonSort(),
        CustomLessonSort.mostRecent,
      );
    });

    test(
      'REM-09 Original reminder opt-out survives repository restart',
      () async {
        final Directory root = await Directory.systemTemp.createTemp(
          'pid-reminder-settings-',
        );
        addTearDown(() => root.delete(recursive: true));
        final Map<String, String> environment = <String, String>{
          'XDG_CONFIG_HOME': root.path,
        };
        final FileSettingsRepository first =
            FileSettingsRepository.forCurrentUser(
              environment: environment,
              isWindows: false,
            );

        expect(await first.loadShowOriginalEditingReminder(), isTrue);
        await first.saveShowOriginalEditingReminder(false);

        final FileSettingsRepository reopened =
            FileSettingsRepository.forCurrentUser(
              environment: environment,
              isWindows: false,
            );
        expect(await reopened.loadShowOriginalEditingReminder(), isFalse);
      },
    );

    test('failed writes preserve the previous valid settings', () async {
      final Directory root = await Directory.systemTemp.createTemp(
        'pid-settings-failure-',
      );
      addTearDown(() => root.delete(recursive: true));
      final File settingsFile = File(p.join(root.path, 'settings.json'));
      final FileSettingsRepository repository = FileSettingsRepository(
        settingsFile,
      );
      await repository.saveSelectedChapter('07');
      final String original = await settingsFile.readAsString();
      await Directory('${settingsFile.path}.tmp').create();

      await expectLater(
        repository.saveSelectedChapter('08'),
        throwsA(isA<PidException>()),
      );
      expect(await settingsFile.readAsString(), original);
      expect(await repository.loadSelectedChapter(), '07');
    });

    test('does not fall back to temporary storage with valid XDG config', () {
      final FileSettingsRepository repository =
          FileSettingsRepository.forCurrentUser(
            environment: <String, String>{
              'XDG_CONFIG_HOME': '/home/tester/persistent-xdg',
            },
            isWindows: false,
          );

      expect(
        repository.file.path,
        '/home/tester/persistent-xdg/PiD/settings.json',
      );
      expect(
        p.isWithin(Directory.systemTemp.path, repository.file.path),
        isFalse,
      );
    });
  });

  test('Windows keeps the LOCALAPPDATA PiD settings location', () {
    final FileSettingsRepository repository =
        FileSettingsRepository.forCurrentUser(
          environment: <String, String>{
            'LOCALAPPDATA': r'C:\Users\Bill\AppData\Local',
            'XDG_CONFIG_HOME': '/ignored',
            'HOME': '/ignored',
          },
          isWindows: true,
        );

    expect(
      repository.file.path,
      p.join(r'C:\Users\Bill\AppData\Local', 'PiD', 'settings.json'),
    );
  });
}
