import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/project_store.dart';

import 'support/repository_fixture.dart';

void main() {
  late RepositoryFixture fixture;
  late CustomLessonStore store;
  DateTime now = DateTime.utc(2026, 1, 2, 3, 4, 5);
  int id = 0;

  Future<Project> addExistingProject(
    CustomLesson lesson,
    String name, {
    String? projectId,
  }) async {
    final String identifier = projectId ?? 'existing-${id++}';
    final Directory directory = await Directory(
      p.join(lesson.directory.path, identifier),
    ).create();
    await Directory(p.join(directory.path, 'src')).create();
    await File(p.join(directory.path, 'src', 'app.d'))
        .writeAsString('void main() { // $name }\n');
    final Project project = Project(
      id: identifier,
      name: name,
      originLessonId: lesson.id,
      createdAt: now.toUtc(),
      kind: ProjectKind.custom,
      directory: directory,
    );
    await File(p.join(directory.path, CustomLessonStore.projectManifestFileName))
        .writeAsString(jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'id': project.id,
          'name': project.name,
          'originLessonId': project.originLessonId,
          'createdAt': project.createdAt.toIso8601String(),
          'lastOpenedAt': null,
          'kind': project.kind.name,
        }));
    return project;
  }

  setUp(() async {
    fixture = await RepositoryFixture.create();
    now = DateTime.utc(2026, 1, 2, 3, 4, 5);
    id = 0;
    store = CustomLessonStore(
      fixture.path,
      clock: () => now,
      idFactory: () => 'id-${id++}',
    );
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test(
    'creates a persisted custom lesson with a Hello World project',
    () async {
      final CustomLesson lesson = await store.createLesson(
        'My first lesson',
        'Hello World',
      );

      expect(lesson.name, 'My first lesson');
      expect(lesson.projects, hasLength(1));
      expect(lesson.projects.single.name, 'Hello World');
      expect(lesson.projects.single.kind, ProjectKind.custom);
      expect(
        await lesson.projects.single.sourceFile.readAsString(),
        allOf(contains('void main()'), contains('Hello World')),
      );
      expect(
        await File(
          p.join(
            lesson.projects.single.directory.path,
            CustomLessonStore.projectManifestFileName,
          ),
        ).exists(),
        isTrue,
      );
      expect(
        await File(
          p.join(
            lesson.directory.path,
            CustomLessonStore.lessonManifestFileName,
          ),
        ).exists(),
        isTrue,
      );
    },
  );

  test(
    'custom projects are independent and discovered after restart',
    () async {
      final CustomLesson lesson = await store.createLesson(
        'Independent Projects',
        'First Attempt',
      );
      final Project second = await addExistingProject(lesson, 'Second Attempt');
      await second.sourceFile.writeAsString('void main() {}\n');

      expect(
        await lesson.projects.single.sourceFile.readAsString(),
        contains('Hello World'),
      );
      final CustomLessonStore restarted = CustomLessonStore(fixture.path);
      final List<CustomLesson> discovered = await restarted.discoverLessons();

      expect(discovered, hasLength(1));
      expect(
        discovered.single.projects.map((Project project) => project.name),
        <String>['First Attempt', 'Second Attempt'],
      );
      expect(
        await discovered.single.projects
            .singleWhere((Project project) => project.id == second.id)
            .sourceFile
            .readAsString(),
        'void main() {}\n',
      );
    },
  );

  test('unsafe and duplicate names are rejected', () async {
    for (final String unsafe in <String>[
      '',
      '../escape',
      'nested\\path',
      'bad:name',
      'x' * 81,
    ]) {
      await expectLater(
        store.createLesson(unsafe, 'Valid Project'),
        throwsA(isA<PidException>()),
      );
    }

    await store.createLesson('One lesson', 'First');
    await expectLater(
      store.createLesson('ONE LESSON', 'First'),
      throwsA(isA<PidException>()),
    );
    expect(await store.discoverLessons(), hasLength(1));
  });

  test(
    'MostRecent uses persisted opens, filesystem changes, then name',
    () async {
      final CustomLesson alpha = await store.createLesson('Alpha', 'Program');
      await store.createLesson('Beta', 'Program');
      final CustomLesson gamma = await store.createLesson('Gamma', 'Program');

      now = DateTime.utc(2031);
      await store.recordOpened(alpha.projects.single);
      await gamma.projects.single.sourceFile.setLastModified(
        DateTime.utc(2032),
      );
      final List<String> newest =
          (await CustomLessonStore(fixture.path)
                  .discoverLessons(sortBy: CustomLessonSort.mostRecent))
              .map((CustomLesson lesson) => lesson.name)
              .toList();

      expect(newest, <String>['Gamma', 'Alpha', 'Beta']);

      final List<String> byName = (await store.discoverLessons(
        sortBy: CustomLessonSort.name,
      )).map((CustomLesson lesson) => lesson.name).toList();
      expect(byName, <String>['Alpha', 'Beta', 'Gamma']);
    },
  );

  test('last-opened time is persisted across store instances', () async {
    final CustomLesson lesson = await store.createLesson('Opened', 'Program');
    now = DateTime.utc(2030, 5, 6);

    await store.recordOpened(lesson.projects.single);

    final CustomLesson discovered = (await CustomLessonStore(
      fixture.path,
    ).discoverLessons()).single;
    expect(discovered.lastOpenedAt, now);
  });

  test(
    'recordOpened persists lesson and selected project timestamps',
    () async {
      final CustomLesson lesson = await store.createLesson(
        'Opened Project',
        'One',
      );
      final Project other = await addExistingProject(lesson, 'Two');
      now = DateTime.utc(2030, 6, 7);

      await store.recordOpened(other);

      final CustomLesson discovered = (await CustomLessonStore(
        fixture.path,
      ).discoverLessons()).single;
      expect(discovered.lastOpenedAt, now);
      expect(
        discovered.projects
            .singleWhere(
              (Project project) => project.id == lesson.firstProject!.id,
            )
            .lastOpenedAt,
        isNull,
      );
      expect(
        discovered.projects
            .singleWhere((Project project) => project.id == other.id)
            .lastOpenedAt,
        now,
      );
    },
  );

  test(
    'custom projects sort by Name or MostRecent with Name secondary',
    () async {
      final CustomLesson lesson = await store.createLesson(
        'Project Sort',
        'Alpha',
      );
      final Project alpha = lesson.projects.single;
      final Project beta = await addExistingProject(lesson, 'Beta');
      final Project gamma = await addExistingProject(lesson, 'Gamma');

      now = DateTime.utc(2031);
      await store.recordOpened(alpha);
      await store.recordOpened(beta);
      await gamma.sourceFile.setLastModified(DateTime.utc(2032));

      expect(
        (await store.discoverProjects(
          lesson,
          sortBy: CustomLessonSort.name,
        )).map((Project project) => project.name),
        <String>['Alpha', 'Beta', 'Gamma'],
      );
      expect(
        (await store.discoverProjects(
          lesson,
          sortBy: CustomLessonSort.mostRecent,
        )).map((Project project) => project.name),
        <String>['Gamma', 'Alpha', 'Beta'],
      );
    },
  );

  test(
    'deletion rejects containment escapes without touching the target',
    () async {
      final CustomLesson lesson = await store.createLesson('Safe', 'Program');
      final Directory outside = await Directory(p.join(fixture.path, 'outside'))
          .create();
      await File(p.join(outside.path, 'keep.txt')).writeAsString('keep');
      final CustomLesson escaped = CustomLesson(
        id: lesson.id,
        name: lesson.name,
        createdAt: lesson.createdAt,
        lastOpenedAt: lesson.lastOpenedAt,
        directory: outside,
        projects: const <Project>[],
      );

      await expectLater(
        store.deleteLesson(escaped),
        throwsA(isA<PidException>()),
      );
      expect(await outside.exists(), isTrue);
      expect(
        await File(p.join(outside.path, 'keep.txt')).readAsString(),
        'keep',
      );
      expect(await lesson.directory.exists(), isTrue);
    },
  );

  test('deletion rejects links nested in a custom lesson', () async {
    final CustomLesson lesson = await store.createLesson('Linked', 'Program');
    final Directory target = await Directory(
      p.join(fixture.path, 'link-target'),
    ).create();
    await File(p.join(target.path, 'keep.txt')).writeAsString('keep');
    final Link link = Link(p.join(lesson.directory.path, 'escape-link'));
    try {
      await link.create(target.path);
    } on FileSystemException {
      markTestSkipped(
        'Filesystem links are not available in this test environment.',
      );
      return;
    }

    await expectLater(store.deleteLesson(lesson), throwsA(isA<PidException>()));
    expect(await target.exists(), isTrue);
    expect(await File(p.join(target.path, 'keep.txt')).exists(), isTrue);
  });

  test('custom lessons are outside book chapter project discovery', () async {
    final Lesson bookLesson = await fixture.addLesson('c01_p001_a_hello_world');
    await store.createLesson('Custom only', 'Program');

    final List<Project> bookProjects = await ProjectStore(fixture.path)
        .discoverProjects(bookLesson);

    expect(bookProjects, isEmpty);
  });
}
