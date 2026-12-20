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

  setUp(() async {
    fixture = await RepositoryFixture.create();
  });

  tearDown(() async {
    await fixture.dispose();
  });

  group('named canned lesson variants', () {
    test(
      'A: definitive is original and legacy siblings remain discoverable',
      () async {
        final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
        final ProjectStore store = ProjectStore(fixture.path);
        final Project original = await store.ensureDefinitiveSandbox(lesson);
        await _writeLegacyProject(
          fixture.path,
          Directory(p.join(fixture.path, 'dev', 'legacy')),
          lesson.id,
          'Legacy',
        );

        final List<Project> projects = await store.discoverProjects(lesson);

        expect((original as dynamic).isOriginal, isTrue);
        expect(projects.map((Project value) => value.name), <String>[
          lesson.id,
          'Legacy',
        ]);
        expect((projects.last as dynamic).isOriginal, isFalse);
      },
    );

    test(
      'B: clone uses a stable id and excludes disposable project files',
      () async {
        final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
        int nextId = 0;
        final ProjectStore store = ProjectStore(
          fixture.path,
          idFactory: () => 'stable-${nextId++}',
          clock: () => DateTime.utc(2026, 1, 2),
        );
        final Project original = await store.ensureDefinitiveSandbox(lesson);
        await original.sourceFile.writeAsString('learner work\n');
        await Directory(p.join(original.directory.path, 'build')).create();
        await File(p.join(original.directory.path, 'build', 'old.dll'))
            .writeAsString('discard');
        await Directory(p.join(original.directory.path, 'obj')).create();
        await File(p.join(original.directory.path, 'obj', 'old.obj'))
            .writeAsString('discard');
        await Directory(p.join(original.directory.path, '.vscode')).create();
        await File(p.join(original.directory.path, '.vscode', 'settings.json'))
            .writeAsString('discard');
        await File(p.join(original.directory.path, 'program.exe'))
            .writeAsString('discard');

        final Project variant = await (store as dynamic).cloneProject(
          original,
          'Experiment',
          prepareProject: (Project project) async {
            await Directory(p.join(project.directory.path, '.vscode')).create();
            await File(p.join(project.directory.path, '.vscode', 'launch.json'))
                .writeAsString('generated');
          },
        );

        expect(variant.id, 'stable-1');
        expect(variant.name, 'A Experiment');
        expect(
          variant.directory.path,
          p.join(fixture.path, 'dev', '.pid-variants', lesson.id, 'stable-1'),
        );
        expect(await variant.sourceFile.readAsString(), 'learner work\n');
        expect(
          await File(p.join(variant.directory.path, 'program.exe')).exists(),
          isFalse,
        );
        expect(
          await Directory(p.join(variant.directory.path, 'build')).exists(),
          isFalse,
        );
        expect(
          await Directory(p.join(variant.directory.path, 'obj')).exists(),
          isFalse,
        );
        expect(
          await File(p.join(variant.directory.path, '.vscode', 'launch.json'))
              .readAsString(),
          'generated',
        );
      },
    );

    test('C: generated names are unique per lesson', () async {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_first');
      final Lesson other = await fixture.addLesson('c01_p002_a_second');
      final ProjectStore store = ProjectStore(fixture.path);
      final Project original = await store.ensureDefinitiveSandbox(lesson);
      final Project otherOriginal = await store.ensureDefinitiveSandbox(other);
      await (store as dynamic).cloneProject(original, 'Attempt');

      final Project second =
          await (store as dynamic).cloneProject(original, 'attempt') as Project;
      expect(second.name, 'B attempt');
      expect(
        (await (store as dynamic).cloneProject(otherOriginal, 'attempt')).name,
        'A attempt',
      );
    });

    test('C2: Original is allowed as a variant name within a lesson', () async {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_first');
      final ProjectStore store = ProjectStore(fixture.path);
      final Project original = await store.ensureDefinitiveSandbox(lesson);

      final Project variant = await store.createVariant(original, 'Original');
      final List<Project> discovered = await store.discoverProjects(lesson);

      expect(variant.name, 'A Original');
      expect(variant.isOriginal, isFalse);
      final Project discoveredOriginal = discovered.singleWhere(
        (Project project) => project.id == original.id,
      );
      expect(
        (
          discoveredOriginal.id,
          discoveredOriginal.name,
          discoveredOriginal.isOriginal,
        ),
        (original.id, original.name, true),
      );
      final Project discoveredVariant = discovered.singleWhere(
        (Project project) => project.id == variant.id,
      );
      expect(
        (
          discoveredVariant.id,
          discoveredVariant.name,
          discoveredVariant.isOriginal,
        ),
        (variant.id, variant.name, false),
      );
    });

    test('D: rename updates only the manifest display name', () async {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_first');
      final ProjectStore store = ProjectStore(fixture.path);
      final Project original = await store.ensureDefinitiveSandbox(lesson);
      final Project variant = await (store as dynamic).cloneProject(
        original,
        'Before',
      );

      final Project renamed = await (store as dynamic).renameProject(
        variant,
        'After',
      );

      expect(renamed.id, variant.id);
      expect(renamed.directory.path, variant.directory.path);
      expect(
        (await store.discoverProjects(lesson))
            .singleWhere((Project value) => value.id == variant.id)
            .name,
        'A After',
      );
    });

    test(
      'E: delete protects original and removes only a contained variant',
      () async {
        final Lesson lesson = await fixture.addLesson('c01_p001_a_first');
        final ProjectStore store = ProjectStore(fixture.path);
        final Project original = await store.ensureDefinitiveSandbox(lesson);
        final Project variant = await (store as dynamic).cloneProject(
          original,
          'Temporary',
        );

        await expectLater(
          (store as dynamic).deleteProject(original),
          throwsA(isA<PidException>()),
        );
        expect(await original.directory.exists(), isTrue);

        await (store as dynamic).deleteProject(variant);
        expect(await variant.directory.exists(), isFalse);
        expect(await original.directory.exists(), isTrue);
      },
    );
  });

  group('named custom lesson variants', () {
    test(
      'F: new lessons persist originalProjectId and mark the first project',
      () async {
        final CustomLessonStore store = CustomLessonStore(
          fixture.path,
          idFactory: () => 'generated',
        );
        final CustomLesson lesson = await store.createLesson(
          'Variables',
          'Baseline',
        );

        expect((lesson.projects.single as dynamic).isOriginal, isTrue);
        final Map<String, Object?> manifest = jsonDecode(
          await File(
            p.join(
              lesson.directory.path,
              CustomLessonStore.lessonManifestFileName,
            ),
          ).readAsString(),
        ) as Map<String, Object?>;
        expect(manifest['originalProjectId'], lesson.projects.single.id);
      },
    );

    test(
      'G: legacy sole and earliest-created projects are inferred original',
      () async {
        final CustomLessonStore store = CustomLessonStore(fixture.path);
        final CustomLesson lesson = await store.createLesson('Legacy', 'Later');
        final Project sole = lesson.projects.single;
        await _removeOriginalProjectId(lesson);

        final CustomLesson soleDiscovered =
            (await store.discoverLessons()).single;
        expect((soleDiscovered.projects.single as dynamic).isOriginal, isTrue);

        final DateTime early = DateTime.utc(2020);
        await _addCustomProject(
          lesson.directory,
          lesson.id,
          'early',
          'Earlier',
          early,
        );
        final CustomLesson discovered = (await store.discoverLessons()).single;
        expect(
          (discovered.projects.singleWhere(
            (Project value) => value.id == 'early',
          ) as dynamic).isOriginal,
          isTrue,
        );
        expect(
          (discovered.projects.singleWhere(
            (Project value) => value.id == sole.id,
          ) as dynamic).isOriginal,
          isFalse,
        );
      },
    );

    test(
      'H: custom clone preserves metadata source and stable paths',
      () async {
        int nextId = 0;
        final CustomLessonStore store = CustomLessonStore(
          fixture.path,
          idFactory: () => 'id-${nextId++}',
        );
        final CustomLesson lesson = await store.createLesson(
          'Variants',
          'Base',
        );
        final Project original = lesson.projects.single;
        await original.sourceFile.writeAsString('custom learner work\n');

        final Project clone = await (store as dynamic).cloneProject(
          original,
          'Variant',
        );

        expect(clone.id, 'id-2');
        expect(clone.directory.path, p.join(lesson.directory.path, 'id-2'));
        expect(await clone.sourceFile.readAsString(), 'custom learner work\n');
        expect(
          await File(
            p.join(
              clone.directory.path,
              CustomLessonStore.projectManifestFileName,
            ),
          ).exists(),
          isTrue,
        );
        expect(
          await (await store.discoverProjects(lesson))
              .singleWhere((Project value) => value.id == clone.id)
              .sourceFile
              .readAsString(),
          'custom learner work\n',
        );
      },
    );

    test(
      'J: custom rename keeps stable identity and permits distinct prefixes',
      () async {
        final CustomLessonStore store = CustomLessonStore(fixture.path);
        final CustomLesson lesson = await store.createLesson(
          'Variants',
          'Base',
        );
        final Project variant = await (store as dynamic).cloneProject(
          lesson.projects.single,
          'One',
        );
        final Project other = await (store as dynamic).cloneProject(
          lesson.projects.single,
          'Two',
        );

        final Project renamed = await (store as dynamic).renameProject(
          variant,
          'Renamed',
        );
        expect(renamed.id, variant.id);
        expect(renamed.directory.path, variant.directory.path);
        final Project renamedOther = await (store as dynamic).renameProject(
          other,
          'RENAMED',
        );
        expect(renamed.name, 'A Renamed');
        expect(renamedOther.name, 'B RENAMED');
      },
    );

    test(
      'K: custom original is protected while variants can be deleted',
      () async {
        final CustomLessonStore store = CustomLessonStore(fixture.path);
        final CustomLesson lesson = await store.createLesson(
          'Variants',
          'Base',
        );
        final Project original = lesson.projects.single;
        final Project variant = await (store as dynamic).cloneProject(
          original,
          'Temporary',
        );

        await expectLater(
          store.deleteProject(original),
          throwsA(isA<PidException>()),
        );
        await store.deleteProject(variant);
        expect(await variant.directory.exists(), isFalse);
        expect(await original.directory.exists(), isTrue);
      },
    );

    test(
      'N: variant operations refuse path escapes and stale selections',
      () async {
        final CustomLessonStore store = CustomLessonStore(fixture.path);
        final CustomLesson lesson = await store.createLesson('Safe', 'Base');
        final Project escaped = Project(
          id: lesson.projects.single.id,
          name: lesson.projects.single.name,
          originLessonId: lesson.id,
          createdAt: lesson.projects.single.createdAt,
          kind: ProjectKind.custom,
          directory: Directory(p.join(fixture.path, 'outside')),
        );

        await expectLater(
          (store as dynamic).renameProject(escaped, 'Escape'),
          throwsA(isA<PidException>()),
        );
        await expectLater(
          (store as dynamic).deleteProject(escaped),
          throwsA(isA<PidException>()),
        );
      },
    );
  });

  test('J2: custom variant name Original is allowed', () async {
    final CustomLessonStore store = CustomLessonStore(fixture.path);
    final CustomLesson lesson = await store.createLesson('Variants', 'Program');

    final Project original = lesson.projects.single;
    final Project variant = await store.createVariant(original, 'Original');
    final CustomLesson discovered = (await store.discoverLessons()).single;

    expect(variant.name, 'A Original');
    expect(variant.isOriginal, isFalse);
    final Project discoveredOriginal = discovered.projects.singleWhere(
      (Project project) => project.id == original.id,
    );
    expect(
      (
        discoveredOriginal.id,
        discoveredOriginal.name,
        discoveredOriginal.isOriginal,
      ),
      (original.id, original.name, true),
    );
  });
}

Future<Project> _writeLegacyProject(
  String repository,
  Directory directory,
  String lessonId,
  String name,
) async {
  await directory.create();
  await Directory(p.join(directory.path, 'src')).create();
  await File(p.join(directory.path, 'src', 'app.d')).writeAsString('legacy\n');
  final Project project = Project(
    id: p.basename(directory.path),
    name: name,
    originLessonId: lessonId,
    createdAt: DateTime.utc(2020),
    kind: ProjectKind.saved,
    directory: directory,
  );
  await File(p.join(directory.path, ProjectStore.manifestFileName))
      .writeAsString(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'id': project.id,
          'name': project.name,
          'originLessonId': project.originLessonId,
          'createdAt': project.createdAt.toIso8601String(),
          'kind': project.kind.name,
        }),
      );
  return project;
}

Future<void> _addCustomProject(
  Directory lessonDirectory,
  String lessonId,
  String id,
  String name,
  DateTime createdAt,
) async {
  final Directory directory = await Directory(p.join(lessonDirectory.path, id))
      .create();
  await Directory(p.join(directory.path, 'src')).create();
  await File(p.join(directory.path, 'src', 'app.d')).writeAsString(name);
  await File(p.join(directory.path, CustomLessonStore.projectManifestFileName))
      .writeAsString(
        jsonEncode(<String, Object?>{
          'schemaVersion': 1,
          'id': id,
          'name': name,
          'originLessonId': lessonId,
          'createdAt': createdAt.toIso8601String(),
          'lastOpenedAt': null,
          'kind': ProjectKind.custom.name,
        }),
      );
}

Future<void> _removeOriginalProjectId(CustomLesson lesson) async {
  final File file = File(
    p.join(lesson.directory.path, CustomLessonStore.lessonManifestFileName),
  );
  final Map<String, Object?> manifest =
      jsonDecode(await file.readAsString()) as Map<String, Object?>;
  manifest.remove('originalProjectId');
  await file.writeAsString(jsonEncode(manifest));
}
