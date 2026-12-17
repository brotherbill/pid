import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _VsCode extends VsCodeIntegration {
  int launchCount = 0;

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launchCount++;
  }
}

class _Settings implements SettingsRepository {
  @override
  Future<String> loadSelectedChapter() async => '01';

  @override
  Future<void> saveSelectedChapter(String chapter) async {}
}

class _ProjectSelectionController extends PidController {
  _ProjectSelectionController(RepositoryFixture fixture, this.testVsCode)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: _Settings(),
        projects: ProjectStore(fixture.path),
        vsCode: testVsCode,
      );

  final _VsCode testVsCode;
  int selectionCount = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> selectProject(Project project) async {
    selectionCount++;
    selectedProject = project;
    selectedProjectActivity = ProjectActivityState.unknown;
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

  Future<void> jumpTo(WidgetTester tester, double offset) async {
    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.byType(Scrollable).first,
    );
    scrollable.position.jumpTo(offset);
    await tester.pump();
  }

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

  testWidgets('keyboard navigation supports forward reverse and large jumps', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(12);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);
    await tester.tap(tile('project 1'));
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(controller.selectedProject?.name, 'project 2');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(controller.selectedProject?.name, 'project 1');
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(controller.selectedProject?.name, 'project 12');
    expectFullyVisible(tester, 'project 12');
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pumpAndSettle();
    expect(controller.selectedProject?.name, 'project 1');
    expectFullyVisible(tester, 'project 1');
    expectFullyVisible(tester, 'project 2');
  });

  testWidgets('rapid keyboard selection remains associated and visible', (
    WidgetTester tester,
  ) async {
    controller.availableProjects = projects(12);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester);
    await tester.tap(tile('project 1'));
    await tester.pump();

    for (int count = 0; count < 9; count++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    }
    await tester.pumpAndSettle();

    expect(controller.selectedProject?.name, 'project 10');
    expectFullyVisible(tester, 'project 10');
    expectFullyVisible(tester, 'project 11');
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
