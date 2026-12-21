import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/factory_fresh_reset.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';

import 'support/repository_fixture.dart';

class _Activity implements ProjectActivityMonitor {
  ProjectActivityState state = ProjectActivityState.inactive;
  final List<String> inspected = <String>[];

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    inspected.add(project.directory.path);
    return state;
  }
}

class _Fault implements FactoryFreshResetFaultInjector {
  _Fault(this.point, {this.interrupt = false});

  final FactoryFreshResetFaultPoint point;
  final bool interrupt;

  @override
  bool get simulateInterruption => interrupt;

  @override
  void check(FactoryFreshResetFaultPoint current) {
    if (current == point) {
      throw StateError('injected at ${point.name}');
    }
  }
}

void main() {
  late RepositoryFixture fixture;
  late File settingsFile;
  late FileSettingsRepository settings;
  late _Activity activity;
  late ProjectStore projects;
  late CustomLessonStore customLessons;
  late FactoryFreshResetCoordinator coordinator;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    settingsFile = File(p.join(fixture.path, 'config', 'PiD', 'settings.json'));
    settings = FileSettingsRepository(settingsFile);
    activity = _Activity();
    projects = ProjectStore(fixture.path, activityMonitor: activity);
    customLessons = CustomLessonStore(fixture.path);
    coordinator = FactoryFreshResetCoordinator(
      projects: projects,
      customLessons: customLessons,
      settings: settings,
    );
  });

  tearDown(() async {
    await fixture.dispose();
  });

  Future<void> seedDeveloperContent() async {
    final Lesson lesson = await fixture.addLesson(
      'c01_p001_a_factory_fresh',
    );
    final Project original = await projects.ensureDefinitiveSandbox(lesson);
    await original.sourceFile.writeAsString('Original learner edit\n');
    await projects.createVariant(original, 'Saved Work');
    await customLessons.createLesson('My Lesson', 'My Program');
    await settings.saveSelectedChapter('08');
    await settings.savePidTheme(PidTheme.moon);
    await settings.saveShowOriginalEditingReminder(false);
    await settings.saveCustomLessonSort(CustomLessonSort.mostRecent);
    await settings.saveCustomProjectSort(CustomLessonSort.mostRecent);
  }

  test('RESET-07 variants reset while Originals remain', () async {
    await seedDeveloperContent();
    final Lesson lesson = (await LessonRepository(
      fixture.path,
    ).discoverLessons('01')).single;
    final List<Project> before = await projects.discoverProjects(lesson);
    final Project original = before.singleWhere((Project project) => project.isOriginal);
    final String originalText = await original.sourceFile.readAsString();

    await coordinator.reset();

    final List<Project> after = await projects.discoverProjects(lesson);
    expect(after.where((Project project) => project.isOriginal), hasLength(1));
    expect(after.where((Project project) => !project.isOriginal), isEmpty);
    expect(await original.sourceFile.readAsString(), originalText);
  });

  test('RESET-08 My Lessons and projects reset', () async {
    await seedDeveloperContent();

    await coordinator.reset();

    expect(await customLessons.discoverLessons(), isEmpty);
    expect(await customLessons.customDirectory.exists(), isFalse);
  });

  test('legacy direct saved Program Variants reset', () async {
    final Lesson lesson = await fixture.addLesson(
      'c01_p001_a_direct_variant',
    );
    await projects.ensureDefinitiveSandbox(lesson);
    final Directory legacy = Directory(
      p.join(fixture.path, 'dev', 'legacy-variant'),
    );
    await Directory(p.join(legacy.path, 'src')).create(recursive: true);
    await File(p.join(legacy.path, 'src', 'app.d')).writeAsString('legacy\n');
    await File(p.join(legacy.path, ProjectStore.manifestFileName)).writeAsString(
      jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'id': 'legacy-variant',
        'name': 'A Legacy',
        'originLessonId': lesson.id,
        'createdAt': DateTime.utc(2026).toIso8601String(),
        'kind': ProjectKind.saved.name,
        'isOriginal': false,
      }),
    );

    await coordinator.reset();

    expect(await legacy.exists(), isFalse);
  });

  test('RESET-09 Factory Fresh Settings defaults are restored', () async {
    await seedDeveloperContent();

    await coordinator.reset();

    expect(await settings.loadSelectedChapter(), '01');
    expect(await settings.loadCustomLessonSort(), CustomLessonSort.name);
    expect(await settings.loadCustomProjectSort(), CustomLessonSort.name);
  });

  test('RESET-10 warning returns ON and RESET-11 theme returns Sun', () async {
    await seedDeveloperContent();

    await coordinator.reset();

    expect(await settings.loadShowOriginalEditingReminder(), isTrue);
    expect(await settings.loadPidTheme(), PidTheme.sun);
  });

  test('RESET-12 authoritative lesson source remains unchanged', () async {
    final Lesson lesson = await fixture.addLesson(
      'c01_p001_a_factory_fresh',
    );
    final String source = await lesson.sourceFileForAudit();
    final CustomLesson custom = await customLessons.createLesson(
      'My Lesson',
      'Program',
    );
    final File inventory = File(
      p.join(fixture.path, 'dev', '.pid-original-inventory', 'c01.json'),
    );
    await inventory.parent.create(recursive: true);
    await inventory.writeAsString('preserve inventory\n');
    expect(custom.projects, isNotEmpty);

    await coordinator.reset();

    expect(await lesson.sourceFileForAudit(), source);
    expect(await lesson.directory.exists(), isTrue);
    expect(await inventory.readAsString(), 'preserve inventory\n');
  });

  test('RESET-13 unrelated and unrecognized entries are protected by refusal',
      () async {
    await seedDeveloperContent();
    final Directory unrelated = Directory(
      p.join(fixture.path, 'outside-pid'),
    );
    await unrelated.create();
    await File(p.join(unrelated.path, 'keep.txt')).writeAsString('keep');
    final Directory unknown = Directory(
      p.join(fixture.path, 'dev', 'unrecognized'),
    );
    await unknown.create();
    await File(p.join(fixture.path, 'dev', 'unrelated.txt'))
        .writeAsString('preserve');
    final String settingsBefore = await settingsFile.readAsString();

    await expectLater(coordinator.reset(), throwsA(isA<PidException>()));

    expect(await File(p.join(unrelated.path, 'keep.txt')).exists(), isTrue);
    expect(await unknown.exists(), isTrue);
    expect(await projects.variantsDirectory.exists(), isTrue);
    expect(await customLessons.customDirectory.exists(), isTrue);
    expect(await settingsFile.readAsString(), settingsBefore);
  });

  test('RESET-14 symlink and path escapes are rejected', () async {
    await seedDeveloperContent();
    final Directory outside = Directory(p.join(fixture.path, 'outside'));
    await outside.create();
    await File(p.join(outside.path, 'keep.txt')).writeAsString('keep');
    final Link link = Link(
      p.join(
        projects.variantsDirectory.path,
        'c01_p001_a_factory_fresh',
        'escape',
      ),
    );
    try {
      await link.create(outside.path);
    } on FileSystemException {
      markTestSkipped('Filesystem links are unavailable in this environment.');
      return;
    }

    await expectLater(coordinator.reset(), throwsA(isA<PidException>()));

    expect(await File(p.join(outside.path, 'keep.txt')).exists(), isTrue);
    expect(await projects.variantsDirectory.exists(), isTrue);
  });

  test('RESET-15 active or uncertain activity blocks reset', () async {
    await seedDeveloperContent();
    final String settingsBefore = await settingsFile.readAsString();
    for (final ProjectActivityState blocked in <ProjectActivityState>[
      ProjectActivityState.active,
      ProjectActivityState.unknown,
    ]) {
      activity.state = blocked;
      await expectLater(coordinator.reset(), throwsA(isA<PidException>()));
      expect(await projects.variantsDirectory.exists(), isTrue);
      expect(await customLessons.customDirectory.exists(), isTrue);
      expect(await settingsFile.readAsString(), settingsBefore);
    }
  });

  test('RESET-16 failure rolls back and does not report success', () async {
    await seedDeveloperContent();
    final String settingsBefore = await settingsFile.readAsString();
    final FactoryFreshResetCoordinator failing =
        FactoryFreshResetCoordinator(
          projects: projects,
          customLessons: customLessons,
          settings: settings,
          faultInjector: _Fault(FactoryFreshResetFaultPoint.beforeCommit),
        );

    await expectLater(failing.reset(), throwsA(isA<PidException>()));

    expect(await projects.variantsDirectory.exists(), isTrue);
    expect(await customLessons.customDirectory.exists(), isTrue);
    expect(await settingsFile.readAsString(), settingsBefore);
    expect(await coordinator.journal.exists(), isFalse);
  });

  test('RESET-17 interruption is recovered without data loss', () async {
    await seedDeveloperContent();
    final String settingsBefore = await settingsFile.readAsString();
    final FactoryFreshResetCoordinator interrupted =
        FactoryFreshResetCoordinator(
          projects: projects,
          customLessons: customLessons,
          settings: settings,
          faultInjector: _Fault(
            FactoryFreshResetFaultPoint.defaultsWritten,
            interrupt: true,
          ),
        );

    await expectLater(interrupted.reset(), throwsA(isA<PidException>()));
    expect(await coordinator.journal.exists(), isTrue);

    await coordinator.recoverInterruptedReset();

    expect(await projects.variantsDirectory.exists(), isTrue);
    expect(await customLessons.customDirectory.exists(), isTrue);
    expect(await settingsFile.readAsString(), settingsBefore);
    expect(await coordinator.journal.exists(), isFalse);
  });

  test('committed interruption completes cleanup without restoring content',
      () async {
    await seedDeveloperContent();
    final FactoryFreshResetCoordinator interrupted =
        FactoryFreshResetCoordinator(
          projects: projects,
          customLessons: customLessons,
          settings: settings,
          faultInjector: _Fault(
            FactoryFreshResetFaultPoint.committed,
            interrupt: true,
          ),
        );

    await expectLater(interrupted.reset(), throwsA(isA<PidException>()));
    expect(await coordinator.committedJournal.exists(), isTrue);

    await coordinator.recoverInterruptedReset();

    expect(await projects.variantsDirectory.exists(), isFalse);
    expect(await customLessons.customDirectory.exists(), isFalse);
    expect(await settings.loadSelectedChapter(), '01');
    expect(await coordinator.committedJournal.exists(), isFalse);
  });

  test('RESET-18 repeated reset after recovery is safe', () async {
    await seedDeveloperContent();

    await coordinator.reset();
    await coordinator.reset();

    expect(await customLessons.discoverLessons(), isEmpty);
    expect(await projects.variantsDirectory.exists(), isFalse);
    expect(await settings.loadSelectedChapter(), '01');
    expect(await coordinator.journal.exists(), isFalse);
  });

  test('pending variant transaction blocks reset without mutation', () async {
    await seedDeveloperContent();
    final Directory lessonDirectory = Directory(
      p.join(
        projects.variantsDirectory.path,
        'c01_p001_a_factory_fresh',
      ),
    );
    final File state = File(
      p.join(lessonDirectory.path, '.pid-project-sequence.json'),
    );
    final Map<String, Object?> json =
        jsonDecode(await state.readAsString()) as Map<String, Object?>;
    json['pending'] = <String, Object?>{
      'sequence': 2,
      'previousSequence': 1,
      'projectId': 'pending',
      'projectName': 'B Pending',
      'transactionId': 'pending-one',
    };
    await state.writeAsString(jsonEncode(json));

    await expectLater(coordinator.reset(), throwsA(isA<PidException>()));

    expect(await projects.variantsDirectory.exists(), isTrue);
    expect(await settingsFile.exists(), isTrue);
  });
}

extension on Lesson {
  Future<String> sourceFileForAudit() =>
      File(p.join(directory.path, 'src', 'app.d')).readAsString();
}
