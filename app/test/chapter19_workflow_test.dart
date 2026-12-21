import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:material_ui/material_ui.dart';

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

class Chapter19ActivityMonitor implements ProjectActivityMonitor {
  ProjectActivityState state = ProjectActivityState.inactive;

  @override
  Future<ProjectActivityState> inspect(Project project) async => state;
}

class Chapter19Settings implements SettingsRepository {
  @override
  Future<String> loadSelectedChapter() async => '19';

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

class Chapter19VsCode extends VsCodeIntegration {
  @override
  Future<ToolStatus> inspectTools() async => const ToolStatus(
    codePath: r'C:\VS Code\code.cmd',
    compilerPath: r'C:\D\dmd.exe',
    debuggerReady: true,
    missingExtensions: <String>[],
  );
}

class Chapter19Controller extends PidController {
  Chapter19Controller({
    required super.lessons,
    required super.settings,
    required super.projects,
    required super.customLessons,
    required super.vsCode,
  });

  @override
  Future<void> initialize() async {}
}

void main() {
  late RepositoryFixture fixture;
  late Lesson reading;
  late Lesson writing;
  late ProjectStore store;
  late Chapter19ActivityMonitor activity;

  const String writingSource =
      'import std.stdio : File, writeln;\n'
      '\n'
      'void main()\n'
      '{\n'
      '    File file = File("student_records.txt", "w");\n'
      '    file.writeln("Name  : ", "Zafer");\n'
      '    file.writeln("Number: ", 123);\n'
      '    file.writeln("Class : ", "1A");\n'
      '    file.close();\n'
      '    writeln("File written successfully!");\n'
      '}\n';

  Future<File> addFile(String path, String contents) async {
    final File file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsString(contents);
    return file;
  }

  Future<Lesson> addChapter19Lesson(
    String id,
    String source, {
    Map<String, String> files = const <String, String>{},
  }) async {
    final Lesson lesson = await fixture.addLesson(id);
    await File(p.join(lesson.directory.path, 'src', 'app.d'))
        .writeAsString(source);
    for (final MapEntry<String, String> entry in files.entries) {
      await addFile(p.join(lesson.directory.path, entry.key), entry.value);
    }
    return lesson;
  }

  setUp(() async {
    fixture = await RepositoryFixture.create();
    writing = await addChapter19Lesson(
      'c19_p086_a_writing_to_a_file',
      writingSource,
    );
    reading = await addChapter19Lesson(
      'c19_p086_b_reading_from_a_file',
      'void main() {}\n',
      files: <String, String>{
        'student_records.txt': 'Name  : Zafer\nNumber: 123\nClass : 1A\n',
        'fixtures/nested/info.txt': 'nested authoritative\n',
        'src/nested/same.txt': 'source same name\n',
        'doc/nested/same.txt': 'doc same name\n',
      },
    );
    activity = Chapter19ActivityMonitor();
    store = ProjectStore(fixture.path, activityMonitor: activity);
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test('R01 initial project copies app.d and root supporting file', () async {
    final Project project = await store.ensureDefinitiveSandbox(reading);

    expect(await project.sourceFile.readAsString(), 'void main() {}\n');
    expect(
      await File(p.join(project.directory.path, 'student_records.txt'))
          .readAsString(),
      allOf(
        contains('Name  : Zafer'),
        contains('Number: 123'),
        contains('Class : 1A'),
      ),
    );
  });

  test('R02 nested support files retain relative paths and contents', () async {
    final Project project = await store.ensureDefinitiveSandbox(reading);

    expect(
      await File(
        p.join(project.directory.path, 'fixtures', 'nested', 'info.txt'),
      ).readAsString(),
      'nested authoritative\n',
    );
  });

  test('R03 Refresh selection preserves existing learner edits', () async {
    final Project original = await store.ensureDefinitiveSandbox(reading);
    await original.sourceFile.writeAsString('learner edit\n');

    final Project refreshed = await store.ensureDefinitiveSandbox(reading);

    expect(refreshed.id, original.id);
    expect(await refreshed.sourceFile.readAsString(), 'learner edit\n');
  });

  test(
    'R04-R06 Restore replaces authoritative paths and removes stale files',
    () async {
      final Project original = await store.ensureDefinitiveSandbox(reading);
      await original.sourceFile.writeAsString('learner app edit\n');
      await File(p.join(original.directory.path, 'student_records.txt'))
          .writeAsString('learner records\n');
      await addFile(
        p.join(original.directory.path, 'notes', 'learner-only.txt'),
        'keep learner\n',
      );
      await addFile(
        p.join(original.directory.path, 'src', 'nested', 'same.txt'),
        'modified source same\n',
      );
      await addFile(
        p.join(original.directory.path, 'doc', 'nested', 'same.txt'),
        'modified doc same\n',
      );

      final Project restored = await store.restoreDefinitiveSandbox(
        reading,
        prepareStagedProject: (_) async {},
      );

      expect(await restored.sourceFile.readAsString(), 'void main() {}\n');
      expect(
        await File(p.join(restored.directory.path, 'student_records.txt'))
            .readAsString(),
        'Name  : Zafer\nNumber: 123\nClass : 1A\n',
      );
      expect(
        await File(p.join(restored.directory.path, 'src', 'nested', 'same.txt'))
            .readAsString(),
        'source same name\n',
      );
      expect(
        await File(p.join(restored.directory.path, 'doc', 'nested', 'same.txt'))
            .readAsString(),
        'doc same name\n',
      );
      expect(
        await File(
          p.join(restored.directory.path, 'notes', 'learner-only.txt'),
        ).exists(),
        isFalse,
      );
    },
  );

  test('R07 inactive definitive project enables Restore Original', () async {
    final Project project = await store.ensureDefinitiveSandbox(reading);
    final PidController controller = Chapter19Controller(
      lessons: LessonRepository(fixture.path),
      settings: Chapter19Settings(),
      projects: store,
      customLessons: CustomLessonStore(fixture.path),
      vsCode: Chapter19VsCode(),
    );
    controller.busy = false;
    controller.selectedLesson = reading;
    controller.selectedProject = project;
    controller.selectedProjectActivity = ProjectActivityState.inactive;
    controller.toolStatus = await controller.vsCode.inspectTools();

    expect(controller.canRestoreOriginal, isTrue);
  });

  testWidgets(
    'R08 displayed project path is selectable and copyable while disabled',
    (WidgetTester tester) async {
      final Project project = (await tester.runAsync(
        () => store.ensureDefinitiveSandbox(reading),
      ))!;
      final PidController controller = Chapter19Controller(
        lessons: LessonRepository(fixture.path),
        settings: Chapter19Settings(),
        projects: store,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: Chapter19VsCode(),
      );
      controller.busy = false;
      controller.selectedLesson = reading;
      controller.selectedProject = project;
      controller.selectedProjectActivity = ProjectActivityState.active;
      controller.toolStatus = const ToolStatus(
        codePath: r'C:\code.cmd',
        compilerPath: r'C:\dmd.exe',
        debuggerReady: true,
        missingExtensions: <String>[],
      );
      await tester.pumpWidget(
        MaterialApp(home: HomePage(controller: controller, startupError: null)),
      );

      expect(
        find.widgetWithText(SelectableText, project.directory.path),
        findsOneWidget,
      );
      final FilledButton restore = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Open in VS Code'),
      );
      expect(restore.onPressed, isNull);
    },
  );

  testWidgets('R09 restore diagnostics are selectable', (
    WidgetTester tester,
  ) async {
    final PidController controller = Chapter19Controller(
      lessons: LessonRepository(fixture.path),
      settings: Chapter19Settings(),
      projects: store,
      customLessons: CustomLessonStore(fixture.path),
      vsCode: Chapter19VsCode(),
    );
    controller.restoreFailure =
        'Restore failed.\nDetails: authoritative file is missing.';
    controller.busy = false;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );

    expect(
      find.widgetWithText(SelectableText, controller.restoreFailure!),
      findsOneWidget,
    );
  });

  test(
    'R10 writing lesson builds from project root and writes expected file',
    () async {
      final String? dmd = await _which('dmd');
      if (dmd == null) {
        markTestSkipped('DMD is unavailable in this environment.');
        return;
      }
      final Project project = await store.ensureDefinitiveSandbox(writing);
      final VsCodeIntegration vscode = VsCodeIntegration(
        platform: ToolPlatform.windows,
      );
      await vscode.generateConfiguration(
        project,
        ToolStatus(
          codePath: r'C:\code.cmd',
          compilerPath: dmd,
          debuggerReady: true,
          missingExtensions: const <String>[],
        ),
      );
      final ProcessResult build = await Process.run(dmd, <String>[
        '-g',
        '-debug',
        '-of=chapter19_test.exe',
        'src/app.d',
      ], workingDirectory: project.directory.path);
      expect(build.exitCode, 0, reason: '${build.stdout}\n${build.stderr}');

      final ProcessResult run = await Process.run(
        p.join(project.directory.path, 'chapter19_test.exe'),
        <String>[],
        workingDirectory: project.directory.path,
      );
      expect(run.exitCode, 0, reason: '${run.stdout}\n${run.stderr}');
      expect(run.stdout.toString(), contains('File written successfully!'));
      expect(
        await File(p.join(project.directory.path, 'student_records.txt'))
            .readAsString(),
        allOf(
          contains('Name  : Zafer'),
          contains('Number: 123'),
          contains('Class : 1A'),
        ),
      );
    },
  );
}

Future<String?> _which(String command) async {
  final ExecutableLocator locator;
  if (Platform.isWindows) {
    locator = WindowsExecutableLocator();
  } else if (Platform.isLinux) {
    locator = LinuxExecutableLocator();
  } else {
    return null;
  }
  return locator.locate(command);
}
