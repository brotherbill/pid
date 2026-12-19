import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _InactiveActivity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
}

class _ConfigurationProbe extends VsCodeIntegration {
  _ConfigurationProbe(this.platform, {this.failConfiguration = false})
    : super(platform: platform);

  @override
  final ToolPlatform platform;
  final bool failConfiguration;
  int configurationCalls = 0;
  int launchCalls = 0;
  Project? launchedProject;

  @override
  Future<void> generateConfiguration(Project project, ToolStatus tools) async {
    configurationCalls++;
    if (failConfiguration) {
      throw const PidException('Injected configuration failure.');
    }
    await super.generateConfiguration(project, tools);
  }

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launchCalls++;
    await generateConfiguration(
      project,
      tools ?? (throw StateError('Expected inspected tools.')),
    );
    launchedProject = project;
  }
}

class _VariantHarness {
  _VariantHarness({
    required this.controller,
    required this.projects,
    required this.customLessons,
    required this.configuration,
  });

  final PidController controller;
  final ProjectStore projects;
  final CustomLessonStore customLessons;
  final _ConfigurationProbe configuration;
}

ToolStatus _readyTools(ToolPlatform platform) => ToolStatus(
  codePath: platform == ToolPlatform.linux ? '/usr/bin/code' : r'C:\code.exe',
  compilerPath: platform == ToolPlatform.linux ? '/usr/bin/dmd' : r'C:\dmd.exe',
  debuggerPath: platform == ToolPlatform.linux ? '/usr/bin/gdb' : null,
  debuggerReady: true,
  missingExtensions: const <String>[],
  platform: platform,
);

_VariantHarness _createHarness(
  RepositoryFixture fixture,
  ToolPlatform platform, {
  bool failConfiguration = false,
}) {
  final ProjectStore projects = ProjectStore(
    fixture.path,
    activityMonitor: _InactiveActivity(),
  );
  final CustomLessonStore customLessons = CustomLessonStore(fixture.path);
  final _ConfigurationProbe configuration = _ConfigurationProbe(
    platform,
    failConfiguration: failConfiguration,
  );
  final PidController controller =
      PidController(
          lessons: LessonRepository(fixture.path),
          settings: FileSettingsRepository(
            File(p.join(fixture.path, 'settings.json')),
          ),
          projects: projects,
          customLessons: customLessons,
          vsCode: configuration,
        )
        ..busy = false
        ..toolStatus = _readyTools(platform);
  return _VariantHarness(
    controller: controller,
    projects: projects,
    customLessons: customLessons,
    configuration: configuration,
  );
}

Future<(Lesson, Project)> _prepareOrdinaryProject(
  RepositoryFixture fixture,
  _VariantHarness harness,
) async {
  final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
  final Project original = await harness.projects.ensureDefinitiveSandbox(
    lesson,
  );
  await original.sourceFile.writeAsString('original lesson source\n');
  harness.controller
    ..availableLessons = <Lesson>[lesson]
    ..selectedLesson = lesson
    ..availableProjects = await harness.projects.discoverProjects(lesson)
    ..selectedProject = original;
  return (lesson, original);
}

Future<(CustomLesson, Project)> _prepareCustomProject(
  _VariantHarness harness,
) async {
  final CustomLesson lesson = await harness.customLessons.createLesson(
    'Variant lesson',
    'Original',
  );
  final Project original = lesson.projects.single;
  await original.sourceFile.writeAsString('original custom source\n');
  harness.controller
    ..tab = LessonTab.myLessons
    ..availableCustomLessons = <CustomLesson>[lesson]
    ..selectedCustomLesson = lesson
    ..availableCustomProjects = lesson.projects
    ..selectedCustomProject = original;
  return (lesson, original);
}

Future<Map<String, Object?>> _readJson(File file) async =>
    jsonDecode(await file.readAsString()) as Map<String, Object?>;

Future<List<FileSystemEntity>> _temporaryEntries(Directory directory) async =>
    directory
        .list(followLinks: false)
        .where(
          (FileSystemEntity entity) =>
              p.basename(entity.path).startsWith('.pid-tmp-'),
        )
        .toList();

void main() {
  late RepositoryFixture fixture;
  late List<_VariantHarness> harnesses;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    harnesses = <_VariantHarness>[];
  });

  tearDown(() async {
    for (final _VariantHarness harness in harnesses) {
      harness.controller.dispose();
    }
    await fixture.dispose();
  });

  _VariantHarness harnessFor(
    ToolPlatform platform, {
    bool failConfiguration = false,
  }) {
    final _VariantHarness harness = _createHarness(
      fixture,
      platform,
      failConfiguration: failConfiguration,
    );
    harnesses.add(harness);
    return harness;
  }

  test(
    'Linux ordinary variant copies and selects without configuration',
    () async {
      final _VariantHarness harness = harnessFor(ToolPlatform.linux);
      final (Lesson lesson, Project original) = await _prepareOrdinaryProject(
        fixture,
        harness,
      );
      final String originalSource = await original.sourceFile.readAsString();
      final File originalManifest = File(
        p.join(original.directory.path, ProjectStore.manifestFileName),
      );
      final String originalManifestContents = await originalManifest
          .readAsString();

      await harness.controller.createVariant('rel_e2e_test');

      expect(harness.configuration.configurationCalls, 0);
      expect(harness.controller.error, isNull);
      expect(harness.controller.status, 'Created variant A_rel_e2e_test.');
      expect(
        harness.controller.availableProjects.map(
          (Project project) => project.id,
        ),
        hasLength(2),
      );
      final Project created = harness.controller.selectedProject!;
      expect(created.name, 'A_rel_e2e_test');
      expect(created.originLessonId, lesson.id);
      expect(created.isOriginal, isFalse);
      expect(await created.sourceFile.readAsString(), originalSource);
      expect(await original.sourceFile.readAsString(), originalSource);
      expect(await originalManifest.readAsString(), originalManifestContents);

      final Map<String, Object?> manifest = await _readJson(
        File(p.join(created.directory.path, ProjectStore.manifestFileName)),
      );
      expect(manifest['id'], created.id);
      expect(manifest['name'], 'A_rel_e2e_test');
      expect(manifest['originLessonId'], lesson.id);
      expect(manifest['kind'], ProjectKind.saved.name);
      expect(manifest['isOriginal'], isFalse);
      expect(
        await Directory(p.join(created.directory.path, '.vscode')).exists(),
        isFalse,
      );
      expect(
        (await harness.projects.discoverProjects(lesson))
            .map((Project project) => project.id),
        contains(created.id),
      );
    },
  );

  test('Linux custom variant preserves lesson and selects the copy', () async {
    final _VariantHarness harness = harnessFor(ToolPlatform.linux);
    final (CustomLesson lesson, Project original) = await _prepareCustomProject(
      harness,
    );
    final String originalSource = await original.sourceFile.readAsString();
    final File originalProjectManifest = File(
      p.join(
        original.directory.path,
        CustomLessonStore.projectManifestFileName,
      ),
    );
    final String originalProjectManifestContents = await originalProjectManifest
        .readAsString();
    final File lessonManifest = File(
      p.join(lesson.directory.path, CustomLessonStore.lessonManifestFileName),
    );
    final String lessonManifestContents = await lessonManifest.readAsString();

    await harness.controller.createVariant('rel_e2e_test');

    expect(harness.configuration.configurationCalls, 0);
    expect(harness.controller.error, isNull);
    expect(harness.controller.status, 'Created variant A_rel_e2e_test.');
    expect(harness.controller.selectedCustomLesson?.id, lesson.id);
    expect(
      harness.controller.availableCustomProjects.map(
        (Project project) => project.id,
      ),
      contains(harness.controller.selectedCustomProject?.id),
    );
    final Project created = harness.controller.selectedCustomProject!;
    expect(created.name, 'A_rel_e2e_test');
    expect(created.originLessonId, lesson.id);
    expect(created.kind, ProjectKind.custom);
    expect(created.isOriginal, isFalse);
    expect(await created.sourceFile.readAsString(), originalSource);
    expect(await original.sourceFile.readAsString(), originalSource);
    expect(
      await originalProjectManifest.readAsString(),
      originalProjectManifestContents,
    );
    expect(await lessonManifest.readAsString(), lessonManifestContents);

    final Map<String, Object?> manifest = await _readJson(
      File(
        p.join(
          created.directory.path,
          CustomLessonStore.projectManifestFileName,
        ),
      ),
    );
    expect(manifest['id'], created.id);
    expect(manifest['name'], 'A_rel_e2e_test');
    expect(manifest['originLessonId'], lesson.id);
    expect(manifest['kind'], ProjectKind.custom.name);
    expect(manifest['isOriginal'], isFalse);
    expect(
      await Directory(p.join(created.directory.path, '.vscode')).exists(),
      isFalse,
    );

    final CustomLesson rediscovered =
        (await harness.customLessons.discoverLessons()).singleWhere(
          (CustomLesson candidate) => candidate.id == lesson.id,
        );
    expect(
      rediscovered.projects.map((Project project) => project.id),
      contains(created.id),
    );
  });

  test('Linux Open in VS Code launches the selected ready project', () async {
    final _VariantHarness harness = harnessFor(ToolPlatform.linux);
    await _prepareOrdinaryProject(fixture, harness);

    await harness.controller.createVariant('SavedOnly');
    expect(harness.configuration.configurationCalls, 0);
    expect(harness.controller.error, isNull);
    expect(harness.controller.canLaunch, isTrue);

    await harness.controller.launchSelectedProject();

    expect(harness.configuration.configurationCalls, 1);
    expect(harness.configuration.launchCalls, 1);
    expect(
      harness.configuration.launchedProject?.id,
      harness.controller.selectedProject?.id,
    );
    expect(harness.controller.error, isNull);
    expect(
      harness.controller.status,
      'Opened A_SavedOnly in a new VS Code window.',
    );
    expect(
      await Directory(
        p.join(harness.controller.selectedProject!.directory.path, '.vscode'),
      ).exists(),
      isTrue,
    );
  });

  test(
    'invalid names do not publish and duplicate descriptions receive new prefixes',
    () async {
      final _VariantHarness harness = harnessFor(ToolPlatform.linux);
      final (Lesson lesson, Project original) = await _prepareOrdinaryProject(
        fixture,
        harness,
      );
      final Project existing = await harness.projects.createVariant(
        original,
        'Taken',
      );
      harness.controller.availableProjects = await harness.projects
          .discoverProjects(lesson);
      final List<String> existingIds = harness.controller.availableProjects
          .map((Project project) => project.id)
          .toList();
      final String originalSource = await original.sourceFile.readAsString();
      final String originalManifest = await File(
        p.join(original.directory.path, ProjectStore.manifestFileName),
      ).readAsString();

      await harness.controller.createVariant('bad/name');
      expect(harness.controller.error, isNotNull);
      expect(harness.controller.status, isNull);
      expect(harness.controller.selectedProject?.id, original.id);
      expect(
        harness.controller.availableProjects.map(
          (Project project) => project.id,
        ),
        existingIds,
      );
      expect(harness.configuration.configurationCalls, 0);

      await harness.controller.createVariant('Taken');
      final Project repeated = harness.controller.selectedProject!;
      expect(harness.controller.error, isNull);
      expect(repeated.name, 'B_Taken');
      expect(repeated.id, isNot(existing.id));
      expect(
        harness.controller.availableProjects.map(
          (Project project) => project.id,
        ),
        hasLength(existingIds.length + 1),
      );
      expect(harness.configuration.configurationCalls, 0);
      expect(await original.sourceFile.readAsString(), originalSource);
      expect(
        await File(
          p.join(original.directory.path, ProjectStore.manifestFileName),
        ).readAsString(),
        originalManifest,
      );
      expect(await existing.directory.exists(), isTrue);
      expect(
        (await harness.projects.discoverProjects(lesson))
            .map((Project project) => project.id),
        unorderedEquals(<String>[...existingIds, repeated.id]),
      );
    },
  );

  test(
    'failed staging removes temporary copies and preserves originals',
    () async {
      final _VariantHarness harness = harnessFor(ToolPlatform.linux);
      final (Lesson lesson, Project original) = await _prepareOrdinaryProject(
        fixture,
        harness,
      );
      final String originalSource = await original.sourceFile.readAsString();
      final String originalManifest = await File(
        p.join(original.directory.path, ProjectStore.manifestFileName),
      ).readAsString();

      await expectLater(
        harness.projects.createVariant(
          original,
          'StagingFailure',
          prepareProject: (_) async {
            throw const PidException('Injected staging failure.');
          },
        ),
        throwsA(isA<PidException>()),
      );

      expect(
        (await harness.projects.discoverProjects(lesson))
            .map((Project project) => project.id),
        <String>[original.id],
      );
      expect(await original.sourceFile.readAsString(), originalSource);
      expect(
        await File(
          p.join(original.directory.path, ProjectStore.manifestFileName),
        ).readAsString(),
        originalManifest,
      );
      expect(await _temporaryEntries(harness.projects.devDirectory), isEmpty);

      final (CustomLesson customLesson, Project customOriginal) =
          await _prepareCustomProject(harness);
      final String customSource = await customOriginal.sourceFile
          .readAsString();
      final File customProjectManifest = File(
        p.join(
          customOriginal.directory.path,
          CustomLessonStore.projectManifestFileName,
        ),
      );
      final String customManifestBefore = await customProjectManifest
          .readAsString();
      final File customLessonManifest = File(
        p.join(
          customLesson.directory.path,
          CustomLessonStore.lessonManifestFileName,
        ),
      );
      final String lessonManifestBefore = await customLessonManifest
          .readAsString();

      await expectLater(
        harness.customLessons.createVariant(
          customOriginal,
          'CustomStagingFailure',
          prepareProject: (_) async {
            throw const PidException('Injected custom staging failure.');
          },
        ),
        throwsA(isA<PidException>()),
      );

      final CustomLesson rediscovered =
          (await harness.customLessons.discoverLessons()).singleWhere(
            (CustomLesson candidate) => candidate.id == customLesson.id,
          );
      expect(
        rediscovered.projects.map((Project project) => project.id),
        <String>[customOriginal.id],
      );
      expect(await customOriginal.sourceFile.readAsString(), customSource);
      expect(await customProjectManifest.readAsString(), customManifestBefore);
      expect(await customLessonManifest.readAsString(), lessonManifestBefore);
      expect(
        await _temporaryEntries(harness.customLessons.customDirectory),
        isEmpty,
      );
    },
  );

  test('Windows variants still generate configuration', () async {
    final _VariantHarness harness = harnessFor(ToolPlatform.windows);
    final (Lesson lesson, Project original) = await _prepareOrdinaryProject(
      fixture,
      harness,
    );

    await harness.controller.createVariant('WindowsVariant');

    expect(harness.configuration.configurationCalls, 1);
    expect(harness.controller.error, isNull);
    final Project created = harness.controller.selectedProject!;
    expect(created.name, 'A_WindowsVariant');
    expect(created.isOriginal, isFalse);
    expect(
      await File(p.join(created.directory.path, '.vscode', 'tasks.json'))
          .exists(),
      isTrue,
    );
    expect(
      await File(p.join(created.directory.path, '.vscode', 'launch.json'))
          .exists(),
      isTrue,
    );
    expect(
      (await harness.projects.discoverProjects(lesson))
          .map((Project project) => project.id),
      contains(created.id),
    );
    expect(
      await original.sourceFile.readAsString(),
      'original lesson source\n',
    );
  });

  test('Windows configuration failure rolls back the variant', () async {
    final _VariantHarness harness = harnessFor(
      ToolPlatform.windows,
      failConfiguration: true,
    );
    final (Lesson lesson, Project original) = await _prepareOrdinaryProject(
      fixture,
      harness,
    );
    final String originalSource = await original.sourceFile.readAsString();
    final String originalManifest = await File(
      p.join(original.directory.path, ProjectStore.manifestFileName),
    ).readAsString();

    await harness.controller.createVariant('FailedWindowsVariant');

    expect(harness.configuration.configurationCalls, 1);
    expect(
      harness.controller.error,
      contains('Injected configuration failure'),
    );
    expect(harness.controller.status, isNull);
    expect(harness.controller.selectedProject?.id, original.id);
    expect(
      (await harness.projects.discoverProjects(lesson))
          .map((Project project) => project.id),
      <String>[original.id],
    );
    expect(await original.sourceFile.readAsString(), originalSource);
    expect(
      await File(p.join(original.directory.path, ProjectStore.manifestFileName))
          .readAsString(),
      originalManifest,
    );
    expect(await _temporaryEntries(harness.projects.devDirectory), isEmpty);
  });
}
