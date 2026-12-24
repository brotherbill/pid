import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

void main() {
  late RepositoryFixture fixture;

  setUp(() async {
    fixture = await RepositoryFixture.create();
  });

  tearDown(() => fixture.dispose());

  test(
    'INTERIOR-HYPHENS-PERSIST chapter titles survive Settings reopening',
    () async {
      final File file = File(p.join(fixture.path, 'settings.json'));
      await file.writeAsString('{"unrelated":{"keep":true}}');
      final FileSettingsRepository settings = FileSettingsRepository(file);
      final Map<int, String> titles = <int, String>{
        for (var chapter = 91; chapter <= 99; chapter++)
          chapter: 'Chapter $chapter',
        95: 'Alpha-Beta',
      };
      await settings.saveMyLearningChapterTitles(titles);

      final FileSettingsRepository reopened = FileSettingsRepository(file);
      expect(await reopened.loadMyLearningChapterTitles(), titles);
      expect(
        (jsonDecode(await file.readAsString())
            as Map<String, dynamic>)['unrelated'],
        <String, dynamic>{'keep': true},
      );
      final String before = await file.readAsString();
      for (final String invalid in <String>[
        '-Alpha',
        'Alpha-',
        'Alpha--Beta',
      ]) {
        await expectLater(
          reopened.saveMyLearningChapterTitles(<int, String>{
            ...titles,
            95: invalid,
          }),
          throwsA(isA<PidException>()),
        );
        expect(await file.readAsString(), before);
      }
      expect(
        await FileSettingsRepository(file).loadMyLearningChapterTitles(),
        titles,
      );
    },
  );

  test(
    'INTERIOR-HYPHENS-PERSIST PiD variant preserves identity on reopen',
    () async {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
      var nextId = 0;
      final ProjectStore store = ProjectStore(
        fixture.path,
        idFactory: () => 'book-${nextId++}',
      );
      final Project original = await store.ensureDefinitiveSandbox(lesson);
      final Project variant = await store.createVariant(original, 'Alpha-Beta');
      expect(original.name, lesson.id);
      expect(original.isOriginal, isTrue);
      expect(variant.id, 'book-1');
      expect(variant.name, 'A Alpha-Beta');
      expect(variant.allocatedSequence, 1);
      expect(
        variant.directory.path,
        p.join(fixture.path, 'dev', '.pid-variants', lesson.id, variant.id),
      );

      final ProjectStore reopened = ProjectStore(fixture.path);
      final Project beforeRename = (await reopened.discoverProjects(lesson))
          .singleWhere((Project project) => project.id == variant.id);
      expect(beforeRename.name, 'A Alpha-Beta');
      expect(beforeRename.directory.path, variant.directory.path);
      final Project renamed = await reopened.renameProject(
        beforeRename,
        'Alpha-Beta-Gamma',
      );
      final List<Project> rediscovered = await ProjectStore(fixture.path)
          .discoverProjects(lesson);
      final Project afterRename = rediscovered.singleWhere(
        (Project project) => project.id == variant.id,
      );
      expect(renamed.id, variant.id);
      expect(afterRename.name, 'A Alpha-Beta-Gamma');
      expect(afterRename.directory.path, variant.directory.path);
      expect(afterRename.allocatedSequence, 1);
      final Project reopenedOriginal = rediscovered.singleWhere(
        (Project project) => project.isOriginal,
      );
      expect(reopenedOriginal.id, original.id);
      expect(reopenedOriginal.name, lesson.id);
      expect(reopenedOriginal.directory.path, original.directory.path);

      for (final String invalid in <String>[
        '-Alpha',
        'Alpha-',
        'Alpha--Beta',
      ]) {
        await expectLater(
          reopened.createVariant(original, invalid),
          throwsA(isA<PidException>()),
        );
        await expectLater(
          reopened.renameProject(afterRename, invalid),
          throwsA(isA<PidException>()),
        );
      }
      await expectLater(
        reopened.renameProject(reopenedOriginal, 'Alpha-Beta'),
        throwsA(isA<PidException>()),
      );
      expect(await reopened.nextVariantPrefix(original), 'B');
      expect(
        (await reopened.discoverProjects(lesson))
            .singleWhere((Project project) => project.id == variant.id)
            .name,
        'A Alpha-Beta-Gamma',
      );
    },
  );

  test(
    'INTERIOR-HYPHENS-PERSIST My Learning projects survive reopening',
    () async {
      var nextId = 0;
      final CustomLessonStore store = CustomLessonStore(
        fixture.path,
        idFactory: () => 'custom-${nextId++}',
      );
      for (final String invalid in <String>[
        '-Alpha',
        'Alpha-',
        'Alpha--Beta',
      ]) {
        await expectLater(
          store.createLesson('Valid Lesson', invalid, chapter: '91'),
          throwsA(isA<PidException>()),
        );
      }
      expect(await store.discoverLessons(), isEmpty);
      final CustomLesson lesson = await store.createLesson(
        'Alpha--Beta',
        'Alpha-Beta',
        chapter: '91',
      );
      final Project initial = lesson.projects.single;
      expect(lesson.id, 'custom-0');
      expect(initial.id, 'custom-1');
      expect(initial.name, 'A Alpha-Beta');
      expect(initial.allocatedSequence, 1);
      expect(
        initial.directory.path,
        p.join(fixture.path, 'dev', 'custom', lesson.id, initial.id),
      );

      final CustomLessonStore reopened = CustomLessonStore(
        fixture.path,
        idFactory: () => 'custom-${nextId++}',
      );
      final CustomLesson reloaded = (await reopened.discoverLessons()).single;
      expect(reloaded.id, lesson.id);
      expect(reloaded.name, 'Alpha--Beta');
      expect(reloaded.chapter, '91');
      expect(reloaded.projects.single.id, initial.id);
      expect(reloaded.projects.single.name, 'A Alpha-Beta');
      expect(reloaded.projects.single.directory.path, initial.directory.path);
      final Project variant = await reopened.createVariant(
        reloaded.projects.single,
        'First-Variant',
      );
      expect(variant.id, 'custom-2');
      expect(variant.name, 'B First-Variant');
      expect(variant.allocatedSequence, 2);
      expect(variant.directory.path, p.join(lesson.directory.path, variant.id));
      final Project persistedVariant =
          (await CustomLessonStore(fixture.path).discoverLessons())
              .single
              .projects
              .singleWhere((Project project) => project.id == variant.id);
      expect(persistedVariant.name, 'B First-Variant');
      expect(persistedVariant.directory.path, variant.directory.path);

      final Project renamed = await reopened.renameProject(
        persistedVariant,
        'Alpha-Beta-Gamma',
      );
      final CustomLesson finalLesson = (await CustomLessonStore(
        fixture.path,
      ).discoverLessons()).single;
      final Project finalInitial = finalLesson.projects.singleWhere(
        (Project project) => project.id == initial.id,
      );
      final Project finalVariant = finalLesson.projects.singleWhere(
        (Project project) => project.id == variant.id,
      );
      expect(renamed.id, variant.id);
      expect(finalInitial.name, 'A Alpha-Beta');
      expect(finalInitial.directory.path, initial.directory.path);
      expect(finalInitial.allocatedSequence, 1);
      expect(finalVariant.name, 'B Alpha-Beta-Gamma');
      expect(finalVariant.directory.path, variant.directory.path);
      expect(finalVariant.allocatedSequence, 2);
      for (final String invalid in <String>[
        '-Alpha',
        'Alpha-',
        'Alpha--Beta',
      ]) {
        await expectLater(
          reopened.createVariant(finalInitial, invalid),
          throwsA(isA<PidException>()),
        );
        await expectLater(
          reopened.renameProject(finalVariant, invalid),
          throwsA(isA<PidException>()),
        );
      }
      expect(await reopened.nextVariantPrefix(finalInitial), 'C');
      expect(
        (await reopened.discoverLessons()).single.projects
            .singleWhere((Project project) => project.id == variant.id)
            .name,
        'B Alpha-Beta-Gamma',
      );
    },
  );

  for (final ToolPlatform platform in <ToolPlatform>[
    ToolPlatform.linux,
    ToolPlatform.windows,
  ]) {
    test(
      'INTERIOR-HYPHENS-PERSIST ${platform.name} VS Code configuration',
      () async {
        final Lesson lesson = await fixture.addLesson('c01_p002_a_config');
        final ProjectStore store = ProjectStore(fixture.path);
        final Project original = await store.ensureDefinitiveSandbox(lesson);
        final Project variant = await store.createVariant(
          original,
          'Alpha-Beta',
        );
        final Project project = await store.renameProject(
          variant,
          'Alpha-Beta-Gamma',
        );
        final ToolStatus tools = ToolStatus(
          codePath: 'code',
          compilerPath: 'dmd',
          debuggerPath: platform == ToolPlatform.linux ? 'gdb' : null,
          debuggerReady: true,
          missingExtensions: const <String>[],
          platform: platform,
        );
        await VsCodeIntegration(platform: platform)
            .generateConfiguration(project, tools);

        final Directory config = Directory(
          p.join(project.directory.path, '.vscode'),
        );
        final Map<String, dynamic> tasks = jsonDecode(
          await File(p.join(config.path, 'tasks.json')).readAsString(),
        ) as Map<String, dynamic>;
        final Map<String, dynamic> launch = jsonDecode(
          await File(p.join(config.path, 'launch.json')).readAsString(),
        ) as Map<String, dynamic>;
        final Map<String, dynamic> task =
            (tasks['tasks'] as List<dynamic>).single as Map<String, dynamic>;
        final Map<String, dynamic> debug =
            (launch['configurations'] as List<dynamic>).single
                as Map<String, dynamic>;
        final String separator = platform == ToolPlatform.linux ? '/' : r'\';
        final String extension = platform == ToolPlatform.linux ? '' : '.exe';
        final String output =
            '\${workspaceFolder}$separator${project.name}$extension';
        final String source =
            '\${workspaceFolder}${separator}src${separator}app.d';
        expect(project.name, 'A Alpha-Beta-Gamma');
        expect(task['label'], 'Build A Alpha-Beta-Gamma');
        expect(task['args'], containsAll(<String>['-of=$output', source]));
        expect(
          (task['options'] as Map<String, dynamic>)['cwd'],
          r'${workspaceFolder}',
        );
        expect(debug['name'], 'Debug A Alpha-Beta-Gamma');
        expect(debug['preLaunchTask'], task['label']);
        expect(debug['program'], output);
        expect(debug['cwd'], r'${workspaceFolder}');
        expect(p.isWithin(project.directory.path, config.path), isTrue);

        final p.Context paths = platform == ToolPlatform.linux
            ? p.posix
            : p.windows;
        final String root = platform == ToolPlatform.linux
            ? project.directory.path
            : r'C:\project-root';
        for (final String path in <String>[output, source]) {
          final String expanded = path.replaceFirst(
            r'${workspaceFolder}',
            root,
          );
          expect(paths.isWithin(root, paths.normalize(expanded)), isTrue);
        }
      },
    );
  }
}
