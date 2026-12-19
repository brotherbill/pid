import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _ProcessEvidence {
  const _ProcessEvidence({
    required this.pid,
    required this.executable,
    required this.cwd,
    required this.cmdline,
    this.commandName = 'process',
    this.startTime = 42,
    this.state = 'S',
    this.tracerPid = 0,
  });

  final int pid;
  final String executable;
  final String cwd;
  final String cmdline;
  final String commandName;
  final int startTime;
  final String state;
  final int tracerPid;

  String get stat =>
      '$pid ($commandName) $state 1 '
      '${List<String>.filled(17, '1').join(' ')} $startTime';
}

class _ControlledProcessReader implements ProcFilesystemReader {
  _ControlledProcessReader();

  Map<int, _ProcessEvidence> evidence = <int, _ProcessEvidence>{};
  Set<int> inaccessibleStat = <int>{};
  Set<int> inaccessibleExecutable = <int>{};
  Set<int> inaccessibleCwd = <int>{};
  Set<int> inaccessibleCmdline = <int>{};

  _ProcessEvidence _process(int pid) => evidence[pid]!;

  void _rejectIfInaccessible(int pid, Set<int> inaccessible) {
    if (inaccessible.contains(pid)) {
      throw const FileSystemException('Permission denied');
    }
  }

  @override
  Future<String?> readStat(int pid) async {
    _rejectIfInaccessible(pid, inaccessibleStat);
    return evidence.containsKey(pid) ? _process(pid).stat : null;
  }

  @override
  Future<String?> readStatus(int pid) async {
    final _ProcessEvidence process = _process(pid);
    return 'Name:\t${process.commandName}\nTracerPid:\t${process.tracerPid}\n';
  }

  @override
  Future<String?> readExe(int pid) async {
    _rejectIfInaccessible(pid, inaccessibleExecutable);
    return evidence.containsKey(pid) ? _process(pid).executable : null;
  }

  @override
  Future<String?> readCmdline(int pid) async {
    _rejectIfInaccessible(pid, inaccessibleCmdline);
    return evidence.containsKey(pid) ? _process(pid).cmdline : null;
  }

  @override
  Future<String?> readCwd(int pid) async {
    _rejectIfInaccessible(pid, inaccessibleCwd);
    return evidence.containsKey(pid) ? _process(pid).cwd : null;
  }

  @override
  Future<int?> readStartTime(int pid) async =>
      evidence[pid]?.tracerPid == pid ? null : evidence[pid]?.startTime;
}

class _ControlledProcessInspector implements ProcessInspector {
  _ControlledProcessInspector(this.reader);

  final _ControlledProcessReader reader;

  @override
  Future<List<int>> listPids() async {
    final List<int> pids = reader.evidence.keys.toList()..sort();
    return pids;
  }
}

class _ReadyVsCode extends VsCodeIntegration {
  @override
  Future<ToolStatus> inspectTools() async => const ToolStatus(
    codePath: '/usr/bin/code',
    compilerPath: '/usr/bin/dmd',
    debuggerReady: true,
    missingExtensions: <String>[],
    debuggerPath: '/usr/bin/gdb',
    platform: ToolPlatform.linux,
  );
}

class _RestoreFault implements RestoreFaultInjector {
  @override
  void check(RestoreFaultPoint point) {
    if (point == RestoreFaultPoint.staging) {
      throw const FileSystemException('injected staging failure');
    }
  }
}

void main() {
  late RepositoryFixture fixture;
  late Lesson lesson;
  late _ControlledProcessReader reader;
  late LinuxProjectActivityMonitor monitor;
  late ProjectStore store;
  late Project original;

  LinuxProjectActivityMonitor newMonitor() => LinuxProjectActivityMonitor(
    procReader: reader,
    processInspector: _ControlledProcessInspector(reader),
    resolveDirectory: (String path) async => path,
  );

  _ProcessEvidence unrelatedProcess() => const _ProcessEvidence(
    pid: 900,
    executable: '/usr/bin/sleep',
    cwd: '/tmp',
    cmdline: 'sleep\u0000',
    commandName: 'sleep',
  );

  Map<String, String> snapshotSync(Directory directory) {
    final Map<String, String> result = <String, String>{};
    for (final FileSystemEntity entity in directory.listSync(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) {
        result[p.relative(entity.path, from: directory.path)] = entity
            .readAsStringSync();
      }
    }
    return result;
  }

  setUp(() async {
    fixture = await RepositoryFixture.create();
    lesson = await fixture.addLesson('c01_p001_a_restore_red');
    reader = _ControlledProcessReader();
    monitor = newMonitor();
    store = ProjectStore(fixture.path, activityMonitor: monitor);
    original = await store.ensureDefinitiveSandbox(lesson);
  });

  tearDown(() => fixture.dispose());

  test(
    'RESTORE-RED-01 VS Code using Original keeps restoration blocked',
    () async {
      reader.evidence = <int, _ProcessEvidence>{
        100: _ProcessEvidence(
          pid: 100,
          executable: '/usr/share/code/code',
          cwd: original.directory.path,
          cmdline: 'code\u0000${original.directory.path}\u0000',
          commandName: 'code',
        ),
      };
      await original.sourceFile.writeAsString('active learner change\n');
      final Map<String, String> before = snapshotSync(original.directory);

      final ProjectActivityState activity = await store.inspectActivity(
        original,
      );
      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<RestoreException>()),
      );

      expect(activity, isNot(ProjectActivityState.inactive));
      expect(snapshotSync(original.directory), before);
    },
  );

  test(
    'RESTORE-RED-02 debugger using Original keeps restoration blocked',
    () async {
      reader.evidence = <int, _ProcessEvidence>{
        123: _ProcessEvidence(
          pid: 123,
          executable: p.join(original.directory.path, original.name),
          cwd: original.directory.path,
          cmdline: '${original.name}\u0000',
          commandName: original.name,
          state: 't',
          tracerPid: 456,
        ),
        456: const _ProcessEvidence(
          pid: 456,
          executable: '/usr/bin/gdb',
          cwd: '/tmp',
          cmdline: 'gdb\u0000',
          commandName: 'gdb',
          startTime: 87,
        ),
      };
      await original.sourceFile.writeAsString('debugged learner change\n');

      expect(
        await store.inspectActivity(original),
        ProjectActivityState.active,
      );
      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<RestoreException>()),
      );
      expect(
        await original.sourceFile.readAsString(),
        'debugged learner change\n',
      );
    },
  );

  test(
    'RESTORE-RED-03 complete closed-process evidence establishes Inactive',
    () async {
      reader.evidence = <int, _ProcessEvidence>{900: unrelatedProcess()};

      expect(
        await store.inspectActivity(original),
        ProjectActivityState.inactive,
      );
      expect(
        monitor.latestDiagnostic?.classification,
        ProjectActivityState.inactive,
      );
    },
  );

  test('RESTORE-RED-04 incomplete process evidence remains Unknown', () async {
    reader
      ..evidence = <int, _ProcessEvidence>{900: unrelatedProcess()}
      ..inaccessibleExecutable = <int>{900};

    expect(await store.inspectActivity(original), ProjectActivityState.unknown);
    expect(
      monitor.latestDiagnostic?.classification,
      ProjectActivityState.unknown,
    );
  });

  test(
    'RESTORE-RED-05 Active-to-Inactive refresh updates without restart',
    () async {
      final ProjectStore controllerStore = ProjectStore(
        fixture.path,
        activityMonitor: monitor,
      );
      final PidController controller = PidController(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File(p.join(fixture.path, 'settings.json')),
        ),
        projects: controllerStore,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: _ReadyVsCode(),
      )..busy = false;
      addTearDown(controller.dispose);
      controller
        ..selectedLesson = lesson
        ..selectedProject = original
        ..availableProjects = <Project>[original];

      reader.evidence = <int, _ProcessEvidence>{
        123: _ProcessEvidence(
          pid: 123,
          executable: p.join(original.directory.path, original.name),
          cwd: original.directory.path,
          cmdline: '${original.name}\u0000',
          commandName: original.name,
        ),
      };
      await controller.refreshToolsFromUser();
      expect(controller.selectedProjectActivity, ProjectActivityState.active);

      reader.evidence = <int, _ProcessEvidence>{900: unrelatedProcess()};
      await controller.refreshToolsFromUser();

      expect(controller.selectedProjectActivity, ProjectActivityState.inactive);
      expect(controller.canRestoreOriginal, isTrue);
    },
  );

  test(
    'RESTORE-RED-06 failed restore preserves the complete Original',
    () async {
      reader.evidence = <int, _ProcessEvidence>{900: unrelatedProcess()};
      await original.sourceFile.writeAsString('preserve on failure\n');
      await File(p.join(original.directory.path, 'learner-created.txt'))
          .writeAsString('learner data\n');
      final Map<String, String> before = snapshotSync(original.directory);
      store = ProjectStore(
        fixture.path,
        activityMonitor: monitor,
        restoreFaultInjector: _RestoreFault(),
      );

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<RestoreException>()),
      );

      expect(snapshotSync(original.directory), before);
    },
  );

  test(
    'RESTORE-RED-07 successful restore requires verified Inactive',
    () async {
      reader.evidence = <int, _ProcessEvidence>{900: unrelatedProcess()};
      final String canonical = await File(
        p.join(lesson.directory.path, 'src', 'app.d'),
      ).readAsString();
      await original.sourceFile.writeAsString('replace canonical source\n');

      final Project restored = await store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      );

      expect(await restored.sourceFile.readAsString(), canonical);
    },
  );
}
