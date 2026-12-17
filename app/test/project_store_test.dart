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
}
