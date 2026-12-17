import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _Settings implements SettingsRepository {
  CustomLessonSort lessonSort = CustomLessonSort.name;
  CustomLessonSort projectSort = CustomLessonSort.name;

  @override
  Future<String> loadSelectedChapter() async => '01';

  @override
  Future<void> saveSelectedChapter(String chapter) async {}

  @override
  Future<CustomLessonSort> loadCustomLessonSort() async => lessonSort;

  @override
  Future<void> saveCustomLessonSort(CustomLessonSort sort) async {
    lessonSort = sort;
  }

  @override
  Future<CustomLessonSort> loadCustomProjectSort() async => projectSort;

  @override
  Future<void> saveCustomProjectSort(CustomLessonSort sort) async {
    projectSort = sort;
  }
}

class _VsCode extends VsCodeIntegration {
  int launches = 0;

  @override
  Future<ToolStatus> inspectTools() async => const ToolStatus(
    codePath: 'code.exe',
    compilerPath: 'dmd.exe',
    debuggerReady: true,
    missingExtensions: <String>[],
  );

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launches++;
  }
}

class _Activity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
}

class _Controller extends PidController {
  _Controller(
    RepositoryFixture fixture,
    SettingsRepository settings,
    CustomLessonStore customLessons,
  ) : super(
        lessons: LessonRepository(fixture.path),
        settings: settings,
        projects: ProjectStore(fixture.path, activityMonitor: _Activity()),
        customLessons: customLessons,
        vsCode: _VsCode(),
      );

  @override
  Future<void> initialize() async {}
}

void main() {
  late RepositoryFixture fixture;
  late _Settings settings;
  late _Controller controller;
  late DateTime now;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    settings = _Settings();
    now = DateTime.utc(2030);
    controller = _Controller(
      fixture,
      settings,
      CustomLessonStore(fixture.path, clock: () => now),
    );
    controller.busy = false;
    controller.toolStatus = const ToolStatus(
      codePath: 'code.exe',
      compilerPath: 'dmd.exe',
      debuggerReady: true,
      missingExtensions: <String>[],
    );
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test(
    'creates, saves, discovers, launches, and deletes custom work',
    () async {
      await controller.createCustomLesson('My Lesson', 'Original');
      expect(controller.selectedCustomLesson?.name, 'My Lesson');
      expect(controller.selectedCustomProject?.name, 'Original');
      expect(
        await File(
          p.join(
            controller.selectedCustomProject!.directory.path,
            '.vscode',
            'tasks.json',
          ),
        ).exists(),
        isTrue,
      );
      expect(
        await File(
          p.join(
            controller.selectedCustomProject!.directory.path,
            '.vscode',
            'launch.json',
          ),
        ).exists(),
        isTrue,
      );

      final Project selected = controller.selectedCustomProject!;
      await controller.launchSelectedProject();
      expect((controller.vsCode as _VsCode).launches, 1);
      expect(
        (await controller.customLessons.discoverLessons()).single.lastOpenedAt,
        now,
      );

      await controller.deleteCustomProject();
      expect(await Directory(selected.directory.path).exists(), isFalse);
      await controller.deleteCustomLesson();
      expect(await controller.customLessons.discoverLessons(), isEmpty);
    },
  );

  test('custom lesson and project sorts persist independently', () async {
    await controller.createCustomLesson('Zulu', 'Beta');
    await controller.createCustomLesson('Alpha', 'Alpha');
    await controller.changeCustomLessonSort(CustomLessonSort.mostRecent);
    await controller.changeCustomProjectSort(CustomLessonSort.mostRecent);

    expect(settings.lessonSort, CustomLessonSort.mostRecent);
    expect(settings.projectSort, CustomLessonSort.mostRecent);
    expect(controller.customLessonSort, CustomLessonSort.mostRecent);
    expect(controller.customProjectSort, CustomLessonSort.mostRecent);
  });

  test(
    'file settings persist both custom sorts without losing chapter',
    () async {
      final FileSettingsRepository repository = FileSettingsRepository(
        File(p.join(fixture.path, 'settings.json')),
      );
      await repository.saveSelectedChapter('08');
      await repository.saveCustomLessonSort(CustomLessonSort.mostRecent);
      await repository.saveCustomProjectSort(CustomLessonSort.mostRecent);

      final FileSettingsRepository reopened = FileSettingsRepository(
        File(p.join(fixture.path, 'settings.json')),
      );
      expect(await reopened.loadSelectedChapter(), '08');
      expect(
        await reopened.loadCustomLessonSort(),
        CustomLessonSort.mostRecent,
      );
      expect(
        await reopened.loadCustomProjectSort(),
        CustomLessonSort.mostRecent,
      );
    },
  );

  test(
    'initialization discovers custom lessons with saved preferences',
    () async {
      final CustomLessonStore store = CustomLessonStore(fixture.path);
      await store.createLesson('My Lesson', 'Program');
      settings.lessonSort = CustomLessonSort.mostRecent;
      settings.projectSort = CustomLessonSort.mostRecent;
      final PidController initialized = PidController(
        lessons: LessonRepository(fixture.path),
        settings: settings,
        projects: ProjectStore(fixture.path, activityMonitor: _Activity()),
        customLessons: store,
        vsCode: _VsCode(),
      );

      await initialized.initialize();

      expect(initialized.customLessonSort, CustomLessonSort.mostRecent);
      expect(initialized.customProjectSort, CustomLessonSort.mostRecent);
      expect(initialized.selectedCustomLesson?.name, 'My Lesson');
      expect(initialized.selectedCustomProject?.name, 'Program');
    },
  );

  testWidgets('My Lessons exposes two panes and confirmed delete actions', (
    WidgetTester tester,
  ) async {
    final CustomLesson lesson = (await tester.runAsync(
      () => controller.customLessons.createLesson('My Lesson', 'Program'),
    ))!;
    controller.availableCustomLessons = <CustomLesson>[lesson];
    controller.selectedCustomLesson = lesson;
    controller.availableCustomProjects = lesson.projects;
    controller.selectedCustomProject = lesson.firstProject;
    controller.changeTab(LessonTab.myLessons);
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(find.text('My Lesson'), findsOneWidget);
    expect(find.text('Program'), findsOneWidget);
    expect(find.text('New Lesson'), findsOneWidget);
    expect(find.text('Delete Lesson'), findsOneWidget);
    expect(find.text('Delete Project'), findsOneWidget);
    expect(find.text('Save Project As...'), findsNothing);

    await tester.tap(find.text('Delete Lesson'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Custom Lesson?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      await tester.runAsync(controller.customLessons.discoverLessons),
      hasLength(1),
    );

    await tester.tap(find.text('Delete Project'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Custom Project?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    final CustomLesson persisted = (await tester.runAsync(
      controller.customLessons.discoverLessons,
    ))!.single;
    expect(persisted.projects, hasLength(1));
  });
}
