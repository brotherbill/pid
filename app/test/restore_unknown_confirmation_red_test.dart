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

class _ConfirmationController extends PidController {
  _ConfirmationController(RepositoryFixture fixture)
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
  }

  int restoreCalls = 0;
  final List<bool> unknownAuthorizations = <bool>[];

  @override
  Future<void> initialize() async {}

  @override
  Future<void> restoreOriginalAndOpen({bool allowUnknown = false}) async {
    restoreCalls++;
    unknownAuthorizations.add(allowUnknown);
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

  Future<Project> restoreUnknownAuthorized() =>
      (store as dynamic).restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
        allowUnknown: true,
      ) as Future<Project>;

  test(
    'CONFIRM-01 Active blocks without or with Unknown authorization',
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
      await expectLater(
        restoreUnknownAuthorized(),
        throwsA(isA<RestoreException>()),
      );
      expect(await original.sourceFile.readAsString(), 'active learner data\n');
    },
  );

  test('CONFIRM-02 Inactive uses the normal restoration path', () async {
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

  testWidgets('CONFIRM-03 Unknown presents explicit warning confirmation', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _ConfirmationController controller = _ConfirmationController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(find.text('Restore despite uncertain activity?'), findsOneWidget);
    expect(find.textContaining('cannot verify'), findsWidgets);
    expect(find.textContaining('discarded'), findsWidgets);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Restore Anyway & Open'), findsOneWidget);
  });

  testWidgets('CONFIRM-04 Cancel preserves Original and does not open', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    await tester.runAsync(
      () => original.sourceFile.writeAsString('keep unknown changes\n'),
    );
    final _ConfirmationController controller = _ConfirmationController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(controller.restoreCalls, 0);
    expect(
      await tester.runAsync(() => original.sourceFile.readAsString()),
      'keep unknown changes\n',
    );
  });

  testWidgets('CONFIRM-05 confirmation authorizes one Unknown attempt', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _ConfirmationController controller = _ConfirmationController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore Anyway & Open'));
    await tester.pumpAndSettle();

    expect(controller.unknownAuthorizations, <bool>[true]);
    expect(controller.selectedProjectActivity, ProjectActivityState.unknown);
  });

  test('CONFIRM-06 authorization never reclassifies Unknown', () async {
    await prepare();
    addTearDown(fixture.dispose);

    await restoreUnknownAuthorized();

    expect(store.latestActivityState, ProjectActivityState.unknown);
  });

  test('CONFIRM-07 confirmed Unknown restores canonical source', () async {
    await prepare();
    addTearDown(fixture.dispose);
    final String canonical = await File(
      p.join(lesson.directory.path, 'src', 'app.d'),
    ).readAsString();
    await original.sourceFile.writeAsString('discard this change\n');

    final Project restored = await restoreUnknownAuthorized();

    expect(await restored.sourceFile.readAsString(), canonical);
  });

  test('CONFIRM-08 failed confirmed restore is atomic', () async {
    await prepare(faults: _Fault());
    addTearDown(fixture.dispose);
    await original.sourceFile.writeAsString('preserve after failure\n');
    await File(p.join(original.directory.path, 'learner.txt'))
        .writeAsString('preserve learner file\n');

    await expectLater(
      restoreUnknownAuthorized(),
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

  test('CONFIRM-09 confirmation is not remembered', () async {
    await prepare(
      states: const <ProjectActivityState>[
        ProjectActivityState.unknown,
        ProjectActivityState.unknown,
      ],
    );
    addTearDown(fixture.dispose);

    await restoreUnknownAuthorized();
    await expectLater(
      store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      ),
      throwsA(isA<RestoreException>()),
    );
  });

  test(
    'CONFIRM-10 Active discovered before replacement cannot be overridden',
    () async {
      await prepare(
        states: const <ProjectActivityState>[
          ProjectActivityState.unknown,
          ProjectActivityState.active,
        ],
      );
      addTearDown(fixture.dispose);
      await original.sourceFile.writeAsString(
        'preserve active-at-publication\n',
      );

      await expectLater(
        restoreUnknownAuthorized(),
        throwsA(isA<RestoreException>()),
      );

      expect(
        await original.sourceFile.readAsString(),
        'preserve active-at-publication\n',
      );
    },
  );

  test('CONFIRM-11 existing Windows normal restoration is preserved', () async {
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

  testWidgets('CONFIRM-12 Cancel is the default focused choice', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(prepare);
    addTearDown(fixture.dispose);
    final _ConfirmationController controller = _ConfirmationController(fixture);
    addTearDown(controller.dispose);
    controller
      ..selectedLesson = lesson
      ..selectedProject = original
      ..availableProjects = <Project>[original]
      ..selectedProjectActivity = ProjectActivityState.unknown;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    final TextButton cancel = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Cancel'),
    );

    expect(cancel.autofocus, isTrue);
    expect(find.textContaining('activity remains uncertain'), findsOneWidget);
  });
}
