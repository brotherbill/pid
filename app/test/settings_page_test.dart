import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pid/main.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/ui/settings_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _Activity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
}

class _VsCode extends VsCodeIntegration {
  int launches = 0;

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
    launches++;
  }
}

class _ResetUiController extends PidController {
  _ResetUiController({
    required super.lessons,
    required super.settings,
    required super.projects,
    required super.customLessons,
    required super.vsCode,
    this.resetOperation,
    super.executablePath,
  }) {
    busy = false;
  }

  final Future<bool> Function()? resetOperation;
  int resetCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> factoryFreshReset() {
    resetCalls++;
    final Future<bool> Function()? operation = resetOperation;
    return operation == null ? super.factoryFreshReset() : operation();
  }
}

class _MyChapterController extends PidController {
  _MyChapterController(PidController source)
    : super(
        lessons: source.lessons,
        settings: source.settings,
        projects: source.projects,
        customLessons: source.customLessons,
        vsCode: source.vsCode,
      );

  Future<void> initializeForTest() => super.initialize();

  @override
  Future<void> initialize() async {}
}

class _Harness {
  _Harness({
    required this.fixture,
    required this.settingsFile,
    required this.controller,
    required this.vsCode,
  });

  final RepositoryFixture fixture;
  final File settingsFile;
  final PidController controller;
  final _VsCode vsCode;

  static Future<_Harness> create() async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    await fixture.addLesson('c01_p001_a_settings_lesson');
    final File settingsFile = File(
      p.join(fixture.path, 'config', 'PiD', 'settings.json'),
    );
    final _VsCode vsCode = _VsCode();
    final PidController controller = PidController(
      lessons: LessonRepository(fixture.path),
      settings: FileSettingsRepository(settingsFile),
      projects: ProjectStore(
        fixture.path,
        activityMonitor: _Activity(),
      ),
      customLessons: CustomLessonStore(fixture.path),
      vsCode: vsCode,
      executablePath: p.join(fixture.path, 'installation', 'pid'),
    );
    return _Harness(
      fixture: fixture,
      settingsFile: settingsFile,
      controller: controller,
      vsCode: vsCode,
    );
  }

  PidController restart() {
    final _VsCode restartedVsCode = _VsCode();
    return PidController(
      lessons: LessonRepository(fixture.path),
      settings: FileSettingsRepository(settingsFile),
      projects: ProjectStore(
        fixture.path,
        activityMonitor: _Activity(),
      ),
      customLessons: CustomLessonStore(fixture.path),
      vsCode: restartedVsCode,
      executablePath: controller.executablePath,
    );
  }

  _ResetUiController resetUiController({
    Future<bool> Function()? resetOperation,
  }) {
    final ProjectStore projects = ProjectStore(
      fixture.path,
      activityMonitor: _Activity(),
    );
    final CustomLessonStore customLessons = CustomLessonStore(fixture.path);
    final FileSettingsRepository settings = FileSettingsRepository(
      settingsFile,
    );
    return _ResetUiController(
      lessons: LessonRepository(fixture.path),
      settings: settings,
      projects: projects,
      customLessons: customLessons,
      vsCode: _VsCode(),
      executablePath: controller.executablePath,
      resetOperation: resetOperation,
    );
  }

  Future<void> dispose() async {
    controller.dispose();
    await fixture.dispose();
  }
}

void main() {
  late _Harness harness;

  setUp(() async {
    harness = await _Harness.create();
  });

  tearDown(() async {
    await harness.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester, [
    PidController? activeController,
    Size physicalSize = const Size(1280, 900),
  ]) async {
    tester.view.physicalSize = physicalSize;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      PidApp(
        controller: activeController ?? harness.controller,
        startupError: null,
        buildIdentity: null,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openSettings(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
  }

  Future<ScrollPosition> settingsScrollPosition(WidgetTester tester) async {
    final ListView view = tester.widget<ListView>(
      find.byKey(const Key('settings-scroll-view')),
    );
    final ScrollController controller = view.controller!;
    expect(controller.hasClients, isTrue);
    return controller.position;
  }

  Future<void> openScrollableSettings(WidgetTester tester) async {
    await pumpApp(tester, null, const Size(1280, 420));
    await openSettings(tester);
  }

  Future<void> waitForLaunches(WidgetTester tester, int expected) async {
    await tester.pump();
    await tester.runAsync(() async {
      for (var attempt = 0;
          attempt < 100 && harness.vsCode.launches < expected;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
  }

  Finder myChapter(int chapter) =>
      find.byKey(ValueKey<String>('my-learning-chapter-$chapter'));

  Finder titleEditor(int chapter) =>
      find.byKey(ValueKey<String>('my-learning-title-$chapter'));

  late _MyChapterController myChapterController;

  Future<void> pumpMyChapterApp(
    WidgetTester tester, [
    _MyChapterController? activeController,
  ]) async {
    final _MyChapterController current =
        activeController ?? _MyChapterController(harness.controller);
    myChapterController = current;
    addTearDown(current.dispose);
    await tester.runAsync(current.initializeForTest);
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: current, startupError: null)),
    );
    expect(current.busy, isFalse);
    await tester.pumpAndSettle();
  }

  Future<void> openTitleEditor(WidgetTester tester) async {
    await openSettings(tester);
    await tester.tap(find.text('Edit My Learning Chapter Titles'));
    await tester.pumpAndSettle();
  }

  testWidgets('MY-LEARNING-CHAPTER initializes stored ordered chapters', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => harness.controller.settings.saveSelectedChapter('01'),
    );
    await pumpMyChapterApp(tester);
    final Map<String, dynamic> persisted = jsonDecode(
      (await tester.runAsync(() => harness.settingsFile.readAsString()))!,
    ) as Map<String, dynamic>;
    expect(persisted['myLearningChapterTitles'], isA<Map<String, dynamic>>());
    final Map<String, dynamic> titles =
        persisted['myLearningChapterTitles'] as Map<String, dynamic>;
    expect(titles.length, 9);
    for (var chapter = 91; chapter <= 99; chapter++) {
      expect(titles['$chapter'], 'Unknown Title $chapter');
    }

    await tester.runAsync(
      () => myChapterController.changeTab(LessonTab.myLessons),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    for (var chapter = 91; chapter <= 99; chapter++) {
      expect(myChapter(chapter), findsOneWidget);
      if (chapter > 91) {
        expect(
          tester.getTopLeft(myChapter(chapter)).dy,
          greaterThan(tester.getTopLeft(myChapter(chapter - 1)).dy),
        );
      }
    }
    await tester.tap(myChapter(93));
    await tester.pumpAndSettle();
    expect(find.text('No lessons in Chapter 93.'), findsOneWidget);
    expect(myChapterController.chapter, '01');
  });

  testWidgets('MY-LEARNING-CHAPTER filters input and cancel discards edits', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    expect(find.byType(TextField), findsNWidgets(9));
    final Finder field = titleEditor(91);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    expect(input.text, 'Unknown Title 91');
    expect(find.text('24 characters remaining'), findsNWidgets(9));

    await tester.enterText(field, 'Ab ');
    await tester.pump();
    expect(input.text, 'Ab ');
    expect(find.text('37 characters remaining'), findsOneWidget);
    await tester.enterText(field, ' Ab');
    expect(input.text, 'Ab ');
    await tester.enterText(field, 'Ab  c');
    expect(input.text, 'Ab ');
    await tester.enterText(field, 'Ab!');
    expect(input.text, 'Ab ');

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit My Learning Chapter Titles'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(titleEditor(91)).controller!.text,
      'Unknown Title 91',
    );
  });

  testWidgets('MY-LEARNING-CHAPTER validates all titles before saving', (
    WidgetTester tester,
  ) async {
    await tester.runAsync(
      () => harness.controller.settings.saveSelectedChapter('01'),
    );
    await pumpMyChapterApp(tester);
    final String before = (await tester.runAsync(
      () => harness.settingsFile.readAsString(),
    ))!;
    await openTitleEditor(tester);
    await tester.enterText(titleEditor(91), 'ABC');
    await tester.enterText(titleEditor(92), 'A' * 40);
    await tester.enterText(titleEditor(93), 'A' * 41);
    await tester.pump();
    expect(find.text('0 characters remaining'), findsNWidgets(2));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Chapter 93 title must contain between 3 and 40 characters.'),
      findsOneWidget,
    );
    expect(
      tester.widget<TextField>(titleEditor(93)).controller!.text,
      'A' * 41,
    );
    expect(
      await tester.runAsync(() => harness.settingsFile.readAsString()),
      before,
    );

    await tester.enterText(titleEditor(93), '');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Chapter 93 title must contain between 3 and 40 characters.'),
      findsOneWidget,
    );
    expect(
      await tester.runAsync(() => harness.settingsFile.readAsString()),
      before,
    );

    await tester.enterText(titleEditor(93), 'New Title ');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.runAsync(() async {
      for (var attempt = 0;
          attempt < 100 && myChapterController.settingsBusy;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(myChapterController.settingsBusy, isFalse);
    await tester.pumpAndSettle();
    expect(titleEditor(93), findsNothing);
    final Map<String, dynamic> persisted = jsonDecode(
      (await tester.runAsync(() => harness.settingsFile.readAsString()))!,
    ) as Map<String, dynamic>;
    final Map<String, dynamic> titles =
        persisted['myLearningChapterTitles'] as Map<String, dynamic>;
    expect(titles['91'], 'ABC');
    expect(titles['92'], 'A' * 40);
    expect(titles['93'], 'New Title');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => myChapterController.changeTab(LessonTab.myLessons),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('New Title'), findsOneWidget);

    final _MyChapterController restarted = _MyChapterController(
      harness.controller,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpMyChapterApp(tester, restarted);
    await tester.runAsync(
      () => myChapterController.changeTab(LessonTab.myLessons),
    );
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('New Title'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('SET-01 Settings opens from the app bar entry point', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);

    await openSettings(tester);

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('File Locations'), findsOneWidget);
  });

  testWidgets('SET-02 Settings displays actual resolved file locations', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);

    final Map<String, String> expected = <String, String>{
      'PiD executable or installation': harness.controller.executablePath,
      'Authoritative PiD Lessons':
          '${p.join(harness.fixture.path, 'chapter')}${p.separator}',
      'Developer-created content':
          '${p.join(harness.fixture.path, 'dev')}${p.separator}',
      'Configuration directory':
          '${harness.settingsFile.parent.path}${p.separator}',
      'settings.json': harness.settingsFile.path,
    };
    for (final MapEntry<String, String> location in expected.entries) {
      expect(find.text(location.key), findsOneWidget);
      expect(find.byKey(ValueKey<String>('path:${location.key}')), findsOne);
      expect(
        tester
            .widget<SelectableText>(
              find.byKey(ValueKey<String>('path:${location.key}')),
            )
            .data,
        location.value,
      );
    }
  });

  testWidgets('SET-03 displayed paths are selectable and copyable', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    const String label = 'Authoritative PiD Lessons';
    expect(find.byType(SelectableText), findsNWidgets(5));

    await tester.tap(find.byTooltip('Copy $label'));
    await tester.pumpAndSettle();
    final ClipboardData? copied = await tester.runAsync<ClipboardData?>(
      () => Clipboard.getData(Clipboard.kTextPlain),
    );
    expect(
      copied?.text,
      '${p.join(harness.fixture.path, 'chapter')}${p.separator}',
    );
  });

  testWidgets('SET-04 Sun is the Factory Fresh default', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);

    final ChoiceChip sun = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, 'Sun'),
    );
    expect(sun.selected, isTrue);
    expect(harness.controller.pidTheme, PidTheme.sun);
  });

  testWidgets('SET-05 Moon applies dark theme immediately', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Moon'));
    await tester.pumpAndSettle();

    expect(harness.controller.pidTheme, PidTheme.moon);
    expect(
      tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Moon'),
      ).selected,
      isTrue,
    );
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.dark,
    );
  });

  testWidgets('SET-06 Sun restores light theme immediately', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Moon'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(ChoiceChip, 'Sun'));
    await tester.pumpAndSettle();

    expect(harness.controller.pidTheme, PidTheme.sun);
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.light,
    );
  });

  testWidgets('SET-07 theme selection persists across restart', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Moon'));
    await tester.pumpAndSettle();

    final PidController restarted = harness.restart();
    addTearDown(restarted.dispose);
    await pumpApp(tester, restarted);
    await openSettings(tester);

    expect(restarted.pidTheme, PidTheme.moon);
    expect(
      tester.widget<ChoiceChip>(
        find.widgetWithText(ChoiceChip, 'Moon'),
      ).selected,
      isTrue,
    );
    expect(
      Theme.of(tester.element(find.text('Appearance'))).brightness,
      Brightness.dark,
    );
  });

  testWidgets('SET-08 Original warning defaults to ON', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);

    expect(harness.controller.showOriginalEditingReminder, isTrue);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
  });

  testWidgets('SET-09 Original warning OFF suppresses the reminder', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(harness.controller.showOriginalEditingReminder, isFalse);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in VS Code'));
    await waitForLaunches(tester, 1);

    expect(find.text('Editing Original'), findsNothing);
    expect(harness.vsCode.launches, 1);
  });

  testWidgets('SET-10 Original warning ON restores the reminder', (
    WidgetTester tester,
  ) async {
    await harness.settingsFile.parent.create(recursive: true);
    await harness.settingsFile.writeAsString(
      jsonEncode(<String, Object?>{'showOriginalEditingReminder': false}),
    );
    await pumpApp(tester);
    expect(harness.controller.showOriginalEditingReminder, isFalse);
    await openSettings(tester);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(harness.controller.showOriginalEditingReminder, isTrue);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();

    expect(find.text('Editing Original'), findsOneWidget);
    expect(harness.vsCode.launches, 0);
  });

  testWidgets('SET-11 dialog opt-out synchronizes the Settings switch', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text("Got it. Don't show me this message again."));
    await tester.tap(find.text('Continue to VS Code'));
    await waitForLaunches(tester, 1);

    await openSettings(tester);

    expect(harness.controller.showOriginalEditingReminder, isFalse);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
  });

  testWidgets('SET-12 theme and warning changes persist across restart', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Moon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    final PidController restarted = harness.restart();
    addTearDown(restarted.dispose);
    await pumpApp(tester, restarted);

    expect(restarted.pidTheme, PidTheme.moon);
    expect(restarted.showOriginalEditingReminder, isFalse);
  });

  testWidgets('SET-13 missing and invalid preferences use safe defaults', (
    WidgetTester tester,
  ) async {
    await harness.settingsFile.parent.create(recursive: true);
    await harness.settingsFile.writeAsString(
      jsonEncode(<String, Object?>{
        'pidTheme': 'blue',
        'showOriginalEditingReminder': 'off',
        'selectedChapter': 'not-a-chapter',
      }),
    );

    await pumpApp(tester);
    await openSettings(tester);

    expect(harness.controller.pidTheme, PidTheme.sun);
    expect(harness.controller.showOriginalEditingReminder, isTrue);
    expect(harness.controller.chapter, '01');
  });

  testWidgets('SET-14 Settings preserves lesson, My Lessons, and launch paths', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();

    expect(find.text('PiD Lessons'), findsOneWidget);
    expect(find.text('My Lessons'), findsOneWidget);
    expect(harness.controller.selectedLesson, isNotNull);
    expect(
      find.widgetWithText(FilledButton, 'Open in VS Code'),
      findsOneWidget,
    );

    await harness.controller.setShowOriginalEditingReminder(false);
    await tester.tap(find.text('Open in VS Code'));
    await waitForLaunches(tester, 1);
    expect(harness.vsCode.launches, 1);
  });

  testWidgets('SET-15 Settings changes no Developer-created content', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    final Directory customDirectory = harness.controller.customLessons
        .customDirectory;
    await tester.runAsync(() async {
      final Directory lessonDirectory = await Directory(
        p.join(customDirectory.path, 'existing-lesson'),
      ).create(recursive: true);
      await File(
        p.join(lessonDirectory.path, 'developer-work.txt'),
      ).writeAsString('preserve me\n');
    });
    await openSettings(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Moon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();

    expect(
      await tester.runAsync(
        () => File(
          p.join(
            customDirectory.path,
            'existing-lesson',
            'developer-work.txt',
          ),
        ).readAsString(),
      ),
      'preserve me\n',
    );
  });

  testWidgets('SET-LAYOUT-01 sections use frequency order', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);

    final double appearance = tester.getTopLeft(
      find.text('Appearance'),
    ).dy;
    final double original = tester.getTopLeft(find.text('Original')).dy;
    final double paths = tester.getTopLeft(find.text('File Locations')).dy;
    expect(appearance, lessThan(original));
    expect(original, lessThan(paths));
  });

  testWidgets('SET-SCROLL-01 Down scrolls toward the bottom', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(position.pixels, greaterThan(position.minScrollExtent));
  });

  testWidgets('SET-SCROLL-02 Up scrolls toward the top', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    final double bottom = position.pixels;

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();

    expect(position.pixels, lessThan(bottom));
  });

  testWidgets('SET-SCROLL-03 Page Down scrolls one visible page', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();

    expect(
      position.pixels,
      closeTo(
        position.viewportDimension.clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
        1,
      ),
    );
  });

  testWidgets('SET-SCROLL-04 Page Up scrolls one visible page', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    final double bottom = position.pixels;

    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pump();

    expect(
      bottom - position.pixels,
      closeTo(
        position.viewportDimension.clamp(
          position.minScrollExtent,
          bottom,
        ),
        1,
      ),
    );
  });

  testWidgets('SET-SCROLL-05 Home and End move to the boundaries', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pump();
    expect(position.pixels, position.maxScrollExtent);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.pump();
    expect(position.pixels, position.minScrollExtent);
  });

  testWidgets('SET-SCROLL-06 scrolling clamps without wrapping', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.home);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(position.pixels, position.minScrollExtent);

    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(position.pixels, position.maxScrollExtent);
  });

  testWidgets('SET-SCROLL-07 scrolling preserves focus and control state', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    final FocusNode focused = FocusManager.instance.primaryFocus!;
    final bool warning = harness.controller.showOriginalEditingReminder;

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();

    expect(FocusManager.instance.primaryFocus, same(focused));
    expect(harness.controller.showOriginalEditingReminder, warning);
  });

  testWidgets('SET-SCROLL-08 wheel and scrollbar dragging still scroll', (
    WidgetTester tester,
  ) async {
    await openScrollableSettings(tester);
    final ScrollPosition position = await settingsScrollPosition(tester);
    final Rect view = tester.getRect(
      find.byKey(const Key('settings-scroll-view')),
    );

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: view.center,
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pumpAndSettle();
    final double afterWheel = position.pixels;
    expect(afterWheel, greaterThan(position.minScrollExtent));

    await tester.dragFrom(
      Offset(view.right - 4, view.top + 100),
      const Offset(0, 120),
    );
    await tester.pumpAndSettle();
    expect(position.pixels, isNot(afterWheel));
  });

  test('SET-PATH-01 Linux directories end with one slash', () {
    expect(
      formatSettingsPath(
        '/home/developer/pid/dev/',
        isDirectory: true,
        isWindows: false,
      ),
      '/home/developer/pid/dev/',
    );
    expect(
      formatSettingsPath(
        '/home/developer/pid/dev',
        isDirectory: true,
        isWindows: false,
      ),
      '/home/developer/pid/dev/',
    );
  });

  test('SET-PATH-02 Linux files do not gain a slash', () {
    expect(
      formatSettingsPath(
        '/home/developer/.config/PiD/settings.json',
        isDirectory: false,
        isWindows: false,
      ),
      '/home/developer/.config/PiD/settings.json',
    );
  });

  test('SET-PATH-03 the Linux root remains one slash', () {
    expect(
      formatSettingsPath('/', isDirectory: true, isWindows: false),
      '/',
    );
  });

  test('SET-PATH-04 Windows directories use native separators', () {
    expect(
      formatSettingsPath(
        r'C:\Users\Bill\AppData\Local\PiD',
        isDirectory: true,
        isWindows: true,
      ),
      'C:\\Users\\Bill\\AppData\\Local\\PiD\\',
    );
    expect(
      formatSettingsPath(r'C:\', isDirectory: true, isWindows: true),
      'C:\\',
    );
  });

  testWidgets('SET-PATH-05 Copy uses exactly the displayed path', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    const String label = 'Configuration directory';
    final String displayed = tester
        .widget<SelectableText>(
          find.byKey(const ValueKey<String>('path:$label')),
        )
        .data!;

    await tester.tap(find.byTooltip('Copy $label'));
    await tester.pumpAndSettle();
    final ClipboardData? copied = await tester.runAsync<ClipboardData?>(
      () => Clipboard.getData(Clipboard.kTextPlain),
    );

    expect(copied?.text, displayed);
  });

  Future<void> openFactoryFreshDialog(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.byKey(const Key('factory-fresh-reset-button')),
      300,
      scrollable: find.byKey(const Key('settings-scroll-view')),
    );
    await tester.tap(find.byKey(const Key('factory-fresh-reset-button')));
    await tester.pumpAndSettle();
  }

  Finder resetAction() =>
      find.widgetWithText(FilledButton, 'Factory Fresh Reset');

  Finder successMessage() => find.text(
    'Factory Fresh Reset completed successfully.',
  );

  Future<void> openFactoryFreshDialogForFeedback(
    WidgetTester tester,
  ) async {
    final Finder resetButton = find.byKey(
      const Key('factory-fresh-reset-button'),
    );
    await tester.ensureVisible(resetButton);
    await tester.pumpAndSettle();
    await tester.tap(resetButton);
    await tester.pumpAndSettle();
  }

  Future<void> confirmFactoryFreshReset(
    WidgetTester tester,
    PidController resetController,
  ) async {
    await openFactoryFreshDialogForFeedback(tester);
    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset',
    );
    await tester.pump();
    await tester.tap(resetAction());
    await tester.pump();
    await tester.runAsync(() async {
      for (
        var attempt = 0;
        attempt < 1000 &&
            (resetController.busy || resetController.settingsBusy);
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(resetController.busy, isFalse);
    expect(resetController.settingsBusy, isFalse);
  }

  testWidgets('RESET-01 Settings labels Factory Fresh Reset Development Only', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);

    await tester.scrollUntilVisible(
      find.byKey(const Key('factory-fresh-reset-button')),
      300,
      scrollable: find.byKey(const Key('settings-scroll-view')),
    );
    expect(find.text('Factory Fresh Reset'), findsNWidgets(2));
    expect(find.text('Development Only'), findsOneWidget);
  });

  testWidgets('RESET-02 empty confirmation disables reset', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await openFactoryFreshDialog(tester);

    expect(
      tester.widget<FilledButton>(resetAction()).onPressed,
      isNull,
    );
  });

  testWidgets('RESET-03 exact phrase enables reset', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await openFactoryFreshDialog(tester);

    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset',
    );
    await tester.pump();

    expect(
      tester.widget<FilledButton>(resetAction()).onPressed,
      isNotNull,
    );
    expect(await harness.settingsFile.exists(), isFalse);
  });

  testWidgets('RESET-04 invalid phrase or edits disable reset', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await openFactoryFreshDialog(tester);
    for (final String invalid in <String>[
      'factory Fresh Reset',
      'Factory Fresh Reset ',
      'Factory  Fresh Reset',
      'Factory Fresh',
    ]) {
      await tester.enterText(
        find.byKey(const Key('factory-fresh-reset-confirmation')),
        invalid,
      );
      await tester.pump();
      expect(
        tester.widget<FilledButton>(resetAction()).onPressed,
        isNull,
      );
    }
    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset',
    );
    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset!',
    );
    await tester.pump();
    expect(
      tester.widget<FilledButton>(resetAction()).onPressed,
      isNull,
    );
  });

  testWidgets('RESET-05 exact phrase paste is accepted', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await openFactoryFreshDialog(tester);

    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset',
    );
    await tester.pump();

    expect(
      tester.widget<FilledButton>(resetAction()).onPressed,
      isNotNull,
    );
  });

  testWidgets('reset begins only after the enabled action is activated', (
    WidgetTester tester,
  ) async {
    await pumpApp(tester);
    await openSettings(tester);
    await openFactoryFreshDialog(tester);
    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset',
    );
    await tester.pump();
    expect(await harness.settingsFile.exists(), isFalse);

    await tester.tap(resetAction());
    await tester.pumpAndSettle();

    expect(await harness.settingsFile.exists(), isTrue);
    expect(harness.controller.chapter, '01');
    expect(harness.controller.pidTheme, PidTheme.sun);
    expect(harness.controller.showOriginalEditingReminder, isTrue);
  });

  testWidgets('successful reset requires acknowledgment of success', (
    WidgetTester tester,
  ) async {
    final Completer<bool> resetCompletion = Completer<bool>();
    final _ResetUiController resetController = harness.resetUiController(
      resetOperation: () => resetCompletion.future,
    );
    addTearDown(resetController.dispose);
    await pumpApp(tester, resetController);
    await openSettings(tester);

    await confirmFactoryFreshReset(tester, resetController);

    expect(resetController.resetCalls, 1);
    expect(successMessage(), findsNothing);
    expect(
      await tester.runAsync(() => harness.settingsFile.exists()),
      isFalse,
    );

    resetCompletion.complete(true);
    await tester.pumpAndSettle();

    expect(successMessage(), findsOneWidget);
    expect(
      find.byKey(const Key('factory-fresh-reset-success-message')),
      findsOneWidget,
    );
    expect(find.widgetWithText(FilledButton, 'OK'), findsOneWidget);

    await tester.pump(const Duration(seconds: 10));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(successMessage(), findsOneWidget);

    await tester.tap(
      find.byKey(const Key('factory-fresh-reset-success-ok')),
    );
    await tester.pumpAndSettle();
    expect(successMessage(), findsNothing);
  });

  testWidgets('cancelled reset never displays success', (
    WidgetTester tester,
  ) async {
    final _ResetUiController resetController = harness.resetUiController(
      resetOperation: () async => false,
    );
    addTearDown(resetController.dispose);
    await pumpApp(tester, resetController);
    await openSettings(tester);
    await openFactoryFreshDialogForFeedback(tester);

    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();

    expect(resetController.resetCalls, 0);
    expect(successMessage(), findsNothing);
    expect(
      await tester.runAsync(() => harness.settingsFile.exists()),
      isFalse,
    );
  });

  testWidgets('reset success is not displayed when preflight refuses reset', (
    WidgetTester tester,
  ) async {
    final Directory refusedTransaction = Directory(
      p.join(
        harness.fixture.path,
        'dev',
        '.pid-factory-fresh-reset-transaction-refused',
      ),
    );
    await tester.runAsync(
      () => refusedTransaction.create(recursive: true),
    );
    final _ResetUiController resetController = harness.resetUiController(
      resetOperation: () async => false,
    );
    addTearDown(resetController.dispose);
    await pumpApp(tester, resetController);
    await openSettings(tester);

    await confirmFactoryFreshReset(tester, resetController);

    expect(resetController.resetCalls, 1);
    expect(successMessage(), findsNothing);
    expect(refusedTransaction.existsSync(), isTrue);
  });

  testWidgets('reset success is not displayed before a failed commit', (
    WidgetTester tester,
  ) async {
    final _ResetUiController failingController = harness.resetUiController(
      resetOperation: () async => false,
    );
    addTearDown(failingController.dispose);
    await pumpApp(tester, failingController);
    await openSettings(tester);

    await confirmFactoryFreshReset(tester, failingController);

    expect(failingController.resetCalls, 1);
    expect(successMessage(), findsNothing);
    expect(
      await tester.runAsync(() => harness.settingsFile.exists()),
      isFalse,
    );
  });

  testWidgets('RESET-06 Cancel Escape and route dismissal do not mutate', (
    WidgetTester tester,
  ) async {
    final File original = harness.settingsFile;
    await original.parent.create(recursive: true);
    await original.writeAsString(
      jsonEncode(<String, Object?>{'pidTheme': 'moon'}),
    );
    await pumpApp(tester);
    await openSettings(tester);

    await openFactoryFreshDialog(tester);
    await tester.enterText(
      find.byKey(const Key('factory-fresh-reset-confirmation')),
      'Factory Fresh Reset',
    );
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(await original.readAsString(), contains('moon'));

    await openFactoryFreshDialog(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(await original.readAsString(), contains('moon'));

    await openFactoryFreshDialog(tester);
    await tester.tap(find.byTooltip('Close Factory Fresh Reset'));
    await tester.pumpAndSettle();
    expect(await original.readAsString(), contains('moon'));
    expect(successMessage(), findsNothing);
  });
}
