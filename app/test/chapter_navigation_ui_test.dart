import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class MemorySettingsRepository
    implements
        SettingsRepository,
        LearningAreaSettingsRepository,
        MyLearningChapterSettingsRepository,
        ChapterTitleSettingsRepository {
  String chapter = '01';
  String myLearningChapter = '01';
  String learningArea = FileSettingsRepository.pidLessonsArea;
  Map<int, String> myLearningChapterTitles =
      FileSettingsRepository.defaultMyLearningChapterTitles();
  bool failChapterSave = false;
  bool failLessonSortSave = false;
  bool failProjectSortSave = false;
  bool failTabSave = false;

  @override
  Future<String> loadSelectedChapter() async => chapter;

  @override
  Future<void> saveSelectedChapter(String chapter) async {
    if (failChapterSave) {
      throw const PidException('Selected chapter save failed.');
    }
    this.chapter = chapter;
  }

  @override
  Future<String> loadLearningArea() async => learningArea;

  @override
  Future<void> saveLearningArea(String area) async {
    if (failTabSave) {
      throw const PidException('Learning area save failed.');
    }
    learningArea = area;
  }

  @override
  Future<String> loadMyLearningChapter() async => myLearningChapter;

  @override
  Future<void> saveMyLearningChapter(String chapter) async {
    if (failChapterSave) {
      throw const PidException('Selected chapter save failed.');
    }
    myLearningChapter = chapter;
  }

  @override
  Future<Map<int, String>> loadMyLearningChapterTitles() async =>
      Map<int, String>.of(myLearningChapterTitles);

  @override
  Future<void> saveMyLearningChapterTitles(Map<int, String> titles) async {
    myLearningChapterTitles = Map<int, String>.of(titles);
  }

  @override
  Future<CustomLessonSort> loadCustomLessonSort() async =>
      CustomLessonSort.name;

  @override
  Future<void> saveCustomLessonSort(CustomLessonSort sort) async {
    if (failLessonSortSave) {
      throw const PidException('Lesson sort save failed.');
    }
  }

  @override
  Future<CustomLessonSort> loadCustomProjectSort() async =>
      CustomLessonSort.name;

  @override
  Future<void> saveCustomProjectSort(CustomLessonSort sort) async {
    if (failProjectSortSave) {
      throw const PidException('Project sort save failed.');
    }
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

class ChapterNavigationController extends PidController {
  ChapterNavigationController(this.fixture, {SettingsRepository? settings})
    : super(
        lessons: LessonRepository(fixture.path),
        settings: settings ?? MemorySettingsRepository(),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: VsCodeIntegration(),
      );

  final RepositoryFixture fixture;
  int chapterLoadCount = 0;

  @override
  Future<void> initialize() async {}

  Future<void> initializeForTest() => super.initialize();

  @override
  Future<void> selectLesson(Lesson lesson) async {
    selectedLesson = lesson;
    selectedProject = null;
    availableProjects = <Project>[];
    status = null;
    busy = false;
    notifyListeners();
  }

  @override
  Future<bool> changeChapter(String value) async {
    final bool accepted = await super.changeChapter(value);
    if (accepted) {
      chapterLoadCount++;
    }
    return accepted;
  }
}

void main() {
  late RepositoryFixture fixture;
  late ChapterNavigationController controller;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    await fixture.addLesson('c01_p001_a_hello_world');
    await fixture.addLesson('c02_p005_b_write_and_writeln');
    await fixture.addLesson('c02_p005_a_writeln');
    controller = ChapterNavigationController(fixture);
    controller.busy = false;
    controller.myLearningChapterTitles =
        FileSettingsRepository.defaultMyLearningChapterTitles();
    controller.availableLessons = controller.lessons.discoverLessons('01');
    controller.selectedLesson = controller.availableLessons.single;
  });

  tearDown(() async {
    await fixture.dispose();
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(1280, 800),
  }) async {
    controller.chapterTitle = controller.lessons.readChapterTitle(
      controller.chapter,
    );
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
  }

  Future<void> pumpController(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
  }

  Future<void> enterChapterAndBlur(WidgetTester tester, String chapter) async {
    await tester.enterText(find.byType(TextField).first, chapter);
    await tester.pump();
    await tester.tap(find.byType(TextField).at(1));
    await tester.pumpAndSettle();
  }

  Finder chapterField() => find.byWidgetPredicate(
    (Widget widget) =>
        widget is TextField && widget.decoration?.labelText == 'Chapter',
  );

  Future<File> writeChapterTitle(
    WidgetTester tester,
    String chapter,
    List<int> bytes,
  ) async {
    return (await tester.runAsync(() async {
      final Directory directory = await Directory(
        p.join(fixture.path, 'chapter', 'c$chapter'),
      ).create(recursive: true);
      return File(p.join(directory.path, 'title.txt')).writeAsBytes(bytes);
    }))!;
  }

  Finder chapterTitle() => find.byKey(const Key('chapter-title'));

  Future<Map<String, String>> snapshotRepository(WidgetTester tester) async {
    return (await tester.runAsync(() async {
      final Map<String, String> result = <String, String>{};
      await for (final FileSystemEntity entity in fixture.root.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          result[p.relative(entity.path, from: fixture.path)] = base64Encode(
            await entity.readAsBytes(),
          );
        }
      }
      return result;
    }))!;
  }

  Future<void> pasteChapter(WidgetTester tester, String clipboardText) async {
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
      find.descendant(of: chapterField(), matching: find.byType(EditableText)),
    );
    await tester.runAsync(
      () => editable.pasteText(SelectionChangedCause.toolbar),
    );
    await tester.pump();
  }

  Future<void> typeChapterDigit(WidgetTester tester, String digit) async {
    final Finder field = chapterField();
    final EditableTextState editable = tester.state<EditableTextState>(
      find.descendant(of: field, matching: find.byType(EditableText)),
    );
    if (!editable.widget.focusNode.hasFocus) {
      await tester.tap(field);
      await tester.showKeyboard(field);
    }
    final TextEditingController input = tester
        .widget<TextField>(field)
        .controller!;
    final TextEditingValue current = input.value;
    final TextEditingValue proposed = TextEditingValue(
      text: current.text.replaceRange(
        current.selection.start,
        current.selection.end,
        digit,
      ),
      selection: TextSelection.collapsed(
        offset: current.selection.start + digit.length,
      ),
    );
    final LogicalKeyboardKey key = switch (digit) {
      '0' => LogicalKeyboardKey.digit0,
      '1' => LogicalKeyboardKey.digit1,
      '2' => LogicalKeyboardKey.digit2,
      '3' => LogicalKeyboardKey.digit3,
      '4' => LogicalKeyboardKey.digit4,
      '5' => LogicalKeyboardKey.digit5,
      '6' => LogicalKeyboardKey.digit6,
      '7' => LogicalKeyboardKey.digit7,
      '8' => LogicalKeyboardKey.digit8,
      '9' => LogicalKeyboardKey.digit9,
      _ => throw ArgumentError.value(digit),
    };
    await tester.sendKeyEvent(key, character: digit);
    if (input.value != proposed) {
      tester.testTextInput.updateEditingValue(proposed);
    }
    await tester.pump();
  }

  testWidgets('CHAPTER-01..07 accepts only one or two ASCII digits', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    final TextEditingController input = tester
        .widget<TextField>(chapterField())
        .controller!;
    await tester.enterText(chapterField(), '');
    await typeChapterDigit(tester, '0');
    expect(input.text, '0');
    await typeChapterDigit(tester, '9');
    expect(input.text, '09');
    await typeChapterDigit(tester, '1');
    expect(input.text, '09');

    for (final String invalid in <String>['A', ' ', '-', '.', '١']) {
      input.value = const TextEditingValue(
        text: '01',
        selection: TextSelection.collapsed(offset: 1),
      );
      tester.testTextInput.updateEditingValue(
        TextEditingValue(
          text: '0$invalid',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      expect(input.value.text, '01', reason: 'input $invalid');
    }
  });

  testWidgets(
    'CHAPTER-08..09 invalid and overlength paste preserves textbox state',
    (WidgetTester tester) async {
      await pumpPage(tester);
      final TextEditingController input = tester
          .widget<TextField>(chapterField())
          .controller!;
      const TextSelection selection = TextSelection(
        baseOffset: 0,
        extentOffset: 1,
      );
      input.value = const TextEditingValue(text: '12', selection: selection);
      await tester.showKeyboard(chapterField());

      await pasteChapter(tester, 'x');
      expect(
        input.value,
        const TextEditingValue(text: '12', selection: selection),
      );

      await pasteChapter(tester, '345');
      expect(
        input.value,
        const TextEditingValue(text: '12', selection: selection),
      );
    },
  );

  testWidgets('CHAPTER-10 deletion and replacement preserve caret behavior', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    final TextEditingController input = tester
        .widget<TextField>(chapterField())
        .controller!;
    await tester.enterText(chapterField(), '12');
    await tester.showKeyboard(chapterField());

    input.value = const TextEditingValue(
      text: '12',
      selection: TextSelection(baseOffset: 0, extentOffset: 1),
    );
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '7',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );
    await tester.pump();
    expect(
      input.value,
      const TextEditingValue(
        text: '7',
        selection: TextSelection.collapsed(offset: 1),
      ),
    );

    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      ),
    );
    await tester.pump();
    expect(input.text, isEmpty);
  });

  testWidgets('selected Chapter 02 lesson has persistent visible state', (
    WidgetTester tester,
  ) async {
    controller.chapter = '02';
    controller.availableLessons = controller.lessons.discoverLessons('02');
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    final ListTile selected = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'writeln'),
    );
    expect(selected.selected, isTrue);
    expect(selected.selectedTileColor, isNotNull);
    expect(selected.selectedColor, isNotNull);
  });

  testWidgets('clicking another Chapter 02 lesson moves visible selection', (
    WidgetTester tester,
  ) async {
    controller.chapter = '02';
    controller.availableLessons = controller.lessons.discoverLessons('02');
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    await tester.tap(find.text('write and writeln'));
    await tester.pump();

    final ListTile first = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'writeln'),
    );
    final ListTile second = tester.widget<ListTile>(
      find.widgetWithText(ListTile, 'write and writeln'),
    );
    expect(first.selected, isFalse);
    expect(second.selected, isTrue);
    expect(second.selectedTileColor, isNotNull);
  });

  testWidgets('lesson indices are origin-1 sequential and item-aligned', (
    WidgetTester tester,
  ) async {
    controller.chapter = '02';
    controller.availableLessons = controller.lessons.discoverLessons('02');
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    for (final (int itemIndex, String title) in <(int, String)>[
      (1, 'writeln'),
      (2, 'write and writeln'),
    ]) {
      final Finder lesson = find.widgetWithText(ListTile, title);
      final Finder index = find.descendant(
        of: lesson,
        matching: find.text('$itemIndex'),
      );

      expect(index, findsOneWidget);
      final Text indexText = tester.widget<Text>(index);
      expect(indexText.textAlign, TextAlign.right);
      expect(indexText.style?.fontSize, 24);
      final ListTile tile = tester.widget<ListTile>(lesson);
      final SizedBox leading = tile.leading! as SizedBox;
      expect(leading.width, 48);
      expect(
        tester.getRect(index).right,
        lessThan(
          tester
              .getRect(find.descendant(of: lesson, matching: find.text(title)))
              .left,
        ),
      );
      expect(
        tester.getCenter(index).dy,
        moreOrLessEquals(tester.getCenter(lesson).dy, epsilon: 8),
      );
    }
  });

  testWidgets('filtering preserves permanent lesson indices and selection', (
    WidgetTester tester,
  ) async {
    controller.chapter = '02';
    controller.availableLessons = controller.lessons.discoverLessons('02');
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    await tester.enterText(find.byType(TextField).at(1), 'write and');
    await tester.pump();

    final Finder filteredLesson = find.widgetWithText(
      ListTile,
      'write and writeln',
    );
    expect(find.widgetWithText(ListTile, 'writeln'), findsNothing);
    expect(
      find.descendant(of: filteredLesson, matching: find.text('2')),
      findsOneWidget,
    );

    await tester.tap(filteredLesson);
    await tester.pump();

    final ListTile selected = tester.widget<ListTile>(filteredLesson);
    expect(selected.selected, isTrue);
    expect(controller.selectedLesson?.id, 'c02_p005_b_write_and_writeln');
  });

  testWidgets('three-digit lesson indices fit without clipping', (
    WidgetTester tester,
  ) async {
    controller.chapter = '04';
    controller.availableLessons = List<Lesson>.generate(
      100,
      (int index) => Lesson(
        id: 'c04_p${(index + 1).toString().padLeft(3, '0')}_a_lesson_${index + 1}',
        chapter: '04',
        page: index + 1,
        projectLetter: 'a',
        title: 'lesson_${index + 1}',
        directory: controller.availableLessons.single.directory,
      ),
    );
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    final ScrollableState scrollable = tester.state<ScrollableState>(
      find.ancestor(
        of: find.widgetWithText(ListTile, 'lesson 1'),
        matching: find.byType(Scrollable),
      ),
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();

    final Finder index = find.text('100');
    expect(index, findsOneWidget);
    final Text indexText = tester.widget<Text>(index);
    expect(indexText.style?.fontSize, 24);
    final TextPainter painter = TextPainter(
      text: TextSpan(text: indexText.data, style: indexText.style),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 48);
    expect(painter.width, lessThanOrEqualTo(48));
    expect(painter.didExceedMaxLines, isFalse);
  });

  testWidgets('Chapter 02 loads when the chapter field loses focus', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await enterChapterAndBlur(tester, '02');

    expect(controller.chapter, '02');
    expect(controller.chapterLoadCount, 1);
    expect(controller.availableLessons, hasLength(2));
    expect(
      controller.availableLessons.map((Lesson lesson) => lesson.id),
      <String>['c02_p005_a_writeln', 'c02_p005_b_write_and_writeln'],
    );
  });

  test('Chapter validation accepts 1 and 90 only within the domain', () async {
    await controller.changeChapter('1');
    expect(controller.chapter, '01');
    expect(controller.availableLessons, hasLength(1));

    await controller.changeChapter('90');
    expect(controller.chapter, '90');
    expect(controller.availableLessons, isEmpty);

    controller.chapterLoadCount = 0;
    for (final String invalid in <String>['', '91', '-1', 'abc']) {
      await controller.changeChapter(invalid);
      expect(controller.chapter, '90', reason: 'input: $invalid');
    }
    expect(controller.chapterLoadCount, 0);
  });

  test(
    'valid Chapter input uses its canonical two-digit representation',
    () async {
      await controller.changeChapter('8');

      expect(controller.chapter, '08');
      expect((controller.settings as MemorySettingsRepository).chapter, '08');
    },
  );

  test('CHAPTER-EDIT-RED My Learning accepts 01 through 99', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    await controller.changeTab(LessonTab.myLessons);

    for (final String input in <String>['01', '90', '91', '99']) {
      expect(await controller.changeChapter(input), isTrue, reason: input);
      expect(controller.chapter, input);
      expect(settings.myLearningChapter, input);
    }
    expect(settings.chapter, '01');
  });

  test('CHAPTER-EDIT-RED My Learning canonicalizes leading zero', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    await controller.changeTab(LessonTab.myLessons);

    await controller.changeChapter('8');
    expect(controller.chapter, '08');
    expect(settings.myLearningChapter, '08');
  });

  test(
    'CHAPTER-EDIT-RED My Learning rejects invalid input without save',
    () async {
      final MemorySettingsRepository settings =
          controller.settings as MemorySettingsRepository;
      await controller.changeTab(LessonTab.myLessons);
      await controller.changeChapter('91');
      controller.chapterLoadCount = 0;

      for (final String invalid in <String>['', '-1', 'abc']) {
        expect(await controller.changeChapter(invalid), isFalse);
        expect(controller.chapter, '91');
        expect(settings.myLearningChapter, '91');
      }
      expect(controller.chapterLoadCount, 0);
    },
  );

  test(
    'CHAPTER-EDIT-RED PiD Lessons remains limited to 01 through 90',
    () async {
      final MemorySettingsRepository settings =
          controller.settings as MemorySettingsRepository;

      await controller.changeChapter('90');
      expect(controller.chapter, '90');
      controller.chapterLoadCount = 0;
      for (final String invalid in <String>['91', '99']) {
        expect(await controller.changeChapter(invalid), isFalse);
        expect(controller.chapter, '90');
        expect(settings.chapter, '90');
      }
      expect(controller.chapterLoadCount, 0);
    },
  );

  test(
    'CHAPTER-EDIT-RED switching areas preserves independent chapters',
    () async {
      final MemorySettingsRepository settings =
          controller.settings as MemorySettingsRepository;
      await controller.changeChapter('08');
      await controller.changeTab(LessonTab.myLessons);
      await controller.changeChapter('99');
      expect(controller.chapter, '99');

      await controller.changeTab(LessonTab.pidLessons);
      expect(controller.chapter, '08');
      expect(settings.chapter, '08');
      expect(settings.myLearningChapter, '99');

      await controller.changeTab(LessonTab.myLessons);
      expect(controller.chapter, '99');
    },
  );

  test('CHAPTER-EDIT-RED PiD Lessons rejects Chapter 00', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    await controller.changeChapter('08');

    expect(await controller.changeChapter('00'), isFalse);
    expect(controller.chapter, '08');
    expect(settings.chapter, '08');
    expect(settings.myLearningChapter, '01');
    expect(controller.error, FileSettingsRepository.validationMessage);
  });

  test('CHAPTER-EDIT-RED My Learning rejects Chapter 00', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    await controller.changeTab(LessonTab.myLessons);
    await controller.changeChapter('91');
    settings.chapter = '08';

    expect(await controller.changeChapter('00'), isFalse);
    expect(controller.chapter, '91');
    expect(settings.myLearningChapter, '91');
    expect(settings.chapter, '08');
    expect(
      controller.error,
      'Chapter numbers must be whole numbers from 01 through 99.',
    );
  });

  testWidgets(
    'CHAPTER-EDIT-RED reused textbox displays My Learning leading zeros',
    (WidgetTester tester) async {
      await pumpPage(tester);
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.pump();

      await enterChapterAndBlur(tester, '9');
      expect(tester.widget<TextField>(chapterField()).controller!.text, '09');

      await tester.runAsync(() => controller.changeTab(LessonTab.pidLessons));
      await tester.pump();
      expect(tester.widget<TextField>(chapterField()).controller!.text, '01');
    },
  );

  test(
    'CHAPTER-EDIT-RED persisted My Learning chapter and titles survive restart',
    () async {
      final File settingsFile = File(p.join(fixture.path, 'settings.json'));
      await settingsFile.writeAsString(
        jsonEncode(<String, Object?>{
          'selectedChapter': '08',
          'learningArea': FileSettingsRepository.myLessonsArea,
          'myLearningChapter': '99',
          'myLearningChapterTitles': <String, String>{
            '91': 'Custom ninety one',
            for (var chapter = 92; chapter <= 99; chapter++)
              '$chapter': 'Unknown Title $chapter',
          },
        }),
      );
      final FileSettingsRepository settings = FileSettingsRepository(
        settingsFile,
      );
      final ChapterNavigationController restarted = ChapterNavigationController(
        fixture,
        settings: settings,
      );
      addTearDown(restarted.dispose);

      await restarted.initializeForTest();

      expect(restarted.tab, LessonTab.myLessons);
      expect(restarted.chapter, '99');
      expect(restarted.pidChapter, '08');
      expect(restarted.myLearningChapter, '99');
      expect(restarted.myLearningChapterTitles[91], 'Custom ninety one');
      final String persisted = await settingsFile.readAsString();
      expect(
        jsonDecode(persisted)['myLearningChapterTitles']['91'],
        'Custom ninety one',
      );
    },
  );

  test('failed Chapter persistence preserves controller selection', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    settings.failChapterSave = true;

    expect(await controller.changeChapter('2'), isFalse);
    expect(controller.chapter, '01');
    expect(controller.availableLessons, hasLength(1));
    expect(settings.chapter, '01');
    expect(controller.chapterLoadCount, 0);
    expect(controller.error, contains('Selected chapter save failed'));
  });

  test('failed sort persistence preserves controller sort selection', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    settings
      ..failLessonSortSave = true
      ..failProjectSortSave = true;

    await controller.changeCustomLessonSort(CustomLessonSort.mostRecent);
    expect(controller.customLessonSort, CustomLessonSort.name);
    expect(controller.error, contains('Lesson sort save failed'));

    await controller.changeCustomProjectSort(CustomLessonSort.mostRecent);
    expect(controller.customProjectSort, CustomLessonSort.name);
    expect(controller.error, contains('Project sort save failed'));
  });

  test('learning area persists and keeps chapter independent', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;

    await controller.changeTab(LessonTab.myLessons);
    expect(controller.tab, LessonTab.myLessons);
    expect(settings.learningArea, FileSettingsRepository.myLessonsArea);
    expect(controller.chapter, '01');
    expect(controller.selectedLesson?.id, 'c01_p001_a_hello_world');

    final ChapterNavigationController restarted = ChapterNavigationController(
      fixture,
      settings: settings,
    );
    addTearDown(restarted.dispose);
    await restarted.initializeForTest();
    expect(restarted.tab, LessonTab.myLessons);
    expect(restarted.chapter, '01');

    await controller.changeTab(LessonTab.pidLessons);
    expect(controller.tab, LessonTab.pidLessons);
    expect(settings.learningArea, FileSettingsRepository.pidLessonsArea);
    expect(controller.chapter, '01');
  });

  testWidgets('restored learning area is visibly selected and displayed', (
    WidgetTester tester,
  ) async {
    final CustomLesson customLesson = (await tester.runAsync(
      () => controller.customLessons.createLesson(
        'My existing lesson',
        'Program',
      ),
    ))!;
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    settings.learningArea = FileSettingsRepository.myLessonsArea;
    final ChapterNavigationController restored = ChapterNavigationController(
      fixture,
      settings: settings,
    );
    addTearDown(restored.dispose);
    await tester.runAsync(restored.initializeForTest);
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: restored, startupError: null)),
    );
    await tester.pumpAndSettle();

    final OutlinedButton selected = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'My Learning'),
    );
    final OutlinedButton unselected = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'PiD Lessons'),
    );
    expect(
      selected.style?.backgroundColor?.resolve(<WidgetState>{}),
      isNot(unselected.style?.backgroundColor?.resolve(<WidgetState>{})),
    );
    expect(find.text(customLesson.name), findsOneWidget);
    expect(
      restored.selectedCustomProject?.id,
      customLesson.firstProject!.id,
    );
    expect(find.text('1 Lesson in Chapter 01'), findsNothing);
  });

  test('invalid stored learning area reports an initialization error', () async {
    final File settingsFile = File(p.join(fixture.path, 'settings.json'));
    const String invalid =
        '{"selectedChapter":"02","learningArea":"invalid","unrelated":"keep"}';
    await settingsFile.writeAsString(invalid);
    final ChapterNavigationController invalidController =
        ChapterNavigationController(
          fixture,
          settings: FileSettingsRepository(settingsFile),
        );
    addTearDown(invalidController.dispose);

    await invalidController.initializeForTest();

    expect(
      invalidController.error,
      contains('learning area in Settings is invalid'),
    );
    expect(await settingsFile.readAsString(), invalid);
    expect(invalidController.chapter, '01');
  });

  test('failed learning-area persistence preserves prior selection', () async {
    final MemorySettingsRepository settings =
        controller.settings as MemorySettingsRepository;
    settings.failTabSave = true;

    await controller.changeTab(LessonTab.myLessons);

    expect(controller.tab, LessonTab.pidLessons);
    expect(settings.learningArea, FileSettingsRepository.pidLessonsArea);
    expect(controller.error, contains('Learning area save failed'));
  });

  test('committed Chapter save survives post-commit cleanup failure', () async {
    final File settingsFile = File(p.join(fixture.path, 'settings.json'));
    await settingsFile.writeAsString(
      '{"selectedChapter":"01","unrelated":"keep"}',
    );
    final FileSettingsRepository settings = FileSettingsRepository(
      settingsFile,
      deletePublishedBackup: (File backup) =>
          throw const FileSystemException('Injected cleanup failure'),
    );
    final ChapterNavigationController committed = ChapterNavigationController(
      fixture,
      settings: settings,
    )..busy = false;
    addTearDown(committed.dispose);

    expect(await committed.changeChapter('02'), isTrue);
    expect(committed.chapter, '02');
    expect(committed.chapterLoadCount, 1);
    expect(await settings.loadSelectedChapter(), '02');
    expect(
      await settingsFile.readAsString(),
      contains('"selectedChapter": "02"'),
    );
    expect(await File('${settingsFile.path}.bak').exists(), isTrue);
  });

  testWidgets('invalid Chapter input is rejected before blur', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await tester.enterText(find.byType(TextField).first, 'abc');
    await tester.tap(find.byType(TextField).at(1));
    await tester.pumpAndSettle();

    expect(controller.chapterLoadCount, 0);
    expect(controller.chapter, '01');
    expect(controller.availableLessons, hasLength(1));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      '01',
    );
    expect(controller.error, isNull);
  });

  testWidgets('invalid Chapter input followed by Refresh does not load', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await tester.enterText(find.byType(TextField).first, '91');
    await tester.pump();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Chapter'));
    await tester.pumpAndSettle();

    expect(controller.chapterLoadCount, 0);
    expect(controller.chapter, '01');
    expect(controller.availableLessons, hasLength(1));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      '91',
    );
    expect(controller.error, isNotNull);
  });

  testWidgets('lesson header shows the discovered chapter lesson count', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);
    expect(find.text('1 Lesson in Chapter 01'), findsOneWidget);

    await enterChapterAndBlur(tester, '02');

    expect(find.text('2 Lessons in Chapter 02'), findsOneWidget);
    expect(find.text('1 Lesson in Chapter 01'), findsNothing);
  });

  testWidgets('missing Chapter 03 loads on blur without stale lessons', (
    WidgetTester tester,
  ) async {
    controller.chapter = '02';
    controller.availableLessons = controller.lessons.discoverLessons('02');
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    await enterChapterAndBlur(tester, '03');

    expect(controller.chapter, '03');
    expect(controller.availableLessons, isEmpty);
    expect(controller.selectedLesson, isNull);
    expect(find.text('No lessons in Chapter 03.'), findsOneWidget);
  });

  testWidgets('Chapter 01 reloads after editing and leaving the field', (
    WidgetTester tester,
  ) async {
    controller.chapter = '02';
    controller.availableLessons = controller.lessons.discoverLessons('02');
    controller.selectedLesson = controller.availableLessons.first;
    await pumpPage(tester);

    await enterChapterAndBlur(tester, '01');

    expect(controller.chapter, '01');
    expect(controller.availableLessons, hasLength(1));
    expect(controller.selectedLesson?.id, 'c01_p001_a_hello_world');
  });

  testWidgets('chapter counter is absent and Refresh Chapter shares the row', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    final Finder chapterField = find.byType(TextField).first;
    final Finder refreshButton = find.widgetWithText(
      OutlinedButton,
      'Refresh Chapter',
    );

    expect(find.text('2/2'), findsNothing);
    expect(refreshButton, findsOneWidget);
    final Rect fieldRect = tester.getRect(chapterField);
    final Rect buttonRect = tester.getRect(refreshButton);
    expect(fieldRect.width, 80);
    expect(
      buttonRect.center.dy,
      moreOrLessEquals(fieldRect.center.dy, epsilon: 1),
    );
    final Rect clearRect = tester.getRect(find.byTooltip('Clear chapter'));
    expect(fieldRect.left, moreOrLessEquals(444.1, epsilon: 0.1));
    expect(clearRect.left, moreOrLessEquals(536.1, epsilon: 0.1));
    expect(buttonRect.left, moreOrLessEquals(596.1, epsilon: 0.1));
    expect(clearRect.left - fieldRect.right, moreOrLessEquals(12, epsilon: 1));
    expect(buttonRect.left - clearRect.right, moreOrLessEquals(20, epsilon: 1));
  });

  testWidgets('MY-CHAPTER selector has the same input and clear behavior', (
    WidgetTester tester,
  ) async {
    controller.tab = LessonTab.myLessons;
    controller.chapter = controller.myLearningChapter;
    await pumpPage(tester);

    final Finder field = chapterField();
    expect(field, findsOneWidget);
    final TextField chapter = tester.widget<TextField>(field);
    expect(tester.getRect(field).width, 80);
    expect(find.byTooltip('Clear chapter'), findsOneWidget);
    expect(
      tester.getRect(find.byTooltip('Clear chapter')).left,
      greaterThanOrEqualTo(tester.getRect(field).right),
    );

    await tester.enterText(field, '12');
    await tester.enterText(field, '123');
    expect(chapter.controller!.text, '12');
    await tester.enterText(field, '1a');
    expect(chapter.controller!.text, '12');

    await tester.tap(find.byTooltip('Clear chapter'));
    await tester.pump();
    expect(chapter.controller!.text, isEmpty);
    expect(controller.chapter, '01');

    await tester.tap(find.widgetWithText(TextField, 'Filter custom lessons'));
    await tester.pumpAndSettle();
    expect(
      controller.error,
      'Chapter numbers must be whole numbers from 01 through 99.',
    );
    expect(controller.chapter, '01');
    expect(controller.chapterLoadCount, 0);
  });

  testWidgets('MY-CHAPTER validates independently without changing '
      'student content', (WidgetTester tester) async {
    final Project studentProject = Project(
      id: 'student-project',
      name: 'Student project',
      originLessonId: 'student-lesson',
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.custom,
      directory: Directory(p.join(fixture.path, 'student-project')),
    );
    final CustomLesson studentLesson = CustomLesson(
      id: 'student-lesson',
      name: 'Student lesson',
      createdAt: DateTime.utc(2026),
      lastOpenedAt: null,
      directory: Directory(p.join(fixture.path, 'student-lesson')),
      projects: <Project>[studentProject],
    );
    controller.availableCustomLessons = <CustomLesson>[studentLesson];
    controller.selectedCustomLesson = studentLesson;
    controller.availableCustomProjects = <Project>[studentProject];
    controller.selectedCustomProject = studentProject;
    final Map<String, String> before = await snapshotRepository(tester);
    await pumpPage(tester);
    await tester.tap(find.widgetWithText(OutlinedButton, 'My Lessons'));
    await tester.pumpAndSettle();

    await tester.enterText(chapterField(), '91');
    await tester.tap(find.widgetWithText(TextField, 'Filter custom lessons'));
    await tester.pumpAndSettle();
    expect(controller.error, isNull);
    expect(controller.chapter, '91');
    expect(tester.widget<TextField>(chapterField()).controller!.text, '91');

    await tester.enterText(chapterField(), '2');
    await tester.tap(find.widgetWithText(TextField, 'Filter custom lessons'));
    await tester.pumpAndSettle();
    expect(controller.error, isNull);
    expect(controller.chapter, '02');
    expect(
      (controller.settings as MemorySettingsRepository).myLearningChapter,
      '02',
    );
    expect((controller.settings as MemorySettingsRepository).chapter, '01');
    expect(tester.widget<TextField>(chapterField()).controller!.text, '02');
    expect(controller.selectedCustomLesson, same(studentLesson));
    expect(controller.selectedCustomProject, same(studentProject));
    expect(find.text('Student lesson'), findsOneWidget);
    expect(find.text('Student project'), findsOneWidget);
    expect(find.text('Original'), findsNothing);
    expect(await snapshotRepository(tester), before);

    await tester.tap(find.widgetWithText(OutlinedButton, 'PiD Lessons'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(chapterField()).controller!.text, '01');
    expect(find.text('1 Lesson in Chapter 01'), findsOneWidget);
  });

  group('CHAPTER TITLE RED', () {
    testWidgets('MY-TITLE-01 Chapter 01 uses authoritative PiD title', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('PiD Chapter One\n'));
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('01'));
      await pumpController(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'PiD Chapter One');
    });

    testWidgets('MY-TITLE-02 Chapter 09 uses authoritative PiD title', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '09', utf8.encode('PiD Chapter Nine\n'));
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('09'));
      await pumpController(tester);

      expect(tester.widget<TextField>(chapterField()).controller!.text, '09');
      expect(tester.widget<Text>(chapterTitle()).data, 'PiD Chapter Nine');
    });

    testWidgets('MY-TITLE-03 Chapter 90 uses authoritative PiD title', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '90', utf8.encode('PiD Chapter Ninety\n'));
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('90'));
      await pumpController(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'PiD Chapter Ninety');
    });

    for (final int chapter in <int>[91, 99]) {
      final String identifier = chapter == 91 ? '04' : '05';
      testWidgets('MY-TITLE-$identifier Chapter $chapter uses stored title', (
        WidgetTester tester,
      ) async {
        await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
        await tester.runAsync(() => controller.changeChapter('$chapter'));
        await pumpController(tester);

        expect(
          tester.widget<Text>(chapterTitle()).data,
          'Unknown Title $chapter',
        );
      });
    }

    testWidgets('MY-TITLE-06 renamed custom title is displayed', (
      WidgetTester tester,
    ) async {
      final MemorySettingsRepository settings =
          controller.settings as MemorySettingsRepository;
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('99'));
      await pumpController(tester);
      expect(tester.widget<Text>(chapterTitle()).data, 'Unknown Title 99');

      final Map<int, String> renamed = Map<int, String>.of(
        controller.myLearningChapterTitles,
      )..[99] = 'Advanced D Experiments';
      expect(
        await tester.runAsync(
          () => controller.saveMyLearningChapterTitles(renamed),
        ),
        isTrue,
      );
      await tester.pump();

      expect(
        tester.widget<Text>(chapterTitle()).data,
        'Advanced D Experiments',
      );
      expect(
        settings.myLearningChapterTitles[99],
        'Advanced D Experiments',
      );
      expect(find.text('Unknown Title 99'), findsNothing);
    });

    testWidgets('MY-TITLE-07 chapter change replaces selected title', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('91'));
      await pumpController(tester);
      expect(tester.widget<Text>(chapterTitle()).data, 'Unknown Title 91');

      await tester.runAsync(() => controller.changeChapter('99'));
      await tester.pump();

      expect(tester.widget<Text>(chapterTitle()).data, 'Unknown Title 99');
      expect(find.text('Unknown Title 91'), findsNothing);
    });

    testWidgets('MY-TITLE-08 learning areas restore independent titles', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '08', utf8.encode('PiD Eight\n'));
      controller.myLearningChapterTitles[91] = 'Custom Ninety One';
      controller.myLearningChapter = '91';
      await tester.runAsync(() => controller.changeChapter('08'));
      await pumpController(tester);
      expect(tester.widget<Text>(chapterTitle()).data, 'PiD Eight');

      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.pump();
      expect(tester.widget<Text>(chapterTitle()).data, 'Custom Ninety One');

      await tester.runAsync(() => controller.changeTab(LessonTab.pidLessons));
      await tester.runAsync(() => controller.changeChapter('08'));
      await tester.pump();
      expect(tester.widget<Text>(chapterTitle()).data, 'PiD Eight');
    });

    testWidgets('MY-TITLE-10 title display needs no custom lesson data', (
      WidgetTester tester,
    ) async {
      final Map<String, String> before = await snapshotRepository(tester);
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('99'));
      await pumpController(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'Unknown Title 99');
      expect(controller.availableCustomLessons, isEmpty);
      expect(controller.availableCustomProjects, isEmpty);
      expect(await snapshotRepository(tester), before);
    });

    test('MY-TITLE-09 restart restores selected custom title', () async {
      final File settingsFile = File(p.join(fixture.path, 'settings.json'));
      await settingsFile.writeAsString(
        jsonEncode(<String, Object?>{
          'selectedChapter': '08',
          'learningArea': FileSettingsRepository.myLessonsArea,
          'myLearningChapter': '99',
          'myLearningChapterTitles': <String, String>{
            '91': 'Custom ninety one',
            for (var chapter = 92; chapter <= 98; chapter++)
              '$chapter': 'Unknown Title $chapter',
            '99': 'Advanced D Experiments',
          },
        }),
      );
      final ChapterNavigationController restarted = ChapterNavigationController(
        fixture,
        settings: FileSettingsRepository(settingsFile),
      );
      addTearDown(restarted.dispose);

      await restarted.initializeForTest();

      expect(restarted.tab, LessonTab.myLessons);
      expect(restarted.chapter, '99');
      expect(restarted.chapterTitle, 'Advanced D Experiments');
    });

    testWidgets('MY-TITLE-12 invalid Chapter 00 preserves displayed title', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('Accepted title\n'));
      await tester.runAsync(() => controller.changeTab(LessonTab.myLessons));
      await tester.runAsync(() => controller.changeChapter('01'));
      await pumpController(tester);
      expect(tester.widget<Text>(chapterTitle()).data, 'Accepted title');

      expect(await controller.changeChapter('00'), isFalse);
      await tester.pump();

      expect(tester.widget<Text>(chapterTitle()).data, 'Accepted title');
      expect(controller.chapter, '01');
    });

    testWidgets('TITLE-01 reads authoritative Chapter 04 title', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() => fixture.addLesson('c04_p001_a_types'));
      await writeChapterTitle(tester, '04', utf8.encode('Fundamental Types\n'));

      await tester.runAsync(() => controller.changeChapter('04'));
      await pumpPage(tester);

      expect(chapterTitle(), findsOneWidget);
      expect(find.text('Fundamental Types'), findsOneWidget);
    });

    testWidgets('TITLE-02 removes one leading UTF-8 BOM', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', <int>[
        0xef,
        0xbb,
        0xbf,
        ...utf8.encode('Hello World\n'),
      ]);

      await pumpPage(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'Hello World');
    });

    testWidgets('TITLE-03 ignores LF and all subsequent content', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(
        tester,
        '01',
        utf8.encode('First line\nIgnored line\n'),
      );

      await pumpPage(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'First line');
      expect(find.text('Ignored line'), findsNothing);
    });

    testWidgets('TITLE-04 accepts title without trailing newline', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('No newline'));

      await pumpPage(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'No newline');
    });

    testWidgets('TITLE-05 missing title displays no title or error', (
      WidgetTester tester,
    ) async {
      await tester.runAsync(() => fixture.addLesson('c03_p001_a_missing'));
      await tester.runAsync(() => controller.changeChapter('03'));
      await pumpPage(tester);

      expect(chapterTitle(), findsNothing);
      expect(tester.takeException(), isNull);
      expect(controller.error, isNull);
    });

    testWidgets('TITLE-06 navigation updates title without stale text', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('Chapter one\n'));
      await writeChapterTitle(tester, '02', utf8.encode('Chapter two\n'));
      await pumpPage(tester);
      expect(find.text('Chapter one'), findsOneWidget);

      await enterChapterAndBlur(tester, '02');

      expect(find.text('Chapter one'), findsNothing);
      expect(tester.widget<Text>(chapterTitle()).data, 'Chapter two');
    });

    testWidgets('TITLE-07 Refresh Chapter rereads changed title.txt', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('Before refresh\n'));
      await pumpPage(tester);
      expect(tester.widget<Text>(chapterTitle()).data, 'Before refresh');

      await writeChapterTitle(tester, '01', utf8.encode('After refresh\n'));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Chapter'));
      await tester.pumpAndSettle();

      expect(tester.widget<Text>(chapterTitle()).data, 'After refresh');
    });

    testWidgets('TITLE-08 preserves geometry and ellipsizes long title', (
      WidgetTester tester,
    ) async {
      final String longTitle = 'A very long chapter title ' * 12;
      await writeChapterTitle(tester, '01', utf8.encode('$longTitle\n'));
      await pumpPage(tester, size: const Size(1280, 720));

      final Rect fieldRect = tester.getRect(chapterField());
      final Rect clearRect = tester.getRect(find.byTooltip('Clear chapter'));
      final Rect refreshRect = tester.getRect(
        find.widgetWithText(OutlinedButton, 'Refresh Chapter'),
      );
      final Text title = tester.widget<Text>(chapterTitle());
      final Rect titleRect = tester.getRect(chapterTitle());

      expect(fieldRect.width, 80);
      expect(clearRect.left - fieldRect.right, moreOrLessEquals(12));
      expect(refreshRect.left - clearRect.right, moreOrLessEquals(20));
      expect(titleRect.left, greaterThanOrEqualTo(refreshRect.right + 16));
      expect(titleRect.right, lessThanOrEqualTo(1260));
      expect(title.maxLines, 1);
      expect(title.overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TITLE-09 reading title never changes repository or projects', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('Read only title\n'));
      final Map<String, String> before = await snapshotRepository(tester);

      await pumpPage(tester);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Chapter'));
      await tester.pumpAndSettle();

      expect(await snapshotRepository(tester), before);
    });

    testWidgets('TITLE-10 My Learning reuses PiD Chapter 01 title', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(tester, '01', utf8.encode('PiD-only title\n'));
      await pumpPage(tester);
      expect(tester.widget<Text>(chapterTitle()).data, 'PiD-only title');

      await tester.tap(find.widgetWithText(OutlinedButton, 'My Learning'));
      await tester.pump();

      expect(chapterTitle(), findsOneWidget);
      expect(tester.widget<Text>(chapterTitle()).data, 'PiD-only title');
    });

    testWidgets('TITLE-11 CRLF removes terminal CR before LF', (
      WidgetTester tester,
    ) async {
      await writeChapterTitle(
        tester,
        '01',
        utf8.encode('CRLF title\r\nIgnored'),
      );

      await pumpPage(tester);

      expect(tester.widget<Text>(chapterTitle()).data, 'CRLF title');
    });
  });

  testWidgets('Refresh Chapter reloads the currently entered chapter', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await tester.enterText(find.byType(TextField).first, '02');
    await tester.pump();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Refresh Chapter'));
    await tester.pumpAndSettle();

    expect(controller.chapterLoadCount, 1);
    expect(controller.chapter, '02');
    expect(controller.availableLessons, hasLength(2));
    expect(controller.selectedLesson?.id, 'c02_p005_a_writeln');
  });

  testWidgets('Load Chapter button is removed', (WidgetTester tester) async {
    await pumpPage(tester);

    expect(find.text('Load chapter'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Load chapter'), findsNothing);
  });

  testWidgets('blurring unchanged chapter does no duplicate load', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.byType(TextField).first);
    await tester.pump();
    await tester.tap(find.byType(TextField).at(1));
    await tester.pumpAndSettle();

    expect(controller.chapterLoadCount, 0);
  });
}
