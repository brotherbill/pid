import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _Settings implements SettingsRepository {
  CustomLessonSort lessonSort = CustomLessonSort.name;
  CustomLessonSort projectSort = CustomLessonSort.name;

  @override
  Future<String> loadSelectedChapter() async => '01';

  @override
  Future<void> saveSelectedChapter(String chapter) async {}

  @override
  Future<CustomLessonSort> loadCustomLessonSort() async => lessonSort;

  @override
  Future<void> saveCustomLessonSort(CustomLessonSort sort) async {
    lessonSort = sort;
  }

  @override
  Future<CustomLessonSort> loadCustomProjectSort() async => projectSort;

  @override
  Future<void> saveCustomProjectSort(CustomLessonSort sort) async {
    projectSort = sort;
  }

  @override
  Future<bool> loadShowOriginalEditingReminder() async => true;

  @override
  Future<void> saveShowOriginalEditingReminder(bool show) async {}

  @override
  Future<PidTheme> loadPidTheme() async => PidTheme.sun;

  @override
  Future<void> savePidTheme(PidTheme theme) async {}
}

class _VsCode extends VsCodeIntegration {
  int launches = 0;
  final List<String> launchedProjectIds = <String>[];

  @override
  Future<ToolStatus> inspectTools() async => const ToolStatus(
    codePath: 'code.exe',
    compilerPath: 'dmd.exe',
    debuggerReady: true,
    missingExtensions: <String>[],
  );

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launches++;
    launchedProjectIds.add(project.id);
  }
}

class _Activity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
}

class _Controller extends PidController {
  _Controller(
    RepositoryFixture fixture,
    SettingsRepository settings,
    CustomLessonStore customLessons,
  ) : super(
        lessons: LessonRepository(fixture.path),
        settings: settings,
        projects: ProjectStore(fixture.path, activityMonitor: _Activity()),
        customLessons: customLessons,
        vsCode: _VsCode(),
      );

  @override
  Future<void> initialize() async {}
}

void main() {
  late RepositoryFixture fixture;
  late _Settings settings;
  late _Controller controller;
  late DateTime now;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    settings = _Settings();
    now = DateTime.utc(2030);
    controller = _Controller(
      fixture,
      settings,
      CustomLessonStore(fixture.path, clock: () => now),
    );
    controller.busy = false;
    controller.toolStatus = const ToolStatus(
      codePath: 'code.exe',
      compilerPath: 'dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test('creates, discovers, launches, and deletes custom work', () async {
    await controller.createCustomLesson('My Lesson', 'Original');
    expect(controller.selectedCustomLesson?.name, 'My Lesson');
    expect(controller.selectedCustomProject?.name, 'Original');
    expect(
      await File(
        p.join(
          controller.selectedCustomProject!.directory.path,
          '.vscode',
          'tasks.json',
        ),
      ).exists(),
      isFalse,
    );

    expect(
      await File(
        p.join(
          controller.selectedCustomProject!.directory.path,
          '.vscode',
          'launch.json',
        ),
      ).exists(),
      isFalse,
    );

    final Project selected = controller.selectedCustomProject!;
    await controller.launchSelectedProject();
    expect((controller.vsCode as _VsCode).launches, 1);
    expect(
      (await controller.customLessons.discoverLessons()).single.lastOpenedAt,
      now,
    );

    expect(await Directory(selected.directory.path).exists(), isTrue);
    await controller.deleteCustomLesson();
    expect(await controller.customLessons.discoverLessons(), isEmpty);
  });

  test(
    'custom variant copies selected project and preserves original',
    () async {
      await controller.createCustomLesson('Variants', 'Original');
      final Project original = controller.selectedCustomProject!;

      await controller.createVariant('Experiment');
      final Project experiment = controller.selectedCustomProject!;
      expect(experiment.name, 'A Experiment');
      expect(experiment.isOriginal, isFalse);
      expect(original.isOriginal, isTrue);

      await experiment.sourceFile.writeAsString('experiment edit\n');
      await controller.createVariant('Experiment2');
      expect(
        await controller.selectedCustomProject!.sourceFile.readAsString(),
        'experiment edit\n',
      );
      expect(await original.sourceFile.readAsString(), contains('Hello World'));
    },
  );

  test('canned lesson creates and opens selected named variant', () async {
    final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
    controller.changeTab(LessonTab.pidLessons);
    await controller.selectLesson(lesson);
    await controller.selectProject(controller.availableProjects.first);
    final Project original = controller.selectedProject!;
    await controller.createVariant('Experiment');
    final Project variant = controller.selectedProject!;

    expect(variant.name, 'A Experiment');
    expect(variant.isOriginal, isFalse);
    expect(original.isOriginal, isTrue);

    await controller.launchSelectedProject();
    expect((controller.vsCode as _VsCode).launchedProjectIds, <String>[
      variant.id,
    ]);
  });

  test('custom variant rename delete and original protection', () async {
    await controller.createCustomLesson('Variants', 'Original');
    final Project original = controller.selectedCustomProject!;
    await controller.createVariant('One');
    final Project one = controller.selectedCustomProject!;

    await controller.renameVariant('Renamed');
    expect(controller.selectedCustomProject?.id, one.id);
    expect(controller.selectedCustomProject?.name, 'A Renamed');

    await controller.deleteVariant();
    expect(controller.availableCustomProjects, hasLength(1));
    expect(controller.selectedCustomProject?.id, original.id);

    controller.selectCustomProject(original);
    await controller.renameVariant('Not Allowed');
    await controller.deleteVariant();
    expect(controller.error, isNotNull);
    expect(controller.availableCustomProjects, hasLength(1));
  });

  test('selected custom variant determines exact VS Code target', () async {
    await controller.createCustomLesson('Variants', 'Original');
    await controller.createVariant('Variant');
    final Project selected = controller.selectedCustomProject!;

    await controller.launchSelectedProject();

    expect((controller.vsCode as _VsCode).launchedProjectIds, <String>[
      selected.id,
    ]);
  });

  test('controller restores custom variants on restart', () async {
    await controller.createCustomLesson('Variants', 'Original');
    await controller.createVariant('Persistent');
    final Project persisted = controller.selectedCustomProject!;
    final PidController restarted = PidController(
      lessons: LessonRepository(fixture.path),
      settings: settings,
      projects: ProjectStore(fixture.path, activityMonitor: _Activity()),
      customLessons: controller.customLessons,
      vsCode: _VsCode(),
    );
    await restarted.initialize();
    await restarted.changeTab(LessonTab.myLessons);
    restarted.selectedCustomLesson = restarted.availableCustomLessons.single;
    await restarted.selectCustomLesson(restarted.selectedCustomLesson!);

    expect(
      restarted.availableCustomProjects.map((Project project) => project.name),
      contains('A Persistent'),
    );
    expect(
      restarted.availableCustomProjects
          .singleWhere((Project project) => project.id == persisted.id)
          .name,
      'A Persistent',
    );
  });

  test('custom lesson and project sorts persist independently', () async {
    await controller.createCustomLesson('Zulu', 'Beta');
    await controller.createCustomLesson('Alpha', 'Alpha');
    await controller.changeCustomLessonSort(CustomLessonSort.mostRecent);
    await controller.changeCustomProjectSort(CustomLessonSort.mostRecent);

    expect(settings.lessonSort, CustomLessonSort.mostRecent);
    expect(settings.projectSort, CustomLessonSort.mostRecent);
    expect(controller.customLessonSort, CustomLessonSort.mostRecent);
    expect(controller.customProjectSort, CustomLessonSort.mostRecent);
  });

  test(
    'file settings persist both custom sorts without losing chapter',
    () async {
      final FileSettingsRepository repository = FileSettingsRepository(
        File(p.join(fixture.path, 'settings.json')),
      );
      await repository.saveSelectedChapter('08');
      await repository.saveCustomLessonSort(CustomLessonSort.mostRecent);
      await repository.saveCustomProjectSort(CustomLessonSort.mostRecent);

      final FileSettingsRepository reopened = FileSettingsRepository(
        File(p.join(fixture.path, 'settings.json')),
      );
      expect(await reopened.loadSelectedChapter(), '08');
      expect(
        await reopened.loadCustomLessonSort(),
        CustomLessonSort.mostRecent,
      );
      expect(
        await reopened.loadCustomProjectSort(),
        CustomLessonSort.mostRecent,
      );
    },
  );

  test('My Lessons discovery is deferred until its tab is requested', () async {
    final CustomLessonStore store = CustomLessonStore(fixture.path);
    await store.createLesson('My Lesson', 'Program');
    settings.lessonSort = CustomLessonSort.mostRecent;
    settings.projectSort = CustomLessonSort.mostRecent;
    final PidController initialized = PidController(
      lessons: LessonRepository(fixture.path),
      settings: settings,
      projects: ProjectStore(fixture.path, activityMonitor: _Activity()),
      customLessons: store,
      vsCode: _VsCode(),
    );

    await initialized.initialize();

    expect(initialized.customLessonSort, CustomLessonSort.mostRecent);
    expect(initialized.customProjectSort, CustomLessonSort.mostRecent);
    expect(initialized.availableCustomLessons, isEmpty);

    await initialized.changeTab(LessonTab.myLessons);

    expect(initialized.selectedCustomLesson?.name, 'My Lesson');
    expect(initialized.selectedCustomProject?.name, 'Program');
  });

  testWidgets('My Lessons exposes two panes and protects Original actions', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final CustomLesson lesson = (await tester.runAsync(
      () => controller.customLessons.createLesson('My Lesson', 'Program'),
    ))!;
    controller.availableCustomLessons = <CustomLesson>[lesson];
    controller.selectedCustomLesson = lesson;
    controller.availableCustomProjects = lesson.projects;
    controller.selectedCustomProject = lesson.firstProject;
    controller.changeTab(LessonTab.myLessons);
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(find.text('My Lesson'), findsOneWidget);
    expect(find.text('Original'), findsOneWidget);
    expect(find.text('New Lesson'), findsOneWidget);
    expect(find.text('Delete Lesson'), findsOneWidget);
    expect(find.byTooltip('Rename Variant'), findsNothing);
    final Finder delete = find.byTooltip(
      'Delete Program Variant\nDelete Original',
    );
    expect(delete, findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(of: delete, matching: find.byType(IconButton)),
          )
          .onPressed,
      isNull,
    );
    expect(find.text('Save Project As...'), findsNothing);

    await tester.tap(find.text('Delete Lesson'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Custom Lesson?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(controller.customLessons.discoverLessons),
      hasLength(1),
    );

    final CustomLesson persisted = (await tester.runAsync(
      controller.customLessons.discoverLessons,
    ))!.single;
    expect(persisted.projects, hasLength(1));
  });

  testWidgets('MY-LEARNING-TERMINOLOGY labels tab and one count', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final CustomLesson lesson = (await tester.runAsync(
      () => controller.customLessons.createLesson('My Lesson', 'Program'),
    ))!;
    controller.availableCustomLessons = <CustomLesson>[lesson];
    controller.selectedCustomLesson = lesson;
    controller.availableCustomProjects = lesson.projects;
    controller.selectedCustomProject = lesson.firstProject;
    await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(find.text('My Learning'), findsOneWidget);
    expect(find.text('My Lessons'), findsNothing);
    expect(find.text('PiD Lessons'), findsOneWidget);
    expect(find.text('1 Custom Learning'), findsOneWidget);
    expect(find.text('1 Custom Lessons'), findsNothing);
    final OutlinedButton selected = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'My Learning'),
    );
    expect(
      selected.style?.backgroundColor?.resolve(<WidgetState>{}),
      isNotNull,
    );
  });

  testWidgets('MY-LEARNING-TERMINOLOGY renders zero count', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pump();

    expect(find.text('0 Custom Learning'), findsOneWidget);
    expect(find.text('0 Custom Lessons'), findsNothing);
  });

  testWidgets('MY-LEARNING-TERMINOLOGY renders multiple count', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final CustomLesson first = (await tester.runAsync(
      () => controller.customLessons.createLesson('First', 'Program'),
    ))!;
    await tester.runAsync(
      () => controller.customLessons.createLesson('Second', 'Program'),
    );
    controller.availableCustomLessons =
        await tester.runAsync(controller.customLessons.discoverLessons) ??
        <CustomLesson>[];
    await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
    controller.selectedCustomLesson = first;
    controller.availableCustomProjects = first.projects;
    controller.selectedCustomProject = first.firstProject;
    controller.notifyListeners();
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();

    expect(find.text('2 Custom Learning'), findsOneWidget);
    expect(find.text('2 Custom Lessons'), findsNothing);
    expect(controller.availableCustomLessons, hasLength(2));
  });

  testWidgets('MY-LEARNING-TERMINOLOGY activates the existing tab', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();

    expect(find.text('PiD Lessons'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, 'My Lessons'), findsNothing);
    await tester.tap(find.widgetWithText(OutlinedButton, 'My Learning'));
    await tester.pump();
    await tester.runAsync(() async {
      for (var attempt = 0; attempt < 1000 && controller.busy; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pump();

    expect(controller.tab, LessonTab.myLessons);
    expect(find.text('0 Custom Learning'), findsOneWidget);
  });

  testWidgets('R11 My Lessons highlights and exposes selected neighbors', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final CustomLesson lesson = (await tester.runAsync(
      () => controller.customLessons.createLesson('My Lesson', 'Original'),
    ))!;
    final List<Project> variants = <Project>[];
    for (int index = 1; index <= 12; index++) {
      variants.add(
        (await tester.runAsync(
          () => controller.customLessons.createVariant(
            index == 1 ? lesson.projects.single : variants.last,
            'Variant$index',
          ),
        ))!,
      );
    }
    controller.availableCustomLessons = <CustomLesson>[lesson];
    controller.selectedCustomLesson = lesson;
    controller.availableCustomProjects =
        await tester.runAsync(
          () => controller.customLessons.discoverProjects(lesson),
        ) ??
        <Project>[];
    controller.selectedCustomProject = controller.availableCustomProjects[6];
    controller.changeTab(LessonTab.myLessons);
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();

    final String selectedName = controller.selectedCustomProject!.displayName;
    final ListTile selectedTile = tester.widget<ListTile>(
      find.widgetWithText(ListTile, selectedName),
    );
    expect(selectedTile.selected, isTrue);
    expect(selectedTile.selectedTileColor, isNotNull);
    expect(selectedTile.selectedColor, isNotNull);
  });
}
