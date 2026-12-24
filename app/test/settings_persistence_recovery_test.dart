import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/settings_repository.dart';

void main() {
  late Directory root;
  late File live;
  late File backup;
  late File temporary;
  late File corrupt;
  late FileSettingsRepository settings;

  const String previous = '{"selectedChapter":"07","unrelated":{"keep":true}}';
  const String replacement =
      '{"selectedChapter":"08","unrelated":{"keep":true}}';

  setUp(() async {
    root = await Directory.systemTemp.createTemp('pid-settings-recovery-');
    live = File(p.join(root.path, 'settings.json'));
    backup = File('${live.path}.bak');
    temporary = File('${live.path}.tmp');
    corrupt = File('${live.path}.corrupt');
    settings = FileSettingsRepository(live);
  });

  tearDown(() => root.delete(recursive: true));

  test('RECOVERY-01 normal replacement preserves unrelated settings', () async {
    await live.writeAsString(previous);

    await settings.saveSelectedChapter('08');

    final Map<String, dynamic> saved =
        jsonDecode(await live.readAsString()) as Map<String, dynamic>;
    expect(saved['selectedChapter'], '08');
    expect(saved['unrelated'], <String, dynamic>{'keep': true});
    expect(await FileSettingsRepository(live).loadSelectedChapter(), '08');
  });

  test('AREA-01 factory fresh defaults to PiD Lessons', () async {
    expect(
      await settings.loadLearningArea(),
      FileSettingsRepository.pidLessonsArea,
    );
    expect(await live.exists(), isFalse);
  });

  test(
    'AREA-02 learning-area values persist without changing other fields',
    () async {
      await live.writeAsString(previous);

      await settings.saveLearningArea(FileSettingsRepository.myLessonsArea);
      expect(
        await FileSettingsRepository(live).loadLearningArea(),
        FileSettingsRepository.myLessonsArea,
      );
      final Map<String, dynamic> afterMy =
          jsonDecode(await live.readAsString()) as Map<String, dynamic>;
      expect(afterMy['selectedChapter'], '07');
      expect(afterMy['unrelated'], <String, dynamic>{'keep': true});

      await settings.saveLearningArea(FileSettingsRepository.pidLessonsArea);
      expect(
        await FileSettingsRepository(live).loadLearningArea(),
        FileSettingsRepository.pidLessonsArea,
      );
      final Map<String, dynamic> afterPid =
          jsonDecode(await live.readAsString()) as Map<String, dynamic>;
      expect(afterPid['selectedChapter'], '07');
      expect(afterPid['unrelated'], <String, dynamic>{'keep': true});
    },
  );

  test('AREA-03 invalid stored learning area fails without mutation', () async {
    const String invalid =
        '{"selectedChapter":"07","learningArea":"somewhere-else","unrelated":"keep"}';
    await live.writeAsString(invalid);

    await expectLater(
      settings.loadLearningArea(),
      throwsA(isA<PidException>()),
    );
    expect(await live.readAsString(), invalid);
  });

  test('TITLE-STORE saves all chapter titles in one completed update', () async {
    await live.writeAsString(previous);
    final Map<int, String> titles = <int, String>{
      for (var chapter = 91; chapter <= 99; chapter++)
        chapter: 'Saved Chapter $chapter',
    };

    expect(await settings.loadMyLearningChapterTitles(), hasLength(9));
    await settings.saveMyLearningChapterTitles(titles);

    expect(await settings.loadMyLearningChapterTitles(), titles);
  });

  group('INTERIOR-HYPHENS chapter title domain', () {
    const cases = <(String, bool)>[
      ('Alpha-Beta', true),
      ('Alpha-Beta-Gamma', true),
      ('A-B', true),
      ('Alpha-2', true),
      ('-Alpha', false),
      ('Alpha-', false),
      ('Alpha--Beta', false),
      ('Alpha---Beta', false),
      ('Alpha-Beta-', false),
      ('Alpha-Beta--Gamma', false),
      ('Alpha - Beta', true),
    ];
    for (final (String title, bool valid) in cases) {
      test(title, () {
        expect(
          FileSettingsRepository.isValidMyLearningChapterTitle(title),
          valid,
        );
      });
    }

    test('retains the 3-40 character and whitespace limits', () {
      expect(FileSettingsRepository.isValidMyLearningChapterTitle('AB'), false);
      expect(
        FileSettingsRepository.isValidMyLearningChapterTitle('${'A' * 38}-B'),
        true,
      );
      expect(
        FileSettingsRepository.isValidMyLearningChapterTitle('${'A' * 39}-B'),
        false,
      );
      expect(
        FileSettingsRepository.isValidMyLearningChapterTitle(' Alpha-Beta'),
        false,
      );
      expect(
        FileSettingsRepository.isValidMyLearningChapterTitle('Alpha-Beta '),
        false,
      );
      expect(
        FileSettingsRepository.isValidMyLearningChapterTitle('Alpha  Beta'),
        false,
      );
    });
  });

  test('RECOVERY-01b valid reads create no Settings artifacts', () async {
    await live.writeAsString(previous);

    expect(await settings.loadSelectedChapter(), '07');

    expect(await live.readAsString(), previous);
    expect(await temporary.exists(), isFalse);
    expect(await backup.exists(), isFalse);
    expect(await File('${live.path}.lock').exists(), isFalse);
  });

  test('RECOVERY-02 failed preparation preserves the old file', () async {
    await live.writeAsString(previous);
    await Directory(temporary.path).create();

    await expectLater(
      settings.saveSelectedChapter('08'),
      throwsA(isA<PidException>()),
    );

    expect(await live.readAsString(), previous);
    expect(await settings.loadSelectedChapter(), '07');
  });

  test('RECOVERY-02b failed publication preserves the old file', () async {
    await live.writeAsString(previous);
    final FileSettingsRepository failing = FileSettingsRepository(
      live,
      replaceFile: (File source, String destination) =>
          throw FileSystemException(
            'Simulated replacement failure',
            destination,
          ),
    );

    await expectLater(
      failing.saveSelectedChapter('08'),
      throwsA(isA<PidException>()),
    );

    expect(await live.readAsString(), previous);
    expect(await backup.readAsString(), previous);
    expect(await temporary.readAsString(), contains('"selectedChapter": "08"'));
  });

  test(
    'CORRECTIVE-RED-02 post-publication backup cleanup failure is committed',
    () async {
      await live.writeAsString(previous);
      final FileSettingsRepository failingCleanup = FileSettingsRepository(
        live,
        deletePublishedBackup: (File backup) =>
            throw const FileSystemException('Injected backup cleanup failure'),
      );

      await failingCleanup.saveSelectedChapter('08');

      expect(await failingCleanup.loadSelectedChapter(), '08');
      expect(
        (jsonDecode(await live.readAsString())
            as Map<String, dynamic>)['selectedChapter'],
        '08',
      );
      expect(await backup.readAsString(), previous);
      expect(await temporary.exists(), isFalse);
    },
  );

  test(
    'RECOVERY-03 missing live file recovers valid backup before temp',
    () async {
      await backup.writeAsString(previous);
      await temporary.writeAsString(replacement);

      expect(await settings.loadSelectedChapter(), '07');
      expect(await live.readAsString(), previous);
      expect(await temporary.readAsString(), replacement);
      expect(
        (jsonDecode(await live.readAsString())
            as Map<String, dynamic>)['unrelated'],
        <String, dynamic>{'keep': true},
      );
    },
  );

  test('RECOVERY-04 corrupt live file recovers valid backup', () async {
    await live.writeAsString('{invalid');
    await backup.writeAsString(previous);

    expect(await settings.loadSelectedChapter(), '07');
    expect(
      (jsonDecode(await live.readAsString())
          as Map<String, dynamic>)['unrelated'],
      <String, dynamic>{'keep': true},
    );
    expect(await File('${live.path}.corrupt').readAsString(), '{invalid');
  });

  test(
    'CORRECTIVE-RED-04 failed recovery publication preserves retry evidence',
    () async {
      const String invalidLive = '{invalid current';
      await live.writeAsString(invalidLive);
      await backup.writeAsString(previous);
      final FileSettingsRepository failingRecovery = FileSettingsRepository(
        live,
        publishRecoveredBackup: (File backup, String destination) =>
            throw FileSystemException(
              'Injected recovery publication failure',
              destination,
            ),
      );

      await expectLater(
        failingRecovery.loadSelectedChapter(),
        throwsA(isA<PidException>()),
      );
      expect(await live.exists(), isFalse);
      expect(await backup.readAsString(), previous);
      expect(await corrupt.readAsString(), invalidLive);
      expect(await temporary.exists(), isFalse);

      expect(await settings.loadSelectedChapter(), '07');
      expect(await live.readAsString(), previous);
      expect(await backup.exists(), isFalse);
      expect(await corrupt.readAsString(), invalidLive);
    },
  );

  test('RECOVERY-05 valid live settings remain authoritative', () async {
    await live.writeAsString(replacement);
    await backup.writeAsString(previous);
    await temporary.writeAsString('{"selectedChapter":"09"}');

    expect(await settings.loadSelectedChapter(), '08');
    expect(await live.readAsString(), replacement);
    expect(await backup.readAsString(), previous);
    expect(await temporary.readAsString(), '{"selectedChapter":"09"}');
  });

  test('RECOVERY-06 recovery is repeatable', () async {
    await backup.writeAsString(previous);

    expect(await settings.loadSelectedChapter(), '07');
    final String recovered = await live.readAsString();
    expect(await FileSettingsRepository(live).loadSelectedChapter(), '07');
    expect(await live.readAsString(), recovered);
  });

  test('RECOVERY-07 genuinely missing settings allow defaults', () async {
    expect(await settings.loadSelectedChapter(), '01');
    expect(await live.exists(), isFalse);
  });

  test(
    'RECOVERY-08 unrecoverable corruption is reported and preserved',
    () async {
      await live.writeAsString('{bad live');
      await backup.writeAsString('{bad backup');
      await temporary.writeAsString(replacement);

      await expectLater(
        settings.loadSelectedChapter(),
        throwsA(isA<PidException>()),
      );
      expect(await live.readAsString(), '{bad live');
      expect(await backup.readAsString(), '{bad backup');
      expect(await temporary.readAsString(), replacement);
    },
  );

  test('RECOVERY-09 an orphan temporary file is not promoted', () async {
    await temporary.writeAsString(replacement);

    await expectLater(
      settings.loadSelectedChapter(),
      throwsA(isA<PidException>()),
    );
    expect(await live.exists(), isFalse);
    expect(await temporary.readAsString(), replacement);
  });

  test(
    'RECOVERY-10 missing live and invalid backup is not factory fresh',
    () async {
      await backup.writeAsString('{bad backup');

      await expectLater(
        settings.loadSelectedChapter(),
        throwsA(isA<PidException>()),
      );
      expect(await live.exists(), isFalse);
      expect(await backup.readAsString(), '{bad backup');
    },
  );

  test('RECOVERY-11 concurrent writes retain both changes', () async {
    await live.writeAsString(previous);

    await Future.wait(<Future<void>>[
      FileSettingsRepository(live).saveSelectedChapter('08'),
      FileSettingsRepository(live).savePidTheme(PidTheme.moon),
    ]);

    final Map<String, dynamic> saved =
        jsonDecode(await live.readAsString()) as Map<String, dynamic>;
    expect(saved['selectedChapter'], '08');
    expect(saved['pidTheme'], 'moon');
    expect(saved['unrelated'], <String, dynamic>{'keep': true});
  });

  test(
    'RECOVERY-12 existing settings remain readable in a read-only directory',
    () async {
      await live.writeAsString(previous);
      final ProcessResult restricted = await Process.run('chmod', <String>[
        '0555',
        root.path,
      ]);
      expect(restricted.exitCode, 0);
      try {
        expect(await settings.loadSelectedChapter(), '07');
      } finally {
        final ProcessResult restored = await Process.run('chmod', <String>[
          '0755',
          root.path,
        ]);
        expect(restored.exitCode, 0);
      }
    },
    skip: !Platform.isLinux,
  );

  test(
    'CORRECTIVE-RED-01 corrupt-only evidence is not factory fresh',
    () async {
      const String evidence = '{recoverable evidence';
      await corrupt.writeAsString(evidence);

      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          settings.loadSelectedChapter(),
          throwsA(isA<PidException>()),
        );
        expect(await corrupt.readAsString(), evidence);
        expect(await live.exists(), isFalse);
        expect(await backup.exists(), isFalse);
        expect(await temporary.exists(), isFalse);
      }
    },
  );

  for (final String fixture in <String>['backup', 'temporary']) {
    test(
      'CORRECTIVE-RED-03 $fixture directory is explicit recovery evidence',
      () async {
        final Directory directory = fixture == 'backup'
            ? Directory(backup.path)
            : Directory(temporary.path);
        await directory.create();
        final File marker = File(p.join(directory.path, 'keep.txt'));
        await marker.writeAsString('preserve me');

        for (var attempt = 0; attempt < 2; attempt++) {
          await expectLater(
            settings.loadSelectedChapter(),
            throwsA(isA<PidException>()),
          );
          expect(await live.exists(), isFalse);
          expect(await directory.exists(), isTrue);
          expect(await marker.readAsString(), 'preserve me');
          expect(
            (await directory
                  .list()
                  .map((entity) => p.basename(entity.path))
                  .toList())
              ..sort(),
            <String>['keep.txt'],
          );
        }
      },
    );
  }

  for (final String contents in <String>['[]', 'null', '"settings"']) {
    test('CORRECTIVE-RED-05 non-object JSON $contents is rejected', () async {
      await live.writeAsString(contents);

      await expectLater(
        settings.loadSelectedChapter(),
        throwsA(isA<PidException>()),
      );
      expect(await live.readAsString(), contents);
      expect(await backup.exists(), isFalse);
      expect(await temporary.exists(), isFalse);
      expect(await corrupt.exists(), isFalse);
    });
  }

  test(
    'CORRECTIVE-RED-05 valid backup recovers from non-object JSON',
    () async {
      await live.writeAsString('[]');
      await backup.writeAsString(previous);

      expect(await settings.loadSelectedChapter(), '07');
      expect(await live.readAsString(), previous);
      expect(await corrupt.readAsString(), '[]');
      expect(await backup.exists(), isFalse);
      expect(await temporary.exists(), isFalse);
    },
  );

  test(
    'CORRECTIVE-RED-06 existing corrupt evidence blocks ambiguous recovery',
    () async {
      const String invalidLive = '{invalid current';
      const String preservedCorrupt = '{older corrupt evidence';
      await live.writeAsString(invalidLive);
      await backup.writeAsString(previous);
      await corrupt.writeAsString(preservedCorrupt);

      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          settings.loadSelectedChapter(),
          throwsA(isA<PidException>()),
        );
        expect(await live.readAsString(), invalidLive);
        expect(await backup.readAsString(), previous);
        expect(await corrupt.readAsString(), preservedCorrupt);
        expect(await temporary.exists(), isFalse);
      }
    },
  );
}
