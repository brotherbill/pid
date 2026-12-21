import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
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

Finder tile(String label) => find.widgetWithText(ListTile, label);

class _Settings implements SettingsRepository {
  bool showOriginalEditingReminder = true;
  bool failReminderSave = false;
  int reminderSaveCalls = 0;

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
  Future<bool> loadShowOriginalEditingReminder() async =>
      showOriginalEditingReminder;

  @override
  Future<void> saveShowOriginalEditingReminder(bool show) async {
    reminderSaveCalls++;
    if (failReminderSave) {
      throw StateError('Preference write failed.');
    }
    showOriginalEditingReminder = show;
  }

  @override
  Future<PidTheme> loadPidTheme() async => PidTheme.sun;

  @override
  Future<void> savePidTheme(PidTheme theme) async {}
}

class _Activity implements ProjectActivityMonitor {
  ProjectActivityState state = ProjectActivityState.inactive;
  int calls = 0;

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    calls++;
    return state;
  }
}

class _Store extends ProjectStore {
  _Store(super.repositoryRoot, {required this.activity})
    : super(activityMonitor: activity);

  final _Activity activity;
  int restoreCalls = 0;

  @override
  Future<Project> restoreDefinitiveSandbox(
    Lesson lesson, {
    required Future<void> Function(Project) prepareStagedProject,
    Project? expectedOriginal,
  }) async {
    restoreCalls++;
    return super.restoreDefinitiveSandbox(
      lesson,
      prepareStagedProject: prepareStagedProject,
      expectedOriginal: expectedOriginal,
    );
  }
}

class _VsCode extends VsCodeIntegration {
  int launchCount = 0;
  Project? launched;

  @override
  Future<ToolStatus> inspectTools() async => const ToolStatus(
    codePath: '/usr/bin/code',
    compilerPath: '/usr/bin/dmd',
    debuggerPath: '/usr/bin/gdb',
    debuggerReady: true,
    missingExtensions: <String>[],
    platform: ToolPlatform.linux,
  );

  @override
  Future<void> generateConfiguration(Project project, ToolStatus tools) async {}

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launchCount++;
    launched = project;
  }
}

class _Controller extends PidController {
  _Controller(
    RepositoryFixture fixture,
    this.fastStore,
    this.recordingVsCode,
    this.memorySettings,
  )
    : super(
        lessons: LessonRepository(fixture.path),
        settings: memorySettings,
        projects: fastStore,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: recordingVsCode,
      ) {
    busy = false;
  }

  final _Store fastStore;
  final _VsCode recordingVsCode;
  final _Settings memorySettings;
  int launchCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> launchSelectedProject() async {
    launchCalls++;
    await super.launchSelectedProject();
  }
}

void main() {
  late RepositoryFixture fixture;
  late _Activity activity;
  late _Store store;
  late _VsCode vsCode;
  late _Settings settings;
  late _Controller controller;
  late Lesson lesson;
  late Project original;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    lesson = await fixture.addLesson('c01_p001_a_fast_open');
    activity = _Activity();
    store = _Store(fixture.path, activity: activity);
    original = await store.ensureDefinitiveSandbox(lesson);
    vsCode = _VsCode();
    settings = _Settings();
    controller = _Controller(fixture, store, vsCode, settings);
    controller
      ..availableLessons = <Lesson>[lesson]
      ..selectedLesson = lesson
      ..availableProjects = <Project>[original]
      ..selectedProject = original
      ..selectedProjectActivity = ProjectActivityState.inactive;
  });

  tearDown(() async {
    controller.dispose();
    await fixture.dispose();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> waitForLaunches(WidgetTester tester, int expected) async {
    await tester.pump();
    await tester.runAsync(() async {
      for (var attempt = 0;
          attempt < 100 && vsCode.launchCount < expected;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
  }

  test(
    'FAST-01 identical Original silently refreshes before launch',
    () async {
      await controller.launchSelectedProject();

      expect(store.restoreCalls, 1);
      expect(activity.calls, 2);
      expect(controller.launchCalls, 1);
      expect(controller.error, isNull);
      expect(vsCode.launchCount, 1);
      expect(vsCode.launched?.id, original.id);
    },
  );

  test(
    'FAST-02 generated sandbox artifacts are refreshed',
    () async {
      await Directory(p.join(original.directory.path, 'build')).create();
      await File(p.join(original.directory.path, 'build', 'app.exe'))
          .writeAsString('generated');
      await Directory(p.join(original.directory.path, '.vscode')).create();
      await File(p.join(original.directory.path, '.vscode', 'launch.json'))
          .writeAsString('{}');

      await controller.launchSelectedProject();

      expect(store.restoreCalls, 1);
      expect(activity.calls, 2);
      expect(controller.launchCalls, 1);
      expect(vsCode.launchCount, 1);
      expect(
        await File(p.join(original.directory.path, 'build', 'app.exe')).exists(),
        isFalse,
      );
    },
  );

  test('FAST-03 edited included file restores before launch', () async {
    await original.sourceFile.writeAsString('learner edit\n');

    await controller.launchSelectedProject();

    expect(store.restoreCalls, 1);
    expect(vsCode.launchCount, 1);
    expect(
      await original.sourceFile.readAsString(),
      await File(p.join(lesson.directory.path, 'src', 'app.d')).readAsString(),
    );
  });

  test('FAST-04 added, deleted, and renamed files are reconciled', () async {
    final File authoritativeAdded = File(
      p.join(lesson.directory.path, 'doc', 'new.md'),
    );
    await authoritativeAdded.parent.create();
    await authoritativeAdded.writeAsString('new');
    final File stale = File(p.join(original.directory.path, 'stale.txt'));
    await stale.writeAsString('stale');
    final File old = File(p.join(original.directory.path, 'src', 'old.d'));
    await old.writeAsString('old');
    await File(p.join(lesson.directory.path, 'src', 'renamed.d'))
        .writeAsString('old');

    await controller.launchSelectedProject();

    expect(
      await File(p.join(original.directory.path, 'doc', 'new.md'))
          .readAsString(),
      'new',
    );
    expect(await stale.exists(), isFalse);
    expect(await old.exists(), isFalse);
    expect(
      await File(p.join(original.directory.path, 'src', 'renamed.d'))
          .readAsString(),
      'old',
    );
  });

  test('FAST-05 active Original still blocks differing restoration', () async {
    await original.sourceFile.writeAsString('learner edit\n');
    activity.state = ProjectActivityState.active;

    await controller.launchSelectedProject();

    expect(store.restoreCalls, 1);
    expect(vsCode.launchCount, 0);
    expect(await original.sourceFile.readAsString(), 'learner edit\n');
  });

  test('FAST-06 unknown Original blocks refresh and launch', () async {
    await original.sourceFile.writeAsString('learner edit\n');
    activity.state = ProjectActivityState.unknown;
    controller.selectedProjectActivity = ProjectActivityState.unknown;

    await controller.launchSelectedProject();

    expect(store.restoreCalls, 1);
    expect(activity.calls, 1);
    expect(vsCode.launchCount, 0);
    expect(controller.restoreFailure, isNotNull);
    expect(await original.sourceFile.readAsString(), 'learner edit\n');
  });

  testWidgets('FAST-07 button uses silent Original refresh workflow', (
    WidgetTester tester,
  ) async {
    expect(await controller.optOutOfOriginalEditingReminder(), isTrue);
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    await pumpPage(tester);
    expect(controller.busy, isFalse);

    await tester.tap(find.text('Open in VS Code'));
    await waitForLaunches(tester, 1);

    expect(store.restoreCalls, 1);
    expect(activity.calls, 2);
    expect(controller.launchCalls, 1);
    expect(vsCode.launchCount, 1);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('REM-01 Original opening shows editing reminder first', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(find.text('Editing Original'), findsOneWidget);
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);
  });

  testWidgets('FAST-08 right-click and double-click share refresh workflow', (
    WidgetTester tester,
  ) async {
    expect(await controller.optOutOfOriginalEditingReminder(), isTrue);
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    await pumpPage(tester);

    await tester.tap(tile('Original'), buttons: kSecondaryMouseButton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in VS Code').last);
    await waitForLaunches(tester, 1);
    expect(store.restoreCalls, 1);
    expect(vsCode.launchCount, 1);

    await tester.tap(tile('Original'));
    await tester.tap(tile('Original'));
    await waitForLaunches(tester, 2);
    expect(store.restoreCalls, 2);
    expect(vsCode.launchCount, 2);
  });

  testWidgets('REM-02 dialog copy and controls start unchecked', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(find.text('Editing Original'), findsOneWidget);
    expect(find.text('Original is a temporary workspace.'), findsOneWidget);
    expect(
      find.text('You can freely edit, build, and debug Original.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'The next time you open Original, your changes will be discarded\n'
        'and the original lesson files restored.',
      ),
      findsOneWidget,
    );
    expect(
      find.text('To keep your changes, use New Program Variant.'),
      findsOneWidget,
    );
    expect(
      find.text("Got it. Don't show me this message again."),
      findsOneWidget,
    );
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Continue to VS Code'), findsOneWidget);
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);
  });

  testWidgets('REM-03 Cancel after checking changes no preference', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    await tester.tap(find.text("Got it. Don't show me this message again."));
    expect(settings.reminderSaveCalls, 0);
    expect(settings.showOriginalEditingReminder, isTrue);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(settings.reminderSaveCalls, 0);
    expect(settings.showOriginalEditingReminder, isTrue);
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);
  });

  testWidgets('REM-04 Escape cancels without saving or opening', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    await tester.tap(find.text("Got it. Don't show me this message again."));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.reminderSaveCalls, 0);
    expect(settings.showOriginalEditingReminder, isTrue);
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);
  });

  testWidgets('REM-05 dismissing the dialog cancels without saving', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.reminderSaveCalls, 0);
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);
  });

  testWidgets('REM-06 unchecked Continue opens without saving opt-out', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue to VS Code'));
    await waitForLaunches(tester, 1);

    expect(settings.reminderSaveCalls, 0);
    expect(settings.showOriginalEditingReminder, isTrue);
    expect(store.restoreCalls, 1);
    expect(controller.launchCalls, 1);
    expect(vsCode.launchCount, 1);

    controller
      ..selectedProjectActivity = ProjectActivityState.inactive
      ..notifyListeners();
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    expect(find.text('Editing Original'), findsOneWidget);
    expect(settings.reminderSaveCalls, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('REM-07 checked Continue persists opt-out before opening', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Got it. Don't show me this message again."));
    expect(settings.reminderSaveCalls, 0);
    expect(controller.showOriginalEditingReminder, isTrue);
    await tester.tap(find.text('Continue to VS Code'));
    await waitForLaunches(tester, 1);

    expect(settings.reminderSaveCalls, 1);
    expect(settings.showOriginalEditingReminder, isFalse);
    expect(controller.showOriginalEditingReminder, isFalse);
    expect(store.restoreCalls, 1);
    expect(controller.launchCalls, 1);
    expect(vsCode.launchCount, 1);
  });

  testWidgets('REM-08 failed opt-out save reports failure and does not open', (
    WidgetTester tester,
  ) async {
    settings.failReminderSave = true;
    await pumpPage(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Got it. Don't show me this message again."));
    await tester.tap(find.text('Continue to VS Code'));
    await tester.pumpAndSettle();

    expect(settings.reminderSaveCalls, 1);
    expect(settings.showOriginalEditingReminder, isTrue);
    expect(controller.showOriginalEditingReminder, isTrue);
    expect(controller.error, contains('Preference write failed.'));
    expect(store.restoreCalls, 0);
    expect(controller.launchCalls, 0);
    expect(vsCode.launchCount, 0);
  });

  testWidgets('REM-10 reminder applies to each curated Original', (
    WidgetTester tester,
  ) async {
    final Lesson secondLesson = (await tester.runAsync(
      () => fixture.addLesson('c01_p002_a_second_fast_open'),
    ))!;
    final Project secondOriginal = (await tester.runAsync(
      () => store.ensureDefinitiveSandbox(secondLesson),
    ))!;
    await pumpPage(tester);

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    expect(find.text('Editing Original'), findsOneWidget);

    controller
      ..availableLessons = <Lesson>[lesson, secondLesson]
      ..availableProjects = <Project>[secondOriginal]
      ..selectedLesson = secondLesson
      ..selectedProject = secondOriginal
      ..selectedProjectActivity = ProjectActivityState.inactive
      ..notifyListeners();

    await tester.tap(find.text('Continue to VS Code'));
    await tester.pumpAndSettle();
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(find.text('Editing Original'), findsOneWidget);
    expect(settings.reminderSaveCalls, 0);
    expect(store.restoreCalls, 0);
    expect(vsCode.launchCount, 0);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('REM-11 variants and My Lessons do not show the reminder', (
    WidgetTester tester,
  ) async {
    final Project variant = (await tester.runAsync(
      () => store.createVariant(original, 'experiment'),
    ))!;
    controller
      ..availableProjects = <Project>[original, variant]
      ..selectedProject = variant
      ..selectedProjectActivity = ProjectActivityState.inactive;
    await pumpPage(tester);

    await tester.tap(find.text('Open in VS Code'));
    await waitForLaunches(tester, 1);
    expect(find.byType(AlertDialog), findsNothing);

    final CustomLesson custom = (await tester.runAsync(
      () => controller.customLessons.createLesson('my_lesson', 'My project'),
    ))!;
    controller
      ..tab = LessonTab.myLessons
      ..availableCustomLessons = <CustomLesson>[custom]
      ..availableCustomProjects = custom.projects
      ..selectedCustomLesson = custom
      ..selectedCustomProject = custom.firstProject
      ..selectedCustomProjectActivity = ProjectActivityState.inactive
      ..busy = false
      ..notifyListeners();

    await tester.tap(find.text('Open in VS Code'));
    await waitForLaunches(tester, 2);
    expect(find.byType(AlertDialog), findsNothing);
    expect(settings.reminderSaveCalls, 0);
  });

  testWidgets('REM-12 opted-out Original keeps the fast refresh path', (
    WidgetTester tester,
  ) async {
    expect(await controller.optOutOfOriginalEditingReminder(), isTrue);
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    await pumpPage(tester);

    await tester.tap(find.text('Open in VS Code'));
    await waitForLaunches(tester, 1);

    expect(find.byType(AlertDialog), findsNothing);
    expect(store.restoreCalls, 1);
    expect(activity.calls, 2);
    expect(controller.launchCalls, 1);
    expect(vsCode.launchCount, 1);
  });
}
