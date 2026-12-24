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
  int titleSaveCalls = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> saveMyLearningChapterTitles(Map<int, String> titles) {
    titleSaveCalls++;
    return super.saveMyLearningChapterTitles(titles);
  }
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

  Future<void> pasteIntoTitle(
    WidgetTester tester,
    Finder field,
    String text,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, Object?>{'text': text};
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
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    await tester.showKeyboard(field);
    await tester.runAsync(
      () => editable.pasteText(SelectionChangedCause.toolbar),
    );
    await tester.pump();
  }

  for (final String chapter in <String>['91', '99']) {
    testWidgets('SETTINGS-FEEDBACK chapter $chapter loads without feedback', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() async {
        final FileSettingsRepository settings =
            harness.controller.settings as FileSettingsRepository;
        await settings.saveLearningArea(FileSettingsRepository.myLessonsArea);
        await settings.saveMyLearningChapter(chapter);
      });
      await pumpMyChapterApp(tester);
      expect(myChapterController.chapter, chapter);
      expect(myChapterController.myLearningChapter, chapter);
      await openSettings(tester);
      expect(find.text('Chapter $chapter loaded.'), findsNothing);
    });
  }

  testWidgets('SETTINGS-FEEDBACK keyboard Paste reports rejection reasons', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    await tester.enterText(field, 'Alpha-Beta');
    await tester.showKeyboard(field);
    final TextEditingController input =
        tester.widget<TextField>(field).controller!;
    input.selection = const TextSelection(baseOffset: 2, extentOffset: 7);
    final TextEditingValue before = input.value;
    String clipboard = 'Q' * 36;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.getData') {
          return <String, Object?>{'text': clipboard};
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

    Future<void> keyboardPaste() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await keyboardPaste();
    expect(input.value, before);
    const String tooLong = 'Chapter 91: title cannot exceed 40 characters.';
    expect(find.text(tooLong), findsOneWidget);

    clipboard = 'Bad!Name';
    await keyboardPaste();
    expect(input.value, before);
    const String invalid = 'Chapter 91: invalid characters or spacing.';
    expect(find.text(tooLong), findsNothing);
    expect(find.text(invalid), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (Widget widget) => widget is SelectableText && widget.data == invalid,
      ),
      findsOneWidget,
    );
    clipboard = 'Q';
    await keyboardPaste();
    expect(input.text, 'AlQeta');
    expect(find.text(invalid), findsNothing);
  });

  testWidgets('SETTINGS-FEEDBACK rejected ordinary editing is not Paste', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    await tester.enterText(field, 'Alpha');
    await tester.enterText(field, 'Alpha!');
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, 'Alpha');
    expect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is SelectableText && (widget.data?.contains('Paste') ?? false),
      ),
      findsNothing,
    );
  });

  testWidgets('CHAPTER-PASTE-ERROR length is inline and copyable', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    tester.view.physicalSize = const Size(1280, 768);
    await tester.pumpAndSettle();
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    await tester.enterText(field, 'Alpha-Beta');
    await tester.showKeyboard(field);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    input.selection = const TextSelection(baseOffset: 2, extentOffset: 7);
    final TextEditingValue before = input.value;
    await pasteIntoTitle(tester, field, 'Q' * 36);
    expect(input.value, before);

    const String message = 'Chapter 91: title cannot exceed 40 characters.';
    final Finder error = find.byWidgetPredicate(
      (Widget widget) => widget is SelectableText && widget.data == message,
    );
    expect(error, findsOneWidget);
    final Rect screen = Offset.zero & const Size(1280, 768);
    expect(screen.contains(tester.getCenter(error)), isTrue);
    await tester.ensureVisible(titleEditor(99));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(error).top,
      greaterThanOrEqualTo(tester.getRect(titleEditor(99)).bottom),
    );
    final Rect dialog = tester.getRect(find.byType(AlertDialog));
    for (final String action in <String>['Cancel', 'Save']) {
      expect(dialog.contains(tester.getCenter(find.text(action))), isTrue);
      expect(screen.contains(tester.getCenter(find.text(action))), isTrue);
    }

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
        }
        return null;
      },
    );
    final EditableTextState selectable = tester.state<EditableTextState>(
      find.descendant(of: error, matching: find.byType(EditableText)),
    );
    selectable.selectAll(SelectionChangedCause.toolbar);
    selectable.copySelection(SelectionChangedCause.toolbar);
    await tester.pump();
    expect(copied, message);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(titleEditor(91), findsNothing);
    expect(myChapterController.titleSaveCalls, 0);
  });

  testWidgets('CHAPTER-PASTE-ERROR replaces and clears rejected input', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    await tester.enterText(field, 'Alpha-Beta');
    await tester.showKeyboard(field);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    input.selection = const TextSelection(baseOffset: 2, extentOffset: 7);
    final TextEditingValue before = input.value;
    await pasteIntoTitle(tester, field, 'Bad!Name');
    expect(input.value, before);
    const String invalid = 'Chapter 91: invalid characters or spacing.';
    const String tooLong = 'Chapter 91: title cannot exceed 40 characters.';
    expect(find.text(invalid), findsOneWidget);
    expect(find.byType(SelectableText).evaluate().where((element) {
      final SelectableText widget = element.widget as SelectableText;
      return widget.data == invalid || widget.data == tooLong;
    }), hasLength(1));

    await pasteIntoTitle(tester, field, 'Q' * 36);
    expect(input.value, before);
    expect(find.text(invalid), findsNothing);
    expect(find.text(tooLong), findsOneWidget);
    await pasteIntoTitle(tester, field, 'Q');
    expect(input.text, 'AlQeta');
    expect(find.text(tooLong), findsNothing);

    await pasteIntoTitle(tester, field, '!');
    expect(find.text(invalid), findsOneWidget);
    await tester.tap(find.byTooltip('Clear Chapter 91 title'));
    await tester.pump();
    expect(input.text, isEmpty);
    expect(find.text(invalid), findsNothing);
    await tester.enterText(field, 'Alpha-Beta');
    await tester.runAsync(() async {
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed!();
      for (var attempt = 0;
          attempt < 1000 && myChapterController.settingsBusy;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(myChapterController.titleSaveCalls, 1);
    expect(myChapterController.myLearningChapterTitles[91], 'Alpha-Beta');
    expect(titleEditor(91), findsNothing);
  });

  testWidgets('CHAPTER-TITLE-CORRECTIVE X clears without saving', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    final String before = (await tester.runAsync(
      () => harness.settingsFile.readAsString(),
    ))!;
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    final Finder clear = find.byTooltip('Clear Chapter 91 title');
    expect(clear, findsOneWidget);
    for (var chapter = 91; chapter <= 99; chapter++) {
      final Finder chapterClear = find.byTooltip('Clear Chapter $chapter title');
      expect(chapterClear, findsOneWidget);
      expect(
        tester.getRect(chapterClear).left,
        greaterThanOrEqualTo(tester.getRect(titleEditor(chapter)).right),
      );
    }
    final String other = tester
        .widget<TextField>(titleEditor(92))
        .controller!
        .text;
    await tester.enterText(field, 'Alpha-Beta');
    await tester.tap(clear);
    await tester.pump();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(tester.widget<TextField>(titleEditor(92)).controller!.text, other);
    expect(find.text('40 characters remaining'), findsOneWidget);
    expect(myChapterController.titleSaveCalls, 0);
    expect(
      await tester.runAsync(() => harness.settingsFile.readAsString()),
      before,
    );

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text('Chapter 91 title must contain between 3 and 40 characters.'),
      findsOneWidget,
    );
    expect(myChapterController.titleSaveCalls, 0);
    expect(
      await tester.runAsync(() => harness.settingsFile.readAsString()),
      before,
    );
  });

  testWidgets('CHAPTER-TITLE-CORRECTIVE typing stops at 40', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    await tester.enterText(field, '');
    for (var length = 1; length <= 40; length++) {
      await tester.enterText(field, 'A' * length);
      expect(input.text, 'A' * length);
    }
    final TextEditingValue atLimit = input.value;
    await tester.enterText(field, 'A' * 41);
    await tester.pump();
    expect(input.value, atLimit);
    expect(find.text('0 characters remaining'), findsOneWidget);
  });

  testWidgets('CHAPTER-TITLE-CORRECTIVE valid paste and atomic length limit', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    await tester.enterText(field, 'Alpha');
    await pasteIntoTitle(tester, field, '-Beta');
    expect(input.text, 'Alpha-Beta');
    await tester.showKeyboard(field);
    input.selection = const TextSelection(baseOffset: 2, extentOffset: 7);
    final TextEditingValue before = input.value;
    await pasteIntoTitle(tester, field, 'Q' * 36);
    expect(input.value, before);
    await pasteIntoTitle(tester, field, 'Q' * 35);
    expect(input.text, 'Al${'Q' * 35}eta');
    expect(input.text.length, 40);
  });

  testWidgets('CHAPTER-TITLE-CORRECTIVE invalid paste preserves selection', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    await tester.enterText(field, 'Alpha-Beta');
    await tester.showKeyboard(field);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    input.selection = const TextSelection(baseOffset: 2, extentOffset: 7);
    final TextEditingValue before = input.value;
    await pasteIntoTitle(tester, field, 'Bad!Name');
    expect(input.value, before);
    await pasteIntoTitle(tester, field, 'Q');
    expect(input.text, 'AlQeta');
  });

  testWidgets('CHAPTER-TITLE-RED-01 Settings entry opens the nine-row modal', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);

    expect(find.text('Edit My Learning Chapter Titles'), findsNWidgets(2));
    expect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is TextField &&
            widget.key is ValueKey<String> &&
            (widget.key! as ValueKey<String>).value.startsWith(
              'my-learning-title-',
            ),
      ),
      findsNWidgets(9),
    );
    for (var chapter = 91; chapter <= 99; chapter++) {
      expect(find.text('Chapter $chapter'), findsOneWidget);
      expect(titleEditor(chapter), findsOneWidget);
      expect(tester.widget<TextField>(titleEditor(chapter)).readOnly, isFalse);
    }
    final List<Rect> rows = <Rect>[
      for (var chapter = 91; chapter <= 99; chapter++)
        tester.getRect(titleEditor(chapter)),
    ];
    for (var index = 1; index < rows.length; index++) {
      expect(rows[index].top, greaterThan(rows[index - 1].top));
    }
    expect(find.text('Save'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets(
    'CHAPTER-TITLE-RED-02 existing stored titles load unchanged and counters update',
    (WidgetTester tester) async {
      await tester.runAsync(() async {
        await harness.settingsFile.parent.create(recursive: true);
        await harness.settingsFile.writeAsString(
          jsonEncode(<String, Object?>{
            'selectedChapter': '07',
            'myLearningChapterTitles': <String, String>{
              for (var chapter = 91; chapter <= 99; chapter++)
                '$chapter': 'Saved Chapter $chapter',
            },
          }),
        );
      });
      await pumpMyChapterApp(tester);
      await openTitleEditor(tester);

      for (var chapter = 91; chapter <= 99; chapter++) {
        final TextEditingController controller = tester
            .widget<TextField>(titleEditor(chapter))
            .controller!;
        expect(controller.text, 'Saved Chapter $chapter');
        expect(
          find.text(
            '${40 - 'Saved Chapter $chapter'.length} characters remaining',
          ),
          findsNWidgets(9),
        );
      }

      await tester.enterText(titleEditor(91), 'Abc');
      await tester.pump();
      expect(find.text('37 characters remaining'), findsOneWidget);
      await tester.enterText(titleEditor(91), '');
      await tester.pump();
      expect(find.text('40 characters remaining'), findsOneWidget);
      await tester.enterText(titleEditor(91), 'Abc ');
      await tester.pump();
      expect(find.text('36 characters remaining'), findsOneWidget);
      await tester.enterText(titleEditor(92), 'Other');
      await tester.pump();
      expect(find.text('35 characters remaining'), findsOneWidget);
    },
  );

  testWidgets(
    'CHAPTER-TITLE-RED-03 filtering covers first, subsequent, spaces, and paste',
    (WidgetTester tester) async {
      await pumpMyChapterApp(tester);
      await openTitleEditor(tester);
      final Finder field = titleEditor(91);
      final TextEditingController input = tester
          .widget<TextField>(field)
          .controller!;

      await tester.enterText(field, 'Valid Title');
      for (final String candidate in <String>[
        '1nvalid',
        ' Valid',
        'Valid!',
        'Valid  Title',
      ]) {
        await tester.enterText(field, candidate);
        expect(input.text, 'Valid Title', reason: candidate);
      }
      await tester.enterText(field, 'Mixed Case9 ');
      expect(input.text, 'Mixed Case9 ');

      await pasteIntoTitle(tester, field, '!');
      expect(input.text, 'Mixed Case9 ');
      await pasteIntoTitle(tester, field, ' More');
      expect(input.text, 'Mixed Case9 ');
      await pasteIntoTitle(tester, field, 'More9');
      expect(input.text, 'Mixed Case9 More9');
      expect(find.text('23 characters remaining'), findsOneWidget);
    },
  );

  testWidgets('INTERIOR-HYPHENS-UI chapter typing, paste, and editing', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    await tester.enterText(field, '');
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

    await tester.enterText(field, '');
    await pasteIntoTitle(tester, field, 'Alpha-Beta');
    expect(input.text, 'Alpha-Beta');
    await tester.showKeyboard(field);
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
    await tester.enterText(field, 'A-B');
    input.selection = const TextSelection.collapsed(offset: 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    expect(input.text, '-B');
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    expect(input.text, 'B');
    await tester.enterText(field, 'Alpha - Beta');
    expect(input.text, 'Alpha - Beta');
  });

  testWidgets('INTERIOR-HYPHENS-UI chapter invalid save and correction', (
    WidgetTester tester,
  ) async {
    await pumpMyChapterApp(tester);
    await openTitleEditor(tester);
    final Finder field = titleEditor(91);
    for (final String invalid in <String>[
      '-Alpha',
      'Alpha-',
      'Alpha--Beta',
    ]) {
      await tester.enterText(field, invalid);
      expect(tester.widget<TextField>(field).controller!.text, invalid);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(titleEditor(91), findsOneWidget);
      expect(myChapterController.titleSaveCalls, 0);
      expect(
        find.textContaining('hyphens must be interior and non-consecutive'),
        findsOneWidget,
      );
    }

    await tester.enterText(field, 'Alpha-Beta');
    await tester.runAsync(() async {
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed!();
      for (var attempt = 0;
          attempt < 1000 && myChapterController.settingsBusy;
          attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(myChapterController.titleSaveCalls, 1);
    expect(titleEditor(91), findsNothing);
    expect(myChapterController.myLearningChapterTitles[91], 'Alpha-Beta');
  });

  testWidgets(
    'CHAPTER-TITLE-RED-04 save enforces 2, 3, 40, 41 and trailing trim',
    (WidgetTester tester) async {
      await tester.runAsync(
        () => harness.controller.settings.saveSelectedChapter('01'),
      );
      await tester.runAsync(() async {
        final Map<String, dynamic> settings = jsonDecode(
          await harness.settingsFile.readAsString(),
        ) as Map<String, dynamic>;
        settings['unrelatedSetting'] = 'keep';
        await harness.settingsFile.writeAsString(jsonEncode(settings));
      });
      await pumpMyChapterApp(tester);
      final String before = (await tester.runAsync(
        () => harness.settingsFile.readAsString(),
      ))!;
      await openTitleEditor(tester);

      await tester.enterText(titleEditor(91), 'Ab');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('Chapter 91 title must contain between 3 and 40 characters.'),
        findsOneWidget,
      );
      expect(
        await tester.runAsync(() => harness.settingsFile.readAsString()),
        before,
      );

      await tester.enterText(titleEditor(91), 'Abc');
      await tester.enterText(titleEditor(92), 'A' * 40);
      tester.widget<TextField>(titleEditor(93)).controller!.text = 'A' * 41;
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(
        find.text('Chapter 93 title must contain between 3 and 40 characters.'),
        findsOneWidget,
      );
      expect(tester.widget<TextField>(titleEditor(91)).controller!.text, 'Abc');
      expect(
        await tester.runAsync(() => harness.settingsFile.readAsString()),
        before,
      );

      await tester.enterText(titleEditor(93), 'Trimmed Title   ');
      expect(tester.widget<TextField>(titleEditor(91)).controller!.text, 'Abc');
      expect(
        tester.widget<TextField>(titleEditor(92)).controller!.text,
        'A' * 40,
      );
      expect(
        myChapterController.settings,
        isA<ChapterTitleSettingsRepository>(),
      );
      expect(myChapterController.settingsBusy, isFalse);
      await tester.runAsync(() async {
        tester
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
            .onPressed!();
        for (
          var attempt = 0;
          attempt < 1000 && myChapterController.settingsBusy;
          attempt++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      });
      expect(myChapterController.settingsBusy, isFalse);
      await tester.pumpAndSettle();
      expect(myChapterController.error, isNull);
      expect(myChapterController.titleSaveCalls, 1);
      expect(titleEditor(91), findsNothing);
      final Map<String, dynamic> persisted = jsonDecode(
        (await tester.runAsync(() => harness.settingsFile.readAsString()))!,
      ) as Map<String, dynamic>;
      final Map<String, dynamic> titles =
          persisted['myLearningChapterTitles'] as Map<String, dynamic>;
      expect(titles.length, 9);
      expect(titles['91'], 'Abc');
      expect(titles['92'], 'A' * 40);
      expect(titles['93'], 'Trimmed Title');
      expect(persisted['selectedChapter'], '01');
      expect(persisted['unrelatedSetting'], 'keep');
    },
  );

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

    await openTitleEditor(tester);
    for (var chapter = 91; chapter <= 99; chapter++) {
      expect(titleEditor(chapter), findsOneWidget);
      expect(
        tester.widget<TextField>(titleEditor(chapter)).controller!.text,
        'Unknown Title $chapter',
      );
    }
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
    tester.widget<TextField>(titleEditor(93)).controller!.text = 'A' * 41;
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
    await tester.runAsync(() async {
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'Save'))
          .onPressed!();
      for (
        var attempt = 0;
        attempt < 100 && myChapterController.settingsBusy;
        attempt++
      ) {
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
    await openTitleEditor(tester);
    expect(
      tester.widget<TextField>(titleEditor(93)).controller!.text,
      'New Title',
    );

    final _MyChapterController restarted = _MyChapterController(
      harness.controller,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await pumpMyChapterApp(tester, restarted);
    await openTitleEditor(tester);
    expect(
      tester.widget<TextField>(titleEditor(93)).controller!.text,
      'New Title',
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('CHAPTER-TITLE-RED controller saves initialized titles', () async {
    final _MyChapterController controller = _MyChapterController(
      harness.controller,
    );
    addTearDown(controller.dispose);
    await controller.initializeForTest();
    final Map<int, String> titles = Map<int, String>.of(
      controller.myLearningChapterTitles,
    )..[91] = 'Updated Title';

    expect(await controller.saveMyLearningChapterTitles(titles), isTrue);
    expect(
      await FileSettingsRepository(harness.settingsFile)
          .loadMyLearningChapterTitles(),
      titles,
    );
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
