import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class FakeActivityMonitor implements ProjectActivityMonitor {
  FakeActivityMonitor(this.state);

  ProjectActivityState state;

  @override
  Future<ProjectActivityState> inspect(Project project) async => state;
}

class FakeRestoreFaultInjector implements RestoreFaultInjector {
  FakeRestoreFaultInjector([this.faults = const <RestoreFaultPoint>{}]);

  final Set<RestoreFaultPoint> faults;

  @override
  void check(RestoreFaultPoint point) {
    if (faults.contains(point)) {
      throw FileSystemException('injected ${point.name} failure');
    }
  }
}

class RecordingVsCode extends VsCodeIntegration {
  RecordingVsCode({this.generateError, this.launchError});

  final Object? generateError;
  final Object? launchError;
  int configurationCount = 0;
  int launchCount = 0;

  @override
  Future<ToolStatus> inspectTools() async => const ToolStatus(
    codePath: r'C:\VS Code\bin\code.cmd',
    compilerPath: r'C:\D\dmd.exe',
    debuggerReady: true,
    missingExtensions: <String>[],
  );

  @override
  Future<void> generateConfiguration(Project project, ToolStatus tools) async {
    configurationCount++;
    if (generateError != null) {
      throw generateError!;
    }
    await super.generateConfiguration(project, tools);
  }

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launchCount++;
    if (launchError != null) {
      throw launchError!;
    }
  }
}

class BlockingProjectStore extends ProjectStore {
  BlockingProjectStore(super.repositoryRoot);

  final Completer<Project> result = Completer<Project>();
  final Completer<void> started = Completer<void>();

  @override
  Future<Project> restoreDefinitiveSandbox(
    Lesson lesson, {
    required Future<void> Function(Project) prepareStagedProject,
    bool allowUnknown = false,
  }) {
    started.complete();
    return result.future;
  }
}

class RecordingRestoreProjectStore extends ProjectStore {
  RecordingRestoreProjectStore(
    super.repositoryRoot, {
    required ProjectActivityMonitor activityMonitor,
    required this.restoredProject,
  }) : super(activityMonitor: activityMonitor);

  final Project restoredProject;
  int restoreCalls = 0;
  bool allowedUnknown = false;

  @override
  Future<Project> restoreDefinitiveSandbox(
    Lesson lesson, {
    required Future<void> Function(Project) prepareStagedProject,
    bool allowUnknown = false,
  }) async {
    restoreCalls++;
    allowedUnknown = allowUnknown;
    await prepareStagedProject(restoredProject);
    return restoredProject;
  }
}

void main() {
  late RepositoryFixture fixture;
  late Lesson lesson;
  late Project definitive;
  late Project sibling;
  late FakeActivityMonitor activity;
  late RecordingVsCode vsCode;
  late ProjectStore store;

  Future<Map<String, String>> snapshot(Directory directory) async {
    final Map<String, String> result = <String, String>{};
    if (!await directory.exists()) {
      return result;
    }
    for (final FileSystemEntity entity
        in await directory.list(recursive: true, followLinks: false).toList()) {
      if (entity is File) {
        result[p.relative(entity.path, from: directory.path)] = await entity
            .readAsString();
      }
    }
    return result;
  }

  PidController controllerFor(ProjectStore selectedStore) {
    final PidController controller = PidController(
      lessons: LessonRepository(fixture.path),
      settings: FileSettingsRepository(
        File(p.join(fixture.path, 'settings.json')),
      ),
      projects: selectedStore,
      customLessons: CustomLessonStore(fixture.path),
      vsCode: vsCode,
    );
    controller.busy = false;
    controller.selectedLesson = lesson;
    controller.selectedProject = definitive;
    controller.availableProjects = <Project>[definitive, sibling];
    controller.toolStatus = const ToolStatus(
      codePath: r'C:\VS Code\bin\code.cmd',
      compilerPath: r'C:\D\dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );
    return controller;
  }

  Future<Project> addSavedSibling(Project definitive) async {
    final Directory directory = await Directory(
      p.join(fixture.path, 'dev', 'hello_world_saved'),
    ).create();
    await Directory(p.join(directory.path, 'src')).create();
    await definitive.sourceFile.copy(p.join(directory.path, 'src', 'app.d'));
    final Project saved = Project(
      id: 'saved-project',
      name: 'hello_world_saved',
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
    final Directory extra = await Directory(
      p.join(lesson.directory.path, 'doc'),
    ).create(recursive: true);
    await File(p.join(extra.path, 'notes.txt'))
        .writeAsString('original docs\n');
    activity = FakeActivityMonitor(ProjectActivityState.inactive);
    vsCode = RecordingVsCode();
    store = ProjectStore(fixture.path, activityMonitor: activity);
    definitive = await store.ensureDefinitiveSandbox(lesson);
    sibling = await addSavedSibling(definitive);
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test(
    'restore eligibility permits unknown definitive project request',
    () async {
      final PidController controller = controllerFor(store);
      controller.selectedProjectActivity = ProjectActivityState.inactive;

      expect(controller.canRestoreOriginal, isTrue);

      controller.selectedProjectActivity = ProjectActivityState.active;
      expect(controller.canRestoreOriginal, isFalse);
      controller.selectedProjectActivity = ProjectActivityState.unknown;
      expect(controller.canRestoreOriginal, isTrue);
      controller.selectedProjectActivity = ProjectActivityState.inactive;

      controller.selectedProject = sibling;
      expect(controller.canRestoreOriginal, isFalse);
      controller.selectedProject = definitive;
      controller.busy = true;
      expect(controller.canRestoreOriginal, isFalse);
    },
  );

  test(
    'restoration replaces modified source and preserves unrelated files',
    () async {
      final String authoritativeSource = await File(
        p.join(lesson.directory.path, 'src', 'app.d'),
      ).readAsString();
      await definitive.sourceFile.writeAsString('learner modification\n');
      final File extraFile = File(
        p.join(definitive.directory.path, 'learner-created.txt'),
      );
      await extraFile.writeAsString('remove me\n');

      final Project restored = await store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      );

      expect(await restored.sourceFile.readAsString(), authoritativeSource);
      expect(await extraFile.readAsString(), 'remove me\n');
    },
  );

  test(
    'restoration preserves authoritative source and saved siblings',
    () async {
      final Map<String, String> authoritative = await snapshot(
        lesson.directory,
      );
      final Map<String, String> savedBefore = await snapshot(sibling.directory);
      await definitive.sourceFile.writeAsString('learner modification\n');

      await store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      );

      expect(await snapshot(lesson.directory), authoritative);
      expect(await snapshot(sibling.directory), savedBefore);
    },
  );

  test('restoration preserves definitive identity and metadata', () async {
    final Project restored = await store.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: (_) async {},
    );

    expect(restored.id, definitive.id);
    expect(restored.name, definitive.name);
    expect(restored.originLessonId, definitive.originLessonId);
    expect(restored.createdAt, definitive.createdAt);
    expect(restored.kind, ProjectKind.definitive);
    final List<Project> persisted = await store.discoverProjects(lesson);
    expect(persisted.first.id, definitive.id);
    expect(persisted.first.createdAt, definitive.createdAt);
    expect(persisted.first.kind, ProjectKind.definitive);
  });

  test(
    'active project rejects restoration without filesystem changes',
    () async {
      await definitive.sourceFile.writeAsString('keep active\n');
      activity.state = ProjectActivityState.active;

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<PidException>()),
      );

      expect(await definitive.sourceFile.readAsString(), 'keep active\n');
    },
  );

  test(
    'unknown activity rejects restoration without filesystem changes',
    () async {
      await definitive.sourceFile.writeAsString('keep unknown\n');
      activity.state = ProjectActivityState.unknown;

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<PidException>()),
      );

      expect(await definitive.sourceFile.readAsString(), 'keep unknown\n');
    },
  );

  test('staging failure preserves the existing sandbox', () async {
    store = ProjectStore(
      fixture.path,
      activityMonitor: activity,
      restoreFaultInjector: FakeRestoreFaultInjector(const <RestoreFaultPoint>{
        RestoreFaultPoint.staging,
      }),
    );
    await definitive.sourceFile.writeAsString('keep staging\n');

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(
        isA<RestoreException>().having(
          (RestoreException error) => error.sandboxUnchanged,
          'sandboxUnchanged',
          isTrue,
        ),
      ),
    );

    expect(await definitive.sourceFile.readAsString(), 'keep staging\n');
  });

  test('publication failure rolls the previous sandbox back', () async {
    store = ProjectStore(
      fixture.path,
      activityMonitor: activity,
      restoreFaultInjector: FakeRestoreFaultInjector(const <RestoreFaultPoint>{
        RestoreFaultPoint.publication,
      }),
    );
    await definitive.sourceFile.writeAsString('keep publication\n');

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(
        isA<RestoreException>().having(
          (RestoreException error) => error.sandboxUnchanged,
          'sandboxUnchanged',
          isTrue,
        ),
      ),
    );

    expect(await definitive.sourceFile.readAsString(), 'keep publication\n');
  });

  test('rollback failure reports the actual recovery problem', () async {
    store = ProjectStore(
      fixture.path,
      activityMonitor: activity,
      restoreFaultInjector: FakeRestoreFaultInjector(const <RestoreFaultPoint>{
        RestoreFaultPoint.publication,
        RestoreFaultPoint.rollback,
      }),
    );
    await definitive.sourceFile.writeAsString('needs recovery\n');

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(
        isA<RestoreException>()
            .having(
              (RestoreException error) => error.sandboxUnchanged,
              'sandboxUnchanged',
              isFalse,
            )
            .having(
              (RestoreException error) => error.toString(),
              'message',
              contains('recovery'),
            ),
      ),
    );
  });

  test('successful restoration regenerates VS Code configuration', () async {
    final RecordingVsCode recorder = RecordingVsCode();

    await store.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: (Project staged) async {
        await recorder.generateConfiguration(
          staged,
          const ToolStatus(
            codePath: r'C:\VS Code\bin\code.cmd',
            compilerPath: r'C:\D\dmd.exe',
            debuggerReady: true,
            missingExtensions: <String>[],
          ),
        );
      },
    );

    expect(recorder.configurationCount, 1);
    expect(
      await File(p.join(definitive.directory.path, '.vscode', 'launch.json'))
          .exists(),
      isTrue,
    );
  });

  test('successful restoration launches restored project in VS Code', () async {
    final PidController controller = controllerFor(store);
    controller.selectedProjectActivity = ProjectActivityState.inactive;

    await controller.restoreOriginalAndOpen();

    expect(vsCode.configurationCount, 1);
    expect(vsCode.launchCount, 1);
    expect(
      controller.status,
      'Lesson restored successfully.\nOpening in VS Code…',
    );
    expect(controller.selectedProjectActivity, ProjectActivityState.active);
  });

  test('GUIDED-04..09 Original open restores before launching', () async {
    final RecordingRestoreProjectStore recording = RecordingRestoreProjectStore(
      fixture.path,
      activityMonitor: activity,
      restoredProject: definitive,
    );
    final PidController controller = controllerFor(recording);
    controller.selectedProjectActivity = ProjectActivityState.inactive;
    addTearDown(controller.dispose);

    await controller.launchSelectedProject();

    expect(recording.restoreCalls, 1);
    expect(vsCode.configurationCount, 1);
    expect(vsCode.launchCount, 1);
    expect(controller.selectedProject, definitive);
  });

  test(
    'GUIDED-08 confirmed Active blocks Original open with exact error',
    () async {
      final PidController controller = controllerFor(store);
      controller.selectedProjectActivity = ProjectActivityState.active;
      addTearDown(controller.dispose);

      await controller.launchSelectedProject();

      expect(vsCode.launchCount, 0);
      expect(
        controller.error,
        'Original project is not available for editing in VS Code.',
      );
    },
  );

  test('failed restoration never launches VS Code', () async {
    activity.state = ProjectActivityState.active;
    final PidController controller = controllerFor(store);
    controller.selectedProjectActivity = ProjectActivityState.inactive;

    await controller.restoreOriginalAndOpen();

    expect(vsCode.launchCount, 0);
    expect(controller.restoreFailure, isNotNull);
  });

  test('progress state disables conflicting actions', () async {
    final BlockingProjectStore blocking = BlockingProjectStore(fixture.path);
    final PidController controller = controllerFor(blocking);
    controller.selectedProjectActivity = ProjectActivityState.inactive;

    final Future<void> restoration = controller.restoreOriginalAndOpen();
    await blocking.started.future;

    expect(controller.isRestoringOriginal, isTrue);
    expect(controller.busy, isTrue);
    expect(controller.canLaunch, isFalse);
    expect(controller.canRestoreOriginal, isFalse);
    expect(
      controller.restoreProgress,
      'Restoring original lesson…\nPlease wait.',
    );

    blocking.result.complete(definitive);
    await restoration;
  });

  test('success and failure messages match the restore contract', () async {
    final PidController success = controllerFor(store);
    success.selectedProjectActivity = ProjectActivityState.inactive;
    await success.restoreOriginalAndOpen();
    expect(
      success.status,
      'Lesson restored successfully.\nOpening in VS Code…',
    );

    activity.state = ProjectActivityState.unknown;
    final PidController failure = controllerFor(store);
    failure.selectedProjectActivity = ProjectActivityState.inactive;
    await failure.restoreOriginalAndOpen();
    expect(
      failure.restoreFailure,
      startsWith('Restore failed.\nYour sandbox is unchanged.\nDetails: '),
    );
  });

  test('repeated restoration remains safe', () async {
    final String authoritativeSource = await File(
      p.join(lesson.directory.path, 'src', 'app.d'),
    ).readAsString();
    await definitive.sourceFile.writeAsString('change one\n');
    final Project first = await store.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: (_) async {},
    );
    await first.sourceFile.writeAsString('change two\n');
    final Project second = await store.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: (_) async {},
    );

    expect(await second.sourceFile.readAsString(), authoritativeSource);
    expect(second.id, definitive.id);
    expect(second.kind, ProjectKind.definitive);
  });
}
