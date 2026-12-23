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
    await File(
      p.join(directory.path, CustomLessonStore.projectManifestFileName),
    ).writeAsString(
      jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'id': project.id,
        'name': project.name,
        'originLessonId': project.originLessonId,
        'createdAt': project.createdAt.toIso8601String(),
        'lastOpenedAt': null,
        'kind': project.kind.name,
      }),
    );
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
        chapter: '01',
      );

      expect(lesson.name, 'My first lesson');
      expect(lesson.chapter, '01');
      expect(lesson.projects, hasLength(1));
      expect(lesson.projects.single.name, 'A Hello World');
      expect(lesson.projects.single.kind, ProjectKind.custom);
      expect(lesson.projects.single.isOriginal, isFalse);
      expect(lesson.projects.single.allocatedSequence, 1);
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

  test('lesson chapter ownership survives restart and filters discovery', () async {
    final CustomLesson chapterOne = await store.createLesson(
      'Chapter One',
      'One',
      chapter: '01',
    );
    final CustomLesson chapterNinetyNine = await store.createLesson(
      'Chapter Ninety Nine',
      'Nine',
      chapter: '99',
    );

    final CustomLessonStore restarted = CustomLessonStore(fixture.path);
    expect(
      (await restarted.discoverLessons(chapter: '01'))
          .map((CustomLesson lesson) => lesson.id),
      <String>[chapterOne.id],
    );
    expect(
      (await restarted.discoverLessons(chapter: '99'))
          .map((CustomLesson lesson) => lesson.id),
      <String>[chapterNinetyNine.id],
    );
    expect(chapterOne.chapter, '01');
    expect(chapterNinetyNine.chapter, '99');
  });

  test('invalid and chapterless lesson creation cannot mutate storage', () async {
    await expectLater(
      store.createLesson('Invalid Chapter', 'Program', chapter: '00'),
      throwsA(isA<PidException>()),
    );
    expect(await store.discoverLessons(), isEmpty);
  });

  test('chapterless legacy lesson metadata is rejected and preserved', () async {
    final Directory legacy = await Directory(
      p.join(store.customDirectory.path, 'legacy-id'),
    ).create(recursive: true);
    final File manifest = File(
      p.join(legacy.path, CustomLessonStore.lessonManifestFileName),
    );
    const String contents = '{"schemaVersion":1,"id":"legacy-id"}';
    await manifest.writeAsString(contents);

    await expectLater(store.discoverLessons(), throwsA(isA<PidException>()));
    expect(await manifest.readAsString(), contents);
  });

  test('project sequence is local to each lesson', () async {
    final CustomLesson first = await store.createLesson(
      'First',
      'Initial',
      chapter: '01',
    );
    final CustomLesson second = await store.createLesson(
      'Second',
      'Initial',
      chapter: '01',
    );

    final Project firstNext = await store.cloneProject(
      first.projects.single,
      'Next',
    );
    final Project secondNext = await store.cloneProject(
      second.projects.single,
      'Next',
    );

    expect(first.projects.single.allocatedPrefix, 'A');
    expect(second.projects.single.allocatedPrefix, 'A');
    expect(firstNext.allocatedPrefix, 'B');
    expect(secondNext.allocatedPrefix, 'B');
    expect(firstNext.originLessonId, first.id);
    expect(secondNext.originLessonId, second.id);
  });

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
        <String>['A First Attempt', 'Second Attempt'],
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
        <String>['A Alpha', 'Beta', 'Gamma'],
      );
      expect(
        (await store.discoverProjects(
          lesson,
          sortBy: CustomLessonSort.mostRecent,
        )).map((Project project) => project.name),
        <String>['Gamma', 'A Alpha', 'Beta'],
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
        chapter: lesson.chapter,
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

  test('G: creates a custom variant from the selected project', () async {
    final CustomLesson lesson = await store.createLesson(
      'Variants',
      'Original',
    );
    final Project initial = lesson.projects.single;
    expect(initial.isOriginal, isFalse);
    await initial.sourceFile.writeAsString('selected edit\n');
    await File(p.join(initial.directory.path, 'doc', 'notes.txt'))
        .create(recursive: true)
        .then((File file) => file.writeAsString('copy me'));
    await File(p.join(initial.directory.path, 'ignored.pdb'))
        .writeAsString('discard');

    final Project variant = await store.createVariant(
      initial,
      'Experiment',
      prepareProject: (Project project) async {
        await File(p.join(project.directory.path, '.generated'))
            .writeAsString('ready');
      },
    );

    expect(variant.isOriginal, isFalse);
    expect(initial.isOriginal, isFalse);
    expect(await variant.sourceFile.readAsString(), 'selected edit\n');
    expect(
      await File(p.join(variant.directory.path, 'doc', 'notes.txt'))
          .readAsString(),
      'copy me',
    );
    expect(
      await File(p.join(variant.directory.path, '.generated')).exists(),
      isTrue,
    );
    expect(
      await File(p.join(variant.directory.path, 'ignored.pdb')).exists(),
      isFalse,
    );
  });

  test('H: custom variants remain independent after restart', () async {
    final CustomLesson lesson = await store.createLesson(
      'Independent',
      'Start',
    );
    final Project variant = await store.createVariant(
      lesson.projects.single,
      'Variant',
    );
    await variant.sourceFile.writeAsString('variant only\n');

    final CustomLesson rediscovered = (await CustomLessonStore(
      fixture.path,
    ).discoverLessons()).single;
    final Project reopened = rediscovered.projects.singleWhere(
      (Project project) => project.id == variant.id,
    );
    expect(
      await rediscovered.projects
          .singleWhere((Project project) => project.allocatedSequence == 1)
          .sourceFile
          .readAsString(),
      contains('Hello World'),
    );
    expect(await reopened.sourceFile.readAsString(), 'variant only\n');
  });

  test(
    'I: allocated custom variant names are scoped to their lesson',
    () async {
      final CustomLesson one = await store.createLesson('One', 'Start');
      final CustomLesson two = await store.createLesson('Two', 'Start');

      await store.createVariant(one.projects.single, 'Shared');
      await store.createVariant(two.projects.single, 'shared');
      final Project repeated = await store.createVariant(
        one.projects.single,
        'SHARED',
      );
      expect(repeated.name, 'C SHARED');
    },
  );

  test(
    'J: custom rename preserves stable identity for every project',
    () async {
      final CustomLesson lesson = await store.createLesson('Rename', 'Start');
      final Project original = lesson.projects.single;
      final Project variant = await store.createVariant(original, 'Before');

      final Project renamed = await store.renameProject(variant, 'After');
      final CustomLesson rediscovered = (await CustomLessonStore(
        fixture.path,
      ).discoverLessons()).single;

      expect(renamed.id, variant.id);
      expect(renamed.directory.path, variant.directory.path);
      expect(
        rediscovered.projects
            .singleWhere((Project project) => project.id == variant.id)
            .name,
        'B After',
      );
      final Project renamedInitial = await store.renameProject(original, 'Changed');
      expect(renamedInitial.name, 'A Changed');
    },
  );

  test('K: custom deletion preserves siblings without an Original project', () async {
    final CustomLesson lesson = await store.createLesson('Delete', 'Start');
    final Project original = lesson.projects.single;
    final Project first = await store.createVariant(original, 'First');
    final Project second = await store.createVariant(original, 'Second');

    await store.deleteProject(first);

    expect(await original.directory.exists(), isTrue);
    expect(await second.directory.exists(), isTrue);
    expect(await first.directory.exists(), isFalse);
    await store.deleteProject(original);
    expect(await original.directory.exists(), isFalse);
    expect(await second.directory.exists(), isTrue);
  });
}
