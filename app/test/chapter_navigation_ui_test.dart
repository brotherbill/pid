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

class MemorySettingsRepository implements SettingsRepository {
  String chapter = '01';

  @override
  Future<String> loadSelectedChapter() async => chapter;

  @override
  Future<void> saveSelectedChapter(String chapter) async {
    this.chapter = chapter;
  }
}

class ChapterNavigationController extends PidController {
  ChapterNavigationController(this.fixture)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: MemorySettingsRepository(),
        projects: ProjectStore(fixture.path),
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

  testWidgets('invalid Chapter input is preserved and rejected on blur', (
    WidgetTester tester,
  ) async {
    await pumpPage(tester);

    await enterChapterAndBlur(tester, 'abc');

    expect(controller.chapterLoadCount, 0);
    expect(controller.chapter, '01');
    expect(controller.availableLessons, hasLength(1));
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller!.text,
      'abc',
    );
    expect(controller.error, isNotNull);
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
    expect(find.text('1 Lessons in Chapter 01'), findsOneWidget);

    await enterChapterAndBlur(tester, '02');

    expect(find.text('2 Lessons in Chapter 02'), findsOneWidget);
    expect(find.text('1 Lessons in Chapter 01'), findsNothing);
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
    expect(
      buttonRect.center.dy,
      moreOrLessEquals(fieldRect.center.dy, epsilon: 1),
    );
    expect(buttonRect.left - fieldRect.right, moreOrLessEquals(16, epsilon: 1));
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
