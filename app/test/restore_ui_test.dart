import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class RestoreUiController extends PidController {
  RestoreUiController(
    RepositoryFixture fixture, {
    ProjectActivityMonitor? activityMonitor,
  }) : super(
         lessons: LessonRepository(fixture.path),
         settings: FileSettingsRepository(
           File('${fixture.path}${Platform.pathSeparator}settings.json'),
         ),
         projects: ProjectStore(fixture.path, activityMonitor: activityMonitor),
         customLessons: CustomLessonStore(fixture.path),
         vsCode: VsCodeIntegration(),
       );
  bool restoringForTest = false;
  bool initializeForTest = false;
  bool skipRestorationForTest = false;
  int restorationCalls = 0;
  int launchCalls = 0;
  final List<bool> restoreUnknownAuthorizations = <bool>[];

  @override
  Future<void> refreshTools() async {
    toolStatus = const ToolStatus(
      codePath: '/usr/bin/code',
      compilerPath: '/usr/bin/dmd',
      debuggerPath: '/usr/bin/gdb',
      debuggerReady: true,
      missingExtensions: <String>[],
      platform: ToolPlatform.linux,
    );
  }

  @override
  Future<void> restoreOriginalAndOpen({bool allowUnknown = false}) async {
    restorationCalls++;
    restoreUnknownAuthorizations.add(allowUnknown);
    if (!skipRestorationForTest) {
      await super.restoreOriginalAndOpen(allowUnknown: allowUnknown);
    }
  }

  @override
  Future<void> initialize() async {
    if (initializeForTest) {
      await super.initialize();
    }
  }

  @override
  Future<void> launchSelectedProject() async {
    launchCalls++;
  }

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
      isOriginal: true,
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

class QueueProcessInspector implements ProcessInspector {
  QueueProcessInspector(this.scans);

  final List<List<int>> scans;
  int calls = 0;

  @override
  Future<List<int>> listPids() async {
    final int index = calls < scans.length ? calls : scans.length - 1;
    calls++;
    return List<int>.of(scans[index]);
  }
}

class MissingStatProcReader implements ProcFilesystemReader {
  @override
  Future<String?> readStat(int pid) async => null;
  @override
  Future<String?> readStatus(int pid) async =>
      throw StateError('Unexpected status read');
  @override
  Future<String?> readExe(int pid) async =>
      throw StateError('Unexpected executable read');
  @override
  Future<String?> readCmdline(int pid) async =>
      throw StateError('Unexpected command-line read');
  @override
  Future<String?> readCwd(int pid) async =>
      throw StateError('Unexpected cwd read');
  @override
  Future<int?> readStartTime(int pid) async =>
      throw StateError('Unexpected start-time read');
}

class DeniedExecutableProcReader implements ProcFilesystemReader {
  @override
  Future<String?> readStat(int pid) async {
    final List<String> fields = List<String>.filled(19, '0');
    fields[0] = '1';
    fields[18] = '42';
    return '$pid (private) S ${fields.join(' ')}';
  }

  @override
  Future<String?> readStatus(int pid) async =>
      throw StateError('Unexpected status read');

  @override
  Future<String?> readExe(int pid) async =>
      throw const FileSystemException('Permission denied');

  @override
  Future<String?> readCmdline(int pid) async =>
      throw StateError('Unexpected command-line read');

  @override
  Future<String?> readCwd(int pid) async =>
      throw StateError('Unexpected cwd read');

  @override
  Future<int?> readStartTime(int pid) async =>
      throw StateError('Unexpected start-time read');
}

class ThrowingActivityMonitor implements ProjectActivityMonitor {
  int calls = 0;

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    calls++;
    throw const FileSystemException('Permission denied');
  }
}

Future<Map<String, String>> _snapshot(Directory directory) async {
  final Map<String, String> files = <String, String>{};
  await for (final FileSystemEntity entity in directory.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File) {
      files[p.relative(entity.path, from: directory.path)] = await entity
          .readAsString();
    }
  }
  return files;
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

  Future<(RestoreUiController, QueueProcessInspector)> diagnosticHarness(
    List<List<int>> scans, {
    ProcFilesystemReader? procReader,
  }) async {
    final QueueProcessInspector inspector = QueueProcessInspector(scans);
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: procReader ?? MissingStatProcReader(),
      processInspector: inspector,
      resolveDirectory: (String path) async => path,
    );
    final RestoreUiController diagnosticController = RestoreUiController(
      fixture,
      activityMonitor: monitor,
    );
    diagnosticController.busy = false;
    final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
    final Project project = await diagnosticController.projects
        .ensureDefinitiveSandbox(lesson);
    diagnosticController.selectedLesson = lesson;
    diagnosticController.selectedProject = project;
    return (diagnosticController, inspector);
  }

  testWidgets('Open remains available for a selected Original', (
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

    expect(find.text('Restore Original & Open in VS Code'), findsNothing);
    expect(find.text('Open in VS Code'), findsOneWidget);
  });

  testWidgets('Linux unknown activity permits an optimistic restore request', (
    WidgetTester tester,
  ) async {
    if (!Platform.isLinux) return;
    final Lesson lesson = RestoreUiController.lesson(fixture);
    controller.selectedLesson = lesson;
    controller.selectedProject = RestoreUiController.definitiveProject(
      Directory(p.join(fixture.path, 'dev', lesson.id)),
    );
    controller.selectedProjectActivity = ProjectActivityState.unknown;

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    final FilledButton restore = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Open in VS Code'),
    );
    expect(restore.onPressed, isNotNull);
    expect(find.byTooltip('Why unavailable?'), findsNothing);
    expect(controller.canRestoreOriginal, isTrue);
  });

  testWidgets(
    'background DIAG-03 stays hidden through startup and project actions',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      final (
        RestoreUiController diagnosticController,
        QueueProcessInspector inspector,
      ) = (await tester.runAsync(
        () => diagnosticHarness(<List<int>>[
          <int>[123],
        ], procReader: DeniedExecutableProcReader()),
      ))!;
      addTearDown(diagnosticController.dispose);
      await tester.runAsync(() => fixture.addLesson('c02_p001_a_other'));
      diagnosticController.initializeForTest = true;
      await tester.runAsync(() => diagnosticController.initialize());
      diagnosticController.initializeForTest = false;

      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(controller: diagnosticController, startupError: null),
        ),
      );
      await tester.pumpAndSettle();

      expect(diagnosticController.activityDiagnostic, isNull);
      expect(inspector.calls, 0);
      expect(find.text('DIAG-03 - unknown'), findsNothing);
      expect(find.byTooltip('Why unavailable?'), findsNothing);
      expect(find.byType(AlertDialog), findsNothing);

      final Lesson selectedLesson = diagnosticController.selectedLesson!;
      final int scansBeforeDiscovery = inspector.calls;
      await tester.runAsync(
        () => diagnosticController.projects.discoverProjects(selectedLesson),
      );
      expect(inspector.calls, scansBeforeDiscovery);

      await tester.runAsync(() => diagnosticController.changeChapter('02'));
      await tester.pumpAndSettle();
      expect(diagnosticController.activityDiagnostic, isNull);
      expect(inspector.calls, 0);
      expect(find.text('DIAG-03 - unknown'), findsNothing);

      await tester.runAsync(() => diagnosticController.changeChapter('01'));
      await tester.pumpAndSettle();
      final Lesson lesson = diagnosticController.availableLessons.first;
      await tester.runAsync(() => diagnosticController.selectLesson(lesson));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => diagnosticController.selectProject(
          diagnosticController.availableProjects.first,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('DIAG-03 - unknown'), findsNothing);

      final Project original = diagnosticController.selectedProject!;
      final Project variant = (await tester.runAsync<Project>(
        () => diagnosticController.projects.createVariant(original, 'saved'),
      ))!;
      await tester.runAsync(() => diagnosticController.selectProject(variant));
      await tester.pumpAndSettle();
      expect(diagnosticController.activityDiagnostic, isNull);
      expect(find.text('DIAG-03 - unknown'), findsNothing);

      await tester.runAsync(() => diagnosticController.selectProject(original));
      await tester.pumpAndSettle();
      expect(diagnosticController.activityDiagnostic, isNull);
      expect(find.text('DIAG-03 - unknown'), findsNothing);

      await tester.runAsync(
        () => diagnosticController.createVariant('new_variant'),
      );
      await tester.pumpAndSettle();
      expect(diagnosticController.activityDiagnostic, isNull);
      expect(
        diagnosticController.selectedProjectActivity,
        ProjectActivityState.unknown,
      );
      expect(find.text('DIAG-03 - unknown'), findsNothing);
      expect(inspector.calls, 0);

      await tester.tap(find.text('Open in VS Code'));
      await tester.pumpAndSettle();
      expect(diagnosticController.launchCalls, 1);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  testWidgets(
    'background inspection exceptions stay internal until requested',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      final ThrowingActivityMonitor monitor = ThrowingActivityMonitor();
      final RestoreUiController failingController = RestoreUiController(
        fixture,
        activityMonitor: monitor,
      );
      addTearDown(failingController.dispose);
      final (Lesson, Project) selection = (await tester.runAsync(() async {
        final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
        final Project project = await failingController.projects
            .ensureDefinitiveSandbox(lesson);
        return (lesson, project);
      }))!;
      failingController.busy = false;
      failingController.selectedLesson = selection.$1;
      failingController.selectedProject = selection.$2;
      failingController.toolStatus = const ToolStatus(
        codePath: '/usr/bin/code',
        compilerPath: '/usr/bin/dmd',
        debuggerPath: '/usr/bin/gdb',
        debuggerReady: true,
        missingExtensions: <String>[],
        platform: ToolPlatform.linux,
      );
      await tester.runAsync(
        () => failingController.selectProject(selection.$2),
      );

      expect(failingController.error, isNull);
      expect(failingController.activityDiagnostic, isNull);
      expect(failingController.activityInspectionFailure, isNull);
      await tester.runAsync(() => failingController.refreshToolsFromUser());
      expect(
        failingController.activityInspectionFailure,
        contains('Permission denied'),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(controller: failingController, startupError: null),
        ),
      );
      expect(
        find.text('Project activity could not be determined.'),
        findsNothing,
      );
      expect(find.byTooltip('Why unavailable?'), findsOneWidget);
      expect(find.textContaining('Inspection detail:'), findsNothing);

      await tester.tap(find.byTooltip('Why unavailable?'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Inspection detail:'), findsOneWidget);
      expect(find.textContaining('Permission denied'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    },
  );

  test('failed fresh restore inspection keeps activity unknown and files unchanged', () async {
    final ThrowingActivityMonitor monitor = ThrowingActivityMonitor();
    final RestoreUiController failingController = RestoreUiController(
      fixture,
      activityMonitor: monitor,
    );
    addTearDown(failingController.dispose);
    final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
    final Project project = await failingController.projects
        .ensureDefinitiveSandbox(lesson);
    await project.sourceFile.writeAsString('learner changes\n');
    final File marker = File(p.join(project.directory.path, 'learner.txt'));
    await marker.writeAsString('preserve me\n');

    failingController.busy = false;
    failingController.selectedLesson = lesson;
    failingController.selectedProject = project;
    failingController.selectedProjectActivity = ProjectActivityState.inactive;
    failingController.toolStatus = const ToolStatus(
      codePath: '/usr/bin/code',
      compilerPath: '/usr/bin/dmd',
      debuggerPath: '/usr/bin/gdb',
      debuggerReady: true,
      missingExtensions: <String>[],
      platform: ToolPlatform.linux,
    );

    await failingController.restoreOriginalAndOpen();

    expect(monitor.calls, 1);
    expect(
      failingController.selectedProjectActivity,
      ProjectActivityState.unknown,
    );
    expect(failingController.canRestoreOriginal, isTrue);
    expect(await project.sourceFile.readAsString(), 'learner changes\n');
    expect(await marker.readAsString(), 'preserve me\n');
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
    await tester.runAsync(
      () =>
          File(p.join(project.directory.path, 'learner.txt'))
              .writeAsString('keep me\n'),
    );
    final Map<String, String> before = (await tester.runAsync(
      () => _snapshot(project.directory),
    ))!;
    controller.selectedLesson = lesson;
    controller.selectedProject = project;
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    controller.toolStatus = const ToolStatus(
      codePath: r'C:\code.cmd',
      compilerPath: r'C:\dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    expect(find.text('Restore despite uncertain activity?'), findsOneWidget);
    expect(
      find.text(
        'PiD cannot verify whether VS Code or the project debugger is closed; activity remains uncertain.\n\n'
        'Changes to the Original lesson files will be discarded. '
        'Unrelated learner-created files and saved projects will be preserved.',
      ),
      findsOneWidget,
    );
    expect(find.text('Restore Anyway & Open'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(await tester.runAsync(() => _snapshot(project.directory)), before);
    expect(controller.restorationCalls, 0);
  });

  testWidgets('confirmation invokes the existing restoration workflow', (
    WidgetTester tester,
  ) async {
    final Lesson lesson = RestoreUiController.lesson(fixture);
    final Project project = RestoreUiController.definitiveProject(
      Directory(p.join(fixture.path, 'dev', lesson.id)),
    );
    controller.selectedLesson = lesson;
    controller.selectedProject = project;
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    controller.skipRestorationForTest = true;

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.tap(find.text('Open in VS Code'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restore Anyway & Open'));
    await tester.pumpAndSettle();

    expect(controller.restorationCalls, 1);
    expect(controller.restoreUnknownAuthorizations, <bool>[true]);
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
    controller.selectedProjectActivity = ProjectActivityState.unknown;
    controller.toolStatus = const ToolStatus(
      codePath: r'C:\code.cmd',
      compilerPath: r'C:\dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );

    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.tap(find.text('Open in VS Code'));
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

  testWidgets(
    'DIAG-03: approved neutral diagnostic is selectable before a restore request',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      final (
        RestoreUiController diagnosticController,
        QueueProcessInspector inspector,
      ) = (await tester.runAsync(
        () => diagnosticHarness(<List<int>>[
          <int>[123],
        ], procReader: DeniedExecutableProcReader()),
      ))!;
      addTearDown(diagnosticController.dispose);
      await diagnosticController.refreshToolsFromUser();

      expect(diagnosticController.activityDiagnostic?.code, 'DIAG-03');
      expect(
        diagnosticController.activityDiagnostic?.classification,
        ProjectActivityState.unknown,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(controller: diagnosticController, startupError: null),
        ),
      );

      const String summary =
          'Some process evidence is inaccessible. PiD cannot establish whether the selected project is active.';
      const String details =
          'Evidence: Linux restricted access to one or more process observations.\n'
          "Reason: The available evidence cannot establish the selected project's activity status.\n"
          'Next action: No action required. Restoration remains unavailable until project inactivity can be verified.';
      expect(
        diagnosticController.selectedProjectActivity,
        ProjectActivityState.unknown,
      );
      expect(find.text('DIAG-03 - unknown'), findsNothing);
      final FilledButton restore = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Open in VS Code'),
      );
      expect(restore.onPressed, isNotNull);
      expect(find.widgetWithText(SelectableText, summary), findsNothing);
      expect(find.text('Expand Details'), findsNothing);
      expect(find.byTooltip('Why unavailable?'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(diagnosticController.restorationCalls, 0);

      await tester.tap(find.byTooltip('Why unavailable?'));
      await tester.pumpAndSettle();
      expect(find.text('DIAG-03 - unknown'), findsOneWidget);
      expect(find.widgetWithText(SelectableText, summary), findsOneWidget);
      expect(find.text('Expand Details'), findsOneWidget);
      await tester.tap(find.text('Expand Details'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(SelectableText, details), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(inspector.calls, 1);
      expect(diagnosticController.restorationCalls, 0);

      await tester.ensureVisible(find.widgetWithText(SelectableText, details));
      await tester.longPress(find.widgetWithText(SelectableText, details));
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      final List<String> copiedText = <String>[];
      final TestDefaultBinaryMessengerBinding binding =
          TestDefaultBinaryMessengerBinding.instance;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            final Map<dynamic, dynamic> arguments =
                call.arguments as Map<dynamic, dynamic>;
            copiedText.add(arguments['text'] as String);
          }
          return null;
        },
      );
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.tap(find.text('Copy'));
      await tester.pumpAndSettle();
      expect(copiedText, hasLength(1));
      expect(copiedText.single, isNotEmpty);
      expect(details, contains(copiedText.single));
      await tester.ensureVisible(find.text('Collapse Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collapse Details'));
      await tester.pumpAndSettle();
      expect(find.text(details), findsNothing);
      expect(diagnosticController.canRestoreOriginal, isTrue);
      expect(diagnosticController.restorationCalls, 0);
    },
  );

  testWidgets(
    'DIAG-13: diagnostic details expand inline and remain selectable',
    (WidgetTester tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      final (
        RestoreUiController diagnosticController,
        QueueProcessInspector inspector,
      ) = (await tester.runAsync(
        () => diagnosticHarness(<List<int>>[<int>[]]),
      ))!;
      addTearDown(diagnosticController.dispose);
      await diagnosticController.refreshToolsFromUser();

      await tester.pumpWidget(
        MaterialApp(
          home: HomePage(controller: diagnosticController, startupError: null),
        ),
      );

      expect(find.text('No project executable was verified.'), findsNothing);
      await tester.tap(find.byTooltip('Why unavailable?'));
      await tester.pumpAndSettle();
      expect(find.text('No project executable was verified.'), findsOneWidget);
      expect(
        find.widgetWithText(
          SelectableText,
          'No project executable was verified.',
        ),
        findsOneWidget,
      );
      expect(find.text('Expand Details'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      final FilledButton restore = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Open in VS Code'),
      );
      expect(restore.onPressed, isNotNull);

      await tester.tap(find.text('Expand Details'));
      await tester.pumpAndSettle();
      const String detail =
          'Evidence: Process scan completed without a verified project executable.\n'
          'Reason: Process evidence cannot establish current workspace status.\n'
          'Next action: Verify the workspace state before restoring.';
      expect(find.widgetWithText(SelectableText, detail), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(inspector.calls, 1);
      expect(diagnosticController.restorationCalls, 0);
      expect(
        diagnosticController.selectedProjectActivity,
        ProjectActivityState.unknown,
      );

      await tester.ensureVisible(find.text('Collapse Details'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Collapse Details'));
      await tester.pumpAndSettle();
      expect(find.text(detail), findsNothing);
      expect(find.text('No project executable was verified.'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(inspector.calls, 1);
      expect(diagnosticController.restorationCalls, 0);
    },
  );

  testWidgets('DIAG-14: newer diagnostic replaces the previous inline details', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    final (
      RestoreUiController diagnosticController,
      QueueProcessInspector inspector,
    ) = (await tester.runAsync(
      () => diagnosticHarness(<List<int>>[
        <int>[],
        <int>[123],
      ]),
    ))!;
    addTearDown(diagnosticController.dispose);
    await diagnosticController.refreshToolsFromUser();

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(controller: diagnosticController, startupError: null),
      ),
    );
    expect(find.text('No project executable was verified.'), findsNothing);
    await tester.tap(find.byTooltip('Why unavailable?'));
    await tester.pumpAndSettle();
    expect(find.text('No project executable was verified.'), findsOneWidget);
    await tester.tap(find.text('Expand Details'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(
        SelectableText,
        'Evidence: Process scan completed without a verified project executable.\n'
        'Reason: Process evidence cannot establish current workspace status.\n'
        'Next action: Verify the workspace state before restoring.',
      ),
      findsOneWidget,
    );

    await diagnosticController.refreshToolsFromUser();
    await tester.pumpAndSettle();

    expect(
      find.text('A process disappeared during inspection.'),
      findsOneWidget,
    );
    expect(find.text('No project executable was verified.'), findsNothing);
    expect(
      find.widgetWithText(
        SelectableText,
        'Evidence: A process changed while its evidence was being read.\n'
        'Reason: The process snapshot was incomplete.\n'
        'Next action: Retry activity inspection.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Collapse Details'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Collapse Details'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(
        SelectableText,
        'Evidence: A process changed while its evidence was being read.\n'
        'Reason: The process snapshot was incomplete.\n'
        'Next action: Retry activity inspection.',
      ),
      findsNothing,
    );
    expect(
      find.text('A process disappeared during inspection.'),
      findsOneWidget,
    );
    await tester.tap(find.text('Expand Details'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(
        SelectableText,
        'Evidence: A process changed while its evidence was being read.\n'
        'Reason: The process snapshot was incomplete.\n'
        'Next action: Retry activity inspection.',
      ),
      findsOneWidget,
    );
    expect(find.byType(AlertDialog), findsNothing);
    expect(inspector.calls, 2);
    expect(diagnosticController.restorationCalls, 0);
    expect(
      diagnosticController.selectedProjectActivity,
      ProjectActivityState.unknown,
    );
  });
}
