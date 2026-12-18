import 'dart:io';
import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _VsCode extends VsCodeIntegration {
  int launchCount = 0;
  final List<String> launchedProjectIds = <String>[];

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launchCount++;
    launchedProjectIds.add(project.id);
  }
}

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
}

class _ProjectSelectionController extends PidController {
  _ProjectSelectionController(RepositoryFixture fixture, this.testVsCode)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: _Settings(),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: testVsCode,
      );

  final _VsCode testVsCode;
  int selectionCount = 0;
  final Map<String, Completer<void>> lessonLoads = <String, Completer<void>>{};
  final Map<String, Completer<void>> projectLoads = <String, Completer<void>>{};
  int lessonSelectionGeneration = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> selectLesson(Lesson lesson) async {
    final int generation = ++lessonSelectionGeneration;
    selectedLesson = lesson;
    selectedProject = null;
    availableProjects = <Project>[];
    busy = true;
    notifyListeners();
    final Completer<void>? load = lessonLoads[lesson.id];
    if (load != null) {
      await load.future;
    }
    if (selectedLesson?.id != lesson.id) {
      return;
    }
    final Project project = Project(
      id: 'project-for-${lesson.id}',
      name: 'project for ${lesson.displayName}',
      originLessonId: lesson.id,
      createdAt: DateTime(2026),
      kind: ProjectKind.definitive,
      directory: lesson.directory,
    );
    availableProjects = <Project>[project];
    selectedProject = project;
    if (generation == lessonSelectionGeneration) {
      busy = false;
      notifyListeners();
    }
  }

  @override
  Future<void> selectProject(Project project) async {
    selectionCount++;
    selectedProject = project;
    selectedProjectActivity = ProjectActivityState.unknown;
    busy = true;
    notifyListeners();
    final Completer<void>? load = projectLoads[project.id];
    if (load != null) {
      await load.future;
    }
    busy = false;
    notifyListeners();
  }

  @override
  Future<void> navigateToProject(Project project) => selectProject(project);
}

void main() {
  late RepositoryFixture fixture;
  late _ProjectSelectionController controller;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    controller = _ProjectSelectionController(fixture, _VsCode());
    controller.busy = false;
  });

  tearDown(() async {
    await fixture.dispose();
  });

  List<Project> projects(int count) {
    return List<Project>.generate(
      count,
      (int index) => Project(
        id: 'project-${index + 1}',
        name: 'project ${index + 1}',
        originLessonId: 'lesson',
        createdAt: DateTime(2026),
        kind: index == 0 ? ProjectKind.definitive : ProjectKind.saved,
        directory: Directory(fixture.path),
      ),
    );
  }

  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(1280, 720),
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = scale;
    tester.view.physicalSize = size * scale;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();
  }

  Finder tile(String name) => find.widgetWithText(ListTile, name);

  Rect listRect(WidgetTester tester, String name) => tester.getRect(
    find.ancestor(of: tile(name), matching: find.byType(ListView)),
  );

  void expectFullyVisible(WidgetTester tester, String name) {
    final Rect item = tester.getRect(tile(name));
    final Rect viewport = listRect(tester, name);
    expect(item.top, greaterThanOrEqualTo(viewport.top - 0.01));
    expect(item.bottom, lessThanOrEqualTo(viewport.bottom + 0.01));
  }

  void expectVariantHighlight(WidgetTester tester, String name) {
    final ListTile tileWidget = tester.widget<ListTile>(tile(name));
    expect(tileWidget.selected, isTrue);
    expect(
      tileWidget.selectedTileColor,
      Theme.of(tester.element(tile(name))).colorScheme.secondaryContainer,
    );
    expect(
      tileWidget.selectedColor,
      Theme.of(tester.element(tile(name))).colorScheme.onSecondaryContainer,
    );
  }

  Future<void> jumpTo(WidgetTester tester, double offset) async {
    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    scrollable.position.jumpTo(offset);
    await tester.pump();
  }

  List<Lesson> lessons(int count) {
    return List<Lesson>.generate(
      count,
      (int index) => Lesson(
        id: 'lesson-${index + 1}',
        chapter: '01',
        page: index + 1,
        projectLetter: 'a',
        title: 'lesson_${index + 1}',
        directory: Directory(fixture.path),
      ),
    );
  }

  void makeReadyToLaunch() {
    controller.toolStatus = const ToolStatus(
      codePath: 'code.exe',
      compilerPath: 'dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );
  }

  Rect waitPanelRect(WidgetTester tester) =>
      tester.getRect(find.byKey(const Key('lesson-selection-wait-panel')));

  void expectWaitNear(WidgetTester tester, Offset click, Size bounds) {
    final Rect panel = waitPanelRect(tester);
    final Rect content = tester.getRect(
      find
          .ancestor(
            of: find.byKey(const Key('lesson-selection-wait-panel')),
            matching: find.byType(Stack),
          )
          .last,
    );
    final Offset expected = Offset(
      (click.dx - content.left + 12).clamp(0, content.width - panel.width),
      (click.dy - content.top + 12).clamp(0, content.height - panel.height),
    );
    expect(
      panel.left - content.left,
      moreOrLessEquals(expected.dx, epsilon: 1),
    );
    expect(panel.top - content.top, moreOrLessEquals(expected.dy, epsilon: 1));
    expect(panel.left, greaterThanOrEqualTo(content.left));
    expect(panel.top, greaterThanOrEqualTo(content.top));
    expect(panel.right, lessThanOrEqualTo(content.right));
    expect(panel.bottom, lessThanOrEqualTo(content.bottom));
    expect(bounds.width, greaterThan(panel.width));
    expect(bounds.height, greaterThan(panel.height));
  }

  testWidgets('lesson Busy indicator follows the original click position', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    await controller.selectLesson(controller.selectedLesson!);
    final Completer<void> load = Completer<void>();
    controller.lessonLoads['lesson-2'] = load;
    await pumpPage(tester);

    final Rect row = tester.getRect(find.widgetWithText(ListTile, 'lesson 2'));
    final Offset click = row.center;
    await tester.tapAt(click);
    await tester.pump();

    expect(find.byKey(const Key('lesson-selection-wait')), findsOneWidget);
    expect(
      find.byKey(const Key('lesson-selection-wait-panel')),
      findsOneWidget,
    );
    expectWaitNear(tester, click, tester.view.physicalSize);

    final TestGesture mouse = await tester.createGesture(
      kind: PointerDeviceKind.mouse,
    );
    await mouse.addPointer(location: click);
    await mouse.moveTo(click + const Offset(300, 200));
    await tester.pump();
    expectWaitNear(tester, click, tester.view.physicalSize);

    final Finder panelIgnorePointers = find.ancestor(
      of: find.byKey(const Key('lesson-selection-wait-panel')),
      matching: find.byType(IgnorePointer),
    );
    expect(panelIgnorePointers, findsWidgets);
    expect(
      panelIgnorePointers.evaluate().any(
        (Element element) => (element.widget as IgnorePointer).ignoring,
      ),
      isTrue,
    );

    load.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
  });

  for (final (String edge, Offset Function(Rect) point, bool projectList)
      in <(String, Offset Function(Rect), bool)>[
        ('top-left', (Rect rect) => rect.topLeft + const Offset(1, 1), false),
        (
          'bottom-left',
          (Rect rect) => rect.bottomLeft + const Offset(1, -1),
          false,
        ),
        ('top-right', (Rect rect) => rect.topRight + const Offset(-1, 1), true),
        (
          'bottom-right',
          (Rect rect) => rect.bottomRight + const Offset(-1, -1),
          true,
        ),
      ]) {
    testWidgets('Busy indicator clamps at $edge click', (
      WidgetTester tester,
    ) async {
      controller.availableLessons = lessons(12);
      controller.selectedLesson = controller.availableLessons.first;
      await controller.selectLesson(controller.selectedLesson!);
      controller.availableProjects = projects(12);
      controller.selectedProject = controller.availableProjects.first;
      await pumpPage(tester);

      if (projectList) {
        final Completer<void> load = Completer<void>();
        final Project target = edge.startsWith('top')
            ? controller.availableProjects.first
            : controller.availableProjects.last;
        controller.projectLoads[target.id] = load;
        if (!edge.startsWith('top')) {
          final ScrollableState scrollable = tester.state<ScrollableState>(
            find.ancestor(
              of: tile('project 1'),
              matching: find.byType(Scrollable),
            ),
          );
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
          await tester.pump();
        }
        final Offset click = point(tester.getRect(tile(target.name)));
        await tester.tapAt(click);
        await tester.pump();
        expectWaitNear(tester, click, tester.view.physicalSize);
        load.complete();
      } else {
        final Completer<void> load = Completer<void>();
        final Lesson target = edge.startsWith('top')
            ? controller.availableLessons.first
            : controller.availableLessons.last;
        controller.lessonLoads[target.id] = load;
        if (!edge.startsWith('top')) {
          final ScrollableState scrollable = tester.state<ScrollableState>(
            find.ancestor(
              of: find.widgetWithText(ListTile, 'lesson 1'),
              matching: find.byType(Scrollable),
            ),
          );
          scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
          await tester.pump();
        }
        final Offset click = point(
          tester.getRect(find.widgetWithText(ListTile, target.displayName)),
        );
        await tester.tapAt(click);
        await tester.pump();
        expectWaitNear(tester, click, tester.view.physicalSize);
        load.complete();
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
    });
  }

  testWidgets('anchored Busy indicator reclamps after window resize', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(3);
    controller.selectedProject = controller.availableProjects.first;
    final Completer<void> load = Completer<void>();
    controller.projectLoads['project-3'] = load;
    await pumpPage(tester, size: const Size(1500, 900));

    final Offset click =
        tester.getRect(tile('project 3')).bottomRight - const Offset(1, 1);
    await tester.tapAt(click);
    await tester.pump();
    expectWaitNear(tester, click, tester.view.physicalSize);

    tester.view.physicalSize = const Size(1280, 720);
    await tester.pump();
    final Rect panel = waitPanelRect(tester);
    final Rect content = tester.getRect(
      find
          .ancestor(
            of: find.byKey(const Key('lesson-selection-wait-panel')),
            matching: find.byType(Stack),
          )
          .last,
    );
    expect(panel.right, lessThanOrEqualTo(content.right));
    expect(panel.bottom, lessThanOrEqualTo(content.bottom));
    expect(find.byKey(const Key('lesson-selection-wait')), findsOneWidget);

    load.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('non-mouse Busy uses the single fallback indicator', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    await controller.selectLesson(controller.selectedLesson!);
    final Completer<void> load = Completer<void>();
    controller.lessonLoads['lesson-2'] = load;
    await pumpPage(tester);

    final Future<void> selection = controller.selectLesson(
      controller.availableLessons[1],
    );
    await tester.pump();

    expect(find.byKey(const Key('lesson-selection-wait')), findsOneWidget);
    expect(find.byKey(const Key('lesson-selection-wait-panel')), findsNothing);
    load.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
    await selection;
  });

  testWidgets('lesson list is mouse-only with no tab or navigation handling', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(4);
    controller.selectedLesson = controller.availableLessons[1];
    await controller.selectLesson(controller.selectedLesson!);
    controller.availableProjects = projects(3);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);

    final Finder lessonCard = find.ancestor(
      of: find.text('4 Lessons in Chapter 01'),
      matching: find.byType(Card),
    );
    final Finder projectCard = find.ancestor(
      of: find.text('Projects for lesson 2'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: lessonCard, matching: find.byType(ExcludeFocus)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: projectCard, matching: find.byType(ExcludeFocus)),
      findsOneWidget,
    );

    for (final LogicalKeyboardKey key in <LogicalKeyboardKey>[
      LogicalKeyboardKey.tab,
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.home,
      LogicalKeyboardKey.end,
      LogicalKeyboardKey.pageUp,
      LogicalKeyboardKey.pageDown,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
    }

    expect(controller.selectedLesson?.id, 'lesson-2');
    expect(controller.selectedProject?.id, 'project-1');
  });

  testWidgets('mouse selection remains highlighted in both lists', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(3);
    controller.selectedLesson = controller.availableLessons.first;
    await controller.selectLesson(controller.selectedLesson!);
    controller.availableProjects = projects(3);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);

    await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, 'lesson 2'))
          .selected,
      isTrue,
    );

    controller.availableProjects = projects(3);
    controller.selectedProject = controller.availableProjects.first;
    controller.notifyListeners();
    await tester.pump();
    await tester.tap(tile('project 3'));
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(tile('project 3')).selected, isTrue);
    expect(controller.selectedLesson?.id, 'lesson-2');
    expect(controller.selectedProject?.id, 'project-3');
  });

  testWidgets('canned lesson right pane shows Original and variant actions', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(1);
    controller.selectedLesson = controller.availableLessons.single;
    controller.availableProjects = <Project>[
      Project(
        id: 'original',
        name: 'Original',
        originLessonId: controller.selectedLesson!.id,
        createdAt: DateTime(2026),
        kind: ProjectKind.definitive,
        directory: Directory(fixture.path),
        isOriginal: true,
      ),
      Project(
        id: 'variant',
        name: 'Experiment',
        originLessonId: controller.selectedLesson!.id,
        createdAt: DateTime(2026, 1, 2),
        kind: ProjectKind.saved,
        directory: Directory(fixture.path),
        isOriginal: false,
      ),
    ];
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);

    expect(find.text('Original'), findsOneWidget);
    expect(find.text('Experiment'), findsOneWidget);
    expect(find.byTooltip('New Variant'), findsOneWidget);
    expect(find.byTooltip('Rename Variant'), findsOneWidget);
    expect(find.byTooltip('Delete Variant'), findsOneWidget);
  });

  testWidgets('mouse selection retains Busy indicator and button launch', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    makeReadyToLaunch();
    await controller.selectLesson(controller.selectedLesson!);
    final Completer<void> load = Completer<void>();
    controller.lessonLoads['lesson-2'] = load;
    await pumpPage(tester);

    await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
    await tester.pump();
    expect(controller.busy, isTrue);
    expect(find.byKey(const Key('lesson-selection-wait')), findsOneWidget);

    load.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
    await tester.tap(find.widgetWithText(FilledButton, 'Open in VS Code'));
    await tester.pumpAndSettle();

    expect(controller.testVsCode.launchedProjectIds, <String>[
      'project-for-lesson-2',
    ]);
  });

  testWidgets(
    'Busy lesson navigation shows wait and drops all keyboard input',
    (WidgetTester tester) async {
      controller.availableLessons = lessons(4);
      controller.selectedLesson = controller.availableLessons.first;
      makeReadyToLaunch();
      await controller.selectLesson(controller.selectedLesson!);
      final Completer<void> load = Completer<void>();
      controller.lessonLoads['lesson-2'] = load;
      await pumpPage(tester);
      await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
      await tester.pump();

      expect(controller.busy, isTrue);
      expect(controller.selectedLesson?.id, 'lesson-2');
      expect(controller.selectedProject, isNull);
      expect(find.byKey(const Key('lesson-selection-wait')), findsOneWidget);

      for (final LogicalKeyboardKey key in <LogicalKeyboardKey>[
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.home,
        LogicalKeyboardKey.end,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.arrowDown,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(controller.selectedLesson?.id, 'lesson-2');
        expect(controller.testVsCode.launchCount, 0);
      }

      load.complete();
      await tester.pumpAndSettle();
      expect(controller.busy, isFalse);
      expect(controller.selectedLesson?.id, 'lesson-2');
      expect(controller.selectedProject?.originLessonId, 'lesson-2');
      expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
    },
  );

  testWidgets('stale lesson completion cannot rollback the current selection', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(3);
    controller.selectedLesson = controller.availableLessons.first;
    await controller.selectLesson(controller.selectedLesson!);
    final Completer<void> secondLoad = Completer<void>();
    final Completer<void> thirdLoad = Completer<void>();
    controller.lessonLoads['lesson-2'] = secondLoad;
    controller.lessonLoads['lesson-3'] = thirdLoad;
    await pumpPage(tester);
    await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
    await tester.pump();
    final Future<void> thirdSelection = controller.selectLesson(
      controller.availableLessons[2],
    );
    await tester.pump();
    secondLoad.complete();
    await tester.pump();

    expect(controller.selectedLesson?.id, 'lesson-3');
    expect(controller.selectedProject, isNull);
    expect(controller.busy, isTrue);
    expect(find.byKey(const Key('lesson-selection-wait')), findsOneWidget);

    thirdLoad.complete();
    await tester.pumpAndSettle();
    expect(controller.busy, isFalse);
    expect(controller.selectedLesson?.id, 'lesson-3');
    expect(controller.selectedProject?.originLessonId, 'lesson-3');
    expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
    await thirdSelection;
  });

  testWidgets('mouse and double-click selection remain non-launching', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    await tester.tap(find.widgetWithText(ListTile, 'lesson 1'));
    await tester.pump();
    expect(controller.selectedLesson?.id, 'lesson-1');
    await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
    await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
    await tester.pumpAndSettle();

    expect(controller.selectedLesson?.id, 'lesson-2');
    expect(controller.testVsCode.launchCount, 0);
  });

  testWidgets('project index is right-aligned immediately before its icon', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(100);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);

    final Finder item = tile('project 1');
    final Finder index = find.descendant(of: item, matching: find.text('1'));
    final Finder icon = find.descendant(
      of: item,
      matching: find.byIcon(Icons.inventory_2),
    );
    expect(index, findsOneWidget);
    expect(icon, findsOneWidget);
    final Text text = tester.widget<Text>(index);
    expect(text.textAlign, TextAlign.right);
    expect(text.style?.fontSize, 24);
    expect(tester.getRect(index).right, lessThan(tester.getRect(icon).left));
    expect(
      tester.getRect(icon).left - tester.getRect(index).right,
      lessThan(16),
    );
  });

  testWidgets('project 100 index remains unclipped', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(100);
    controller.selectedProject = controller.availableProjects.last;
    await pumpPage(tester);
    expect(tile('project 100'), findsOneWidget);
    expect(find.text('100'), findsOneWidget);
  });

  testWidgets('empty and single project lists select safely', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    expect(find.byType(ListView), findsNothing);

    controller.availableProjects = projects(1);
    controller.selectedProject = controller.availableProjects.single;
    controller.notifyListeners();
    await tester.pump();
    expect(tile('project 1'), findsOneWidget);
    expectFullyVisible(tester, 'project 1');
  });

  testWidgets('selection guarantees visible item and successor at boundaries', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(12);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);

    for (final int selectedIndex in <int>[0, 10, 11, 4, 8]) {
      controller.selectedProject = controller.availableProjects[selectedIndex];
      controller.notifyListeners();
      await tester.pumpAndSettle();
      expectFullyVisible(tester, 'project ${selectedIndex + 1}');
      if (selectedIndex + 1 < controller.availableProjects.length) {
        expectFullyVisible(tester, 'project ${selectedIndex + 2}');
      }
    }
  });

  testWidgets('R1-R6 middle variant highlights and shows both neighbors', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(20);
    controller.selectedProject = controller.availableProjects[10];
    await pumpPage(tester);
    await tester.pumpAndSettle();

    expectVariantHighlight(tester, 'project 11');
    expectFullyVisible(tester, 'project 10');
    expectFullyVisible(tester, 'project 11');
    expectFullyVisible(tester, 'project 12');

    controller.selectedProject = controller.availableProjects.first;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expectFullyVisible(tester, 'project 1');
    expectFullyVisible(tester, 'project 2');

    controller.selectedProject = controller.availableProjects.last;
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expectFullyVisible(tester, 'project 19');
    expectFullyVisible(tester, 'project 20');
  });

  testWidgets('R7-R8 boundary selection is fully visible and clamped', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(30);
    controller.selectedProject = controller.availableProjects[14];
    await pumpPage(tester, size: const Size(1280, 720));
    await tester.pumpAndSettle();

    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.descendant(
        of: find.ancestor(of: tile('project 15'), matching: find.byType(Card)),
        matching: find.byType(Scrollable),
      ),
    );
    controller.selectedProject = controller.availableProjects[25];
    controller.notifyListeners();
    await tester.pumpAndSettle();
    expectFullyVisible(tester, 'project 25');
    expectFullyVisible(tester, 'project 26');
    expectFullyVisible(tester, 'project 27');
    expect(
      scrollable.position.pixels,
      lessThanOrEqualTo(scrollable.position.maxScrollExtent),
    );
  });

  testWidgets('R9 return from VS Code keeps highlighted neighbors visible', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(20);
    controller.selectedProject = controller.availableProjects[12];
    await pumpPage(tester);
    await tester.pumpAndSettle();
    final double offset = tester
        .state<ScrollableState>(find.byType(Scrollable).last)
        .position
        .pixels;

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    controller.notifyListeners();
    await tester.pumpAndSettle();

    expectVariantHighlight(tester, 'project 13');
    expectFullyVisible(tester, 'project 12');
    expectFullyVisible(tester, 'project 13');
    expectFullyVisible(tester, 'project 14');
    expect(
      tester
          .state<ScrollableState>(find.byType(Scrollable).last)
          .position
          .pixels,
      offset,
    );
  });

  testWidgets('R10 switching lessons selects the correct highlighted variant', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(8);
    controller.selectedProject = controller.availableProjects[5];
    await pumpPage(tester);
    await tester.pumpAndSettle();

    controller.availableProjects = projects(4);
    controller.selectedProject = controller.availableProjects[2];
    controller.notifyListeners();
    await tester.pumpAndSettle();

    expect(find.text('project 6'), findsNothing);
    expectVariantHighlight(tester, 'project 3');
    expectFullyVisible(tester, 'project 2');
    expectFullyVisible(tester, 'project 3');
    expectFullyVisible(tester, 'project 4');
  });

  testWidgets('mouse selection reveals the selected item and successor', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(12);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);
    await jumpTo(tester, 250);

    await tester.tap(tile('project 4'));
    await tester.pumpAndSettle();

    expect(controller.selectedProject?.name, 'project 4');
    expectFullyVisible(tester, 'project 4');
    expectFullyVisible(tester, 'project 5');
  });

  testWidgets('already-visible pair does not scroll unnecessarily', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(12);
    controller.selectedProject = controller.availableProjects[1];
    await pumpPage(tester);
    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    final double initialOffset = scrollable.position.pixels;

    controller.selectProject(controller.availableProjects[2]);
    await tester.pumpAndSettle();

    expect(scrollable.position.pixels, initialOffset);
  });

  testWidgets('refresh removal of successor still reveals selected item', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(6);
    controller.selectedProject = controller.availableProjects[4];
    await pumpPage(tester);

    controller.availableProjects = controller.availableProjects
        .take(5)
        .toList();
    controller.notifyListeners();
    await tester.pumpAndSettle();

    expectFullyVisible(tester, 'project 5');
  });

  testWidgets('selection stays visible when resizing to minimum and back', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(12);
    controller.selectedProject = controller.availableProjects[8];
    await pumpPage(tester, size: const Size(1600, 1000));
    expectFullyVisible(tester, 'project 9');
    expectFullyVisible(tester, 'project 10');

    await pumpPage(tester, size: const Size(1280, 720));
    expectFullyVisible(tester, 'project 9');
    expectFullyVisible(tester, 'project 10');
    await pumpPage(tester, size: const Size(1600, 1000));
    expectFullyVisible(tester, 'project 9');
    expectFullyVisible(tester, 'project 10');
  });

  testWidgets(
    'TC-39 keeps Chapter 12 item 17 and successor visible after VS Code',
    (WidgetTester tester) async {
      controller.chapter = '12';
      controller.availableLessons = List<Lesson>.generate(
        18,
        (int index) => Lesson(
          id: 'c12_p${(index + 1).toString().padLeft(3, '0')}_a_item_${index + 1}',
          chapter: '12',
          page: index + 1,
          projectLetter: 'a',
          title: index == 16 ? 'preventing_overflow' : 'item_${index + 1}',
          directory: Directory(fixture.path),
        ),
      );
      controller.selectedLesson = controller.availableLessons[16];
      controller.availableProjects = projects(1);
      controller.selectedProject = controller.availableProjects.single;
      controller.toolStatus = const ToolStatus(
        codePath: 'code.exe',
        compilerPath: 'dmd.exe',
        debuggerReady: true,
        missingExtensions: <String>[],
      );
      await pumpPage(tester);

      final ScrollableState lessonList = tester.state<ScrollableState>(
        find.descendant(
          of: find.ancestor(
            of: find.text('18 Lessons in Chapter 12'),
            matching: find.byType(Card),
          ),
          matching: find.byType(Scrollable),
        ),
      );
      lessonList.position.jumpTo(lessonList.position.maxScrollExtent);
      await tester.pump();
      final double initialOffset = lessonList.position.pixels;
      expectFullyVisible(tester, 'preventing overflow');
      expectFullyVisible(tester, 'item 18');

      await tester.tap(find.widgetWithText(FilledButton, 'Open in VS Code'));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(controller.testVsCode.launchCount, 1);
      expect(controller.selectedLesson?.title, 'preventing_overflow');
      expect(controller.selectedProject?.name, 'project 1');
      expectFullyVisible(tester, 'preventing overflow');
      expectFullyVisible(tester, 'item 18');
      final ScrollableState returnedLessonList = tester.state<ScrollableState>(
        find.ancestor(
          of: find.widgetWithText(ListTile, 'preventing overflow'),
          matching: find.byType(Scrollable),
        ),
      );
      final double returnedOffset = returnedLessonList.position.pixels;
      expect(returnedOffset, greaterThanOrEqualTo(initialOffset));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(returnedLessonList.position.pixels, returnedOffset);
    },
  );

  for (final (String name, Size size) in <(String, Size)>[
    ('minimum width with expanded height', const Size(1280, 1000)),
    ('expanded width with minimum height', const Size(1600, 720)),
    ('minimum width and height', const Size(1280, 720)),
  ]) {
    testWidgets('minimum viewport supports two rows: $name', (
      WidgetTester tester,
    ) async {
      controller.availableProjects = projects(3);
      controller.selectedProject = controller.availableProjects[1];
      await pumpPage(tester, size: size);
      expectFullyVisible(tester, 'project 2');
      expectFullyVisible(tester, 'project 3');
      expect(tester.takeException(), isNull);
    });
  }

  for (final double scale in <double>[1, 1.25, 1.5, 2]) {
    testWidgets('display scaling has no overlap at $scale', (
      WidgetTester tester,
    ) async {
      controller.availableProjects = projects(3);
      controller.selectedProject = controller.availableProjects.first;
      await pumpPage(tester, scale: scale);
      expectFullyVisible(tester, 'project 1');
      expectFullyVisible(tester, 'project 2');
      expect(tester.takeException(), isNull);
    });
  }
}
