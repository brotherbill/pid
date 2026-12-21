import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _Activity implements ProjectActivityMonitor {
  _Activity(this.states);

  final List<ProjectActivityState> states;
  int calls = 0;

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    final int index = calls < states.length ? calls : states.length - 1;
    calls++;
    return states[index];
  }
}

class _Fault implements RestoreFaultInjector {
  @override
  void check(RestoreFaultPoint point) {
    if (point == RestoreFaultPoint.staging) {
      throw const FileSystemException('injected restore failure');
    }
  }
}

class _VsCode extends VsCodeIntegration {
  _VsCode({super.platform});

  int launches = 0;
  int configurations = 0;

  @override
  Future<ToolStatus> inspectTools() async => ToolStatus(
    codePath: platform == ToolPlatform.windows
        ? r'C:\code.cmd'
        : '/usr/bin/code',
    compilerPath: platform == ToolPlatform.windows
        ? r'C:\dmd.exe'
        : '/usr/bin/dmd',
    debuggerReady: true,
    missingExtensions: const <String>[],
    debuggerPath: platform == ToolPlatform.windows ? null : '/usr/bin/gdb',
    platform: platform,
  );

  @override
  Future<void> generateConfiguration(Project project, ToolStatus tools) async {
    configurations++;
  }

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launches++;
  }
}

class _RecordingController extends PidController {
  _RecordingController(RepositoryFixture fixture)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File(p.join(fixture.path, 'settings.json')),
        ),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: _VsCode(platform: ToolPlatform.linux),
      ) {
    busy = false;
    showOriginalEditingReminder = false;
  }

  int restoreCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> restoreOriginalAndOpen() async {
    restoreCalls++;
  }
}

class _PausingRefreshStore extends ProjectStore {
  _PausingRefreshStore(super.repositoryRoot, {required super.activityMonitor});

  final Completer<void> refreshStarted = Completer<void>();
  final Completer<void> resumeRefresh = Completer<void>();
  final List<String> restoredLessons = <String>[];

  @override
  Future<Project> restoreDefinitiveSandbox(
    Lesson lesson, {
    required Future<void> Function(Project) prepareStagedProject,
    Project? expectedOriginal,
  }) async {
    restoredLessons.add(lesson.id);
    refreshStarted.complete();
    await resumeRefresh.future;
    return super.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: prepareStagedProject,
      expectedOriginal: expectedOriginal,
    );
  }
}

class _RaceController extends PidController {
  _RaceController(RepositoryFixture fixture, ProjectStore store, _VsCode code)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File(p.join(fixture.path, 'settings.json')),
        ),
        projects: store,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: code,
      ) {
    showOriginalEditingReminder = false;
  }

  final Completer<void> launchFinished = Completer<void>();

  @override
  Future<void> initialize() async {}

  @override
  Future<void> launchSelectedProject() async {
    try {
      await super.launchSelectedProject();
    } finally {
      launchFinished.complete();
    }
  }

}

void main() {
  late RepositoryFixture fixture;
  late Lesson lesson;
  late Project original;
  late _Activity activity;
  late ProjectStore store;

  Future<void> prepare({
    List<ProjectActivityState> states = const <ProjectActivityState>[
      ProjectActivityState.unknown,
    ],
    RestoreFaultInjector? faults,
  }) async {
    fixture = await RepositoryFixture.create();
    lesson = await fixture.addLesson('c01_p001_a_unknown_restore');
    activity = _Activity(states);
    store = ProjectStore(
      fixture.path,
      activityMonitor: activity,
      restoreFaultInjector: faults,
    );
    original = await store.ensureDefinitiveSandbox(lesson);
  }

  testWidgets('selection change during refresh cannot restore another lesson', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _PausingRefreshStore pausingStore = _PausingRefreshStore(
      fixture.path,
      activityMonitor: _Activity(<ProjectActivityState>[ProjectActivityState.inactive]),
    );
    final _VsCode code = _VsCode(platform: ToolPlatform.linux);
    final _RaceController controller = _RaceController(fixture, pausingStore, code);
    addTearDown(controller.dispose);
    late Lesson otherLesson;
    late Project otherOriginal;
    late Map<String, String> before;
    await tester.runAsync(() async {
      otherLesson = await fixture.addLesson('c01_p002_a_other_lesson');
      otherOriginal = await pausingStore.ensureDefinitiveSandbox(otherLesson);
      await original.sourceFile.writeAsString('lesson A learner work\n');
      await otherOriginal.sourceFile.writeAsString('lesson B learner work\n');
      before = <String, String>{};
      await for (final FileSystemEntity entity in otherOriginal.directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          before[p.relative(entity.path, from: otherOriginal.directory.path)] =
              base64Encode(await entity.readAsBytes());
        }
      }
      await controller.selectLesson(otherLesson);
      await controller.selectLesson(lesson);
      await controller.selectProject(original);
      controller
        ..availableLessons = <Lesson>[lesson, otherLesson]
        ..selectedProjectActivity = ProjectActivityState.inactive;
    });
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Open in VS Code'));
    await tester.pump();
    expect(pausingStore.refreshStarted.isCompleted, isTrue);
    await tester.tap(find.widgetWithText(ListTile, otherLesson.displayName));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Original'));
    await tester.pumpAndSettle();
    expect(controller.selectedProject?.id, otherOriginal.id);

    await tester.runAsync(() async {
      pausingStore.resumeRefresh.complete();
      await controller.launchFinished.future;
    });
    await tester.pumpAndSettle();

    final Map<String, String> after = (await tester.runAsync(() async {
      final Map<String, String> files = <String, String>{};
      await for (final FileSystemEntity entity in otherOriginal.directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          files[p.relative(entity.path, from: otherOriginal.directory.path)] =
              base64Encode(await entity.readAsBytes());
        }
      }
      return files;
    }))!;
    expect(pausingStore.restoredLessons, isNot(contains(otherLesson.id)));
    expect(after, before);
    expect(
      await tester.runAsync(() => original.sourceFile.readAsString()),
      await tester.runAsync(
        () => File(p.join(lesson.directory.path, 'src', 'app.d')).readAsString(),
      ),
    );
  });

  test(
    'SILENT-01 Active blocks refresh',
    () async {
      await prepare(
        states: const <ProjectActivityState>[ProjectActivityState.active],
      );
      addTearDown(fixture.dispose);
      await original.sourceFile.writeAsString('active learner data\n');

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<RestoreException>()),
      );
      expect(await original.sourceFile.readAsString(), 'active learner data\n');
    },
  );

  test('SILENT-02 Inactive uses the transactional refresh path', () async {
    await prepare(
      states: const <ProjectActivityState>[ProjectActivityState.inactive],
    );
    addTearDown(fixture.dispose);
    final String canonical = await File(
      p.join(lesson.directory.path, 'src', 'app.d'),
    ).readAsString();
    await original.sourceFile.writeAsString('modified\n');

    final Project restored = await store.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: (_) async {},
    );

    expect(await restored.sourceFile.readAsString(), canonical);
    expect(activity.calls, 2);
  });

  testWidgets('SILENT-03 Unknown opens without a dialog', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _RecordingController controller = _RecordingController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.runAsync(
      () => original.sourceFile.writeAsString('different learner work\n'),
    );
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.restoreCalls, 1);
  });

  testWidgets('SILENT-04 Unknown request preserves Original and does not open', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    await tester.runAsync(
      () => original.sourceFile.writeAsString('keep unknown changes\n'),
    );
    final _RecordingController controller = _RecordingController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    expect(controller.restoreCalls, 1);
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      await tester.runAsync(() => original.sourceFile.readAsString()),
      'keep unknown changes\n',
    );
  });

  testWidgets('SILENT-05 every Open requests a fresh refresh', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _RecordingController controller = _RecordingController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.runAsync(
      () => original.sourceFile.writeAsString('different learner work\n'),
    );
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    controller.selectedProject = original;
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(controller.restoreCalls, 2);
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.selectedProjectActivity, ProjectActivityState.unknown);
  });

  test('SILENT-06 Unknown remains unknown and blocks refresh', () async {
    await prepare();
    addTearDown(fixture.dispose);
    await original.sourceFile.writeAsString('preserve unknown\n');

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(isA<RestoreException>()),
    );

    expect(store.latestActivityState, ProjectActivityState.unknown);
    expect(await original.sourceFile.readAsString(), 'preserve unknown\n');
  });

  test('SILENT-07 Unknown does not publish canonical source', () async {
    await prepare();
    addTearDown(fixture.dispose);
    await original.sourceFile.writeAsString('discard this change\n');

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(isA<RestoreException>()),
    );

    expect(await original.sourceFile.readAsString(), 'discard this change\n');
  });

  test('SILENT-08 failed refresh is atomic', () async {
    await prepare(
      states: const <ProjectActivityState>[
        ProjectActivityState.inactive,
        ProjectActivityState.inactive,
      ],
      faults: _Fault(),
    );
    addTearDown(fixture.dispose);
    await original.sourceFile.writeAsString('preserve after failure\n');
    await File(p.join(original.directory.path, 'learner.txt'))
        .writeAsString('preserve learner file\n');

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(isA<RestoreException>()),
    );

    expect(
      await original.sourceFile.readAsString(),
      'preserve after failure\n',
    );
    expect(
      await File(p.join(original.directory.path, 'learner.txt')).readAsString(),
      'preserve learner file\n',
    );
  });

  test('SILENT-09 repeated Unknown requests never refresh', () async {
    await prepare(
      states: const <ProjectActivityState>[
        ProjectActivityState.unknown,
        ProjectActivityState.unknown,
      ],
    );
    addTearDown(fixture.dispose);

    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(isA<RestoreException>()),
    );
    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(isA<RestoreException>()),
    );
  });

  test(
    'SILENT-10 Active discovered before replacement blocks publication',
    () async {
      await prepare(
        states: const <ProjectActivityState>[
          ProjectActivityState.inactive,
          ProjectActivityState.active,
        ],
      );
      addTearDown(fixture.dispose);
      await original.sourceFile.writeAsString(
        'preserve active-at-publication\n',
      );

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<RestoreException>()),
      );

      expect(
        await original.sourceFile.readAsString(),
        'preserve active-at-publication\n',
      );
    },
  );

  test('SILENT-11 existing Windows refresh and launch are preserved', () async {
    await prepare(
      states: const <ProjectActivityState>[ProjectActivityState.inactive],
    );
    addTearDown(fixture.dispose);
    final _VsCode windows = _VsCode(platform: ToolPlatform.windows);
    final PidController controller = PidController(
      lessons: LessonRepository(fixture.path),
      settings: FileSettingsRepository(
        File(p.join(fixture.path, 'settings.json')),
      ),
      projects: store,
      customLessons: CustomLessonStore(fixture.path),
      vsCode: windows,
    )..busy = false;
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.inactive
      ..toolStatus = await windows.inspectTools();
    await original.sourceFile.writeAsString('windows modified\n');

    await controller.restoreOriginalAndOpen();

    expect(windows.configurations, 1);
    expect(windows.launches, 1);
    expect(controller.restoreFailure, isNull);
  });

  testWidgets('SILENT-12 Open Original adds no warning dialog', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _RecordingController controller = _RecordingController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.runAsync(
      () => original.sourceFile.writeAsString('keep focused state\n'),
    );
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('activity remains uncertain'), findsNothing);
    expect(controller.restoreCalls, 1);
  });
}
