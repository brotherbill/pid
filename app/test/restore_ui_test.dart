import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class RestoreUiController extends PidController {
  RestoreUiController(RepositoryFixture fixture)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File('${fixture.path}${Platform.pathSeparator}settings.json'),
        ),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: VsCodeIntegration(),
      );
  bool restoringForTest = false;

  @override
  Future<void> initialize() async {}

  @override
  bool get isRestoringOriginal => restoringForTest;

  @override
  String? get restoreProgress => restoringForTest
      ? 'Restoring original lesson…\nPlease wait.'
      : super.restoreProgress;

  static Project definitiveProject(Directory directory) {
    return Project(
      id: 'definitive-id',
      name: 'c01_p001_a_hello_world',
      originLessonId: 'c01_p001_a_hello_world',
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: directory,
    );
  }

  static Lesson lesson(RepositoryFixture fixture) {
    final Directory directory = Directory(
      p.join(fixture.path, 'chapter', 'c01', 'c01_p001_a_hello_world'),
    );
    return Lesson(
      id: 'c01_p001_a_hello_world',
      chapter: '01',
      page: 1,
      projectLetter: 'a',
      title: 'hello_world',
      directory: directory,
    );
  }
}

void main() {
  late RepositoryFixture fixture;
  late RestoreUiController controller;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    controller = RestoreUiController(fixture);
    controller.busy = false;
  });

  tearDown(() async {
    await fixture.dispose();
  });

  testWidgets('restore button is shown only for a definitive selection', (
    WidgetTester tester,
  ) async {
    final Lesson lesson = RestoreUiController.lesson(fixture);
    final Project project = RestoreUiController.definitiveProject(
      Directory(p.join(fixture.path, 'dev', lesson.id)),
    );
    controller.selectedLesson = lesson;
    controller.selectedProject = project;
    controller.selectedProjectActivity = ProjectActivityState.inactive;
    controller.toolStatus = const ToolStatus(
      codePath: r'C:\code.cmd',
      compilerPath: r'C:\dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(find.text('Restore Original & Open in VS Code'), findsOneWidget);
  });

  testWidgets('cancel confirmation performs no restore', (
    WidgetTester tester,
  ) async {
    final Lesson lesson = RestoreUiController.lesson(fixture);
    final Directory directory = (await tester.runAsync<Directory>(
      () =>
          Directory(p.join(fixture.path, 'dev', lesson.id, 'src'))
              .create(recursive: true),
    ))!;
    final Project project = RestoreUiController.definitiveProject(
      directory.parent,
    );
    await tester.runAsync(() => project.sourceFile.writeAsString('modified\n'));
    controller.selectedLesson = lesson;
    controller.selectedProject = project;
    controller.selectedProjectActivity = ProjectActivityState.inactive;
    controller.toolStatus = const ToolStatus(
      codePath: r'C:\code.cmd',
      compilerPath: r'C:\dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.tap(find.text('Restore Original & Open in VS Code'));
    await tester.pumpAndSettle();
    expect(find.text('Restore Original Lesson?'), findsOneWidget);
    expect(
      find.text(
        'Changes to original lesson files will be permanently lost.\n'
        'Unrelated learner-created files will be preserved.\n'
        'Saved projects will not be affected.',
      ),
      findsOneWidget,
    );
    expect(find.text('Restore & Open'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(
      await tester.runAsync(project.sourceFile.readAsString),
      'modified\n',
    );
  });

  testWidgets('confirmation defaults keyboard focus to Cancel', (
    WidgetTester tester,
  ) async {
    final Lesson lesson = RestoreUiController.lesson(fixture);
    final Project project = RestoreUiController.definitiveProject(
      Directory(p.join(fixture.path, 'dev', lesson.id)),
    );
    controller.selectedLesson = lesson;
    controller.selectedProject = project;
    controller.selectedProjectActivity = ProjectActivityState.inactive;
    controller.toolStatus = const ToolStatus(
      codePath: r'C:\code.cmd',
      compilerPath: r'C:\dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.tap(find.text('Restore Original & Open in VS Code'));
    await tester.pumpAndSettle();

    final TextButton cancel = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'Cancel'),
    );
    expect(cancel.autofocus, isTrue);
  });

  testWidgets('restore progress disables controls and displays exact text', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    controller.busy = true;
    controller.restoringForTest = true;

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(
      find.text('Restoring original lesson…\nPlease wait.'),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Save Project As...'), findsNothing);
  });

  testWidgets('restore failure detail is selectable and has Close', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    controller.restoreFailure =
        'Restore failed.\nYour sandbox is unchanged.\nDetails: disk full';

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(
      find.widgetWithText(
        SelectableText,
        'Restore failed.\nYour sandbox is unchanged.\nDetails: disk full',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextButton, 'Close'), findsOneWidget);
  });
}
