import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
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

class _Controller extends PidController {
  _Controller(RepositoryFixture fixture)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: _Settings(),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: VsCodeIntegration(),
      ) {
    busy = false;
  }

  int customLessonCreateCalls = 0;
  int variantCreateCalls = 0;
  int variantRenameCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> createCustomLesson(String lessonName, String projectName) async {
    customLessonCreateCalls++;
  }

  @override
  Future<void> createVariant(String name) async {
    variantCreateCalls++;
  }

  @override
  Future<void> renameVariant(String name) async {
    variantRenameCalls++;
  }
}

void main() {
  late RepositoryFixture fixture;
  late _Controller controller;
  late Lesson lesson;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    lesson = await fixture.addLesson('c01_p001_a_hello_world');
    controller = _Controller(fixture);
    controller
      ..availableLessons = <Lesson>[lesson]
      ..selectedLesson = lesson;
  });

  tearDown(() async {
    controller.dispose();
    await fixture.dispose();
  });

  Future<void> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pumpAndSettle();
  }

  Finder fieldByLabel(String label) => find.widgetWithText(TextField, label);

  void expectSeparateRightClear(
    WidgetTester tester, {
    required Finder field,
    required String tooltip,
  }) {
    final Finder clear = find.byTooltip(tooltip);
    expect(clear, findsOneWidget);
    final Rect fieldRect = tester.getRect(field);
    final Rect clearRect = tester.getRect(clear);
    expect(clearRect.left, greaterThanOrEqualTo(fieldRect.right));
    expect(
      (clearRect.center.dy - fieldRect.center.dy).abs(),
      lessThanOrEqualTo(8),
    );
  }

  testWidgets('CLEAR-01 Chapter textbox has an external X', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    final Finder field = fieldByLabel('Chapter');
    expectSeparateRightClear(tester, field: field, tooltip: 'Clear chapter');
    await tester.enterText(field, '02');
    await tester.tap(find.byTooltip('Clear chapter'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(controller.chapter, '01');
  });

  testWidgets('CLEAR-02 Lesson and Project filters retain independent X', (
    WidgetTester tester,
  ) async {
    final Project project = Project(
      id: 'original',
      name: 'Original',
      originLessonId: lesson.id,
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: Directory(p.join(fixture.path, 'dev', lesson.id)),
      isOriginal: true,
    );
    controller.availableProjects = <Project>[project];
    controller.selectedProject = project;
    await pumpPage(tester);

    final Finder lessons = fieldByLabel('Filter lessons');
    final Finder projects = fieldByLabel('Filter projects');
    expectSeparateRightClear(
      tester,
      field: lessons,
      tooltip: 'Clear lesson filter',
    );
    expectSeparateRightClear(
      tester,
      field: projects,
      tooltip: 'Clear project filter',
    );
    await tester.enterText(lessons, 'hello');
    await tester.enterText(projects, 'Original');
    await tester.tap(find.byTooltip('Clear lesson filter'));
    await tester.pump();
    expect(controller.filter, isEmpty);
    expect(controller.projectFilter, 'Original');
    await tester.tap(find.byTooltip('Clear project filter'));
    await tester.pump();
    expect(controller.projectFilter, isEmpty);
  });

  testWidgets('CLEAR-03 custom-lesson filter has an external X', (
    WidgetTester tester,
  ) async {
    controller.tab = LessonTab.myLessons;
    await pumpPage(tester);
    final Finder field = fieldByLabel('Filter custom lessons');
    expectSeparateRightClear(
      tester,
      field: field,
      tooltip: 'Clear custom lesson filter',
    );
    await tester.enterText(field, 'mine');
    await tester.tap(find.byTooltip('Clear custom lesson filter'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(controller.customFilter, isEmpty);
  });

  testWidgets(
    'CLEAR-04 New Custom Lesson fields have independent external X controls',
    (WidgetTester tester) async {
      controller.tab = LessonTab.myLessons;
      await pumpPage(tester);
      await tester.tap(find.text('New Lesson'));
      await tester.pumpAndSettle();
      final Finder lessonName = fieldByLabel('Lesson name');
      final Finder projectName = fieldByLabel('Initial project name');
      expectSeparateRightClear(
        tester,
        field: lessonName,
        tooltip: 'Clear lesson name',
      );
      expectSeparateRightClear(
        tester,
        field: projectName,
        tooltip: 'Clear initial project name',
      );

      await tester.enterText(lessonName, 'Variables');
      await tester.enterText(projectName, 'Starter');
      await tester.tap(find.byTooltip('Clear lesson name'));
      await tester.pump();
      expect(tester.widget<TextField>(lessonName).controller!.text, isEmpty);
      expect(tester.widget<TextField>(projectName).controller!.text, 'Starter');
      expect(find.text('Create'), findsOneWidget);
      expect(controller.customLessonCreateCalls, 0);

      await tester.tap(find.byTooltip('Clear initial project name'));
      await tester.pump();
      expect(tester.widget<TextField>(projectName).controller!.text, isEmpty);
      expect(find.text('New Custom Lesson'), findsOneWidget);
      expect(controller.customLessonCreateCalls, 0);
    },
  );

  testWidgets('CLEAR-05 New Variant X clears without submitting', (
    WidgetTester tester,
  ) async {
    final Project original = Project(
      id: 'original',
      name: lesson.id,
      originLessonId: lesson.id,
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: Directory(p.join(fixture.path, 'dev', lesson.id)),
      isOriginal: true,
    );
    controller.availableProjects = <Project>[original];
    controller.selectedProject = original;
    await pumpPage(tester);
    await tester.tap(find.byTooltip('New Program Variant\nbased on Original'));
    await tester.pumpAndSettle();
    final Finder field = fieldByLabel('Descriptive name');
    expectSeparateRightClear(
      tester,
      field: field,
      tooltip: 'Clear variant name',
    );
    await tester.enterText(field, 'Valid_Name');
    await tester.tap(find.byTooltip('Clear variant name'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.text('New Program Variant'), findsOneWidget);
    expect(controller.variantCreateCalls, 0);
  });

  testWidgets('CLEAR-06 Edit Variant X preserves prefix and does not submit', (
    WidgetTester tester,
  ) async {
    final Project variant = Project(
      id: 'variant',
      name: 'A_Existing_Name',
      originLessonId: lesson.id,
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.saved,
      directory: Directory(p.join(fixture.path, 'dev', 'variant')),
      allocatedSequence: 1,
    );
    controller.availableProjects = <Project>[variant];
    controller.selectedProject = variant;
    await pumpPage(tester);
    await tester.tap(find.byTooltip('Rename Program Variant'));
    await tester.pumpAndSettle();
    final Finder field = fieldByLabel('Descriptive name');
    expectSeparateRightClear(
      tester,
      field: field,
      tooltip: 'Clear variant name',
    );
    expect(find.text('A '), findsOneWidget);
    await tester.tap(find.byTooltip('Clear variant name'));
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(find.text('Rename Program Variant'), findsOneWidget);
    expect(controller.variantRenameCalls, 0);
  });

  testWidgets('CLEAR-07 repeated clear on empty fields is safe', (
    WidgetTester tester,
  ) async {
    controller.tab = LessonTab.myLessons;
    await pumpPage(tester);
    await tester.enterText(fieldByLabel('Filter custom lessons'), '');
    expect(find.byTooltip('Clear custom lesson filter'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear custom lesson filter'));
    await tester.tap(find.byTooltip('Clear custom lesson filter'));
    await tester.pump();
    expect(controller.customFilter, isEmpty);
  });
}
