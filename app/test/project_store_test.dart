import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/project_store.dart';

import 'support/repository_fixture.dart';

void main() {
  late RepositoryFixture fixture;
  late Lesson lesson;
  late ProjectStore store;
  int id = 0;

  Future<Project> addSavedSibling(Project definitive, String name) async {
    final Directory directory = await Directory(
      p.join(fixture.path, 'dev', name),
    ).create();
    await Directory(p.join(directory.path, 'src')).create();
    await definitive.sourceFile.copy(p.join(directory.path, 'src', 'app.d'));
    final String projectId = 'saved-${id++}';
    final Project saved = Project(
      id: projectId,
      name: name,
      originLessonId: definitive.originLessonId,
      createdAt: DateTime.utc(2026, 1, 2, 3, 4, 5),
      kind: ProjectKind.saved,
      directory: directory,
    );
    await File(p.join(directory.path, ProjectStore.manifestFileName))
        .writeAsString(
          jsonEncode(<String, Object?>{
            'schemaVersion': 1,
            'id': saved.id,
            'name': saved.name,
            'originLessonId': saved.originLessonId,
            'createdAt': saved.createdAt.toIso8601String(),
            'kind': saved.kind.name,
          }),
        );
    return saved;
  }

  setUp(() async {
    fixture = await RepositoryFixture.create();
    lesson = await fixture.addLesson('c01_p001_a_hello_world');
    store = ProjectStore(
      fixture.path,
      clock: () => DateTime.utc(2026, 1, 2, 3, 4, 5),
      idFactory: () => 'id-${id++}',
    );
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test(
    'first sandbox creation copies authoritative files but not references',
    () async {
      final Project project = await store.ensureDefinitiveSandbox(lesson);
      final File sandboxSource = project.sourceFile;

      expect(await sandboxSource.readAsString(), contains('// Start of'));
      expect(project.kind, ProjectKind.definitive);
      expect(project.createdAt, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(
        await File(
          p.join(project.directory.path, ProjectStore.manifestFileName),
        ).exists(),
        isTrue,
      );
    },
  );

  test('existing sandbox learner edits and timestamp are preserved', () async {
    final Project first = await store.ensureDefinitiveSandbox(lesson);
    await first.sourceFile.writeAsString(
      'void main()\n{\n    int learnerEdit = 1;\n}\n',
    );

    final Project second = await store.ensureDefinitiveSandbox(lesson);

    expect(await second.sourceFile.readAsString(), contains('learnerEdit'));
    expect(second.id, first.id);
    expect(second.createdAt, first.createdAt);
    expect(
      await File(p.join(lesson.directory.path, 'src', 'app.d')).readAsString(),
      isNot(contains('learnerEdit')),
    );
  });

  test(
    'saved siblings are discovered only for their originating lesson',
    () async {
      final Project definitive = await store.ensureDefinitiveSandbox(lesson);
      final Project first = await addSavedSibling(definitive, 'z_saved');
      final Project second = await addSavedSibling(definitive, 'a_saved');
      final Lesson other = await fixture.addLesson('c01_p002_a_other');
      await store.ensureDefinitiveSandbox(other);

      final List<Project> projects = await store.discoverProjects(lesson);

      expect(projects.first.kind, ProjectKind.definitive);
      expect(projects.skip(1).map((Project project) => project.name), <String>[
        'a_saved',
        'z_saved',
      ]);
      expect(
        projects.map((Project project) => project.id),
        containsAll(<String>[first.id, second.id]),
      );
      expect(
        (await store.discoverProjects(other))
            .every((Project project) => project.originLessonId == other.id),
        isTrue,
      );
    },
  );

  test('malformed sibling metadata is reported instead of ignored', () async {
    await store.ensureDefinitiveSandbox(lesson);
    final Directory malformed = await Directory(
      p.join(fixture.path, 'dev', 'broken_sibling'),
    ).create();
    await File(p.join(malformed.path, ProjectStore.manifestFileName))
        .writeAsString('{broken');

    await expectLater(
      store.discoverProjects(lesson),
      throwsA(isA<PidException>()),
    );
  });

  test('A: creates a canned variant from the selected project', () async {
    final Project original = await store.ensureDefinitiveSandbox(lesson);
    await original.sourceFile.writeAsString('selected edit\n');
    await File(p.join(original.directory.path, 'doc', 'notes.txt'))
        .create(recursive: true)
        .then((File file) => file.writeAsString('copy me'));
    await File(p.join(original.directory.path, 'misc.txt'))
        .writeAsString('copy me too');
    await File(p.join(original.directory.path, 'ignored.exe'))
        .writeAsString('discard');

    final Project variant = await store.createVariant(
      original,
      'Experiment',
      prepareProject: (Project project) async {
        await File(p.join(project.directory.path, '.generated'))
            .writeAsString('ready');
      },
    );

    expect(variant.name, 'A_Experiment');
    expect(variant.id, isNot(original.id));
    expect(variant.isOriginal, isFalse);
    expect(original.isOriginal, isTrue);
    expect(await variant.sourceFile.readAsString(), 'selected edit\n');
    expect(
      await File(p.join(variant.directory.path, 'doc', 'notes.txt'))
          .readAsString(),
      'copy me',
    );
    expect(
      await File(p.join(variant.directory.path, 'misc.txt')).readAsString(),
      'copy me too',
    );
    expect(
      await File(p.join(variant.directory.path, '.generated')).exists(),
      isTrue,
    );
    expect(
      await File(p.join(variant.directory.path, 'ignored.exe')).exists(),
      isFalse,
    );
  });

  test('B: canned variants keep independent files', () async {
    final Project original = await store.ensureDefinitiveSandbox(lesson);
    final Project variant = await store.createVariant(original, 'Independent');
    await variant.sourceFile.writeAsString('variant only\n');

    expect(await original.sourceFile.readAsString(), contains('// Start of'));
    expect(await variant.sourceFile.readAsString(), 'variant only\n');
  });

  test('C: canned variants and legacy siblings survive restart', () async {
    final Project original = await store.ensureDefinitiveSandbox(lesson);
    final Project legacy = await addSavedSibling(original, 'Legacy');
    final Project variant = await store.createVariant(original, 'Modern');

    final List<Project> rediscovered = await ProjectStore(fixture.path)
        .discoverProjects(lesson);

    expect(
      rediscovered.map((Project project) => project.id),
      containsAll(<String>[original.id, legacy.id, variant.id]),
    );
    expect(
      rediscovered
          .singleWhere((Project project) => project.id == original.id)
          .isOriginal,
      isTrue,
    );
    expect(
      rediscovered
          .where((Project project) => project.id != original.id)
          .every((Project project) => !project.isOriginal),
      isTrue,
    );
  });

  test('D: allocated names are unique within each lesson', () async {
    final Project original = await store.ensureDefinitiveSandbox(lesson);
    final Lesson other = await fixture.addLesson('c01_p002_a_other');
    final Project otherOriginal = await store.ensureDefinitiveSandbox(other);

    await store.createVariant(original, 'Shared');
    await store.createVariant(otherOriginal, 'shared');
    final Project repeated = await store.createVariant(original, 'SHARED');
    expect(repeated.name, 'B_SHARED');
  });

  test(
    'E: canned rename preserves stable identity and rejects Original',
    () async {
      final Project original = await store.ensureDefinitiveSandbox(lesson);
      final Project variant = await store.createVariant(original, 'Before');

      final Project renamed = await store.renameProject(variant, 'After');
      final Project restarted =
          (await ProjectStore(fixture.path).discoverProjects(lesson))
              .singleWhere((Project project) => project.id == variant.id);

      expect(renamed.id, variant.id);
      expect(renamed.directory.path, variant.directory.path);
      expect(restarted.name, 'A_After');
      await expectLater(
        store.renameProject(original, 'Changed'),
        throwsA(isA<PidException>()),
      );
    },
  );

  test('F: canned deletion removes only the selected non-original', () async {
    final Project original = await store.ensureDefinitiveSandbox(lesson);
    final Project first = await store.createVariant(original, 'First');
    final Project second = await store.createVariant(original, 'Second');

    await store.deleteProject(first);

    expect(await original.directory.exists(), isTrue);
    expect(await second.directory.exists(), isTrue);
    expect(await first.directory.exists(), isFalse);
    await expectLater(
      store.deleteProject(original),
      throwsA(isA<PidException>()),
    );
  });
}
