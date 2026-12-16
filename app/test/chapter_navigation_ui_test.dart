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
  Future<void> changeChapter(String value) async {
    chapterLoadCount++;
    await super.changeChapter(value);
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
