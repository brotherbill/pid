import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/settings_repository.dart';

import 'support/repository_fixture.dart';

void main() {
  late RepositoryFixture fixture;

  setUp(() async {
    fixture = await RepositoryFixture.create();
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test('Chapter 01 discovers a nested Chapter 1 exercise', () async {
    await fixture.addLesson('c01_p001_a_hello_world');

    final List<Lesson> lessons = LessonRepository(fixture.path)
        .discoverLessons('01');

    expect(lessons.map((Lesson lesson) => lesson.id), <String>[
      'c01_p001_a_hello_world',
    ]);
    expect(
      lessons.single.directory.path,
      p.join(fixture.path, 'chapter', 'c01', 'c01_p001_a_hello_world'),
    );
  });

  test(
    'Chapter 02 discovers exercises in deterministic page and project order',
    () async {
      await fixture.addLesson('c02_p005_b_write_and_writeln');
      await fixture.addLesson('c02_p005_a_writeln');

      final List<Lesson> lessons = LessonRepository(fixture.path)
          .discoverLessons('02');

      expect(lessons.map((Lesson lesson) => lesson.id), <String>[
        'c02_p005_a_writeln',
        'c02_p005_b_write_and_writeln',
      ]);
    },
  );

  test('Chapter 01 does not discover Chapter 02 exercises', () async {
    await fixture.addLesson('c01_p001_a_hello_world');
    await fixture.addLesson('c02_p005_a_writeln');

    final List<Lesson> lessons = LessonRepository(fixture.path)
        .discoverLessons('01');

    expect(lessons.map((Lesson lesson) => lesson.id), <String>[
      'c01_p001_a_hello_world',
    ]);
  });

  test('Chapter 02 does not discover Chapter 01 exercises', () async {
    await fixture.addLesson('c01_p001_a_hello_world');
    await fixture.addLesson('c02_p005_a_writeln');

    final List<Lesson> lessons = LessonRepository(fixture.path)
        .discoverLessons('02');

    expect(lessons.map((Lesson lesson) => lesson.id), <String>[
      'c02_p005_a_writeln',
    ]);
  });

  test('chapter doc directory is ignored as an exercise', () async {
    await fixture.addLesson('c02_p005_a_writeln');
    await Directory(p.join(fixture.path, 'chapter', 'c02', 'doc'))
        .create(recursive: true);

    final List<Lesson> lessons = LessonRepository(fixture.path)
        .discoverLessons('02');

    expect(lessons.map((Lesson lesson) => lesson.id), <String>[
      'c02_p005_a_writeln',
    ]);
  });

  test('chapter misc directory is ignored as an exercise', () async {
    await fixture.addLesson('c02_p005_a_writeln');
    await Directory(p.join(fixture.path, 'chapter', 'c02', 'misc'))
        .create(recursive: true);

    final List<Lesson> lessons = LessonRepository(fixture.path)
        .discoverLessons('02');

    expect(lessons.map((Lesson lesson) => lesson.id), <String>[
      'c02_p005_a_writeln',
    ]);
  });

  test('missing selected chapter directory returns no lessons', () {
    expect(LessonRepository(fixture.path).discoverLessons('90'), isEmpty);
  });

  test('existing empty chapter directory returns no lessons', () async {
    await Directory(p.join(fixture.path, 'chapter', 'c91'))
        .create(recursive: true);

    expect(LessonRepository(fixture.path).discoverLessons('91'), isEmpty);
  });

  test('chapter containing only doc returns no lessons', () async {
    await Directory(p.join(fixture.path, 'chapter', 'c92', 'doc'))
        .create(recursive: true);

    expect(LessonRepository(fixture.path).discoverLessons('92'), isEmpty);
  });

  test('existing filtering behavior remains covered', () async {
    final List<Lesson> lessons = <Lesson>[
      await fixture.addLesson('c01_p001_a_hello_world'),
      await fixture.addLesson('c01_p002_a_arrays'),
    ];
    final LessonRepository repository = LessonRepository(fixture.path);

    expect(
      repository.filterLessons(lessons, 'hello_world').single.id,
      'c01_p001_a_hello_world',
    );
    expect(
      repository.filterLessons(lessons, 'hello world').single.id,
      'c01_p001_a_hello_world',
    );
    expect(repository.filterLessons(lessons, 'missing'), isEmpty);
  });

  test('supports more than sixty nested lessons without a catalog', () async {
    for (int page = 1; page <= 70; page++) {
      await fixture.addLesson(
        'c03_p${page.toString().padLeft(3, '0')}_a_lesson_$page',
      );
    }

    final List<Lesson> lessons = LessonRepository(fixture.path)
        .discoverLessons('03');

    expect(lessons, hasLength(70));
    expect(lessons.first.page, 1);
    expect(lessons.last.page, 70);
  });

  test(
    'selected chapter persists and invalid persisted data fails clearly',
    () async {
      final File file = File(p.join(fixture.path, 'settings.json'));
      final FileSettingsRepository settings = FileSettingsRepository(file);

      expect(await settings.loadSelectedChapter(), '01');
      await settings.saveSelectedChapter('42');
      expect(await FileSettingsRepository(file).loadSelectedChapter(), '42');
      await expectLater(
        settings.saveSelectedChapter('00'),
        throwsA(isA<Exception>()),
      );

      await file.writeAsString('{invalid');
      await expectLater(
        FileSettingsRepository(file).loadSelectedChapter(),
        throwsA(isA<Exception>()),
      );
    },
  );
}
