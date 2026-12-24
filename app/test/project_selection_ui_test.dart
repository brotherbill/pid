import 'dart:convert';
import 'dart:io';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/project_sequence_store.dart';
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

class _InactiveActivity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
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

  @override
  Future<bool> loadShowOriginalEditingReminder() async => true;

  @override
  Future<void> saveShowOriginalEditingReminder(bool show) async {}

  @override
  Future<PidTheme> loadPidTheme() async => PidTheme.sun;

  @override
  Future<void> savePidTheme(PidTheme theme) async {}
}

class _ProjectSelectionController extends PidController {
  _ProjectSelectionController(
    RepositoryFixture fixture,
    this.testVsCode, {
    ProjectStore? projectStore,
  }) : super(
         lessons: LessonRepository(fixture.path),
         settings: _Settings(),
         projects: projectStore ?? ProjectStore(fixture.path),
         customLessons: CustomLessonStore(fixture.path),
         vsCode: testVsCode,
       );

  final _VsCode testVsCode;
  int selectionCount = 0;
  final Map<String, Completer<void>> lessonLoads = <String, Completer<void>>{};
  final Map<String, Completer<void>> projectLoads = <String, Completer<void>>{};
  int lessonSelectionGeneration = 0;
  Future<void> Function(String name)? createVariantHandler;
  Future<void> Function(String name)? renameVariantHandler;
  Future<void> Function(String lesson, String project)? createLessonHandler;
  Future<void> Function()? launchHandler;
  Future<void> Function()? restoreHandler;
  Future<bool> Function(String chapter)? chapterChangeHandler;

  @override
  Future<void> initialize() async {
    showOriginalEditingReminder = false;
  }

  @override
  Future<bool> changeChapter(String value) {
    final Future<bool> Function(String chapter)? handler = chapterChangeHandler;
    return handler?.call(value) ?? super.changeChapter(value);
  }

  @override
  Future<void> createVariant(String name) async {
    final Future<void> Function(String name)? handler = createVariantHandler;
    if (handler != null) {
      await handler(name);
      return;
    }
    await super.createVariant(name);
  }

  @override
  Future<void> renameVariant(String name) async {
    final Future<void> Function(String name)? handler = renameVariantHandler;
    if (handler != null) {
      await handler(name);
      return;
    }
    await super.renameVariant(name);
  }

  @override
  Future<void> createCustomLesson(String lesson, String project) async {
    final Future<void> Function(String, String)? handler = createLessonHandler;
    if (handler != null) {
      await handler(lesson, project);
      return;
    }
    await super.createCustomLesson(lesson, project);
  }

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
      kind: ProjectKind.saved,
      directory: lesson.directory,
    );
    availableProjects = <Project>[project];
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

  @override
  Future<void> launchSelectedProject() async {
    final Future<void> Function()? handler = launchHandler;
    if (handler != null) {
      await handler();
      return;
    }
    await super.launchSelectedProject();
  }

  @override
  Future<void> restoreOriginalAndOpen() async {
    final Future<void> Function()? handler = restoreHandler;
    if (handler != null) {
      await handler();
      return;
    }
    await super.restoreOriginalAndOpen();
  }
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

  Future<void> loadJetBrainsMono(WidgetTester tester) async {
    await tester.runAsync(() async {
      final FontLoader loader = FontLoader('JetBrains Mono');
      loader.addFont(rootBundle.load('assets/fonts/JetBrainsMono-Regular.ttf'));
      await loader.load();
    });
  }

  Future<(Lesson, Project)> prepareRealLesson(
    WidgetTester tester,
    String id,
  ) async {
    return (await tester.runAsync(() async {
      final Lesson lesson = await fixture.addLesson(id);
      final Project original = await controller.projects
          .ensureDefinitiveSandbox(lesson);
      controller
        ..availableLessons = <Lesson>[lesson]
        ..selectedLesson = lesson
        ..availableProjects = <Project>[original]
        ..selectedProject = original;
      return (lesson, original);
    }))!;
  }

  Future<Project> seedSurvivingProject(
    WidgetTester tester,
    Lesson lesson,
    int sequence,
    String description,
  ) async {
    return (await tester.runAsync(() async {
      final String id = 'seed-surviving-$sequence';
      final Directory directory = Directory(
        p.join(controller.projects.variantsDirectory.path, lesson.id, id),
      );
      await Directory(p.join(directory.path, 'src')).create(recursive: true);
      await File(p.join(lesson.directory.path, 'src', 'app.d'))
          .copy(p.join(directory.path, 'src', 'app.d'));
      final String prefix = ProjectSequenceStore.prefixForSequence(sequence);
      final Project project = Project(
        id: id,
        name: '$prefix $description',
        originLessonId: lesson.id,
        createdAt: DateTime.utc(2026, 1, sequence),
        kind: ProjectKind.saved,
        directory: directory,
        allocatedSequence: sequence,
      );
      await File(p.join(directory.path, ProjectStore.manifestFileName))
          .writeAsString(
            jsonEncode(<String, Object?>{
              'schemaVersion': 1,
              'id': project.id,
              'name': project.name,
              'originLessonId': project.originLessonId,
              'createdAt': project.createdAt.toIso8601String(),
              'kind': project.kind.name,
              'isOriginal': false,
              'allocatedSequence': sequence,
            }),
          );
      return project;
    }))!;
  }

  Future<void> typeWithKeyboard(
    WidgetTester tester,
    Finder field,
    String text,
    LogicalKeyboardKey key,
  ) async {
    final EditableTextState editable = tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    if (!editable.widget.focusNode.hasFocus) {
      await tester.tap(field);
      await tester.showKeyboard(field);
    }
    for (final int codePoint in text.runes) {
      final String character = String.fromCharCode(codePoint);
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;
      final TextEditingValue current = input.value;
      final int start = current.selection.start;
      final int end = current.selection.end;
      final TextEditingValue proposed = TextEditingValue(
        text: current.text.replaceRange(start, end, character),
        selection: TextSelection.collapsed(offset: start + character.length),
      );
      await tester.sendKeyEvent(key, character: character);
      if (input.value != proposed) {
        tester.testTextInput.updateEditingValue(proposed);
      }
      await tester.pump();
    }
  }

  Future<void> moveCaretTo(
    WidgetTester tester,
    int offset, {
    bool extend = false,
  }) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    if (extend) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    }
    for (int index = 0; index < offset; index++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    }
    if (extend) {
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }
  }

  Future<(Lesson, Project, Project)> prepareLessonWithVariant(
    WidgetTester tester,
    String id,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(tester, id);
    return (await tester.runAsync(() async {
      final Project variant = await controller.projects.createVariant(
        prepared.$2,
        'Experiment',
      );
      controller
        ..availableProjects = await controller.projects.discoverProjects(
          prepared.$1,
        )
        ..selectedProject = prepared.$2;
      return (prepared.$1, prepared.$2, variant);
    }))!;
  }

  Finder variantNameField() => find.descendant(
    of: find.byType(AlertDialog),
    matching: find.byType(TextField),
  );

  Finder newVariantAction() => find.byWidgetPredicate(
    (Widget widget) =>
        widget is IconButton &&
        (widget.tooltip?.startsWith('New Program Variant\nbased on ') ?? false),
    description: 'New Program Variant action',
  );

  Finder deleteVariantAction() => find.byWidgetPredicate(
    (Widget widget) =>
        widget is IconButton &&
        (widget.tooltip?.startsWith('Delete Program Variant\nDelete ') ??
            false),
    description: 'Delete Program Variant action',
  );

  Finder contextMenuItems() => find.byWidgetPredicate(
    (Widget widget) => widget is PopupMenuItem || widget is MenuItemButton,
    description: 'project context-menu item',
  );

  List<String> contextMenuLabels(WidgetTester tester) => <String>[
    for (final Widget item in tester.widgetList<Widget>(contextMenuItems()))
      tester
          .widget<Text>(
            find.descendant(
              of: find.byWidget(item),
              matching: find.byType(Text),
            ),
          )
          .data!,
  ];

  Finder contextMenuAction(String label) =>
      find.descendant(of: contextMenuItems(), matching: find.text(label));

  Future<void> openProjectContextMenu(
    WidgetTester tester,
    String projectName,
  ) async {
    await tester.tap(
      find.widgetWithText(ListTile, projectName),
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
  }

  (int, int) variantActionCounts() => (
    newVariantAction().evaluate().length,
    deleteVariantAction().evaluate().length,
  );

  void expectVariantActionCounts(int count) {
    expect(variantActionCounts(), (count, count));
  }

  Future<void> openVariantDialog(
    WidgetTester tester, {
    bool rename = false,
  }) async {
    if (rename) {
      await tester.tap(find.byTooltip('Rename Program Variant'));
    } else {
      final Project? source = controller.activeSelectedProject;
      final String name = source == null
          ? 'No project selected'
          : source.isOriginal
          ? 'Original'
          : source.displayName;
      await tester.tap(find.byTooltip('New Program Variant\nbased on $name'));
    }
    await tester.pumpAndSettle();
  }

  Future<void> settleVariantCallback(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
  }

  Future<(Lesson, Project, Project)> prepareRenameTarget(
    WidgetTester tester,
    String lessonId,
    String description,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      lessonId,
    );
    return (await tester.runAsync(() async {
      final Project variant = await controller.projects.createVariant(
        prepared.$2,
        description,
      );
      controller
        ..availableProjects = await controller.projects.discoverProjects(
          prepared.$1,
        )
        ..selectedProject = variant;
      return (prepared.$1, prepared.$2, variant);
    }))!;
  }

  Future<Map<String, String>> snapshotTree(
    WidgetTester tester,
    Directory root,
  ) async {
    return (await tester.runAsync(() async {
      final Map<String, String> snapshot = <String, String>{};
      await for (final FileSystemEntity entity in root.list(
        recursive: true,
        followLinks: false,
      )) {
        final String relative = p.relative(entity.path, from: root.path);
        if (entity is File) {
          snapshot[relative] = base64Encode(await entity.readAsBytes());
        } else {
          snapshot['$relative/'] = '';
        }
      }
      return snapshot;
    }))!;
  }

  Future<void> pasteIntoField(
    WidgetTester tester,
    Finder field,
    String clipboardText,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, Object?>{'text': clipboardText};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final EditableTextState editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(EditableText),
      ),
    );
    await tester.runAsync(
      () => editable.pasteText(SelectionChangedCause.toolbar),
    );
    await tester.pump();
  }

  Future<void> submitHyphenVariant(
    WidgetTester tester, {
    required bool rename,
  }) async {
    String? submitted;
    if (rename) {
      controller.renameVariantHandler = (String name) async => submitted = name;
    } else {
      controller.createVariantHandler = (String name) async => submitted = name;
    }
    await tester.tap(find.text(rename ? 'Rename' : 'Create'));
    await tester.pumpAndSettle();
    expect(submitted, isNotNull);
    controller
      ..renameVariantHandler = null
      ..createVariantHandler = null;
    await tester.runAsync(
      () => rename
          ? controller.renameVariant(submitted!)
          : controller.createVariant(submitted!),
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
      find.ancestor(of: tile('project 1'), matching: find.byType(Scrollable)),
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

  testWidgets('lesson list is focusable and keyboard navigation is safe', (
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
      of: find.text('3 Projects for lesson 2'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: lessonCard, matching: find.byType(Focus)),
      findsWidgets,
    );
    expect(
      find.descendant(of: projectCard, matching: find.byType(Focus)),
      findsWidgets,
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

    expect(
      controller.selectedLesson?.id,
      isIn(<String>['lesson-1', 'lesson-2']),
    );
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
    expect(
      controller.selectedLesson?.id,
      isIn(<String>['lesson-1', 'lesson-2']),
    );
    expect(controller.selectedProject?.id, 'project-3');
  });

  testWidgets('GUIDED-10..16 lesson focus drives explicit project selection', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    controller.availableProjects = projects(1);
    controller.selectedProject = controller.availableProjects.first;
    makeReadyToLaunch();
    await pumpPage(tester);

    final Finder secondLesson = find.widgetWithText(ListTile, 'lesson 2');
    final ListTile secondTile = tester.widget<ListTile>(secondLesson);
    expect(secondTile.onFocusChange, isNotNull);
    secondTile.onFocusChange!(true);
    await tester.pumpAndSettle();

    expect(
      controller.selectedLesson?.id,
      isIn(<String>['lesson-1', 'lesson-2']),
    );
    expect(controller.selectedProject, isNull);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Open in VS Code'),
          )
          .onPressed,
      isNull,
    );

    controller.availableProjects = projects(2);
    controller.notifyListeners();
    await tester.pump();
    final Project project = controller.availableProjects.last;
    await tester.tap(tile(project.displayName));
    await tester.pumpAndSettle();
    expect(controller.selectedProject?.id, project.id);
    final FilledButton open = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Open in VS Code'),
    );
    expect(open.onPressed, isNotNull);
    final ListTile selected = tester.widget<ListTile>(
      tile(project.displayName),
    );
    final RoundedRectangleBorder border =
        selected.shape! as RoundedRectangleBorder;
    expect(border.side.width, greaterThanOrEqualTo(3));

    final FocusNode projectFocus = tester
        .widget<ListTile>(tile(project.displayName))
        .focusNode!;
    projectFocus.requestFocus();
    await tester.pump();
    expect(projectFocus.hasPrimaryFocus, isTrue);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.testVsCode.launchCount, 0);
  });

  testWidgets('GUIDED-17..22 generated names display prefix with one space', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p090_a_guided_names',
    );
    final Project named = (await tester.runAsync(
      () => controller.projects.createVariant(prepared.$2, 'My new project'),
    ))!;
    controller
      ..availableProjects = <Project>[prepared.$2, named]
      ..selectedProject = named;
    await pumpPage(tester);

    expect(named.name, 'A My new project');
    expect(find.text('A My new project'), findsOneWidget);
    expect(find.text('A_My_new_project'), findsNothing);
  });

  testWidgets('GUIDED-23..29 tooltips track the selected project', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project, Project) prepared = await prepareLessonWithVariant(
      tester,
      'c01_p091_a_guided_tooltips',
    );
    await pumpPage(tester);

    expect(
      find.byTooltip('New Program Variant\nbased on Original'),
      findsOneWidget,
    );
    await tester.tap(tile(prepared.$3.displayName));
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('New Program Variant\nbased on A Experiment'),
      findsOneWidget,
    );
    expect(
      find.byTooltip('Delete Program Variant\nDelete A Experiment'),
      findsOneWidget,
    );
  });

  testWidgets('GUIDED-01..03 Original guidance replaces restore action', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p092_a_guided_original',
    );
    controller.selectedProject = prepared.$2;
    await pumpPage(tester);

    expect(
      find.text(
        'Want to keep your edits? Create a new project. Original resets on next open.',
      ),
      findsOneWidget,
    );
    expect(find.text('Restore Original & Open in VS Code'), findsNothing);
    expect(
      find.byTooltip('New Program Variant\nbased on Original'),
      findsOneWidget,
    );
  });

  testWidgets('GUIDED-08 Active Original displays unavailable message', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p093_a_guided_active',
    );
    controller
      ..selectedProject = prepared.$2
      ..selectedProjectActivity = ProjectActivityState.active;
    await pumpPage(tester);

    expect(
      find.text('Original project is not available for editing in VS Code.'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Open in VS Code'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('FILTER-01 lesson and project filters share aligned rows', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(3);
    controller.selectedLesson = controller.availableLessons.first;
    controller.availableProjects = projects(1);
    controller.selectedProject = controller.availableProjects.single;
    await pumpPage(tester, size: const Size(1440, 800));

    final Finder lessonFilter = find.widgetWithText(
      TextField,
      'Filter lessons',
    );
    final Finder projectFilter = find.widgetWithText(
      TextField,
      'Filter projects',
    );
    final Rect lessonHeading = tester.getRect(
      find.text('3 Lessons in Chapter 01'),
    );
    final Rect projectHeading = tester.getRect(
      find.text('1 Project for lesson 1'),
    );
    final Rect lessonRect = tester.getRect(lessonFilter);
    final Rect projectRect = tester.getRect(projectFilter);
    final Rect lessonCard = tester.getRect(
      find.ancestor(
        of: find.text('3 Lessons in Chapter 01'),
        matching: find.byType(Card),
      ),
    );

    expect(lessonFilter, findsOneWidget);
    expect(projectFilter, findsOneWidget);
    expect(lessonRect.top, greaterThan(lessonHeading.bottom));
    expect(projectRect.top, greaterThan(projectHeading.bottom));
    expect((lessonRect.top - projectRect.top).abs(), lessThan(1));
    final Rect lessonControl = tester.getRect(
      find.byKey(const Key('Filter lessons-control')),
    );
    expect((lessonControl.right - (lessonCard.right - 20)).abs(), lessThan(1));
  });

  testWidgets('FILTER-02 X clears only its filter and preserves selection', (
    WidgetTester tester,
  ) async {
    final List<Lesson> availableLessons = lessons(3);
    controller.availableLessons = availableLessons;
    controller.selectedLesson = availableLessons.first;
    controller.availableProjects = projects(2);
    controller.selectedProject = controller.availableProjects.first;
    final String lessonId = controller.selectedLesson!.id;
    final String projectId = controller.selectedProject!.id;
    await pumpPage(tester);
    final Finder lessonFilter = find.widgetWithText(
      TextField,
      'Filter lessons',
    );
    final Finder projectFilter = find.widgetWithText(
      TextField,
      'Filter projects',
    );

    await tester.enterText(lessonFilter, 'lesson 2');
    await tester.enterText(projectFilter, 'project 2');
    await tester.pump();
    await tester.tap(find.byTooltip('Clear lesson filter'));
    await tester.pump();
    expect(controller.filter, isEmpty);
    expect((controller as dynamic).projectFilter, 'project 2');
    expect(controller.selectedLesson?.id, lessonId);
    expect(controller.selectedProject?.id, projectId);

    await tester.tap(find.byTooltip('Clear project filter'));
    await tester.pump();
    expect((controller as dynamic).projectFilter, isEmpty);
    expect(controller.filter, isEmpty);
    expect(controller.selectedLesson?.id, lessonId);
    expect(controller.selectedProject?.id, projectId);
    expect(find.text('lesson 1'), findsOneWidget);
    expect(find.text('project 1'), findsOneWidget);
  });

  testWidgets('FILTER-03 controls fit in a narrow window', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    controller.availableProjects = projects(2);
    controller.selectedProject = controller.availableProjects.first;
    await pumpPage(tester, size: const Size(900, 800));

    expect(tester.takeException(), isNull);
    expect(find.byTooltip('Clear lesson filter'), findsOneWidget);
    expect(find.byTooltip('Clear project filter'), findsOneWidget);
  });

  testWidgets(
    'PANES-01 compact constrained panes keep filters and lists usable',
    (WidgetTester tester) async {
      controller.availableLessons = lessons(30);
      controller.selectedLesson = controller.availableLessons.first;
      controller.availableProjects = projects(30);
      controller.selectedProject = controller.availableProjects.first;
      await pumpPage(tester, size: const Size(1280, 720));

      expect(tester.takeException(), isNull);
      final Finder lessonFilter = find.widgetWithText(
        TextField,
        'Filter lessons',
      );
      final Finder projectFilter = find.widgetWithText(
        TextField,
        'Filter projects',
      );
      expect(
        (tester.getTopLeft(lessonFilter).dy -
                tester.getTopLeft(projectFilter).dy)
            .abs(),
        lessThan(1),
      );
      expect(find.byTooltip('Clear lesson filter'), findsOneWidget);
      expect(find.byTooltip('Clear project filter'), findsOneWidget);

      final ScrollableState lessonList = tester.state<ScrollableState>(
        find.ancestor(
          of: find.widgetWithText(ListTile, 'lesson 1'),
          matching: find.byType(Scrollable),
        ),
      );
      final ScrollableState projectList = tester.state<ScrollableState>(
        find.ancestor(of: tile('project 1'), matching: find.byType(Scrollable)),
      );
      expect(lessonList.position.maxScrollExtent, greaterThan(0));
      expect(projectList.position.maxScrollExtent, greaterThan(0));
    },
  );

  testWidgets('HEADING-01 lesson count uses actual singular and plural', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = <Lesson>[];
    await pumpPage(tester);
    expect(find.text('0 Lessons in Chapter 01'), findsOneWidget);

    controller.availableLessons = lessons(1);
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('1 Lesson in Chapter 01'), findsOneWidget);

    controller.availableLessons = lessons(2);
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('2 Lessons in Chapter 01'), findsOneWidget);
  });

  testWidgets('HEADING-02 project count and lesson name use current data', (
    WidgetTester tester,
  ) async {
    final Lesson lesson = lessons(1).single;
    controller.selectedLesson = lesson;
    controller.availableProjects = <Project>[];
    await pumpPage(tester);
    expect(find.text('0 Projects for lesson 1'), findsOneWidget);

    controller.availableProjects = projects(1);
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('1 Project for lesson 1'), findsOneWidget);

    controller.availableProjects = projects(2);
    controller.selectedLesson = Lesson(
      id: 'other',
      chapter: '01',
      page: 2,
      projectLetter: 'a',
      title: 'hello_world',
      directory: lesson.directory,
    );
    controller.notifyListeners();
    await tester.pump();
    expect(find.text('2 Projects for hello world'), findsOneWidget);
  });

  testWidgets(
    'HEADING-03 filtering does not change counts or selected identities',
    (WidgetTester tester) async {
      controller.availableLessons = lessons(3);
      controller.selectedLesson = controller.availableLessons.first;
      controller.availableProjects = projects(3);
      controller.selectedProject = controller.availableProjects.first;
      await pumpPage(tester);
      final String lessonId = controller.selectedLesson!.id;
      final String projectId = controller.selectedProject!.id;

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter lessons'),
        'lesson 2',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Filter projects'),
        'project 3',
      );
      await tester.pump();

      expect(find.text('3 Lessons in Chapter 01'), findsOneWidget);
      expect(find.text('3 Projects for lesson 1'), findsOneWidget);
      expect(controller.selectedLesson?.id, lessonId);
      expect(controller.selectedProject?.id, projectId);
    },
  );

  testWidgets('canned lesson right pane hides actions for Original', (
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
    expect(
      find.byTooltip('New Program Variant\nbased on Original'),
      findsOneWidget,
    );
    expect(find.byTooltip('Rename Program Variant'), findsNothing);
    expect(
      find.byTooltip('Delete Program Variant\nDelete Original'),
      findsNothing,
    );
  });

  testWidgets('UI-01..02 hide edit and delete for Original', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project, Project) prepared = await prepareLessonWithVariant(
      tester,
      'c01_p003_a_original_actions',
    );
    await pumpPage(tester);

    final Map<String, bool> actionsOnOriginal = <String, bool>{
      'edit': find.byTooltip('Rename Program Variant').evaluate().isNotEmpty,
      'delete': find
          .byTooltip('Delete Program Variant\nDelete Original')
          .evaluate()
          .isNotEmpty,
    };
    await tester.tap(tile(prepared.$3.displayName));
    await tester.pumpAndSettle();
    final Map<String, bool> actionsOnVariant = <String, bool>{
      'edit': find.byTooltip('Rename Program Variant').evaluate().isNotEmpty,
      'delete': find
          .byTooltip(
            'Delete Program Variant\nDelete ${prepared.$3.displayName}',
          )
          .evaluate()
          .isNotEmpty,
    };

    expect(actionsOnOriginal, <String, bool>{'edit': false, 'delete': false});
    expect(actionsOnVariant, <String, bool>{'edit': true, 'delete': true});
  });

  testWidgets('UI-03..04 action visibility follows selection immediately', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project, Project) prepared = await prepareLessonWithVariant(
      tester,
      'c01_p004_a_action_switch',
    );
    await pumpPage(tester);

    final bool originalHasEdit = find
        .byTooltip('Rename Program Variant')
        .evaluate()
        .isNotEmpty;
    final bool originalHasDelete = find
        .byTooltip('Delete Program Variant\nDelete Original')
        .evaluate()
        .isNotEmpty;
    await tester.tap(tile(prepared.$3.displayName));
    await tester.pumpAndSettle();
    final bool variantHasEdit = find
        .byTooltip('Rename Program Variant')
        .evaluate()
        .isNotEmpty;
    final bool variantHasDelete = find
        .byTooltip('Delete Program Variant\nDelete ${prepared.$3.displayName}')
        .evaluate()
        .isNotEmpty;
    await tester.tap(tile('Original'));
    await tester.pumpAndSettle();
    final bool returnedOriginalHasEdit = find
        .byTooltip('Rename Program Variant')
        .evaluate()
        .isNotEmpty;
    final bool returnedOriginalHasDelete = find
        .byTooltip('Delete Program Variant\nDelete Original')
        .evaluate()
        .isNotEmpty;

    expect(
      <bool>[
        originalHasEdit,
        originalHasDelete,
        variantHasEdit,
        variantHasDelete,
        returnedOriginalHasEdit,
        returnedOriginalHasDelete,
      ],
      <bool>[false, false, true, true, false, false],
    );
  });

  testWidgets('UI-05 custom action visibility follows selected project', (
    WidgetTester tester,
  ) async {
    final CustomLesson lesson = (await tester.runAsync(
      () => controller.customLessons.createLesson('Custom actions', 'Original'),
    ))!;
    final Project variant = (await tester.runAsync(
      () => controller.customLessons.createVariant(
        lesson.projects.single,
        'Experiment',
      ),
    ))!;
    final List<Project> projects = (await tester.runAsync(
      () => controller.customLessons.discoverProjects(lesson),
    ))!;
    controller
      ..tab = LessonTab.myLessons
      ..availableCustomLessons = <CustomLesson>[lesson]
      ..selectedCustomLesson = lesson
      ..availableCustomProjects = projects
      ..selectedCustomProject = lesson.projects.single;
    await pumpPage(tester);

    expect(find.byTooltip('Rename Program Variant'), findsOneWidget);
    final Finder delete = find.byTooltip(
      'Delete Program Variant\nDelete A Original',
    );
    expect(delete, findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.ancestor(of: delete, matching: find.byType(IconButton)),
          )
          .onPressed,
      isNotNull,
    );

    controller.selectedCustomProject = variant;
    controller.notifyListeners();
    await tester.pump();
    expect(
      tester.widget<IconButton>(deleteVariantAction()).onPressed,
      isNotNull,
    );

    controller.selectedCustomProject = lesson.projects.single;
    controller.notifyListeners();
    await tester.pump();
    expect(deleteVariantAction(), findsOneWidget);
    expect(tester.widget<IconButton>(deleteVariantAction()).onPressed, isNotNull);
  });

  testWidgets(
    'RIGHT-PANE-A PiD Lessons hides New and Delete without a selection',
    (WidgetTester tester) async {
      final Project selected = projects(1).single;
      controller
        ..availableLessons = lessons(1)
        ..selectedLesson = controller.availableLessons.first
        ..availableProjects = <Project>[selected]
        ..selectedProject = null;
      await pumpPage(tester);

      expectVariantActionCounts(0);
    },
  );

  testWidgets(
    'RIGHT-PANE-B selected PiD project retains action eligibility and callbacks',
    (WidgetTester tester) async {
      final (Lesson, Project, Project) prepared =
          await prepareLessonWithVariant(
            tester,
            'c01_p200_a_right_pane_pid_selected',
          );
      await pumpPage(tester);

      expect(
        tester.widget<IconButton>(newVariantAction()).onPressed,
        isNotNull,
      );
      expect(deleteVariantAction(), findsNothing);

      controller.selectedProject = prepared.$3;
      controller.notifyListeners();
      await tester.pump();
      final Finder delete = deleteVariantAction();
      expect(tester.widget<IconButton>(delete).onPressed, isNotNull);

      await tester.tap(newVariantAction());
      await tester.pumpAndSettle();
      expect(find.text('New Program Variant'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(find.text('Delete Program Variant'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'RIGHT-PANE-C My Lessons hides New and Delete without a selection',
    (WidgetTester tester) async {
      final CustomLesson lesson = (await tester.runAsync(
        () => controller.customLessons.createLesson(
          'Right pane custom',
          'Original',
        ),
      ))!;
      controller
        ..tab = LessonTab.myLessons
        ..availableCustomLessons = <CustomLesson>[lesson]
        ..selectedCustomLesson = lesson
        ..availableCustomProjects = lesson.projects
        ..selectedCustomProject = null;
      await pumpPage(tester);

      expectVariantActionCounts(0);
    },
  );

  testWidgets(
    'RIGHT-PANE-D selected My Lessons project retains actions and callbacks',
    (WidgetTester tester) async {
      final CustomLesson lesson = (await tester.runAsync(
        () => controller.customLessons.createLesson(
          'Right pane custom selected',
          'Original',
        ),
      ))!;
      final Project variant = (await tester.runAsync(
        () => controller.customLessons.createVariant(
          lesson.projects.single,
          'Experiment',
        ),
      ))!;
      final List<Project> discovered = (await tester.runAsync(
        () => controller.customLessons.discoverProjects(lesson),
      ))!;
      controller
        ..tab = LessonTab.myLessons
        ..availableCustomLessons = <CustomLesson>[lesson]
        ..selectedCustomLesson = lesson
        ..availableCustomProjects = discovered
        ..selectedCustomProject = variant;
      await pumpPage(tester);

      expect(
        tester.widget<IconButton>(newVariantAction()).onPressed,
        isNotNull,
      );
      final Finder delete = deleteVariantAction();
      expect(tester.widget<IconButton>(delete).onPressed, isNotNull);

      await tester.tap(newVariantAction());
      await tester.pumpAndSettle();
      expect(find.text('New Program Variant'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      await tester.tap(delete);
      await tester.pumpAndSettle();
      expect(find.text('Delete Program Variant'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'RIGHT-PANE-E action visibility tracks selection and lesson transitions',
    (WidgetTester tester) async {
      final (Lesson, Lesson) lessonPair = (await tester.runAsync(() async {
        final Lesson first = await fixture.addLesson(
          'c01_p201_a_right_pane_transition_one',
        );
        final Lesson second = await fixture.addLesson(
          'c01_p202_a_right_pane_transition_two',
        );
        return (first, second);
      }))!;
      final Lesson first = lessonPair.$1;
      final Lesson second = lessonPair.$2;
      final Project original = (await tester.runAsync(
        () => controller.projects.ensureDefinitiveSandbox(first),
      ))!;
      controller
        ..availableLessons = <Lesson>[first, second]
        ..selectedLesson = first
        ..availableProjects = <Project>[original]
        ..selectedProject = original;
      await pumpPage(tester);
      final List<(int, int)> observed = <(int, int)>[variantActionCounts()];

      controller.selectedProject = null;
      controller.notifyListeners();
      await tester.pump();
      observed.add(variantActionCounts());

      await controller.selectProject(original);
      await tester.pump();
      observed.add(variantActionCounts());

      final Completer<void> load = Completer<void>();
      controller.lessonLoads[second.id] = load;
      final Future<void> changingLesson = controller.selectLesson(second);
      await tester.pump();
      observed.add(variantActionCounts());

      load.complete();
      await changingLesson;
      await tester.pump();
      observed.add(variantActionCounts());

      await controller.selectProject(controller.availableProjects.single);
      await tester.pump();
      observed.add(variantActionCounts());

      expect(observed, <(int, int)>[
        (1, 0),
        (0, 0),
        (1, 0),
        (0, 0),
        (0, 0),
        (1, 1),
      ]);
    },
  );

  group('CONTEXT-MENU-RED', () {
    testWidgets(
      'PiD right-click selects Original and shows the two-item menu in order',
      (WidgetTester tester) async {
        final (Lesson, Project, Project) prepared =
            await prepareLessonWithVariant(
              tester,
              'c01_p220_a_context_original',
            );
        controller.selectedProject = prepared.$3;
        await pumpPage(tester);

        await openProjectContextMenu(tester, 'Original');

        expect(controller.selectedProject?.id, prepared.$2.id);
        expect(contextMenuItems(), findsNWidgets(2));
        expect(contextMenuLabels(tester), <String>[
          'Open in VS Code',
          'New Program Variant',
        ]);
      },
    );

    testWidgets(
      'PiD right-click selects a variant and shows the four-item menu in order',
      (WidgetTester tester) async {
        final (Lesson, Project, Project) prepared =
            await prepareLessonWithVariant(
              tester,
              'c01_p221_a_context_variant',
            );
        await pumpPage(tester);

        await openProjectContextMenu(tester, prepared.$3.displayName);
        expect(contextMenuItems(), findsNWidgets(4));
        expect(controller.selectedProject?.id, prepared.$3.id);
        expect(contextMenuLabels(tester), <String>[
          'Open in VS Code',
          'New Program Variant',
          'Rename Program Variant',
          'Delete Program Variant',
        ]);
        await tester.tap(contextMenuAction('New Program Variant'));
        await tester.pumpAndSettle();
        expect(controller.selectedProject?.id, prepared.$3.id);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'My Learning right-click menus expose all project actions',
      (WidgetTester tester) async {
        final CustomLesson lesson = (await tester.runAsync(
          () => controller.customLessons.createLesson(
            'Context custom',
            'Original',
          ),
        ))!;
        final Project variant = (await tester.runAsync(
          () => controller.customLessons.createVariant(
            lesson.projects.single,
            'Context variant',
          ),
        ))!;
        final List<Project> discovered = (await tester.runAsync(
          () => controller.customLessons.discoverProjects(lesson),
        ))!;
        controller
          ..tab = LessonTab.myLessons
          ..availableCustomLessons = <CustomLesson>[lesson]
          ..selectedCustomLesson = lesson
          ..availableCustomProjects = discovered
          ..selectedCustomProject = variant;
        await pumpPage(tester);

        await openProjectContextMenu(tester, 'A Original');
        expect(contextMenuItems(), findsNWidgets(4));
        expect(controller.selectedCustomProject?.isOriginal, isFalse);
        expect(contextMenuLabels(tester), <String>[
          'Open in VS Code',
          'New Program Variant',
          'Rename Program Variant',
          'Delete Program Variant',
        ]);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();

        await openProjectContextMenu(tester, variant.displayName);
        expect(contextMenuItems(), findsNWidgets(4));
        expect(controller.selectedCustomProject?.id, variant.id);
        expect(contextMenuLabels(tester), <String>[
          'Open in VS Code',
          'New Program Variant',
          'Rename Program Variant',
          'Delete Program Variant',
        ]);
        await tester.tap(contextMenuAction('New Program Variant'));
        await tester.pumpAndSettle();
        expect(controller.selectedCustomProject?.id, variant.id);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'PiD menu actions use the clicked project and existing dialogs',
      (WidgetTester tester) async {
        final (Lesson, Project, Project) prepared =
            await prepareLessonWithVariant(
              tester,
              'c01_p222_a_context_actions',
            );
        controller.selectedProject = prepared.$2;
        await pumpPage(tester);
        final Map<String, String> before = await snapshotTree(
          tester,
          fixture.root,
        );

        await openProjectContextMenu(tester, prepared.$3.displayName);
        expect(contextMenuItems(), findsNWidgets(4));
        await tester.tap(find.text('New Program Variant'));
        await tester.pumpAndSettle();
        expect(contextMenuItems(), findsNothing);
        expect(controller.selectedProject?.id, prepared.$3.id);
        expect(find.text('New Program Variant'), findsWidgets);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        await openProjectContextMenu(tester, prepared.$3.displayName);
        await tester.tap(contextMenuAction('Rename Program Variant'));
        await tester.pumpAndSettle();
        expect(find.text('Rename Program Variant'), findsWidgets);
        expect(controller.selectedProject?.id, prepared.$3.id);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        await openProjectContextMenu(tester, prepared.$3.displayName);
        await tester.tap(contextMenuAction('Delete Program Variant'));
        await tester.pumpAndSettle();
        expect(find.text('Delete Program Variant'), findsWidgets);
        expect(controller.selectedProject?.id, prepared.$3.id);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();

        expect(await snapshotTree(tester, fixture.root), before);
      },
    );

    testWidgets(
      'Original context-menu Open refreshes silently on unknown cached activity',
      (WidgetTester tester) async {
        final (Lesson, Project, Project) prepared =
            await prepareLessonWithVariant(
              tester,
              'c01_p227_a_context_original_unknown',
            );
        await tester.runAsync(
          () => prepared.$2.sourceFile.writeAsString('learner edit\n'),
        );
        controller.selectedProject = prepared.$3;
        await pumpPage(tester);
        final Map<String, String> before = await snapshotTree(
          tester,
          fixture.root,
        );
        var restoreCalls = 0;
        controller.restoreHandler = () async {
          expect(controller.selectedProject?.id, prepared.$2.id);
          restoreCalls++;
        };

        await openProjectContextMenu(tester, 'Original');
        expect(controller.selectedProject?.id, prepared.$2.id);
        expect(
          controller.selectedProjectActivity,
          ProjectActivityState.unknown,
        );
        await tester.tap(contextMenuAction('Open in VS Code'));
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(restoreCalls, 1);
        expect(controller.testVsCode.launchCount, 0);
        expect(await snapshotTree(tester, fixture.root), before);

        await openProjectContextMenu(tester, 'Original');
        await tester.tap(contextMenuAction('Open in VS Code'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsNothing);
        expect(restoreCalls, 2);
        expect(controller.selectedProject?.id, prepared.$2.id);
        expect(controller.testVsCode.launchCount, 0);

        await openProjectContextMenu(tester, 'Original');
        controller.selectedProjectActivity = ProjectActivityState.active;
        await tester.tap(contextMenuAction('Open in VS Code'));
        await tester.pumpAndSettle();
        expect(restoreCalls, 2);
        expect(controller.testVsCode.launchCount, 0);
      },
    );

    testWidgets(
      'Original Open refreshes without confirmation and blocks unsafe use',
      (WidgetTester tester) async {
        final (Lesson, Project) prepared = await prepareRealLesson(
          tester,
          'c01_p223_a_context_original_open',
        );
        await tester.runAsync(
          () => prepared.$2.sourceFile.writeAsString('learner edit\n'),
        );
        await pumpPage(tester);
        var restoreCalls = 0;
        controller.restoreHandler = () async {
          if (controller.selectedProjectActivity !=
              ProjectActivityState.active) {
            restoreCalls++;
          }
        };

        await openProjectContextMenu(tester, 'Original');
        expect(contextMenuItems(), findsNWidgets(2));
        controller.selectedProjectActivity = ProjectActivityState.inactive;
        await tester.tap(contextMenuAction('Open in VS Code'));
        await tester.pumpAndSettle();
        expect(restoreCalls, 1);
        expect(controller.testVsCode.launchCount, 0);
        expect(find.byType(AlertDialog), findsNothing);

        await openProjectContextMenu(tester, 'Original');
        expect(contextMenuItems(), findsNWidgets(2));
        controller.selectedProjectActivity = ProjectActivityState.active;
        await tester.tap(contextMenuAction('Open in VS Code'));
        await tester.pumpAndSettle();
        expect(restoreCalls, 1);
        expect(controller.testVsCode.launchCount, 0);
        expect(controller.selectedProject?.id, prepared.$2.id);
      },
    );

    testWidgets(
      'Original Open restores from current authoritative local source',
      (WidgetTester tester) async {
        controller = _ProjectSelectionController(
          fixture,
          _VsCode(),
          projectStore: ProjectStore(
            fixture.path,
            activityMonitor: _InactiveActivity(),
          ),
        )..busy = false;
        final (Lesson, Project) prepared = await prepareRealLesson(
          tester,
          'c01_p226_a_context_original_restore',
        );
        final File authoritative = File(
          p.join(prepared.$1.directory.path, 'src', 'app.d'),
        );
        await tester.runAsync(
          () => authoritative.writeAsString('// current local Original\n'),
        );
        await tester.runAsync(
          () => prepared.$2.sourceFile.writeAsString(
            '// stale Original working copy\n',
          ),
        );
        makeReadyToLaunch();
        controller.selectedProjectActivity = ProjectActivityState.inactive;
        await pumpPage(tester);

        await openProjectContextMenu(tester, 'Original');
        expect(contextMenuItems(), findsNWidgets(2));
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        final Project restored = (await tester.runAsync(
          () => controller.projects.restoreDefinitiveSandbox(
            prepared.$1,
            prepareStagedProject: (_) async {},
          ),
        ))!;

        expect(
          await tester.runAsync(() => restored.sourceFile.readAsString()),
          '// current local Original\n',
        );
        expect(
          await tester.runAsync(() => authoritative.readAsString()),
          '// current local Original\n',
        );
      },
    );

    testWidgets(
      'non-Original Open launches clicked edits without restoration',
      (WidgetTester tester) async {
        final (Lesson, Project, Project) prepared =
            await prepareLessonWithVariant(
              tester,
              'c01_p224_a_context_variant_open',
            );
        await tester.runAsync(
          () =>
              prepared.$3.sourceFile.writeAsString('preserved variant edit\n'),
        );
        var restoreCalls = 0;
        String? launchedId;
        controller.restoreHandler = () async {
          restoreCalls++;
        };
        controller.launchHandler = () async {
          launchedId = controller.selectedProject?.id;
        };
        await pumpPage(tester);

        await openProjectContextMenu(tester, prepared.$3.displayName);
        expect(contextMenuItems(), findsNWidgets(4));
        await tester.tap(contextMenuAction('Open in VS Code'));
        await tester.pumpAndSettle();

        expect(restoreCalls, 0);
        expect(launchedId, prepared.$3.id);
        expect(
          await tester.runAsync(() => prepared.$3.sourceFile.readAsString()),
          'preserved variant edit\n',
        );
      },
    );

    testWidgets('right-click menu dismissal leaves selection unchanged', (
      WidgetTester tester,
    ) async {
      final (Lesson, Project, Project) prepared =
          await prepareLessonWithVariant(tester, 'c01_p225_a_context_dismiss');
      controller.selectedProject = prepared.$2;
      await pumpPage(tester);

      await openProjectContextMenu(tester, prepared.$3.displayName);
      expect(contextMenuItems(), findsNWidgets(4));
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(contextMenuItems(), findsNothing);
      expect(controller.selectedProject?.id, prepared.$3.id);
    });
  });

  for (final bool custom in <bool>[false, true]) {
    final String area = custom ? 'My Learning' : 'PiD Lessons';
    testWidgets('INTERIOR-HYPHENS-UI $area create and rename', (
      WidgetTester tester,
    ) async {
      if (custom) {
        final CustomLesson lesson = (await tester.runAsync(
          () => controller.customLessons.createLesson('Hyphen UI', 'Starter'),
        ))!;
        controller
          ..tab = LessonTab.myLessons
          ..availableCustomLessons = <CustomLesson>[lesson]
          ..selectedCustomLesson = lesson
          ..availableCustomProjects = lesson.projects
          ..selectedCustomProject = lesson.firstProject;
      } else {
        await prepareRealLesson(tester, 'c01_p301_a_hyphen_ui');
      }
      await pumpPage(tester);
      await openVariantDialog(tester);
      final Finder field = variantNameField();
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;
      for (final String value in <String>[
        'A',
        'Al',
        'Alp',
        'Alph',
        'Alpha',
        'Alpha-',
        'Alpha-B',
        'Alpha-Be',
        'Alpha-Bet',
        'Alpha-Beta',
      ]) {
        await tester.enterText(field, value);
        expect(input.text, value);
      }
      await tester.tap(find.byTooltip('Clear variant name'));
      expect(input.text, isEmpty);
      await tester.showKeyboard(field);
      await pasteIntoField(tester, field, 'Alpha-Beta');
      expect(input.text, 'Alpha-Beta');
      await tester.enterText(field, 'Alpha--Beta');
      input.selection = const TextSelection.collapsed(offset: 6);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(input.text, 'Alpha-Beta');
      final String prefix = custom ? 'B' : 'A';
      expect(find.text('$prefix '), findsOneWidget);
      await submitHyphenVariant(tester, rename: false);
      expect(controller.error, isNull);
      expect(controller.activeSelectedProject?.name, '$prefix Alpha-Beta');

      await openVariantDialog(tester, rename: true);
      expect(find.text('$prefix '), findsOneWidget);
      final Finder renameField = variantNameField();
      final TextEditingController renameInput = tester
          .widget<TextField>(renameField)
          .controller!;
      expect(renameInput.text, 'Alpha-Beta');
      await tester.enterText(renameField, 'Alpha-Beta-');
      expect(renameInput.text, 'Alpha-Beta-');
      await tester.enterText(renameField, 'Alpha-Beta-Gamma');
      await submitHyphenVariant(tester, rename: true);
      expect(controller.error, isNull);
      expect(
        controller.activeSelectedProject?.name,
        '$prefix Alpha-Beta-Gamma',
      );
    });

    testWidgets('INTERIOR-HYPHENS-UI $area rejects invalid commits', (
      WidgetTester tester,
    ) async {
      if (custom) {
        final CustomLesson lesson = (await tester.runAsync(
          () => controller.customLessons.createLesson('Hyphen invalid', 'Start'),
        ))!;
        controller
          ..tab = LessonTab.myLessons
          ..availableCustomLessons = <CustomLesson>[lesson]
          ..selectedCustomLesson = lesson
          ..availableCustomProjects = lesson.projects
          ..selectedCustomProject = lesson.firstProject;
      } else {
        await prepareRealLesson(tester, 'c01_p302_a_hyphen_invalid');
      }
      await pumpPage(tester);
      final String originalId = controller.activeSelectedProject!.id;
      for (final String invalid in <String>[
        '-Alpha',
        'Alpha-',
        'Alpha--Beta',
      ]) {
        await openVariantDialog(tester);
        final Finder field = variantNameField();
        await tester.enterText(field, invalid);
        expect(tester.widget<TextField>(field).controller!.text, invalid);
        await submitHyphenVariant(tester, rename: false);
        expect(controller.error, isNotNull);
        expect(controller.activeSelectedProject?.id, originalId);
        expect(
          custom
              ? controller.availableCustomProjects
              : controller.availableProjects,
          hasLength(1),
        );
      }
      await tester.runAsync(() => controller.createVariant('Valid'));
      await tester.pumpAndSettle();
      final String validName = controller.activeSelectedProject!.name;
      for (final String invalid in <String>[
        '-Alpha',
        'Alpha-',
        'Alpha--Beta',
      ]) {
        await openVariantDialog(tester, rename: true);
        final Finder field = variantNameField();
        await tester.enterText(field, invalid);
        expect(tester.widget<TextField>(field).controller!.text, invalid);
        await submitHyphenVariant(tester, rename: true);
        expect(controller.error, isNotNull);
        expect(controller.activeSelectedProject?.name, validName);
      }
    });
  }

  testWidgets('INTERIOR-HYPHENS-UI variant deletion and replacement', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p303_a_hyphen_editing');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();
    await tester.enterText(field, 'Alpha-Beta');
    await tester.showKeyboard(field);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    expect(input.text, 'Alpha-Beta');
    input.selection = const TextSelection.collapsed(offset: 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(input.text, 'AlphaBeta');
    await tester.enterText(field, 'Alpha-Beta');
    input.selection = const TextSelection.collapsed(offset: 5);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(input.text, 'AlphaBeta');
    await tester.enterText(field, 'Alpha-Beta');
    input.selection = const TextSelection(baseOffset: 4, extentOffset: 7);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'AlphXeta',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    await tester.pump();
    expect(input.text, 'AlphXeta');
    await tester.enterText(field, 'Alpha--Beta');
    expect(input.text, 'Alpha--Beta');
    input.selection = const TextSelection.collapsed(offset: 6);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(input.text, 'Alpha-Beta');
    await tester.enterText(field, 'A-B');
    input.selection = const TextSelection.collapsed(offset: 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(input.text, '-B');
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(input.text, 'B');
    await tester.enterText(field, 'Alpha - Beta');
    expect(input.text, 'Alpha - Beta');
  });

  testWidgets('INTERIOR-HYPHENS-UI initial My Learning project', (
    WidgetTester tester,
  ) async {
    controller.tab = LessonTab.myLessons;
    await pumpPage(tester);
    for (final String name in <String>[
      '-Alpha',
      'Alpha-',
      'Alpha--Beta',
      'Alpha-Beta',
    ]) {
      await tester.tap(find.text('New Lesson'));
      await tester.pumpAndSettle();
      final Finder lesson = find.widgetWithText(TextField, 'Lesson name');
      final Finder project = find.widgetWithText(
        TextField,
        'Initial project name',
      );
      await tester.enterText(lesson, 'Alpha--Beta');
      await tester.enterText(project, name);
      (String, String)? submitted;
      controller.createLessonHandler = (String lesson, String project) async {
        submitted = (lesson, project);
      };
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(submitted, ('Alpha--Beta', name));
      controller.createLessonHandler = null;
      await tester.runAsync(
        () => controller.createCustomLesson(submitted!.$1, submitted!.$2),
      );
      await tester.pumpAndSettle();
      if (name == 'Alpha-Beta') {
        expect(controller.error, isNull);
        expect(controller.selectedCustomLesson?.name, 'Alpha--Beta');
        expect(controller.selectedCustomProject?.name, 'A Alpha-Beta');
      } else {
        expect(controller.error, isNotNull, reason: name);
        expect(controller.availableCustomLessons, isEmpty, reason: name);
      }
    }
  });

  testWidgets('INTERIOR-HYPHENS-UI initial dialog survives submission rebuild', (
    WidgetTester tester,
  ) async {
    controller.tab = LessonTab.myLessons;
    controller.createLessonHandler = (String lesson, String project) async {
      controller.notifyListeners();
    };
    await pumpPage(tester);
    await tester.tap(find.text('New Lesson'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Lesson name'),
      'Lesson',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Initial project name'),
      'Alpha-Beta',
    );
    await tester.tap(find.text('Create'));
    await tester.pumpAndSettle();
    expect(find.text('New Custom Lesson'), findsNothing);
  });

  testWidgets('NAME-01..18 filters ordinary typing using the ASCII contract', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p005_a_name_filter');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();

    Future<String> typeOrdinarily(String input) async {
      await tester.enterText(field, '');
      var value = '';
      for (final int rune in input.runes) {
        await tester.enterText(field, '$value${String.fromCharCode(rune)}');
        await tester.pump();
        value = tester.widget<TextField>(field).controller!.text;
      }
      return value;
    }

    final Map<String, String> observed = <String, String>{
      'MiXeD_Name09': await typeOrdinarily('MiXeD_Name09'),
      '1First': await typeOrdinarily('1First'),
      '_First': await typeOrdinarily('_First'),
      'A b-Cé': await typeOrdinarily('A b-Cé'),
      'Name_': await typeOrdinarily('Name_'),
    };

    expect(observed, <String, String>{
      'MiXeD_Name09': 'MiXeDName09',
      '1First': 'First',
      '_First': 'First',
      'A b-Cé': 'A b-C',
      'Name_': 'Name',
    });
  });

  testWidgets('NAME-19..20 editing preserves caret and selected replacement', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p006_a_name_selection');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();
    await tester.enterText(field, 'AB');
    await tester.tap(field);
    await tester.showKeyboard(field);

    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    input.value = const TextEditingValue(
      text: 'AB',
      selection: TextSelection.collapsed(offset: 1),
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'A9B',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(input.text, 'A9B');
    expect(input.selection, const TextSelection.collapsed(offset: 2));

    input.value = const TextEditingValue(
      text: 'AB',
      selection: TextSelection(baseOffset: 1, extentOffset: 2),
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: 'A9',
        selection: TextSelection.collapsed(offset: 2),
      ),
    );
    await tester.pump();
    expect(input.text, 'A9');
  });

  testWidgets(
    'NAME-21..23 invalid paste preserves text, caret, and selection',
    (WidgetTester tester) async {
      await prepareRealLesson(tester, 'c01_p007_a_name_paste');
      await pumpPage(tester);
      await openVariantDialog(tester);
      final Finder field = variantNameField();
      await tester.enterText(field, 'Keep');
      await tester.tap(field);
      await tester.showKeyboard(field);
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;
      const TextSelection originalSelection = TextSelection(
        baseOffset: 1,
        extentOffset: 3,
      );
      input.value = const TextEditingValue(
        text: 'Keep',
        selection: originalSelection,
      );

      await pasteIntoField(tester, field, '_bad');

      expect(
        input.value,
        const TextEditingValue(text: 'Keep', selection: originalSelection),
      );
    },
  );

  testWidgets('NAME-34..35 accepts 40 characters under a one-letter prefix', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p008_a_name_one_letter_limit');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final String description = 'A' * 40;
    await tester.enterText(variantNameField(), description);
    final String entered = tester
        .widget<TextField>(variantNameField())
        .controller!
        .text;
    await tester.runAsync(() => controller.createVariant(entered));
    await tester.pumpAndSettle();

    expect(controller.selectedProject?.name, 'A $description');
    expect(controller.selectedProject?.name.length, 42);
  });

  testWidgets('NAME-39..41 accepts 40 characters under a two-letter prefix', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p009_a_name_two_letter_limit',
    );
    await seedSurvivingProject(tester, prepared.$1, 26, 'Boundary');
    controller.availableProjects = (await tester.runAsync(
      () => controller.projects.discoverProjects(prepared.$1),
    ))!;
    await pumpPage(tester);
    await openVariantDialog(tester);
    final String description = 'B' * 40;
    await tester.enterText(variantNameField(), description);
    final String entered = tester
        .widget<TextField>(variantNameField())
        .controller!
        .text;
    await tester.runAsync(() => controller.createVariant(entered));
    await tester.pumpAndSettle();

    expect(controller.selectedProject?.name, 'AA $description');
    expect(controller.selectedProject?.name.length, 43);
  });

  final List<(String, String, String, bool)> diagnosticCases =
      <(String, String, String, bool)>[
        ('NAME-42', '', 'empty', false),
        ('NAME-43', '_Name', 'letter', false),
        ('NAME-44', '1Name', 'letter', false),
        ('NAME-45', 'Name  With Spaces', 'space', false),
        ('NAME-46', 'Name--With-Hyphen', 'hyphen', false),
        ('NAME-47', 'Name_', 'underscore', false),
        ('NAME-48', 'Nämé', 'ASCII', false),
        ('NAME-49', 'A' * 41, '40', false),
        ('NAME-50', 'Hello!', 'ASCII', false),
        ('NAME-51', 'A_B', 'underscore', false),
        ('NAME-52', 'A' * 41, '40', true),
      ];
  for (final (String, String, String, bool) entry in diagnosticCases) {
    testWidgets('${entry.$1} reports the attempted name and failure reason', (
      WidgetTester tester,
    ) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p${entry.$1.substring(5)}_a_diagnostic',
      );
      await pumpPage(tester);
      final Map<String, String> before = await snapshotTree(
        tester,
        fixture.root,
      );

      await tester.runAsync(() => controller.createVariant(entry.$2));
      await tester.pumpAndSettle();

      final String message = controller.error ?? '';
      final String attempted = entry.$2.isEmpty ? '""' : '"${entry.$2}"';
      final Finder selectable = find.byWidgetPredicate(
        (Widget widget) => widget is SelectableText && widget.data == message,
      );
      final List<String> defects = <String>[
        if (!message.contains(attempted))
          'diagnostic does not include $attempted',
        if (!message.toLowerCase().contains(entry.$3.toLowerCase()))
          'diagnostic does not identify ${entry.$3}',
        if (selectable.evaluate().isEmpty) 'diagnostic is not selectable',
        if (message.isEmpty) 'no diagnostic was displayed',
      ];
      expect(await snapshotTree(tester, fixture.root), before);
      expect(controller.activeSelectedProject?.id, prepared.$2.id);
      expect(defects, isEmpty);
    });
  }

  testWidgets('NAME-61 over-limit input is not silently truncated', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p021_a_no_silent_truncation');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();
    final String attempted = 'Q' * 41;
    await typeWithKeyboard(tester, field, attempted, LogicalKeyboardKey.keyQ);
    final String visibleValue = tester
        .widget<TextField>(field)
        .controller!
        .text;

    await tester.runAsync(() => controller.createVariant(attempted));
    await tester.pumpAndSettle();

    expect(visibleValue, 'Q' * 40);
    expect(controller.availableProjects, hasLength(1));
    expect(controller.error, isNotNull);
  });

  testWidgets('NAME-61A keyboard typing preserves the one-letter boundary', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p028_a_name61a');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();

    await typeWithKeyboard(tester, field, 'a' * 40, LogicalKeyboardKey.keyA);
    final TextEditingValue atBoundary = tester
        .widget<TextField>(field)
        .controller!
        .value;
    await typeWithKeyboard(tester, field, 'b', LogicalKeyboardKey.keyB);
    final TextEditingValue beyondBoundary = tester
        .widget<TextField>(field)
        .controller!
        .value;

    expect(atBoundary.text, 'a' * 40);
    expect(atBoundary.selection, const TextSelection.collapsed(offset: 40));
    expect(beyondBoundary.text, 'a' * 40);
    expect(beyondBoundary.selection, const TextSelection.collapsed(offset: 40));
  });

  testWidgets('NAME-61B keyboard typing preserves the two-letter boundary', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p029_a_name61b',
    );
    await seedSurvivingProject(tester, prepared.$1, 26, 'Boundary');
    controller.availableProjects = (await tester.runAsync(
      () => controller.projects.discoverProjects(prepared.$1),
    ))!;
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();

    await typeWithKeyboard(tester, field, 'a' * 40, LogicalKeyboardKey.keyA);
    final TextEditingValue atBoundary = tester
        .widget<TextField>(field)
        .controller!
        .value;
    await typeWithKeyboard(tester, field, 'b', LogicalKeyboardKey.keyB);
    final TextEditingValue beyondBoundary = tester
        .widget<TextField>(field)
        .controller!
        .value;

    expect(atBoundary.text, 'a' * 40);
    expect(atBoundary.selection, const TextSelection.collapsed(offset: 40));
    expect(beyondBoundary.text, 'a' * 40);
    expect(beyondBoundary.selection, const TextSelection.collapsed(offset: 40));
  });

  testWidgets('NAME-61C oversized clipboard paste is rejected atomically', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p030_a_name61c');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();
    await tester.tap(field);
    await tester.showKeyboard(field);

    await pasteIntoField(tester, field, 'a' * 41);

    final TextEditingValue value = tester
        .widget<TextField>(field)
        .controller!
        .value;
    expect(value.text, isEmpty);
    expect(value.selection, const TextSelection.collapsed(offset: 0));
  });

  testWidgets(
    'NAME-61D overlength selection replacement preserves text and selection',
    (WidgetTester tester) async {
      await prepareRealLesson(tester, 'c01_p031_a_name61d');
      await pumpPage(tester);
      await openVariantDialog(tester);
      final Finder field = variantNameField();
      await typeWithKeyboard(tester, field, 'a' * 40, LogicalKeyboardKey.keyA);
      await moveCaretTo(tester, 10);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      for (int index = 0; index < 10; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;
      final TextEditingValue before = input.value;

      await pasteIntoField(tester, field, 'b' * 11);

      expect(input.value, before);
    },
  );

  testWidgets('NAME-61E middle insertion does not discard existing text', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p032_a_name61e');
    await pumpPage(tester);
    await openVariantDialog(tester);
    final Finder field = variantNameField();
    await typeWithKeyboard(tester, field, 'a' * 39, LogicalKeyboardKey.keyA);
    await moveCaretTo(tester, 19);

    await typeWithKeyboard(tester, field, 'b', LogicalKeyboardKey.keyB);

    final TextEditingValue value = tester
        .widget<TextField>(field)
        .controller!
        .value;
    expect(value.text, '${'a' * 19}b${'a' * 20}');
    expect(value.selection, const TextSelection.collapsed(offset: 20));
  });

  testWidgets(
    'NAME-61F controller rejects 41 characters without consuming prefix D',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p033_a_name61f',
      );
      final Map<String, String> before = await snapshotTree(
        tester,
        fixture.root,
      );

      await tester.runAsync(() => controller.createVariant('a' * 41));

      final List<Project> projectsAfter = (await tester.runAsync(
        () => controller.projects.discoverProjects(prepared.$1),
      ))!;
      expect(projectsAfter, hasLength(1));
      expect(projectsAfter.single.isOriginal, isTrue);
      expect(await snapshotTree(tester, fixture.root), before);
      expect(controller.error, isNotNull);
    },
  );

  testWidgets('NAME-61G ordinary and custom stores reject 41 characters', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) ordinary = await prepareRealLesson(
      tester,
      'c01_p034_a_name61g',
    );
    final CustomLesson custom = (await tester.runAsync(
      () => controller.customLessons.createLesson(
        'NAME-61 custom store',
        'Original',
      ),
    ))!;
    final Map<String, String> before = await snapshotTree(tester, fixture.root);

    Object? ordinaryError;
    Object? customError;
    await tester.runAsync(() async {
      try {
        await controller.projects.createVariant(ordinary.$2, 'a' * 41);
      } catch (error) {
        ordinaryError = error;
      }
      try {
        await controller.customLessons.createVariant(
          custom.projects.single,
          'a' * 41,
        );
      } catch (error) {
        customError = error;
      }
    });

    final List<Project> ordinaryProjects = (await tester.runAsync(
      () => controller.projects.discoverProjects(ordinary.$1),
    ))!;
    final List<CustomLesson> customLessons = (await tester.runAsync(
      () => controller.customLessons.discoverLessons(),
    ))!;
    expect(ordinaryError, isA<Exception>());
    expect(customError, isA<Exception>());
    expect(ordinaryProjects, hasLength(1));
    expect(customLessons.single.projects, hasLength(1));
    expect(await snapshotTree(tester, fixture.root), before);
  });

  testWidgets(
    'NAME-61H successful 40-character boundary retains all source characters',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p035_a_name61h',
      );
      await seedSurvivingProject(tester, prepared.$1, 3, 'Boundary');
      controller.availableProjects = (await tester.runAsync(
        () => controller.projects.discoverProjects(prepared.$1),
      ))!;
      await pumpPage(tester);
      await openVariantDialog(tester);
      final Finder field = variantNameField();
      final String description = 'a' * 40;
      await typeWithKeyboard(
        tester,
        field,
        description,
        LogicalKeyboardKey.keyA,
      );
      final TextEditingValue beforeCreate = tester
          .widget<TextField>(field)
          .controller!
          .value;
      expect(beforeCreate.text, description);
      expect(beforeCreate.selection, const TextSelection.collapsed(offset: 40));

      String? submittedName;
      controller.createVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      expect(submittedName, description);
      final Project created = (await tester.runAsync(
        () => controller.projects.createVariant(prepared.$2, submittedName!),
      ))!;

      expect(created.name, 'D $description');
      expect(created.name.length, 42);
      expect(created.name.substring(2), description);
    },
  );

  testWidgets('UI-06..07 dialog fits 38 characters without resizing', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p022_a_dialog_geometry');
    await loadJetBrainsMono(tester);
    await pumpPage(tester, size: const Size(1280, 800));
    await openVariantDialog(tester);
    final Rect before = tester.getRect(find.byType(AlertDialog));
    final Finder field = variantNameField();
    final Rect fieldRect = tester.getRect(field);
    final TextStyle style = tester.widget<TextField>(field).style!;
    final String exemplar = 'Project_Name09' * 2 + 'ProjectNam';
    final TextPainter textPainter = TextPainter(
      text: TextSpan(text: exemplar, style: style),
      textDirection: TextDirection.ltr,
    )..layout();

    expect(textPainter.text!.toPlainText().length, 38);
    expect(fieldRect.width, 475);
    expect(textPainter.width, lessThan(fieldRect.width));
    await tester.enterText(field, 'P' * 38);
    await tester.pump();
    final TextField textField = tester.widget<TextField>(field);
    expect(textField.controller!.text, 'P' * 38);
    expect(
      textField.controller!.selection,
      const TextSelection.collapsed(offset: 38),
    );
    final Rect after = tester.getRect(find.byType(AlertDialog));
    expect(after.size, before.size);
  });

  testWidgets('variant dialogs use a shared narrower width for 40 characters', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project, Project) prepared = await prepareRenameTarget(
      tester,
      'c01_p218_a_variant_dialog_geometry',
      'Existing',
    );
    await loadJetBrainsMono(tester);
    await pumpPage(tester, size: const Size(1280, 720));
    await openVariantDialog(tester);
    final double newWidth = tester
        .widget<SizedBox>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byWidgetPredicate(
              (Widget widget) =>
                  widget is SizedBox &&
                  widget.width != null &&
                  widget.child is Column,
            ),
          ),
        )
        .width!;
    final TextField newField = tester.widget<TextField>(variantNameField());
    final TextStyle newStyle = newField.style!;
    await tester.enterText(variantNameField(), 'W' * 40);
    await tester.pump();
    expect(newField.controller!.text, 'W' * 40);
    expect(tester.getRect(variantNameField()).width, 475);
    expect(find.text('B '), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Create'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    await seedSurvivingProject(tester, prepared.$1, 26, 'Boundary');
    controller.availableProjects = (await tester.runAsync(
      () => controller.projects.discoverProjects(prepared.$1),
    ))!;
    controller.selectedProject = prepared.$2;
    controller.notifyListeners();
    await tester.pump();
    await openVariantDialog(tester);
    expect(find.text('AA '), findsOneWidget);
    expect(
      tester
          .widget<SizedBox>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byWidgetPredicate(
                (Widget widget) =>
                    widget is SizedBox &&
                    widget.width != null &&
                    widget.child is Column,
              ),
            ),
          )
          .width,
      newWidth,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    controller.selectedProject = prepared.$3;
    controller.notifyListeners();
    await tester.pump();
    await openVariantDialog(tester, rename: true);
    final double renameWidth = tester
        .widget<SizedBox>(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.byWidgetPredicate(
              (Widget widget) =>
                  widget is SizedBox &&
                  widget.width != null &&
                  widget.child is Column,
            ),
          ),
        )
        .width!;
    final TextField renameField = tester.widget<TextField>(variantNameField());
    final TextStyle renameStyle = renameField.style!;
    await tester.enterText(variantNameField(), 'M' * 40);
    await tester.pump();
    expect(renameField.controller!.text, 'M' * 40);
    expect(find.text('A '), findsOneWidget);
    expect(
      find.descendant(of: variantNameField(), matching: find.text('A ')),
      findsNothing,
    );
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Rename'), findsOneWidget);

    expect(renameStyle, newStyle);
    expect(tester.getRect(variantNameField()).width, 475);
    expect(newWidth, renameWidth);
    expect(newWidth, 545);
    expect(renameWidth, 545);
  });

  testWidgets('variant dialog fields render JetBrains Mono', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project, Project) prepared = await prepareRenameTarget(
      tester,
      'c01_p220_a_variant_font',
      'Existing',
    );
    await loadJetBrainsMono(tester);
    await pumpPage(tester, size: const Size(1280, 720));
    await openVariantDialog(tester);
    final TextStyle? createStyle = tester
        .widget<TextField>(variantNameField())
        .style;
    expect(createStyle?.fontFamily, 'JetBrains Mono');
    expect(
      createStyle?.fontSize,
      Theme.of(tester.element(variantNameField()))
          .textTheme
          .bodyLarge
          ?.fontSize,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    controller.selectedProject = prepared.$3;
    controller.notifyListeners();
    await tester.pump();
    await openVariantDialog(tester, rename: true);
    final TextStyle? renameStyle = tester
        .widget<TextField>(variantNameField())
        .style;
    expect(renameStyle?.fontFamily, 'JetBrains Mono');
    expect(renameStyle?.fontSize, createStyle?.fontSize);
  });

  test('JetBrains Mono asset is actually bundled and loadable', () async {
    final ByteData font = await rootBundle.load(
      'assets/fonts/JetBrainsMono-Regular.ttf',
    );

    expect(font.lengthInBytes, greaterThan(10000));
  });

  testWidgets(
    'JetBrains Mono dialogs fit 40 characters with padding and clear control',
    (WidgetTester tester) async {
      final (Lesson, Project, Project) prepared = await prepareRenameTarget(
        tester,
        'c01_p221_a_variant_font_geometry',
        'Existing',
      );
      await loadJetBrainsMono(tester);
      await pumpPage(tester, size: const Size(1280, 720));

      for (final bool rename in <bool>[false, true]) {
        controller.selectedProject = rename ? prepared.$3 : prepared.$2;
        controller.notifyListeners();
        await tester.pump();
        await openVariantDialog(tester, rename: rename);
        final Finder field = variantNameField();
        final TextField textField = tester.widget<TextField>(field);
        final TextStyle style = textField.style!;
        await tester.enterText(field, 'W' * 40);
        await tester.pump();
        final TextPainter painter = TextPainter(
          text: TextSpan(text: 'W' * 40, style: style),
          textDirection: TextDirection.ltr,
        )..layout();
        final Rect fieldRect = tester.getRect(field);
        final Rect clearRect = tester.getRect(
          find.byTooltip('Clear variant name'),
        );
        final Rect dialogRect = tester.getRect(find.byType(AlertDialog));

        expect(style.fontFamily, 'JetBrains Mono');
        expect(fieldRect.width, 475);
        tester
            .state<EditableTextState>(
              find.descendant(of: field, matching: find.byType(EditableText)),
            )
            .bringIntoView(const TextPosition(offset: 40));
        await tester.pump();
        final ScrollableState scrollable = tester.state<ScrollableState>(
          find.descendant(of: field, matching: find.byType(Scrollable)),
        );
        expect(scrollable.position.maxScrollExtent, 0);
        expect(textField.controller!.text, 'W' * 40);
        expect(
          textField.controller!.selection,
          const TextSelection.collapsed(offset: 40),
        );
        expect(painter.width, lessThanOrEqualTo(fieldRect.width));
        expect(clearRect.left, greaterThanOrEqualTo(fieldRect.right));
        expect(dialogRect.contains(clearRect.center), isTrue);
        expect(find.text('Cancel'), findsOneWidget);
        expect(find.text(rename ? 'Rename' : 'Create'), findsOneWidget);
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('Delete confirmation uses Program Variant title', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project, Project) prepared = await prepareLessonWithVariant(
      tester,
      'c01_p219_a_delete_dialog_title',
    );
    controller
      ..availableProjects = <Project>[prepared.$2, prepared.$3]
      ..selectedProject = prepared.$3;
    await pumpPage(tester);
    await tester.tap(deleteVariantAction());
    await tester.pumpAndSettle();

    expect(find.text('Delete Program Variant'), findsOneWidget);
    expect(find.text('Delete Variant?'), findsNothing);
    expect(find.text('Cancel'), findsOneWidget);
    expect(find.text('Delete Variant'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  testWidgets('UI-08 validation feedback remains selectable and on-screen', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p023_a_dialog_feedback');
    await pumpPage(tester, size: const Size(1280, 800));
    await openVariantDialog(tester);
    await tester.enterText(variantNameField(), 'Invalid_');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.createVariant('Invalid_'));
    await tester.pumpAndSettle();

    final Finder feedback = find.byWidgetPredicate(
      (Widget widget) =>
          widget is SelectableText && widget.data == controller.error,
    );
    final Rect rect = tester.getRect(feedback);
    expect(feedback, findsOneWidget);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(1280));
    expect(rect.bottom, lessThanOrEqualTo(800));
  });

  testWidgets('UI-09 dialog action buttons are not clipped', (
    WidgetTester tester,
  ) async {
    await prepareRealLesson(tester, 'c01_p024_a_dialog_buttons');
    await pumpPage(tester, size: const Size(1280, 800));
    await openVariantDialog(tester);
    final Rect dialog = tester.getRect(find.byType(AlertDialog));
    for (final String action in <String>['Cancel', 'Create']) {
      final Offset center = tester.getCenter(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(action),
        ),
      );
      expect(dialog.contains(center), isTrue);
    }
  });

  testWidgets(
    'ORDER-01..04 rendered Project List follows descending sequence',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p025_a_ordered_projects',
      );
      final List<(int, String)> sequenceNames = <(int, String)>[
        (1, 'Zulu'),
        (26, 'Alpha'),
        (27, 'Middle'),
        (28, 'AfterAA'),
        (52, 'AfterAZ'),
        (53, 'AfterBA'),
        (702, 'Last'),
      ];
      for (final (int sequence, String name) in sequenceNames) {
        await seedSurvivingProject(tester, prepared.$1, sequence, name);
      }
      final List<Project> discovered = (await tester.runAsync(
        () => controller.projects.discoverProjects(prepared.$1),
      ))!;
      controller
        ..availableProjects = discovered
        ..selectedProject = prepared.$2;
      await pumpPage(tester, size: const Size(1280, 1200));

      final Finder projectList = find.byType(ListView).last;
      final List<ListTile> rendered = tester
          .widgetList<ListTile>(
            find.descendant(of: projectList, matching: find.byType(ListTile)),
          )
          .toList();
      final List<String> names = rendered
          .map<ListTile>((ListTile tile) => tile)
          .map<String>((ListTile tile) => (tile.title! as Text).data!)
          .toList();

      expect(names, <String>[
        'Original',
        'ZZ Last',
        'BA AfterBA',
        'AZ AfterAZ',
        'AB AfterAA',
        'AA Middle',
        'Z Alpha',
        'A Zulu',
      ]);
    },
  );

  testWidgets('RENAME-01 textbox contains only description and shows prefix', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p026_a_rename_dialog',
    );
    Project target = prepared.$2;
    target = (await tester.runAsync(() async {
      for (final String name in <String>[
        'First',
        'Second',
        'Third',
        'Fourth',
        'MixedCaseTest',
      ]) {
        target = await controller.projects.createVariant(target, name);
      }
      controller
        ..availableProjects = await controller.projects.discoverProjects(
          prepared.$1,
        )
        ..selectedProject = target;
      return target;
    }))!;
    await pumpPage(tester);
    await openVariantDialog(tester, rename: true);

    final String text = tester
        .widget<TextField>(variantNameField())
        .controller!
        .text;
    final bool prefixVisible = find.text('E ').evaluate().isNotEmpty;

    expect((text, prefixVisible), ('MixedCaseTest', true));
  });

  group('RENAME-RED', () {
    testWidgets('selection replacement rejects spaces and remains editable', (
      WidgetTester tester,
    ) async {
      const String original = 'my next one and 9 another one';
      final (Lesson, Project, Project) prepared = await prepareRenameTarget(
        tester,
        'c01_p217_a_rename_red_selection_recovery',
        original,
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;
      await tester.tap(field);
      await tester.showKeyboard(field);
      const TextSelection selectedAnother = TextSelection(
        baseOffset: 18,
        extentOffset: 25,
      );
      input.selection = selectedAnother;
      await tester.pump();

      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: original.replaceRange(18, 25, '  '),
          selection: const TextSelection.collapsed(offset: 20),
        ),
      );
      await tester.pump();

      expect(input.value.text, original);
      expect(input.value.selection, selectedAnother);

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(input.value.text, 'my next one and 9 one');
      expect(input.value.selection, const TextSelection.collapsed(offset: 18));

      input.value = const TextEditingValue(
        text: original,
        selection: selectedAnother,
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
      await tester.pump();
      expect(input.value.text, 'my next one and 9 one');
      expect(input.value.selection, const TextSelection.collapsed(offset: 18));

      input.value = const TextEditingValue(
        text: original,
        selection: selectedAnother,
      );
      await tester.pump();
      await typeWithKeyboard(tester, field, 'final', LogicalKeyboardKey.keyF);
      expect(input.value.text, 'my next one and 9 final one');
      expect(input.value.selection, const TextSelection.collapsed(offset: 23));

      String? submittedName;
      controller.renameVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Rename'));
      await tester.pump();
      expect(submittedName, 'my next one and 9 final one');
      expect(controller.selectedProject?.id, prepared.$3.id);
    });

    testWidgets('rejects a second SPACE without blocking letters or digits', (
      WidgetTester tester,
    ) async {
      await prepareRenameTarget(
        tester,
        'c01_p216_a_rename_red_repeated_space',
        'Existing',
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();
      await tester.enterText(field, 'Hello');
      await tester.tap(field);
      await tester.showKeyboard(field);

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Hello ',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );
      await tester.pump();
      expect(
        tester.widget<TextField>(field).controller!.value,
        const TextEditingValue(
          text: 'Hello ',
          selection: TextSelection.collapsed(offset: 6),
        ),
      );

      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Hello  ',
          selection: TextSelection.collapsed(offset: 7),
        ),
      );
      await tester.pump();
      final TextEditingValue afterRejectedSpace = tester
          .widget<TextField>(field)
          .controller!
          .value;
      expect(afterRejectedSpace.text, 'Hello ');
      expect(
        afterRejectedSpace.selection,
        const TextSelection.collapsed(offset: 6),
      );

      String proposed = 'Hello ';
      for (final String character in 'World2'.split('')) {
        proposed += character;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: proposed,
            selection: TextSelection.collapsed(offset: proposed.length),
          ),
        );
        await tester.pump();
      }

      final TextEditingValue completed = tester
          .widget<TextField>(field)
          .controller!
          .value;
      expect(completed.text, 'Hello World2');
      expect(completed.selection, const TextSelection.collapsed(offset: 12));

      String? submittedName;
      controller.renameVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Rename'));
      await tester.pump();
      expect(submittedName, 'Hello World2');
    });

    testWidgets('A dialog title is Rename Program Variant', (
      WidgetTester tester,
    ) async {
      await prepareRenameTarget(
        tester,
        'c01_p210_a_rename_red_title',
        'Existing',
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);

      expect(find.text('Rename Program Variant'), findsOneWidget);
      expect(find.text('Rename Variant'), findsNothing);
    });

    testWidgets('B appends at the end without replacing existing text', (
      WidgetTester tester,
    ) async {
      final (Lesson, Project, Project) prepared = await prepareRenameTarget(
        tester,
        'c01_p211_a_rename_red_append',
        'a' * 39,
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();
      await tester.tap(field);
      await tester.showKeyboard(field);
      await moveCaretTo(tester, 39);
      await typeWithKeyboard(tester, field, 'b', LogicalKeyboardKey.keyB);

      final TextEditingValue edited = tester
          .widget<TextField>(field)
          .controller!
          .value;
      expect(edited.text, '${'a' * 39}b');
      expect(edited.selection, const TextSelection.collapsed(offset: 40));

      String? submittedName;
      controller.renameVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Rename'));
      await settleVariantCallback(tester);

      expect(submittedName, '${'a' * 39}b');
      expect(controller.selectedProject?.id, prepared.$3.id);
    });

    testWidgets('C retains one interior SPACE and saves it', (
      WidgetTester tester,
    ) async {
      final (Lesson, Project, Project) prepared = await prepareRenameTarget(
        tester,
        'c01_p212_a_rename_red_space',
        'Existing',
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();
      await tester.enterText(field, '');
      await typeWithKeyboard(tester, field, 'New', LogicalKeyboardKey.keyN);
      await typeWithKeyboard(tester, field, ' Word', LogicalKeyboardKey.space);

      expect(tester.widget<TextField>(field).controller!.text, 'New Word');
      String? submittedName;
      controller.renameVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Rename'));
      await settleVariantCallback(tester);

      expect(submittedName, 'New Word');
      expect(controller.selectedProject?.id, prepared.$3.id);
    });

    testWidgets('D underscore never produces an accepted rename', (
      WidgetTester tester,
    ) async {
      await prepareRenameTarget(
        tester,
        'c01_p213_a_rename_red_underscore',
        'Existing',
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();
      await tester.enterText(field, '');
      await typeWithKeyboard(
        tester,
        field,
        'Bad_Name',
        LogicalKeyboardKey.keyA,
      );

      final String edited = tester.widget<TextField>(field).controller!.text;
      expect(edited, 'BadName');

      String? submittedName;
      controller.renameVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Rename'));
      await settleVariantCallback(tester);
      expect(submittedName, 'BadName');
      expect(submittedName, isNot(contains('_')));
    });

    testWidgets('E editable description retains the 40-character limit', (
      WidgetTester tester,
    ) async {
      await prepareRenameTarget(
        tester,
        'c01_p214_a_rename_red_limit',
        'Existing',
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();

      await tester.enterText(field, 'a' * 40);
      expect(tester.widget<TextField>(field).controller!.text, 'a' * 40);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyB, character: 'b');
      await tester.pump();
      expect(tester.widget<TextField>(field).controller!.text, 'a' * 40);
    });

    testWidgets('E trailing SPACE stays visible and is trimmed on save', (
      WidgetTester tester,
    ) async {
      final (Lesson, Project, Project) prepared = await prepareRenameTarget(
        tester,
        'c01_p215_a_rename_red_trailing',
        'Existing',
      );
      await pumpPage(tester);
      await openVariantDialog(tester, rename: true);
      final Finder field = variantNameField();
      await tester.enterText(field, 'Updated Name ');

      expect(tester.widget<TextField>(field).controller!.text, 'Updated Name ');
      expect(find.text('A '), findsOneWidget);
      String? submittedName;
      controller.renameVariantHandler = (String name) async {
        submittedName = name;
      };
      await tester.tap(find.text('Rename'));
      await settleVariantCallback(tester);

      expect(submittedName, 'Updated Name');
      expect(controller.selectedProject?.id, prepared.$3.id);
      expect(
        controller.selectedProject?.directory.path,
        prepared.$3.directory.path,
      );
    });
  });

  testWidgets('RENAME-02..03 rename preserves prefix, identity, and source', (
    WidgetTester tester,
  ) async {
    final (Lesson, Project) prepared = await prepareRealLesson(
      tester,
      'c01_p027_a_rename_apply',
    );
    Project target = prepared.$2;
    target = (await tester.runAsync(() async {
      for (final String name in <String>[
        'First',
        'Second',
        'Third',
        'Fourth',
        'MixedCaseTest',
      ]) {
        target = await controller.projects.createVariant(target, name);
      }
      return target;
    }))!;
    const String source = 'saved learner content\n';
    await tester.runAsync(() => target.sourceFile.writeAsString(source));
    final String id = target.id;
    final String directory = target.directory.path;
    final List<Project> discovered = (await tester.runAsync(
      () => controller.projects.discoverProjects(prepared.$1),
    ))!;
    controller
      ..availableProjects = discovered
      ..selectedProject = target;
    await pumpPage(tester);
    await openVariantDialog(tester, rename: true);
    await tester.enterText(variantNameField(), 'New Name');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.renameVariant('New Name'));
    await tester.pumpAndSettle();
    final String renamedSource = await tester.runAsync(
      () => controller.selectedProject!.sourceFile.readAsString(),
    ) as String;

    expect(
      (
        controller.selectedProject?.name,
        controller.selectedProject?.id,
        controller.selectedProject?.directory.path,
        renamedSource,
      ),
      ('E New Name', id, directory, source),
    );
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
    await tester.tap(tile('project for lesson 2'));
    await tester.pumpAndSettle();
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
      expect(
        controller.selectedLesson?.id,
        isIn(<String>['lesson-1', 'lesson-2']),
      );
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
        expect(
          controller.selectedLesson?.id,
          isIn(<String>['lesson-1', 'lesson-2']),
        );
        expect(controller.testVsCode.launchCount, 0);
      }

      load.complete();
      await tester.pumpAndSettle();
      expect(controller.busy, isFalse);
      expect(controller.selectedLesson?.id, 'lesson-2');
      expect(controller.selectedProject, isNull);
      expect(controller.availableProjects.single.originLessonId, 'lesson-2');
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
    expect(controller.selectedProject, isNull);
    expect(controller.availableProjects.single.originLessonId, 'lesson-3');
    expect(find.byKey(const Key('lesson-selection-wait')), findsNothing);
    await thirdSelection;
  });

  testWidgets('DOUBLE-CLICK-01 single click selects without launching', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(2);
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    await tester.tap(find.widgetWithText(ListTile, 'lesson 1'));
    await tester.pump();
    expect(controller.selectedLesson?.id, 'lesson-1');
    await tester.tap(find.widgetWithText(ListTile, 'lesson 2'));
    await tester.pumpAndSettle();

    expect(controller.selectedLesson?.id, 'lesson-2');
    expect(controller.testVsCode.launchCount, 0);
  });

  testWidgets(
    'DOUBLE-CLICK-02..05 variant double click selects and opens target',
    (WidgetTester tester) async {
      controller.availableLessons = lessons(1);
      controller.selectedLesson = controller.availableLessons.single;
      controller.availableProjects = projects(2);
      controller.selectedProject = controller.availableProjects.first;
      makeReadyToLaunch();
      await pumpPage(tester);
      final Project target = controller.availableProjects.last;

      await tester.tap(tile(target.displayName));
      await tester.tap(tile(target.displayName));
      await tester.pumpAndSettle();

      expect(controller.selectedProject?.id, target.id);
      expect(controller.testVsCode.launchedProjectIds, <String>[target.id]);
    },
  );

  testWidgets(
    'DOUBLE-CLICK-RED preserves Original when the row moves between clicks',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p093_a_double_original_stable',
      );
      final List<Project> variants = <Project>[];
      await tester.runAsync(() async {
        Project source = prepared.$2;
        for (int index = 0; index < 8; index++) {
          source = await controller.projects.createVariant(
            source,
            'Variant $index',
          );
          variants.add(source);
        }
      });
      final List<Project> discovered = (await tester.runAsync(
        () => controller.projects.discoverProjects(prepared.$1),
      ))!;
      controller
        ..availableProjects = discovered
        ..selectedProject = prepared.$2;
      makeReadyToLaunch();
      int restoreOperations = 0;
      controller.restoreHandler = () async {
        restoreOperations++;
      };
      await pumpPage(tester, size: const Size(1280, 500));

      final Offset originalCenter = tester.getCenter(tile('Original'));
      await tester.tapAt(originalCenter);
      await tester.pump();
      expect(controller.selectedProject?.id, prepared.$2.id);
      controller.selectedProjectActivity = ProjectActivityState.inactive;

      final ScrollableState projectScroll = tester.state<ScrollableState>(
        find.ancestor(of: tile('Original'), matching: find.byType(Scrollable)),
      );
      projectScroll.position.jumpTo(78);
      await tester.pump();
      await tester.tapAt(originalCenter);
      await tester.pumpAndSettle();

      expect(controller.selectedProject?.id, prepared.$2.id);
      expect(restoreOperations, 1);
    },
  );

  testWidgets(
    'DOUBLE-CLICK-RED preserves Original after project list refresh',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p096_a_double_original_refresh',
      );
      await tester.runAsync(() async {
        Project source = prepared.$2;
        for (int index = 0; index < 8; index++) {
          source = await controller.projects.createVariant(
            source,
            'Refreshed variant $index',
          );
        }
      });
      final List<Project> rediscovered = (await tester.runAsync(
        () => controller.projects.discoverProjects(prepared.$1),
      ))!;
      controller
        ..availableProjects = rediscovered
        ..selectedProject = rediscovered.singleWhere(
          (Project project) => project.isOriginal,
        );
      await tester.runAsync(
        () => controller.selectedProject!.sourceFile.writeAsString(
          'learner edit\n',
        ),
      );
      makeReadyToLaunch();
      int restoreOperations = 0;
      controller.restoreHandler = () async {
        restoreOperations++;
      };
      await pumpPage(tester, size: const Size(1280, 500));

      final Offset originalCenter = tester.getCenter(tile('Original'));
      await tester.tapAt(originalCenter);
      await tester.pump();
      controller.selectedProjectActivity = ProjectActivityState.inactive;

      controller.availableProjects = List<Project>.of(rediscovered);
      controller.notifyListeners();
      await tester.pump();
      final ScrollableState projectScroll = tester.state<ScrollableState>(
        find.ancestor(of: tile('Original'), matching: find.byType(Scrollable)),
      );
      projectScroll.position.jumpTo(78);
      await tester.pump();
      await tester.tapAt(originalCenter);
      await tester.pumpAndSettle();

      expect(controller.selectedProject?.isOriginal, isTrue);
      expect(restoreOperations, 1);
    },
  );

  testWidgets(
    'DOUBLE-CLICK-06 Original double click uses safe restore workflow',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p094_a_double_original',
      );
      await tester.runAsync(
        () => prepared.$2.sourceFile.writeAsString('learner edit\n'),
      );
      makeReadyToLaunch();
      controller
        ..availableProjects = <Project>[prepared.$2]
        ..selectedProject = prepared.$2
        ..selectedProjectActivity = ProjectActivityState.unknown;
      int restoreOperations = 0;
      controller.restoreHandler = () async {
        restoreOperations++;
      };
      await pumpPage(tester);

      await tester.tap(tile('Original'));
      await tester.tap(tile('Original'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(controller.testVsCode.launchCount, 0);
      expect(restoreOperations, 1);
    },
  );

  testWidgets(
    'DOUBLE-CLICK-07 warning copy is exact and previous copy is absent',
    (WidgetTester tester) async {
      final (Lesson, Project) prepared = await prepareRealLesson(
        tester,
        'c01_p095_a_warning_copy',
      );
      controller.selectedProject = prepared.$2;
      await pumpPage(tester);

      expect(
        find.text(
          'Want to keep your edits? Create a new project. Original resets on next open.',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Editable, but changes are discarded at next open.'),
        findsNothing,
      );
    },
  );

  testWidgets(
    'DOUBLE-CLICK-08 repeated clicks do not select an adjacent project',
    (WidgetTester tester) async {
      controller.availableLessons = lessons(1);
      controller.selectedLesson = controller.availableLessons.single;
      controller.availableProjects = projects(3);
      controller.selectedProject = controller.availableProjects.first;
      makeReadyToLaunch();
      await pumpPage(tester);
      final Project target = controller.availableProjects[1];
      final Project adjacent = controller.availableProjects[2];

      await tester.tap(tile(target.displayName));
      await tester.tap(tile(target.displayName));
      await tester.pumpAndSettle();

      expect(controller.selectedProject?.id, target.id);
      expect(controller.selectedProject?.id, isNot(adjacent.id));
      expect(controller.testVsCode.launchedProjectIds, <String>[target.id]);
    },
  );

  testWidgets('DOUBLE-CLICK-09 Open button and Enter still open selected', (
    WidgetTester tester,
  ) async {
    controller.availableLessons = lessons(1);
    controller.selectedLesson = controller.availableLessons.single;
    controller.availableProjects = projects(2);
    controller.selectedProject = controller.availableProjects.last;
    makeReadyToLaunch();
    await pumpPage(tester);
    final Project selected = controller.selectedProject!;

    final FocusNode focus = tester
        .widget<ListTile>(tile(selected.displayName))
        .focusNode!;
    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.testVsCode.launchedProjectIds, <String>[selected.id]);

    controller.testVsCode.launchedProjectIds.clear();
    await tester.tap(find.widgetWithText(FilledButton, 'Open in VS Code'));
    await tester.pumpAndSettle();
    expect(controller.testVsCode.launchedProjectIds, <String>[selected.id]);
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
      find.ancestor(of: tile('project 15'), matching: find.byType(Scrollable)),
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
        .state<ScrollableState>(
          find.ancestor(
            of: tile('project 13'),
            matching: find.byType(Scrollable),
          ),
        )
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
          .state<ScrollableState>(
            find.ancestor(
              of: tile('project 13'),
              matching: find.byType(Scrollable),
            ),
          )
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
        find.ancestor(
          of: find.widgetWithText(ListTile, 'preventing overflow'),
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

  group('COMPACT-CHAPTER-RED', () {
    Finder chapterField() => find.byWidgetPredicate(
      (Widget widget) =>
          widget is TextField && widget.decoration?.labelText == 'Chapter',
    );

    Rect paneRect(WidgetTester tester, String filterLabel) => tester.getRect(
      find.ancestor(
        of: find.widgetWithText(TextField, filterLabel),
        matching: find.byType(Card),
      ),
    );

    void preparePidLayout() {
      controller.availableLessons = lessons(30);
      controller.selectedLesson = controller.availableLessons.first;
      controller.availableProjects = projects(30);
      controller.selectedProject = controller.availableProjects.first;
      controller.status = 'Chapter 01 loaded.';
    }

    List<(Finder, Rect)> pidControls(WidgetTester tester) {
      final List<Finder> finders = <Finder>[
        find.widgetWithText(OutlinedButton, 'PiD Lessons'),
        find.widgetWithText(OutlinedButton, 'My Lessons'),
        chapterField(),
        find.byTooltip('Clear chapter'),
        find.widgetWithText(OutlinedButton, 'Refresh Chapter'),
      ];
      return finders
          .map((Finder finder) => (finder, tester.getRect(finder)))
          .toList();
    }

    testWidgets('COMPACT-CHAPTER-RED-01..05 PiD controls share one band', (
      WidgetTester tester,
    ) async {
      preparePidLayout();
      await pumpPage(tester, size: const Size(1280, 720));

      final List<Rect> controls = pidControls(tester)
          .map(((Finder, Rect) control) => control.$2)
          .toList();
      final double expectedCenter = controls.first.center.dy;
      for (final Rect control in controls.skip(1)) {
        expect(
          (control.center.dy - expectedCenter).abs(),
          lessThanOrEqualTo(2),
        );
      }
      expect(
        controls[2].left - controls[1].right,
        moreOrLessEquals(24, epsilon: 0.1),
      );
      expect(find.byTooltip('Clear chapter'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, 'Refresh Chapter'),
        findsOneWidget,
      );
    });

    testWidgets(
      'COMPACT-CHAPTER-RED-06..10 status and panes move upward and grow',
      (WidgetTester tester) async {
        preparePidLayout();
        await pumpPage(tester, size: const Size(1280, 720));

        final Finder status = find.text('Chapter 01 loaded.');
        final Rect statusRect = tester.getRect(status);
        final List<Rect> controls = pidControls(tester)
            .map(((Finder, Rect) control) => control.$2)
            .toList();
        expect(statusRect.top, greaterThan(controls.first.bottom));

        final Rect lessonsPane = paneRect(tester, 'Filter lessons');
        final Rect projectsPane = paneRect(tester, 'Filter projects');
        final double legacyChapterRowHeight = controls
            .skip(2)
            .map((Rect control) => control.height)
            .reduce(math.max);
        final double legacyPaneTop =
            controls.first.bottom +
            16 +
            legacyChapterRowHeight +
            16 +
            statusRect.height +
            12;
        final double legacyPaneBottom = lessonsPane.bottom;
        final double legacyPaneHeight = legacyPaneBottom - legacyPaneTop;

        expect(lessonsPane.top, lessThanOrEqualTo(legacyPaneTop - 40));
        expect(projectsPane.top, lessThanOrEqualTo(legacyPaneTop - 40));
        expect(lessonsPane.height, greaterThanOrEqualTo(legacyPaneHeight + 40));
        expect(
          projectsPane.height,
          greaterThanOrEqualTo(legacyPaneHeight + 40),
        );
        expect(lessonsPane.height, moreOrLessEquals(projectsPane.height));
        expect(projectsPane.width / lessonsPane.width, closeTo(5 / 4, 0.02));

        final double filterDelta =
            tester
                .getTopLeft(find.widgetWithText(TextField, 'Filter lessons'))
                .dy -
            tester
                .getTopLeft(find.widgetWithText(TextField, 'Filter projects'))
                .dy;
        expect(filterDelta.abs(), lessThan(1));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'COMPACT-CHAPTER-RED-11..13 controls, scrolling, and footer remain usable',
      (WidgetTester tester) async {
        preparePidLayout();
        final List<String> changedChapters = <String>[];
        controller.chapterChangeHandler = (String chapter) async {
          changedChapters.add(chapter);
          return true;
        };
        await pumpPage(tester, size: const Size(1280, 720));

        final Finder clear = find.byTooltip('Clear chapter');
        expect(clear, findsOneWidget);
        await tester.enterText(chapterField(), '02');
        await tester.tap(clear);
        await tester.pump();
        expect(tester.widget<TextField>(chapterField()).controller!.text, '');

        await tester.enterText(chapterField(), '03');
        await tester.tap(
          find.widgetWithText(OutlinedButton, 'Refresh Chapter'),
        );
        await tester.pump();
        expect(changedChapters, <String>['03']);

        final ScrollableState lessonList = tester.state<ScrollableState>(
          find.ancestor(
            of: tile('lesson 1'),
            matching: find.byType(Scrollable),
          ),
        );
        final ScrollableState projectList = tester.state<ScrollableState>(
          find.ancestor(
            of: tile('project 1'),
            matching: find.byType(Scrollable),
          ),
        );
        expect(lessonList.position.maxScrollExtent, greaterThan(0));
        expect(projectList.position.maxScrollExtent, greaterThan(0));
        await tester.tap(tile('lesson 2'));
        await tester.pumpAndSettle();
        expect(controller.selectedLesson?.displayName, 'lesson 2');
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(controller.selectedLesson?.displayName, 'lesson 2');

        expect(
          find.widgetWithText(FilledButton, 'Open in VS Code'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    for (final (String name, LessonTab tab, String? status, String? error)
        in <(String, LessonTab, String?, String?)>[
          ('My Lessons', LessonTab.myLessons, null, null),
          ('status absent', LessonTab.pidLessons, null, null),
          ('error visible', LessonTab.pidLessons, null, 'Chapter failed.'),
        ]) {
      testWidgets('COMPACT-CHAPTER-RED-14..15 $name layout remains valid', (
        WidgetTester tester,
      ) async {
        if (tab == LessonTab.pidLessons) {
          preparePidLayout();
        } else {
          final CustomLesson lesson = CustomLesson(
            id: 'custom-lesson',
            name: 'My Lesson',
            chapter: '01',
            createdAt: DateTime(2026),
            lastOpenedAt: null,
            directory: Directory(fixture.path),
            projects: projects(12),
          );
          controller.tab = LessonTab.myLessons;
          controller.availableCustomLessons = <CustomLesson>[lesson];
          controller.selectedCustomLesson = lesson;
          controller.availableCustomProjects = lesson.projects;
          controller.selectedCustomProject = lesson.projects.first;
        }
        controller.status = status;
        controller.error = error;
        await pumpPage(
          tester,
          size: tab == LessonTab.myLessons
              ? const Size(1280, 720)
              : const Size(1280, 720),
        );

        if (tab == LessonTab.pidLessons) {
          expect(find.byTooltip('Clear chapter'), findsOneWidget);
          expect(
            find.widgetWithText(OutlinedButton, 'Refresh Chapter'),
            findsOneWidget,
          );
          expect(
            find.text('Chapter 01 loaded.'),
            status == null ? findsNothing : findsOneWidget,
          );
        } else {
          expect(find.byTooltip('Clear chapter'), findsNothing);
          expect(
            find.widgetWithText(OutlinedButton, 'Refresh Chapter'),
            findsNothing,
          );
          expect(
            find.widgetWithText(TextField, 'Filter custom lessons'),
            findsOneWidget,
          );
        }
        expect(find.text('Open in VS Code'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('NEW-PROGRAM-VARIANT-RED dialog contract', () {
    testWidgets(
      'shows the exact title and a structural prefix separate from the name',
      (WidgetTester tester) async {
        await prepareRealLesson(tester, 'c01_p036_a_variant_dialog_contract');
        await pumpPage(tester);
        await openVariantDialog(tester);

        final Finder field = variantNameField();
        await tester.enterText(field, 'Hello');
        await tester.pump();
        final TextEditingController input = tester
            .widget<TextField>(field)
            .controller!;
        final Finder prefix = find.byWidgetPredicate(
          (Widget widget) => widget is Text && widget.data == 'A ',
        );
        final Map<String, Object> observed = <String, Object>{
          'title': find.text('New Program Variant').evaluate().length,
          'prefix': prefix.evaluate().length,
          'prefix outside editable field': find
              .descendant(of: field, matching: prefix)
              .evaluate()
              .isNotEmpty,
          'editable field count': field.evaluate().length,
          'editable value': input.text,
        };

        expect(observed, <String, Object>{
          'title': 1,
          'prefix': 1,
          'prefix outside editable field': false,
          'editable field count': 1,
          'editable value': 'Hello',
        });
      },
    );

    testWidgets('keeps typed trailing spaces visible in the editor', (
      WidgetTester tester,
    ) async {
      await prepareRealLesson(tester, 'c01_p037_a_variant_trailing_edit');
      await pumpPage(tester);
      await openVariantDialog(tester);
      final Finder field = variantNameField();

      await tester.enterText(field, 'A1 B2  ');

      expect(tester.widget<TextField>(field).controller!.text, 'A1 B2  ');
    });

    testWidgets('trims trailing U+0020 spaces when submitting the name', (
      WidgetTester tester,
    ) async {
      await prepareRealLesson(tester, 'c01_p038_a_variant_trailing_save');
      await pumpPage(tester);
      await openVariantDialog(tester);
      final Finder field = variantNameField();
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;
      input.text = 'A1 B2  ';
      await tester.pump();
      final List<String> submittedNames = <String>[];
      controller.createVariantHandler = (String name) async {
        submittedNames.add(name);
      };

      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();
      await openVariantDialog(tester);
      final Finder emptyAfterTrimField = variantNameField();
      tester.widget<TextField>(emptyAfterTrimField).controller!.text = '   ';
      await tester.pump();
      await tester.tap(find.text('Create'));
      await tester.pumpAndSettle();

      expect(submittedNames, <String>['A1 B2', '']);
    });
  });
}
