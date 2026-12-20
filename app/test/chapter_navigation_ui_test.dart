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

class MemorySettingsRepository implements SettingsRepository {
  String chapter = '01';

  @override
  Future<String> loadSelectedChapter() async => chapter;

  @override
  Future<void> saveSelectedChapter(String chapter) async {
    this.chapter = chapter;
  }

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

class ChapterNavigationController extends PidController {
  ChapterNavigationController(this.fixture)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: MemorySettingsRepository(),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: VsCodeIntegration(),
      );

  final RepositoryFixture fixture;
  int chapterLoadCount = 0;

  @override
  Future<void> initialize() async {}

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
    controller.availableLessons = controller.lessons.discoverLessons('01');
    controller.selectedLesson = controller.availableLessons.single;
  });

  tearDown(() async {
    await fixture.dispose();
  });

  Future<void> pumpPage(WidgetTester tester) async {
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

  test(
    'Chapter validation accepts 0, 1, and 90 only within the domain',
    () async {
      await controller.changeChapter('0');
      expect(controller.chapter, '00');
      expect(controller.availableLessons, isEmpty);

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
    },
  );

  test(
    'valid Chapter input uses its canonical two-digit representation',
    () async {
      await controller.changeChapter('8');

      expect(controller.chapter, '08');
      expect((controller.settings as MemorySettingsRepository).chapter, '08');
    },
  );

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
