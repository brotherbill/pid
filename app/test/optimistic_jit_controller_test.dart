import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

class _Settings implements SettingsRepository {
  @override
  Future<String> loadSelectedChapter() async => '01';

  @override
  Future<void> saveSelectedChapter(String chapter) async {}

  @override
  Future<CustomLessonSort> loadCustomLessonSort() async =>
      CustomLessonSort.name;

  @override
  Future<void> saveCustomLessonSort(CustomLessonSort sort) async {}

  @override
  Future<CustomLessonSort> loadCustomProjectSort() async =>
      CustomLessonSort.name;

  @override
  Future<void> saveCustomProjectSort(CustomLessonSort sort) async {}

  @override
  Future<bool> loadShowOriginalEditingReminder() async => true;

  @override
  Future<void> saveShowOriginalEditingReminder(bool show) async {}

  @override
  Future<PidTheme> loadPidTheme() async => PidTheme.sun;

  @override
  Future<void> savePidTheme(PidTheme theme) async {}
}

class _CountingActivity {
  int calls = 0;
  Completer<void>? gate;

  Future<ProjectActivityState> inspect(Project project) async {
    calls++;
    final Completer<void>? pending = gate;
    if (pending != null) {
      await pending.future;
    }
    return ProjectActivityState.inactive;
  }
}

class _CountingStore extends ProjectStore {
  _CountingStore(super.repositoryRoot, this.activity)
    : super(activityMonitor: _Monitor(activity));

  final _CountingActivity activity;
  int ensureCalls = 0;
  int discoverCalls = 0;
  Completer<void>? ensureGate;
  Completer<void>? discoverGate;
  Completer<void>? discoveryComplete;

  @override
  Future<Project> ensureDefinitiveSandbox(Lesson lesson) async {
    ensureCalls++;
    final Completer<void>? pending = ensureGate;
    if (pending != null) {
      await pending.future;
    }
    return super.ensureDefinitiveSandbox(lesson);
  }

  @override
  Future<List<Project>> discoverProjects(Lesson lesson) async {
    discoverCalls++;
    final Completer<void>? pending = discoverGate;
    if (pending != null) {
      await pending.future;
    }
    final List<Project> projects = await super.discoverProjects(lesson);
    discoveryComplete?.complete();
    return projects;
  }
}

class _Monitor implements ProjectActivityMonitor {
  const _Monitor(this.activity);

  final _CountingActivity activity;

  @override
  Future<ProjectActivityState> inspect(Project project) =>
      activity.inspect(project);
}

class _CountingVsCode extends VsCodeIntegration {
  int inspectionCalls = 0;
  int configurationCalls = 0;
  int launchCalls = 0;
  Completer<void>? inspectionGate;

  @override
  Future<ToolStatus> inspectTools() async {
    inspectionCalls++;
    final Completer<void>? pending = inspectionGate;
    if (pending != null) {
      await pending.future;
    }
    return const ToolStatus(
      codePath: '/usr/bin/code',
      compilerPath: '/usr/bin/dmd',
      debuggerPath: '/usr/bin/gdb',
      debuggerReady: true,
      missingExtensions: <String>[],
      platform: ToolPlatform.linux,
    );
  }

  @override
  Future<void> generateConfiguration(Project project, ToolStatus tools) async {
    configurationCalls++;
  }

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launchCalls++;
    if (tools == null) {
      throw StateError('Expected controller to acquire tools just in time.');
    }
  }
}

class _TestController extends PidController {
  _TestController({
    required super.lessons,
    required super.settings,
    required super.projects,
    required super.customLessons,
    required super.vsCode,
  });

  bool initializeNormally = false;

  @override
  Future<void> initialize() async {
    if (initializeNormally) {
      await super.initialize();
    } else {
      showOriginalEditingReminder = false;
    }
  }
}

class _Harness {
  _Harness(this.fixture, this.activity, this.projects, this.vsCode)
    : controller = _TestController(
        lessons: LessonRepository(fixture.path),
        settings: _Settings(),
        projects: projects,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: vsCode,
      ) {
    controller.busy = false;
  }

  final RepositoryFixture fixture;
  final _CountingActivity activity;
  final _CountingStore projects;
  final _CountingVsCode vsCode;
  final _TestController controller;

  static Future<_Harness> create() async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    final _CountingActivity activity = _CountingActivity();
    return _Harness(
      fixture,
      activity,
      _CountingStore(fixture.path, activity),
      _CountingVsCode(),
    );
  }

  Future<void> dispose() async {
    controller.dispose();
    await fixture.dispose();
  }
}

void main() {
  late _Harness harness;
  late Lesson firstLesson;
  late Lesson secondLesson;

  setUp(() async {
    harness = await _Harness.create();
    firstLesson = await harness.fixture.addLesson('c01_p001_a_first_lesson');
    secondLesson = await harness.fixture.addLesson('c01_p002_a_second_lesson');
  });

  tearDown(() => harness.dispose());

  test(
    'startup and chapter selection avoid process and tool inspection',
    () async {
      harness.controller.initializeNormally = true;
      await harness.controller.initialize();

      expect(harness.activity.calls, 0);
      expect(harness.vsCode.inspectionCalls, 0);

      await harness.controller.changeChapter('01');

      expect(harness.activity.calls, 0);
      expect(harness.vsCode.inspectionCalls, 0);
    },
  );

  test(
    'project selection is immediate and does not inspect processes',
    () async {
      final Project project = await harness.projects.ensureDefinitiveSandbox(
        firstLesson,
      );
      harness.activity.gate = Completer<void>();

      final Future<void> selection = harness.controller.selectProject(project);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      final bool busyDuringSelection = harness.controller.busy;
      final int activityCalls = harness.activity.calls;
      harness.activity.gate!.complete();
      await selection;
      expect(harness.controller.selectedProject?.id, project.id);
      expect(busyDuringSelection, isFalse);
      expect(activityCalls, 0);
    },
  );

  test('slow activity inspection cannot delay lesson selection', () async {
    harness.activity.gate = Completer<void>();
    harness.projects.discoveryComplete = Completer<void>();

    final Future<void> selection = harness.controller.selectLesson(firstLesson);
    await harness.projects.discoveryComplete!.future;
    await Future<void>.delayed(Duration.zero);
    final bool busyDuringSelection = harness.controller.busy;
    final int activityCalls = harness.activity.calls;
    harness.activity.gate!.complete();
    await selection;
    expect(harness.controller.selectedLesson?.id, firstLesson.id);
    expect(activityCalls, 0);
    expect(busyDuringSelection, isFalse);
  });

  test(
    'repeated lesson selection reuses initialized project information',
    () async {
      await harness.controller.selectLesson(firstLesson);
      final int ensures = harness.projects.ensureCalls;
      final int discoveries = harness.projects.discoverCalls;

      await harness.controller.selectLesson(firstLesson);

      expect(harness.projects.ensureCalls, ensures);
      expect(harness.projects.discoverCalls, discoveries);
    },
  );

  test('a stale lesson load cannot replace a newer selection', () async {
    final Completer<void> firstLoad = Completer<void>();
    harness.projects.discoverGate = firstLoad;
    final Future<void> oldSelection = harness.controller.selectLesson(
      firstLesson,
    );
    await Future<void>.delayed(Duration.zero);

    harness.projects.discoverGate = null;
    await harness.controller.selectLesson(secondLesson);
    firstLoad.complete();
    await oldSelection;

    expect(harness.controller.selectedLesson?.id, secondLesson.id);
    expect(harness.controller.selectedProject, isNull);
  });

  test('Open in VS Code acquires and reuses tools just in time', () async {
    final Project original = await harness.projects.ensureDefinitiveSandbox(
      firstLesson,
    );
    final Project project = await harness.projects.createVariant(
      original,
      'OpenMe',
    );
    harness.controller
      ..selectedLesson = firstLesson
      ..selectedProject = project;

    expect(harness.controller.canLaunch, isTrue);
    expect(harness.vsCode.inspectionCalls, 0);

    await harness.controller.launchSelectedProject();
    await harness.controller.launchSelectedProject();

    expect(harness.vsCode.inspectionCalls, 1);
    expect(harness.vsCode.launchCalls, 2);
  });

  test('creating a custom variant does not inspect process activity', () async {
    final CustomLesson lesson = await harness.controller.customLessons
        .createLesson('My lesson', 'Original');
    harness.controller
      ..tab = LessonTab.myLessons
      ..availableCustomLessons = <CustomLesson>[lesson]
      ..selectedCustomLesson = lesson
      ..availableCustomProjects = lesson.projects
      ..selectedCustomProject = lesson.firstProject;

    await harness.controller.createVariant('Copy');

    expect(harness.activity.calls, 0);
    expect(harness.controller.error, isNull);
  });

  testWidgets('unknown cached activity permits a fresh silent refresh check', (
    WidgetTester tester,
  ) async {
    final Project project = (await tester.runAsync(
      () => harness.projects.ensureDefinitiveSandbox(firstLesson),
    ))!;
    harness.controller
      ..selectedLesson = firstLesson
      ..selectedProject = project
      ..selectedProjectActivity = ProjectActivityState.unknown;

    expect(harness.controller.canRestoreOriginal, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(controller: harness.controller, startupError: null),
      ),
    );

    final FilledButton restore = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Open in VS Code'),
    );
    expect(restore.onPressed, isNotNull);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(harness.activity.calls, 2);
    expect(harness.vsCode.inspectionCalls, 1);
    expect(harness.vsCode.launchCalls, 1);
  });

  test(
    'selection latency baseline is recorded for the representative fixture',
    () async {
      await harness.controller.selectLesson(firstLesson);
      final Project original = harness.controller.availableProjects.first;
      await harness.controller.selectProject(original);
      final Stopwatch stopwatch = Stopwatch()..start();
      for (int index = 0; index < 20; index++) {
        await harness.controller.selectProject(original);
      }
      stopwatch.stop();
      // The per-operation timing is diagnostic; correctness is counter-based.
      debugPrint('SELECTION_AFTER_US=${stopwatch.elapsedMicroseconds ~/ 20}');
    },
  );

  test(
    'Linux selection latency includes the real process scan baseline',
    () async {
      final PidController controller = PidController(
        lessons: LessonRepository(harness.fixture.path),
        settings: _Settings(),
        projects: ProjectStore(harness.fixture.path),
        customLessons: CustomLessonStore(harness.fixture.path),
        vsCode: _CountingVsCode(),
      );
      addTearDown(controller.dispose);
      controller.busy = false;
      await controller.selectLesson(firstLesson);
      final Project project = controller.availableProjects.first;
      await controller.selectProject(project);
      final Stopwatch stopwatch = Stopwatch()..start();
      for (int index = 0; index < 20; index++) {
        await controller.selectProject(project);
      }
      stopwatch.stop();
      debugPrint(
        'REAL_SELECTION_AFTER_US='
        '${stopwatch.elapsedMicroseconds ~/ 20}',
      );
    },
  );
}
