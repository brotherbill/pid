import 'dart:io';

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

  test('save as creates an independent timestamped sibling', () async {
    final Project definitive = await store.ensureDefinitiveSandbox(lesson);
    await definitive.sourceFile.writeAsString(
      'void main()\n{\n    writeln("saved");\n}\n',
    );
    await File(p.join(definitive.directory.path, 'generated.exe'))
        .writeAsString('disposable');
    await File(p.join(definitive.directory.path, 'generated.ilk'))
        .writeAsString('disposable');

    final Project saved = await store.saveAs(definitive, 'hello_world_2');

    expect(saved.kind, ProjectKind.saved);
    expect(saved.originLessonId, lesson.id);
    expect(saved.name, 'hello_world_2');
    expect(await saved.sourceFile.readAsString(), contains('writeln("saved")'));
    expect(
      await File(p.join(saved.directory.path, 'generated.exe')).exists(),
      isFalse,
    );
    expect(
      await File(p.join(saved.directory.path, 'generated.ilk')).exists(),
      isFalse,
    );
    await saved.sourceFile.writeAsString('void main()\n{\n}\n');
    expect(
      await definitive.sourceFile.readAsString(),
      contains('writeln("saved")'),
    );
  });

  test('duplicate names are rejected without overwriting', () async {
    final Project definitive = await store.ensureDefinitiveSandbox(lesson);
    await store.saveAs(definitive, 'hello_world_2');
    final File existing = File(
      p.join(fixture.path, 'dev', 'hello_world_2', 'src', 'app.d'),
    );
    final String original = await existing.readAsString();

    await expectLater(
      store.saveAs(definitive, 'HELLO_WORLD_2'),
      throwsA(isA<PidException>()),
    );

    expect(await existing.readAsString(), original);
    final List<FileSystemEntity> allEntities = await Directory(fixture.path)
        .list(recursive: true)
        .toList();
    expect(
      allEntities.any(
        (FileSystemEntity entity) =>
            p.basename(entity.path).startsWith('.pid-tmp-'),
      ),
      isFalse,
    );
  });

  test(
    'saved siblings are discovered only for their originating lesson',
    () async {
      final Project definitive = await store.ensureDefinitiveSandbox(lesson);
      final Project first = await store.saveAs(definitive, 'z_saved');
      final Project second = await store.saveAs(definitive, 'a_saved');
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

  test('invalid names fail without publishing a project', () async {
    final Project definitive = await store.ensureDefinitiveSandbox(lesson);

    await expectLater(
      store.saveAs(definitive, '../escape'),
      throwsA(isA<PidException>()),
    );

    expect(await Directory(p.join(fixture.path, 'dev')).list().length, 1);
  });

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
