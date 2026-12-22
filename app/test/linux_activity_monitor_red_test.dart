import 'dart:convert';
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

class ScriptedProcFilesystemReader implements ProcFilesystemReader {
  ScriptedProcFilesystemReader({
    this.stats = const <int, String?>{},
    this.statuses = const <int, String?>{},
    this.exes = const <int, String?>{},
    this.cmdlines = const <int, String?>{},
    this.cwds = const <int, String?>{},
    this.startTimes = const <int, int?>{},
    this.statResponses = const <int, List<String?>>{},
    this.statusResponses = const <int, List<String?>>{},
    this.exeResponses = const <int, List<String?>>{},
    this.cmdlineResponses = const <int, List<String?>>{},
    this.cwdResponses = const <int, List<String?>>{},
    Map<int, List<int?>> startTimeResponses = const <int, List<int?>>{},
    this.onOperation,
  }) : startTimeResponses = <int, List<int?>>{
         for (final MapEntry<int, List<int?>> entry
             in startTimeResponses.entries)
           entry.key: List<int?>.of(entry.value),
       };

  final Map<int, String?> stats;
  final Map<int, String?> statuses;
  final Map<int, String?> exes;
  final Map<int, String?> cmdlines;
  final Map<int, String?> cwds;
  final Map<int, int?> startTimes;
  final Map<int, List<String?>> statResponses;
  final Map<int, List<String?>> statusResponses;
  final Map<int, List<String?>> exeResponses;
  final Map<int, List<String?>> cmdlineResponses;
  final Map<int, List<String?>> cwdResponses;
  final Map<int, List<int?>> startTimeResponses;
  final void Function(String operation, int occurrence)? onOperation;
  final List<String> operations = <String>[];
  final List<(String, Object?)> observations = <(String, Object?)>[];
  final Map<int, int> _statIndexes = <int, int>{};
  final Map<int, int> _statusIndexes = <int, int>{};
  final Map<int, int> _exeIndexes = <int, int>{};
  final Map<int, int> _cmdlineIndexes = <int, int>{};
  final Map<int, int> _cwdIndexes = <int, int>{};
  final Map<int, int> _startIndexes = <int, int>{};
  final Map<String, int> _operationOccurrences = <String, int>{};

  void _record(String operation, Object? value) {
    operations.add(operation);
    observations.add((operation, value));
    final int occurrence = (_operationOccurrences[operation] ?? 0) + 1;
    _operationOccurrences[operation] = occurrence;
    onOperation?.call(operation, occurrence);
  }

  T _sequentialValue<T>(
    int pid,
    Map<int, List<T>> responses,
    Map<int, int> indexes,
    T fallback,
  ) {
    final List<T>? sequence = responses[pid];
    if (sequence == null || sequence.isEmpty) {
      return fallback;
    }
    final int index = indexes[pid] ?? 0;
    final T value =
        sequence[index < sequence.length ? index : sequence.length - 1];
    indexes[pid] = index + 1;
    return value;
  }

  @override
  Future<String?> readStat(int pid) async {
    final String? value = _sequentialValue<String?>(
      pid,
      statResponses,
      _statIndexes,
      stats[pid],
    );
    _record('stat:$pid', value);
    return value;
  }

  @override
  Future<String?> readStatus(int pid) async {
    final String? value = _sequentialValue<String?>(
      pid,
      statusResponses,
      _statusIndexes,
      statuses[pid],
    );
    _record('status:$pid', value);
    return value;
  }

  @override
  Future<String?> readExe(int pid) async {
    final String? value = _sequentialValue<String?>(
      pid,
      exeResponses,
      _exeIndexes,
      exes[pid],
    );
    _record('exe:$pid', value);
    return value;
  }

  @override
  Future<String?> readCmdline(int pid) async {
    final String? value = _sequentialValue<String?>(
      pid,
      cmdlineResponses,
      _cmdlineIndexes,
      cmdlines[pid],
    );
    _record('cmdline:$pid', value);
    return value;
  }

  @override
  Future<String?> readCwd(int pid) async {
    final String? value = _sequentialValue<String?>(
      pid,
      cwdResponses,
      _cwdIndexes,
      cwds[pid] ?? '/tmp',
    );
    _record('cwd:$pid', value);
    return value;
  }

  @override
  Future<int?> readStartTime(int pid) async {
    final int? value = _sequentialValue<int?>(
      pid,
      startTimeResponses,
      _startIndexes,
      startTimes[pid],
    );
    _record('start:$pid', value);
    return value;
  }
}

class ScriptedProcessInspector implements ProcessInspector {
  ScriptedProcessInspector(this.responses);

  final List<List<int>> responses;
  final List<String> operations = <String>[];
  int _responseIndex = 0;

  @override
  Future<List<int>> listPids() async {
    operations.add('listPids');
    if (responses.isEmpty) {
      return const <int>[];
    }
    final int index = _responseIndex < responses.length
        ? _responseIndex
        : responses.length - 1;
    _responseIndex++;
    return List<int>.of(responses[index]);
  }
}

class ThrowingProcessInspector implements ProcessInspector {
  ThrowingProcessInspector(this.error);

  final Object error;

  @override
  Future<List<int>> listPids() async => throw error;
}

class WindowsActivityRunner implements CommandRunner {
  WindowsActivityRunner({
    this.processJson = '[]',
    this.processExitCode = 0,
    this.statusExitCode = 0,
    this.statusOutput = '',
  });

  final String processJson;
  final int processExitCode;
  final int statusExitCode;
  final String statusOutput;

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    if (executable == 'powershell.exe') {
      return ProcessResult(1, processExitCode, processJson, '');
    }
    return ProcessResult(2, statusExitCode, statusOutput, '');
  }
}

class WindowsCodeLocator implements ExecutableLocator {
  const WindowsCodeLocator({this.path = r'C:\VS Code\code.cmd'});

  final String? path;

  @override
  Future<String?> locate(String command) async => path;
}

class RecordingLinuxVsCode extends VsCodeIntegration {
  RecordingLinuxVsCode() : super(platform: ToolPlatform.linux);

  int configurations = 0;
  int launches = 0;
  Project? launchedProject;

  @override
  Future<void> generateConfiguration(
    Project project,
    ToolStatus tools,
  ) async {
    configurations++;
  }

  @override
  Future<void> launch(Project project, {ToolStatus? tools}) async {
    launches++;
    launchedProject = project;
  }
}

class _RelProcessEvidence {
  const _RelProcessEvidence({
    required this.pid,
    required this.parentPid,
    required this.executable,
    this.commandName = 'worker',
    this.state = 'S',
    this.startTime = 42,
    this.tracerPid = 0,
    this.cmdline,
    this.cwd = '/tmp',
    this.finalParentPid,
    this.finalExecutable,
    this.finalState,
    this.finalStartTime,
    this.finalTracerPid,
    this.finalCmdline,
    this.finalCwd,
  });

  final int pid;
  final int parentPid;
  final String executable;
  final String commandName;
  final String state;
  final int startTime;
  final int tracerPid;
  final String? cmdline;
  final String cwd;
  final int? finalParentPid;
  final String? finalExecutable;
  final String? finalState;
  final int? finalStartTime;
  final int? finalTracerPid;
  final String? finalCmdline;
  final String? finalCwd;

  String get effectiveCmdline => cmdline ?? '$commandName\u0000';

  String get effectiveFinalCmdline => finalCmdline ?? effectiveCmdline;

  String get firstStat =>
      _relStatRecord(pid, commandName, state, parentPid, startTime);

  String get lastStat => _relStatRecord(
    pid,
    commandName,
    finalState ?? state,
    finalParentPid ?? parentPid,
    finalStartTime ?? startTime,
  );

  String get effectiveFinalExecutable => finalExecutable ?? executable;

  String get effectiveFinalCwd => finalCwd ?? cwd;

  String get firstStatus => 'Name:\t$commandName\nTracerPid:\t$tracerPid\n';

  String get lastStatus =>
      'Name:\t$commandName\nTracerPid:\t${finalTracerPid ?? tracerPid}\n';
}

class _RelMonitorHarness {
  const _RelMonitorHarness(this.monitor, this.reader, this.inspector);

  final LinuxProjectActivityMonitor monitor;
  final ScriptedProcFilesystemReader reader;
  final ScriptedProcessInspector inspector;
}

String _relStatRecord(
  int pid,
  String commandName,
  String state,
  int parentPid,
  int startTime,
) {
  final List<String> fields = <String>[
    pid.toString(),
    '($commandName)',
    state,
    parentPid.toString(),
  ];
  while (fields.length < 21) {
    fields.add('1');
  }
  fields.add(startTime.toString());
  return fields.join(' ');
}

void _appendRelPair<T>(Map<int, List<T>> responses, int pid, T first, T last) {
  responses.putIfAbsent(pid, () => <T>[]).addAll(<T>[first, last]);
}

_RelMonitorHarness _relMonitorHarness(
  List<List<_RelProcessEvidence>> scans, {
  void Function(String operation, int occurrence)? onOperation,
  int? screeningConcurrency,
}) {
  final Map<int, List<String?>> statResponses = <int, List<String?>>{};
  final Map<int, List<String?>> statusResponses = <int, List<String?>>{};
  final Map<int, List<String?>> exeResponses = <int, List<String?>>{};
  final Map<int, List<String?>> cmdlineResponses = <int, List<String?>>{};
  final Map<int, List<String?>> cwdResponses = <int, List<String?>>{};
  for (final List<_RelProcessEvidence> scan in scans) {
    for (final _RelProcessEvidence process in scan) {
      _appendRelPair(
        statResponses,
        process.pid,
        process.firstStat,
        process.lastStat,
      );
      if (process.state == 'T' || process.state == 't') {
        _appendRelPair(
          statusResponses,
          process.pid,
          process.firstStatus,
          process.lastStatus,
        );
      }
      _appendRelPair(
        exeResponses,
        process.pid,
        process.executable,
        process.effectiveFinalExecutable,
      );
      _appendRelPair(
        cmdlineResponses,
        process.pid,
        process.effectiveCmdline,
        process.effectiveFinalCmdline,
      );
      _appendRelPair(
        cwdResponses,
        process.pid,
        process.cwd,
        process.effectiveFinalCwd,
      );
    }
  }
  final Map<int, int?> startTimes = <int, int?>{
    for (final List<_RelProcessEvidence> scan in scans)
      for (final _RelProcessEvidence process in scan)
        process.pid: process.finalStartTime ?? process.startTime,
  };
  final ScriptedProcFilesystemReader reader = ScriptedProcFilesystemReader(
    statResponses: statResponses,
    statusResponses: statusResponses,
    startTimes: startTimes,
    exeResponses: exeResponses,
    cmdlineResponses: cmdlineResponses,
    cwdResponses: cwdResponses,
    onOperation: onOperation,
  );
  final ScriptedProcessInspector inspector = ScriptedProcessInspector(
    scans
        .map(
          (List<_RelProcessEvidence> scan) =>
              scan.map((_RelProcessEvidence process) => process.pid).toList(),
        )
        .toList(),
  );
  final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
    procReader: reader,
    processInspector: inspector,
    resolveDirectory: (String path) async => path,
    screeningConcurrency: screeningConcurrency,
  );
  return _RelMonitorHarness(monitor, reader, inspector);
}

void main() {
  late Project project;

  setUp(() {
    project = Project(
      id: 'linux-red',
      name: 'hello_world',
      originLessonId: 'c01_p001_a_hello_world',
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: Directory('/tmp/pid red/世界/hello_world'),
    );
  });

  const LinuxProcStatParser parser = LinuxProcStatParser();

  final Map<String, String> validStatRecords = <String, String>{
    'PROC-01': _statRecord(123, 'code', 'S', 42),
    'PROC-02': _statRecord(123, 'code helper', 'R', 42),
    'PROC-03': _statRecord(123, 'code)(helper', 'D', 42),
    'PROC-04': _statRecord(123, 'code', 'Z', 42),
  };

  for (final String id in <String>[
    'PROC-01',
    'PROC-02',
    'PROC-03',
    'PROC-04',
  ]) {
    test('$id parses valid Linux stat command and state', () {
      final LinuxProcStatRecord? record = parser.parse(validStatRecords[id]!);
      expect(record, isNotNull);
      expect(record!.pid, 123);
      expect(
        record.commandName,
        <String, String>{
          'PROC-01': 'code',
          'PROC-02': 'code helper',
          'PROC-03': 'code)(helper',
          'PROC-04': 'code',
        }[id],
      );
      expect(
        record.state,
        <String, String>{
          'PROC-01': 'S',
          'PROC-02': 'R',
          'PROC-03': 'D',
          'PROC-04': 'Z',
        }[id],
      );
      expect(record.startTimeTicks, 42);
    });
  }

  for (final MapEntry<String, String> entry in <MapEntry<String, String>>[
    const MapEntry<String, String>('PROC-05', ''),
    const MapEntry<String, String>('PROC-06', 'garbage'),
    const MapEntry<String, String>('PROC-07', '123 () S'),
    const MapEntry<String, String>('PROC-08', '123 (code) S 1 2 3'),
    MapEntry<String, String>('PROC-09', _statRecord(123, 'code', '?', 42)),
    const MapEntry<String, String>('PROC-10', '123 (code) S 1 2'),
  ]) {
    test('${entry.key} rejects malformed or truncated stat', () {
      expect(parser.parse(_statRecord(123, 'code', 'S', 42)), isNotNull);
      expect(parser.parse(entry.value, expectedPid: 123), isNull);
    });
  }

  for (final MapEntry<String, String> entry in <MapEntry<String, String>>[
    MapEntry<String, String>(
      'PROC-11',
      _statRecord(123, 'code (with) (parentheses)', 'S', 42),
    ),
    MapEntry<String, String>(
      'PROC-12',
      _statRecord(123, 'code space', 'S', 42),
    ),
  ]) {
    test('${entry.key} parses command names with delimiter characters', () {
      final LinuxProcStatRecord? record = parser.parse(entry.value);
      expect(record, isNotNull);
      expect(record!.pid, 123);
      expect(
        record.commandName,
        entry.key == 'PROC-11' ? 'code (with) (parentheses)' : 'code space',
      );
    });
  }

  test('PROC-13 retains start identity and trailing fields', () {
    final LinuxProcStatRecord? record = parser.parse(
      _statRecord(123, 'code', 'S', 987654),
    );
    expect(record, isNotNull);
    expect(record!.startTimeTicks, 987654);
  });

  test('PROC-14 rejects PID mismatch between proc path and stat', () {
    final String record = _statRecord(124, 'code', 'S', 42);
    expect(parser.parse(record, expectedPid: 124), isNotNull);
    expect(parser.parse(record, expectedPid: 123), isNull);
  });

  group('Linux process-inspection races', () {
    const String cmdline = 'hello_world\u0000--flag\u0000';
    final List<String> initialObservation = <String>[
      'stat:123',
      'exe:123',
      'cmdline:123',
      'cwd:123',
    ];
    final List<String> completeObservation = <String>[
      ...initialObservation,
      'exe:123',
      'cmdline:123',
      'cwd:123',
      'stat:123',
    ];

    String executable() =>
        '${project.directory.path}${Platform.pathSeparator}${project.name}';

    LinuxProjectActivityMonitor monitor(
      ScriptedProcFilesystemReader proc,
      ScriptedProcessInspector inspector,
    ) => LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: inspector,
      resolveDirectory: (String path) async => path,
    );

    ScriptedProcFilesystemReader stableProc({
      Map<int, List<String?>> statResponses = const <int, List<String?>>{},
      Map<int, List<String?>> exeResponses = const <int, List<String?>>{},
      void Function(String, int)? onOperation,
    }) => ScriptedProcFilesystemReader(
      stats: <int, String?>{123: _statRecord(123, project.name, 'S', 42)},
      exes: <int, String?>{123: executable()},
      cmdlines: const <int, String?>{123: cmdline},
      statResponses: statResponses,
      exeResponses: exeResponses,
      onOperation: onOperation,
    );

    test('RACE-01: disappearance before stat', () async {
      bool disappeared = false;
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        stats: const <int, String?>{123: null},
        onOperation: (String operation, int occurrence) {
          if (operation == 'stat:123' && occurrence == 1) {
            disappeared = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.inactive,
      );
      expect(disappeared, isTrue);
      expect(proc.operations, <String>['stat:123']);
    });

    test('RACE-02: disappearance between stat and exe', () async {
      bool disappeared = false;
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, project.name, 'S', 42)},
        exes: const <int, String?>{123: null},
        cmdlines: const <int, String?>{123: cmdline},
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:123' && occurrence == 1) {
            disappeared = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.inactive,
      );
      expect(disappeared, isTrue);
      expect(proc.operations, initialObservation);
    });

    test('RACE-03: disappearance between exe and cmdline', () async {
      bool disappeared = false;
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, project.name, 'S', 42)},
        exes: <int, String?>{123: executable()},
        cmdlines: const <int, String?>{123: null},
        onOperation: (String operation, int occurrence) {
          if (operation == 'cmdline:123' && occurrence == 1) {
            disappeared = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(disappeared, isTrue);
      expect(proc.operations, initialObservation);
    });

    test('RACE-04: disappearance during final identity checks', () async {
      bool disappeared = false;
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: <String?>[_statRecord(123, project.name, 'S', 42), null],
        },
        exes: <int, String?>{123: executable()},
        cmdlines: const <int, String?>{123: cmdline},
        onOperation: (String operation, int occurrence) {
          if (operation == 'stat:123' && occurrence == 2) {
            disappeared = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(disappeared, isTrue);
      expect(proc.operations, completeObservation);
    });

    test('RACE-05: PID reuse after stat', () async {
      bool reused = false;
      final ScriptedProcFilesystemReader proc = stableProc(
        statResponses: <int, List<String?>>{
          123: <String?>[
            _statRecord(123, project.name, 'S', 42),
            _statRecord(123, project.name, 'S', 99),
          ],
        },
        onOperation: (String operation, int occurrence) {
          if (operation == 'stat:123' && occurrence == 1) {
            reused = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(reused, isTrue);
      expect(proc.operations, completeObservation);
    });

    test('RACE-06: PID reuse after exe', () async {
      bool reused = false;
      final ScriptedProcFilesystemReader proc = stableProc(
        statResponses: <int, List<String?>>{
          123: <String?>[
            _statRecord(123, project.name, 'S', 42),
            _statRecord(123, project.name, 'S', 99),
          ],
        },
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:123' && occurrence == 1) {
            reused = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(reused, isTrue);
      expect(proc.operations, completeObservation);
    });

    test('RACE-07: PID reuse after cmdline', () async {
      bool reused = false;
      final ScriptedProcFilesystemReader proc = stableProc(
        statResponses: <int, List<String?>>{
          123: <String?>[
            _statRecord(123, project.name, 'S', 42),
            _statRecord(123, project.name, 'S', 99),
          ],
        },
        onOperation: (String operation, int occurrence) {
          if (operation == 'cmdline:123' && occurrence == 1) {
            reused = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(reused, isTrue);
      expect(proc.operations, completeObservation);
    });

    test('RACE-08: contradictory executable identity', () async {
      bool contradicted = false;
      final ScriptedProcFilesystemReader proc = stableProc(
        exeResponses: <int, List<String?>>{
          123: <String?>[executable(), '/usr/bin/unrelated'],
        },
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:123' && occurrence == 2) {
            contradicted = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(contradicted, isTrue);
      expect(proc.operations, completeObservation);
    });

    test('RACE-09: contradictory start identity', () async {
      bool contradicted = false;
      final ScriptedProcFilesystemReader proc = stableProc(
        statResponses: <int, List<String?>>{
          123: <String?>[
            _statRecord(123, project.name, 'S', 42),
            _statRecord(123, project.name, 'S', 99),
          ],
        },
        onOperation: (String operation, int occurrence) {
          if (operation == 'stat:123' && occurrence == 2) {
            contradicted = true;
          }
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(contradicted, isTrue);
      expect(proc.operations, completeObservation);
    });

    test('RACE-10: unrelated process disappears', () async {
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          456: <String?>[null],
          789: <String?>[
            _statRecord(789, project.name, 'S', 73),
            _statRecord(789, project.name, 'S', 73),
          ],
        },
        exeResponses: <int, List<String?>>{
          789: <String?>[executable(), executable()],
        },
        cmdlineResponses: const <int, List<String?>>{
          789: <String?>[cmdline, cmdline],
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[456, 789],
        ],
      );

      expect(
        await monitor(proc, inspector).inspect(project),
        ProjectActivityState.active,
      );
      expect(proc.operations, <String>[
        'stat:456',
        'stat:789',
        'exe:789',
        'cmdline:789',
        'cwd:789',
        'exe:789',
        'cmdline:789',
        'cwd:789',
        'stat:789',
      ]);
    });

    test('RACE-11: repeated inspection remains stable', () async {
      final ScriptedProcFilesystemReader proc = stableProc();
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
          <int>[123],
        ],
      );
      final LinuxProjectActivityMonitor activity = monitor(proc, inspector);

      expect(await activity.inspect(project), ProjectActivityState.active);
      expect(await activity.inspect(project), ProjectActivityState.active);
      expect(inspector.operations, <String>['listPids', 'listPids']);
      expect(proc.operations, <String>[
        ...completeObservation,
        ...completeObservation,
      ]);
    });

    test('RACE-12: repeated inspection detects a new active process', () async {
      final ScriptedProcFilesystemReader proc = stableProc();
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[],
          <int>[123],
        ],
      );
      final LinuxProjectActivityMonitor activity = monitor(proc, inspector);

      expect(await activity.inspect(project), ProjectActivityState.inactive);
      expect(await activity.inspect(project), ProjectActivityState.active);
      expect(inspector.operations, <String>['listPids', 'listPids']);
      expect(proc.operations, completeObservation);
    });
  });

  Project evidenceProject(String directory) => Project(
    id: 'linux-evidence',
    name: 'hello_world',
    originLessonId: 'c01_p001_a_hello_world',
    createdAt: DateTime.utc(2026),
    kind: ProjectKind.definitive,
    directory: Directory(directory),
  );

  String projectExecutable(Project target) =>
      '${target.directory.path}/${target.name}';

  ScriptedProcFilesystemReader completeEvidence({
    required String executable,
    required String cmdline,
    String cwd = '/tmp',
    int statPid = 123,
    int startTime = 42,
    void Function(String operation, int occurrence)? onOperation,
  }) {
    final String stat = _statRecord(statPid, 'code', 'S', startTime);
    return ScriptedProcFilesystemReader(
      statResponses: <int, List<String?>>{
        123: <String?>[stat, stat],
      },
      exeResponses: <int, List<String?>>{
        123: <String?>[executable, executable],
      },
      cmdlineResponses: <int, List<String?>>{
        123: <String?>[cmdline, cmdline],
      },
      cwdResponses: <int, List<String?>>{
        123: <String?>[cwd, cwd],
      },
      onOperation: onOperation,
    );
  }

  List<(String, Object?)> completeObservations({
    required String executable,
    required String cmdline,
    String cwd = '/tmp',
    int statPid = 123,
    int startTime = 42,
  }) {
    final String stat = _statRecord(statPid, 'code', 'S', startTime);
    return <(String, Object?)>[
      ('stat:123', stat),
      ('exe:123', executable),
      ('cmdline:123', cmdline),
      ('cwd:123', cwd),
      ('exe:123', executable),
      ('cmdline:123', cmdline),
      ('cwd:123', cwd),
      ('stat:123', stat),
    ];
  }

  LinuxProjectActivityMonitor evidenceMonitor(
    ScriptedProcFilesystemReader proc,
    ScriptedProcessInspector inspector,
  ) => LinuxProjectActivityMonitor(
    procReader: proc,
    processInspector: inspector,
    resolveDirectory: (String path) async => path,
  );

  ScriptedProcessInspector evidenceInspector() =>
      ScriptedProcessInspector(<List<int>>[
        <int>[123],
      ]);

  const String ordinaryCmdline =
      'hello_world\u0000--label\u0000value with spaces\u0000世界\u0000';

  test('EVID-01: normalized project executable path matches', () async {
    final Project target = evidenceProject('/tmp/evidence/project');
    final String executable = '${target.directory.path}/./${target.name}';
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: executable,
      cmdline: ordinaryCmdline,
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(target),
      ProjectActivityState.active,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(
      proc.observations,
      completeObservations(executable: executable, cmdline: ordinaryCmdline),
    );
  });

  test(
    'EVID-02: VS Code and historical project arguments are not live activity',
    () async {
      final String cmdline =
          'code\u0000--new-window\u0000${project.directory.path}\u0000';
      const String executable = '/usr/bin/code';
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: executable,
        cmdline: cmdline,
        cwd: project.directory.path,
      );
      final ScriptedProcessInspector inspector = evidenceInspector();

      expect(
        await evidenceMonitor(proc, inspector).inspect(project),
        ProjectActivityState.inactive,
      );
      expect(inspector.operations, <String>['listPids']);
      expect(
        proc.observations,
        completeObservations(
          executable: executable,
          cmdline: cmdline,
          cwd: project.directory.path,
        ),
      );
    },
  );

  test('EVID-03: deleted project executable suffix is recognized', () async {
    final String executable = '${projectExecutable(project)} (deleted)';
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: executable,
      cmdline: ordinaryCmdline,
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(project),
      ProjectActivityState.active,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(
      proc.observations,
      completeObservations(executable: executable, cmdline: ordinaryCmdline),
    );
  });

  test('EVID-04: NUL-separated command-line arguments remain intact', () async {
    final String executable = projectExecutable(project);
    final String cmdline =
        'hello_world\u0000--label\u0000argument with spaces\u0000世界\u0000';
    final ScriptedProcFilesystemReader snapshotProc = completeEvidence(
      executable: executable,
      cmdline: cmdline,
    );
    final LinuxProcessSnapshot snapshot = await LinuxProcProcessInspector(
      snapshotProc,
    ).inspect(123);
    expect(snapshot.arguments, <String>[
      'hello_world',
      '--label',
      'argument with spaces',
      '世界',
    ]);
    expect(
      snapshotProc.observations,
      completeObservations(executable: executable, cmdline: cmdline),
    );

    final ScriptedProcFilesystemReader activityProc = completeEvidence(
      executable: executable,
      cmdline: cmdline,
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(activityProc, inspector).inspect(project),
      ProjectActivityState.active,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(
      activityProc.observations,
      completeObservations(executable: executable, cmdline: cmdline),
    );
  });

  test('EVID-05: missing executable evidence is Unknown', () async {
    final String stat = _statRecord(123, 'code', 'S', 42);
    const String cmdline = 'hello_world\u0000';
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      statResponses: <int, List<String?>>{
        123: <String?>[stat],
      },
      exeResponses: const <int, List<String?>>{
        123: <String?>[null],
      },
      cmdlineResponses: const <int, List<String?>>{
        123: <String?>[cmdline],
      },
      cwdResponses: const <int, List<String?>>{
        123: <String?>['/tmp'],
      },
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(project),
      ProjectActivityState.inactive,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(proc.observations, <(String, Object?)>[
      ('stat:123', stat),
      ('exe:123', null),
      ('cmdline:123', cmdline),
      ('cwd:123', '/tmp'),
    ]);
  });

  test('EVID-06: missing command-line evidence is Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'code', 'S', 42);
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      statResponses: <int, List<String?>>{
        123: <String?>[stat],
      },
      exeResponses: <int, List<String?>>{
        123: <String?>[executable],
      },
      cmdlineResponses: const <int, List<String?>>{
        123: <String?>[null],
      },
      cwdResponses: const <int, List<String?>>{
        123: <String?>['/tmp'],
      },
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(project),
      ProjectActivityState.unknown,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(proc.observations, <(String, Object?)>[
      ('stat:123', stat),
      ('exe:123', executable),
      ('cmdline:123', null),
      ('cwd:123', '/tmp'),
    ]);
  });

  test('EVID-07: Unicode project executable path matches exactly', () async {
    final Project target = evidenceProject('/tmp/世界/hello_world');
    final String executable = projectExecutable(target);
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: executable,
      cmdline: ordinaryCmdline,
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(target),
      ProjectActivityState.active,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(
      proc.observations,
      completeObservations(executable: executable, cmdline: ordinaryCmdline),
    );
  });

  test('EVID-08: project executable path containing spaces matches', () async {
    final Project target = evidenceProject('/tmp/project with spaces');
    final String executable = projectExecutable(target);
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: executable,
      cmdline: ordinaryCmdline,
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(target),
      ProjectActivityState.active,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(
      proc.observations,
      completeObservations(executable: executable, cmdline: ordinaryCmdline),
    );
  });

  test('EVID-09: Linux executable path comparison is case-sensitive', () async {
    final Project target = evidenceProject('/tmp/evidence/project');
    const String executable = '/tmp/evidence/Project/hello_world';
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: executable,
      cmdline: ordinaryCmdline,
    );
    final ScriptedProcessInspector inspector = evidenceInspector();

    expect(
      await evidenceMonitor(proc, inspector).inspect(target),
      ProjectActivityState.inactive,
    );
    expect(inspector.operations, <String>['listPids']);
    expect(
      proc.observations,
      completeObservations(executable: executable, cmdline: ordinaryCmdline),
    );
  });

  test(
    'EVID-10: project executable identity is stable across inspection',
    () async {
      final String executable = projectExecutable(project);
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: executable,
        cmdline: ordinaryCmdline,
        startTime: 987654,
      );
      final ScriptedProcessInspector inspector = evidenceInspector();

      expect(
        await evidenceMonitor(proc, inspector).inspect(project),
        ProjectActivityState.active,
      );
      expect(inspector.operations, <String>['listPids']);
      expect(
        proc.observations,
        completeObservations(
          executable: executable,
          cmdline: ordinaryCmdline,
          startTime: 987654,
        ),
      );
    },
  );

  test(
    'EVID-11: complete unrelated executable evidence establishes Inactive',
    () async {
      const String executable = '/usr/bin/other';
      const String cmdline = 'other\u0000';
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: executable,
        cmdline: cmdline,
      );
      final ScriptedProcessInspector inspector = evidenceInspector();

      expect(
        await evidenceMonitor(proc, inspector).inspect(project),
        ProjectActivityState.inactive,
      );
      expect(inspector.operations, <String>['listPids']);
      expect(
        proc.observations,
        completeObservations(executable: executable, cmdline: cmdline),
      );
    },
  );

  test('EVID-12: VS Code project argument is not execution activity', () async {
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: '/usr/bin/code',
      cmdline: 'code\u0000${project.directory.path}\u0000',
      cwd: project.directory.path,
    );

    expect(
      await evidenceMonitor(proc, evidenceInspector()).inspect(project),
      ProjectActivityState.inactive,
    );
  });

  test('EVID-13: VS Code project cwd is not execution activity', () async {
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: '/usr/bin/code',
      cmdline: 'code\u0000',
      cwd: project.directory.path,
    );

    expect(
      await evidenceMonitor(proc, evidenceInspector()).inspect(project),
      ProjectActivityState.inactive,
    );
  });

  test('EVID-14: parent-directory VS Code argument is unrelated', () async {
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: '/usr/bin/code',
      cmdline:
          'code\u0000${p.posix.dirname(project.directory.path)}\u0000',
      cwd: p.posix.dirname(project.directory.path),
    );

    expect(
      await evidenceMonitor(proc, evidenceInspector()).inspect(project),
      ProjectActivityState.inactive,
    );
  });

  test(
    'EVID-15: unrelated VS Code workspace is inactive',
    () async {
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: '/usr/bin/code',
        cmdline: 'code\u0000/home/bb/dev/repos/unrelated\u0000',
        cwd: '/home/bb/dev/repos/unrelated',
      );

      expect(
        await evidenceMonitor(proc, evidenceInspector()).inspect(project),
        ProjectActivityState.inactive,
      );
    },
  );

  test(
    'EVID-16: command line and cwd do not replace executable identity',
    () async {
      const String executable = '/usr/bin/other';
      final String cmdline =
          'other\u0000--project\u0000${project.directory.path}\u0000';
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: executable,
        cmdline: cmdline,
        cwd: project.directory.path,
      );
      final ScriptedProcessInspector inspector = evidenceInspector();

      expect(
        await evidenceMonitor(proc, inspector).inspect(project),
        ProjectActivityState.inactive,
      );
      expect(inspector.operations, <String>['listPids']);
      expect(
        proc.observations,
        completeObservations(
          executable: executable,
          cmdline: cmdline,
          cwd: project.directory.path,
        ),
      );
    },
  );

  List<(String, Object?)> processObservations({
    int pid = 123,
    String commandName = 'code',
    int startTime = 42,
    int? finalStartTime,
    required String? executable,
    required String? cmdline,
    required String? cwd,
    String? finalExecutable,
    String? finalCmdline,
    String? finalCwd,
    bool finalStatMissing = false,
  }) {
    final String firstStat = _statRecord(pid, commandName, 'S', startTime);
    final String? finalStat = finalStatMissing
        ? null
        : _statRecord(pid, commandName, 'S', finalStartTime ?? startTime);
    return <(String, Object?)>[
      ('stat:$pid', firstStat),
      ('exe:$pid', executable),
      ('cmdline:$pid', cmdline),
      ('cwd:$pid', cwd),
      ('exe:$pid', finalExecutable ?? executable),
      ('cmdline:$pid', finalCmdline ?? cmdline),
      ('cwd:$pid', finalCwd ?? cwd),
      ('stat:$pid', finalStat),
    ];
  }

  List<(String, Object?)> twice(List<(String, Object?)> observations) =>
      <(String, Object?)>[...observations, ...observations];

  Future<Map<String, String>> snapshotFiles(Directory directory) async {
    final Map<String, String> contents = <String, String>{};
    for (final FileSystemEntity entity
        in await directory.list(recursive: true, followLinks: false).toList()) {
      if (entity is File) {
        contents[p.relative(entity.path, from: directory.path)] = await entity
            .readAsString();
      }
    }
    return contents;
  }

  _RelProcessEvidence relProcess({
    required int pid,
    required String executable,
    int parentPid = 1,
    String commandName = 'worker',
    String state = 'S',
    int startTime = 42,
    int tracerPid = 0,
    String? cmdline,
    String cwd = '/tmp',
    int? finalParentPid,
    String? finalExecutable,
    String? finalState,
    int? finalStartTime,
    int? finalTracerPid,
    String? finalCmdline,
    String? finalCwd,
  }) => _RelProcessEvidence(
    pid: pid,
    parentPid: parentPid,
    executable: executable,
    commandName: commandName,
    state: state,
    startTime: startTime,
    tracerPid: tracerPid,
    cmdline: cmdline,
    cwd: cwd,
    finalParentPid: finalParentPid,
    finalExecutable: finalExecutable,
    finalState: finalState,
    finalStartTime: finalStartTime,
    finalTracerPid: finalTracerPid,
    finalCmdline: finalCmdline,
    finalCwd: finalCwd,
  );

  void expectRelProcessesObserved(
    _RelMonitorHarness harness,
    Iterable<_RelProcessEvidence> processes,
  ) {
    for (final _RelProcessEvidence process in processes) {
      expect(
        harness.reader.observations,
        contains(('stat:${process.pid}', process.firstStat)),
      );
      expect(
        harness.reader.observations,
        contains(('stat:${process.pid}', process.lastStat)),
      );
      expect(
        harness.reader.observations,
        contains(('exe:${process.pid}', process.executable)),
      );
      expect(
        harness.reader.observations,
        contains(('exe:${process.pid}', process.effectiveFinalExecutable)),
      );
    }
  }

  void expectRelAncestry(
    _RelMonitorHarness harness,
    _RelProcessEvidence child,
    _RelProcessEvidence parent,
  ) {
    final LinuxProcStatParser parser = LinuxProcStatParser();
    final LinuxProcStatRecord? childStat = parser.parse(
      child.firstStat,
      expectedPid: child.pid,
    );
    final LinuxProcStatRecord? parentStat = parser.parse(
      parent.firstStat,
      expectedPid: parent.pid,
    );
    expect(childStat, isNotNull);
    expect(parentStat, isNotNull);
    expect(childStat!.parentPid, parentStat!.pid);
    expect(childStat.startTimeTicks, child.startTime);
    expect(parentStat.startTimeTicks, parent.startTime);
    expect(
      harness.reader.observations,
      contains(('stat:${child.pid}', child.firstStat)),
    );
    expect(
      harness.reader.observations,
      contains(('stat:${parent.pid}', parent.firstStat)),
    );
  }

  void expectRelDebuggerEvidence(
    _RelMonitorHarness harness,
    _RelProcessEvidence debuggee,
    Iterable<_RelProcessEvidence> tracers,
  ) {
    final LinuxProcStatRecord? debuggeeStat = const LinuxProcStatParser().parse(
      debuggee.firstStat,
      expectedPid: debuggee.pid,
    );
    expect(debuggeeStat, isNotNull);
    expect(debuggeeStat!.startTimeTicks, debuggee.startTime);
    expect(
      harness.reader.observations,
      contains(('status:${debuggee.pid}', debuggee.firstStatus)),
    );
    expect(
      harness.reader.observations,
      contains(('status:${debuggee.pid}', debuggee.lastStatus)),
    );
    for (final _RelProcessEvidence tracer in tracers) {
      final LinuxProcStatRecord? tracerStat = const LinuxProcStatParser().parse(
        tracer.firstStat,
        expectedPid: tracer.pid,
      );
      expect(tracerStat, isNotNull);
      expect(tracerStat!.startTimeTicks, tracer.startTime);
      expect(
        harness.reader.observations,
        contains(('start:${tracer.pid}', tracer.startTime)),
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[tracer]);
    }
  }

  Future<void> expectRestoreBlocked({
    required String id,
    required List<int> pids,
    required ProjectActivityState beforeRestore,
    required ProjectActivityState atRestore,
    required ScriptedProcFilesystemReader Function(Project) readerForProject,
    required List<(String, Object?)> Function(Project) expectedObservations,
  }) async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
      final Project target = await ProjectStore(fixture.path)
          .ensureDefinitiveSandbox(lesson);
      final ScriptedProcFilesystemReader proc = readerForProject(target);
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        <List<int>>[List<int>.of(pids), List<int>.of(pids)],
      );
      final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
        procReader: proc,
        processInspector: inspector,
        resolveDirectory: (String path) async => path,
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: monitor,
      );
      await target.sourceFile.writeAsString('learner source to preserve\n');
      await File(p.join(target.directory.path, 'learner-data.txt'))
          .writeAsString('preserve this too\n');
      final Map<String, String> before = await snapshotFiles(target.directory);

      expect(
        await monitor.inspect(target),
        beforeRestore,
        reason: '$id pre-restore activity',
      );
      final String expectedMessage = atRestore == ProjectActivityState.active
          ? 'The definitive sandbox is active.'
          : 'The definitive sandbox activity is unknown.';
      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(
          isA<RestoreException>()
              .having(
                (RestoreException error) => error.sandboxUnchanged,
                'sandboxUnchanged',
                isTrue,
              )
              .having(
                (RestoreException error) => error.message,
                'message',
                expectedMessage,
              ),
        ),
      );

      expect(
        await snapshotFiles(target.directory),
        before,
        reason: '$id rejected restore must preserve every project file',
      );
      expect(inspector.operations, <String>['listPids', 'listPids']);
      expect(proc.observations, expectedObservations(target));
    } finally {
      await fixture.dispose();
    }
  }

  test('SAFE-01: verified project executable prohibits restoration', () async {
    await expectRestoreBlocked(
      id: 'SAFE-01',
      pids: const <int>[123],
      beforeRestore: ProjectActivityState.active,
      atRestore: ProjectActivityState.active,
      readerForProject: (Project target) => completeEvidence(
        executable: projectExecutable(target),
        cmdline: '${target.name}\u0000',
      ),
      expectedObservations: (Project target) {
        final List<(String, Object?)> scan = completeObservations(
          executable: projectExecutable(target),
          cmdline: '${target.name}\u0000',
        );
        return twice(scan);
      },
    );
  });

  test('SAFE-02: deleted project executable prohibits restoration', () async {
    await expectRestoreBlocked(
      id: 'SAFE-02',
      pids: const <int>[123],
      beforeRestore: ProjectActivityState.active,
      atRestore: ProjectActivityState.active,
      readerForProject: (Project target) => completeEvidence(
        executable: '${projectExecutable(target)} (deleted)',
        cmdline: '${target.name}\u0000',
      ),
      expectedObservations: (Project target) {
        final List<(String, Object?)> scan = completeObservations(
          executable: '${projectExecutable(target)} (deleted)',
          cmdline: '${target.name}\u0000',
        );
        return twice(scan);
      },
    );
  });

  test('SAFE-03: disappearance without Original relevance is Inactive', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(stats: const <int, String?>{123: null}),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
  });

  test('SAFE-04: unrelated missing executable evidence is Inactive', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, 'code', 'S', 42)},
        exes: const <int, String?>{123: null},
        cmdlines: const <int, String?>{123: 'unrelated\u0000'},
        cwds: const <int, String?>{123: '/tmp'},
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
  });

  test('SAFE-05: missing command line evidence fails closed', () async {
    await expectRestoreBlocked(
      id: 'SAFE-05',
      pids: const <int>[123],
      beforeRestore: ProjectActivityState.unknown,
      atRestore: ProjectActivityState.unknown,
      readerForProject: (Project target) => ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, 'code', 'S', 42)},
        exes: <int, String?>{123: projectExecutable(target)},
        cmdlines: const <int, String?>{123: null},
        cwds: const <int, String?>{123: '/tmp'},
      ),
      expectedObservations: (Project target) => twice(<(String, Object?)>[
        ('stat:123', _statRecord(123, 'code', 'S', 42)),
        ('exe:123', projectExecutable(target)),
        ('cmdline:123', null),
        ('cwd:123', '/tmp'),
      ]),
    );
  });

  test('SAFE-06: complete unrelated process evidence is Inactive', () async {
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: '/usr/bin/code',
      cmdline: 'code\u0000/home/bb/dev/repos/unrelated\u0000',
      cwd: '/home/bb/dev/repos/unrelated',
    );

    expect(
      await evidenceMonitor(proc, evidenceInspector()).inspect(project),
      ProjectActivityState.inactive,
    );
  });

  test('SAFE-07: empty completed process scan is Inactive', () async {
    final ScriptedProcessInspector inspector = ScriptedProcessInspector(
      const <List<int>>[<int>[]],
    );

    expect(
      await evidenceMonitor(ScriptedProcFilesystemReader(), inspector)
          .inspect(project),
      ProjectActivityState.inactive,
    );
  });

  test('PERF-01: screening avoids full inspection of unrelated PIDs', () async {
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      stats: <int, String?>{
        1: _statRecord(1, 'unrelated', 'S', 1),
        123: _statRecord(123, 'original', 'S', 42),
      },
      exes: <int, String?>{
        1: '/usr/bin/unrelated',
        123: projectExecutable(project),
      },
      cmdlines: <int, String?>{
        123: '${project.name}\u0000',
      },
      cwds: const <int, String?>{
        123: '/tmp',
      },
    );
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[1, 123]],
      ),
      resolveDirectory: (String path) async => path,
      screeningConcurrency: 8,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(
      proc.operations.where((String operation) => operation.endsWith(':1')),
      <String>['stat:1', 'exe:1'],
    );
    expect(
      proc.operations.where(
        (String operation) => operation.endsWith(':123'),
      ),
      <String>[
        'stat:123',
        'exe:123',
        'cmdline:123',
        'cwd:123',
        'exe:123',
        'cmdline:123',
        'cwd:123',
        'stat:123',
      ],
    );
  });

  test('PERF-02: screening ignores inaccessible unrelated PIDs', () async {
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      stats: <int, String?>{
        1: _statRecord(1, 'unrelated', 'S', 1),
      },
      onOperation: (String operation, int occurrence) {
        if (operation == 'exe:1') {
          throw const FileSystemException('Permission denied');
        }
      },
    );
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[1]],
      ),
      resolveDirectory: (String path) async => path,
      screeningConcurrency: 8,
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
    expect(proc.operations, <String>['stat:1', 'exe:1']);
  });

  test(
    'inaccessible first-seen project evidence cannot prove inactivity',
    () async {
      final RepositoryFixture fixture = await RepositoryFixture.create();
      try {
        final Lesson lesson = await fixture.addLesson(
          'c01_p001_a_inaccessible_evidence',
        );
        final Project target = await ProjectStore(
          fixture.path,
        ).ensureDefinitiveSandbox(lesson);
        final Map<String, String> before = await snapshotFiles(
          target.directory,
        );

        final LinuxProjectActivityMonitor absent =
            LinuxProjectActivityMonitor(
              procReader: ScriptedProcFilesystemReader(),
              processInspector: ScriptedProcessInspector(
                const <List<int>>[<int>[]],
              ),
              resolveDirectory: (String path) async => path,
              screeningConcurrency: 8,
            );
        expect(
          await absent.inspect(target),
          ProjectActivityState.inactive,
        );

        final LinuxProjectActivityMonitor active =
            LinuxProjectActivityMonitor(
              procReader: completeEvidence(
                executable: projectExecutable(target),
                cmdline: '${target.name}\u0000',
              ),
              processInspector: ScriptedProcessInspector(
                const <List<int>>[<int>[123]],
              ),
              resolveDirectory: (String path) async => path,
              screeningConcurrency: 8,
            );
        expect(await active.inspect(target), ProjectActivityState.active);

        final ScriptedProcFilesystemReader inaccessible =
            ScriptedProcFilesystemReader(
              stats: <int, String?>{
                123: _statRecord(123, target.name, 'S', 42),
              },
              onOperation: (String operation, int occurrence) {
                if (operation == 'exe:123') {
                  throw const FileSystemException('Permission denied');
                }
              },
            );
        final LinuxProjectActivityMonitor unknown =
            LinuxProjectActivityMonitor(
              procReader: inaccessible,
              processInspector: ScriptedProcessInspector(
                const <List<int>>[<int>[123]],
              ),
              resolveDirectory: (String path) async => path,
              screeningConcurrency: 8,
            );

        expect(
          await unknown.inspect(target),
          ProjectActivityState.unknown,
        );
        expect(
          inaccessible.operations,
          <String>['stat:123', 'exe:123', 'exe:123'],
        );
        expect(await snapshotFiles(target.directory), before);
      } finally {
        await fixture.dispose();
      }
    },
  );

  test('PERF-03: optimized second check prevents publication', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson(
        'c01_p001_a_optimized_second_check',
      );
      final Project target = await ProjectStore(
        fixture.path,
      ).ensureDefinitiveSandbox(lesson);
      final String stat = _statRecord(123, 'worker', 'S', 42);
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: <String?>[stat, stat, stat],
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[
            '/usr/bin/unrelated',
            projectExecutable(target),
            projectExecutable(target),
          ],
        },
        cmdlineResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '${target.name}\u0000'),
        },
        cwdResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '/tmp'),
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: LinuxProjectActivityMonitor(
          procReader: proc,
          processInspector: inspector,
          resolveDirectory: (String path) async => path,
          screeningConcurrency: 8,
        ),
      );
      await target.sourceFile.writeAsString('preserve between checks\n');

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(
          isA<RestoreException>().having(
            (RestoreException error) => error.sandboxUnchanged,
            'sandboxUnchanged',
            isTrue,
          ),
        ),
      );

      expect(
        await target.sourceFile.readAsString(),
        'preserve between checks\n',
      );
      expect(inspector.operations, <String>['listPids', 'listPids']);
    } finally {
      await fixture.dispose();
    }
  });

  test('PERF-04: optimized retained PID becoming unreadable is Unknown', () async {
    final _RelProcessEvidence root = relProcess(
      pid: 101,
      executable: projectExecutable(project),
    );
    final _RelProcessEvidence childBefore = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelProcessEvidence childAfter = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[root, childBefore],
        <_RelProcessEvidence>[childAfter],
      ],
      onOperation: (String operation, int occurrence) {
        if (operation == 'exe:202' && occurrence >= 3) {
          throw const FileSystemException('Permission denied');
        }
      },
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('PERF-05: optimized retained PID reuse is Unknown', () async {
    final String executable = projectExecutable(project);
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      statResponses: <int, List<String?>>{
        123: <String?>[
          _statRecord(123, 'original', 'S', 42),
          _statRecord(123, 'original', 'S', 42),
          _statRecord(123, 'other', 'S', 99),
          _statRecord(123, 'other', 'S', 99),
        ],
      },
      exeResponses: <int, List<String?>>{
        123: <String?>[
          executable,
          executable,
          '/usr/bin/unrelated',
          '/usr/bin/unrelated',
        ],
      },
      cmdlineResponses: <int, List<String?>>{
        123: <String?>[
          '${project.name}\u0000',
          '${project.name}\u0000',
          'unrelated\u0000',
          'unrelated\u0000',
        ],
      },
      cwdResponses: <int, List<String?>>{
        123: <String?>['/tmp', '/tmp', '/tmp', '/tmp'],
      },
    );
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
      screeningConcurrency: 8,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('PERF-06: optimized debugger failure is Unknown', () async {
    final _RelProcessEvidence root = relProcess(
      pid: 101,
      executable: projectExecutable(project),
    );
    final _RelProcessEvidence childBefore = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelProcessEvidence childAfter = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      state: 't',
      startTime: 73,
      tracerPid: 456,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[root, childBefore],
        <_RelProcessEvidence>[childAfter],
      ],
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.unknown);
    expect(harness.monitor.latestDiagnostic?.code, 'DIAG-02');
  });

  test('PERF-07: optimized valid debugger remains Active', () async {
    final _RelProcessEvidence stopped = relProcess(
      pid: 123,
      executable: projectExecutable(project),
      state: 't',
      tracerPid: 200,
    );
    final _RelProcessEvidence debugger = relProcess(
      pid: 200,
      executable: '/usr/bin/gdb',
      commandName: 'gdb',
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[stopped, debugger],
      ],
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
  });

  test('PERF-08: optimized parent away-and-back is Unknown', () async {
    final _RelProcessEvidence root = relProcess(
      pid: 101,
      executable: projectExecutable(project),
    );
    final _RelProcessEvidence childBefore = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelProcessEvidence childAfter = relProcess(
      pid: 202,
      parentPid: 101,
      finalParentPid: 999,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[root, childBefore],
        <_RelProcessEvidence>[childAfter],
      ],
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('PERF-09: optimized retained root executable change is Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'original', 'S', 42);
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: List<String?>.filled(4, stat),
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[
            executable,
            executable,
            '/usr/bin/unrelated',
            '/usr/bin/unrelated',
          ],
        },
        cmdlineResponses: <int, List<String?>>{
          123: <String?>[
            '${project.name}\u0000',
            '${project.name}\u0000',
            'unrelated\u0000',
            'unrelated\u0000',
          ],
        },
        cwdResponses: <int, List<String?>>{
          123: List<String?>.filled(4, '/tmp'),
        },
      ),
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
      screeningConcurrency: 8,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('PERF-10: optimized self-tracer is Unknown', () async {
    final _RelProcessEvidence root = relProcess(
      pid: 101,
      executable: projectExecutable(project),
    );
    final _RelProcessEvidence childBefore = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelProcessEvidence childAfter = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      state: 't',
      startTime: 73,
      tracerPid: 202,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[root, childBefore],
        <_RelProcessEvidence>[childAfter],
      ],
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('PERF-11: optimized valid tracer remains Active', () async {
    final _RelProcessEvidence stopped = relProcess(
      pid: 123,
      executable: projectExecutable(project),
      state: 't',
      tracerPid: 200,
    );
    final _RelProcessEvidence debugger = relProcess(
      pid: 200,
      executable: '/usr/bin/gdb',
      commandName: 'gdb',
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[stopped, debugger],
      ],
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
  });

  test('SAFE-07A: inaccessible unrelated PIDs do not prevent Inactive', () async {
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      stats: <int, String?>{
        1: _statRecord(1, 'systemd', 'S', 1),
        123: _statRecord(123, 'code', 'S', 42),
      },
      exes: <int, String?>{1: null, 123: '/usr/bin/code'},
      cmdlines: const <int, String?>{
        1: 'systemd\u0000',
        123: 'code\u0000',
      },
      cwds: const <int, String?>{1: null, 123: '/tmp'},
      onOperation: (String operation, int occurrence) {
        if (operation == 'exe:1') {
          throw const FileSystemException('Permission denied');
        }
      },
    );
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[1, 123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
  });

  test('SAFE-07B: Original Active overrides an unreadable PID', () async {
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      stats: <int, String?>{
        1: _statRecord(1, 'systemd', 'S', 1),
        123: _statRecord(123, 'original', 'S', 42),
      },
      exes: <int, String?>{
        1: null,
        123: projectExecutable(project),
      },
      cmdlines: <int, String?>{
        1: 'systemd\u0000',
        123: '${project.name}\u0000',
      },
      cwds: const <int, String?>{1: null, 123: '/tmp'},
      onOperation: (String operation, int occurrence) {
        if (operation == 'exe:1') {
          throw const FileSystemException('Permission denied');
        }
      },
    );
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[1, 123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
  });

  test('SAFE-07C: previously verified Original becoming unreadable is Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'code', 'S', 42);
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      statResponses: <int, List<String?>>{
        123: List<String?>.filled(3, stat),
      },
      exeResponses: <int, List<String?>>{
        123: <String?>[executable, executable, null],
      },
      cmdlineResponses: <int, List<String?>>{
        123: List<String?>.filled(3, '${project.name}\u0000'),
      },
      cwdResponses: <int, List<String?>>{
        123: List<String?>.filled(3, '/tmp'),
      },
    );
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: proc,
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('SAFE-07D: retained Original changing executable is Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'original', 'S', 42);
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: List<String?>.filled(4, stat),
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[
            executable,
            executable,
            '/usr/bin/unrelated',
            '/usr/bin/unrelated',
          ],
        },
        cmdlineResponses: <int, List<String?>>{
          123: <String?>[
            '${project.name}\u0000',
            '${project.name}\u0000',
            'unrelated\u0000',
            'unrelated\u0000',
          ],
        },
        cwdResponses: <int, List<String?>>{
          123: List<String?>.filled(4, '/tmp'),
        },
      ),
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
  });

  test('SAFE-07E: exact Original cmdline permission failure is Unknown', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, 'original', 'S', 42)},
        exes: <int, String?>{123: projectExecutable(project)},
        cmdlines: const <int, String?>{123: null},
        cwds: const <int, String?>{123: '/tmp'},
        onOperation: (String operation, int occurrence) {
          if (operation == 'cmdline:123') {
            throw const FileSystemException('Permission denied');
          }
        },
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expect(monitor.latestDiagnostic?.code, 'DIAG-03');
  });

  test('SAFE-07F: exact Original cwd permission failure is Unknown', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, 'original', 'S', 42)},
        exes: <int, String?>{123: projectExecutable(project)},
        cmdlines: <int, String?>{123: '${project.name}\u0000'},
        onOperation: (String operation, int occurrence) {
          if (operation == 'cwd:123') {
            throw const FileSystemException('Permission denied');
          }
        },
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expect(monitor.latestDiagnostic?.code, 'DIAG-03');
  });

  test('SAFE-07G: exact Original final identity failure is Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'original', 'S', 42);
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: <String?>[stat],
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[executable, executable],
        },
        cmdlineResponses: <int, List<String?>>{
          123: <String?>['${project.name}\u0000'],
        },
        cwdResponses: <int, List<String?>>{
          123: <String?>['/tmp'],
        },
        onOperation: (String operation, int occurrence) {
          if (operation == 'cmdline:123' && occurrence == 2) {
            throw const FileSystemException('Permission denied');
          }
        },
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expect(monitor.latestDiagnostic?.code, 'DIAG-03');
  });

  test('SAFE-08: malformed unrelated process stat is Inactive', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(
        stats: const <int, String?>{123: 'malformed stat'},
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
  });

  test(
    'SAFE-09: verified project process overrides unrelated disappearance',
    () async {
      await expectRestoreBlocked(
        id: 'SAFE-09',
        pids: const <int>[456, 123],
        beforeRestore: ProjectActivityState.active,
        atRestore: ProjectActivityState.active,
        readerForProject: (Project target) => ScriptedProcFilesystemReader(
          statResponses: <int, List<String?>>{
            456: <String?>[null],
            123: <String?>[
              _statRecord(123, 'code', 'S', 42),
              _statRecord(123, 'code', 'S', 42),
            ],
          },
          exeResponses: <int, List<String?>>{
            123: <String?>[
              projectExecutable(target),
              projectExecutable(target),
            ],
          },
          cmdlineResponses: <int, List<String?>>{
            123: <String?>['${target.name}\u0000', '${target.name}\u0000'],
          },
          cwdResponses: const <int, List<String?>>{
            123: <String?>['/tmp', '/tmp'],
          },
        ),
        expectedObservations: (Project target) => twice(<(String, Object?)>[
          ('stat:456', null),
          ...completeObservations(
            executable: projectExecutable(target),
            cmdline: '${target.name}\u0000',
          ),
        ]),
      );
    },
  );

  test(
    'SAFE-10: process disappearance during identity check fails closed',
    () async {
      await expectRestoreBlocked(
        id: 'SAFE-10',
        pids: const <int>[123],
        beforeRestore: ProjectActivityState.unknown,
        atRestore: ProjectActivityState.unknown,
        readerForProject: (Project target) => ScriptedProcFilesystemReader(
          statResponses: <int, List<String?>>{
            123: <String?>[_statRecord(123, 'code', 'S', 42), null],
          },
          exeResponses: <int, List<String?>>{
            123: <String?>[
              projectExecutable(target),
              projectExecutable(target),
            ],
          },
          cmdlineResponses: <int, List<String?>>{
            123: <String?>['${target.name}\u0000', '${target.name}\u0000'],
          },
          cwdResponses: const <int, List<String?>>{
            123: <String?>['/tmp', '/tmp'],
          },
        ),
        expectedObservations: (Project target) => <(String, Object?)>[
          ...processObservations(
            executable: projectExecutable(target),
            cmdline: '${target.name}\u0000',
            cwd: '/tmp',
            finalStatMissing: true,
          ),
          ('stat:123', null),
        ],
      );
    },
  );

  test('SAFE-11: matching executable prohibits restore despite unrelated arguments', () async {
    await expectRestoreBlocked(
      id: 'SAFE-11',
      pids: const <int>[123],
      beforeRestore: ProjectActivityState.active,
      atRestore: ProjectActivityState.active,
      readerForProject: (Project target) => completeEvidence(
        executable: projectExecutable(target),
        cmdline: 'other\u0000--unrelated\u0000',
        cwd: '/tmp/unrelated',
      ),
      expectedObservations: (Project target) => twice(
        completeObservations(
          executable: projectExecutable(target),
          cmdline: 'other\u0000--unrelated\u0000',
          cwd: '/tmp/unrelated',
        ),
      ),
    );
  });

  test('SAFE-12: PID reuse cannot authorize restoration', () async {
    await expectRestoreBlocked(
      id: 'SAFE-12',
      pids: const <int>[123],
      beforeRestore: ProjectActivityState.unknown,
      atRestore: ProjectActivityState.unknown,
      readerForProject: (Project target) => ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: <String?>[
            _statRecord(123, 'code', 'S', 42),
            _statRecord(123, 'code', 'S', 99),
            _statRecord(123, 'code', 'S', 99),
            _statRecord(123, 'code', 'S', 99),
          ],
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[
            projectExecutable(target),
            projectExecutable(target),
            '/usr/bin/other',
            '/usr/bin/other',
          ],
        },
        cmdlineResponses: <int, List<String?>>{
          123: List<String?>.filled(4, '${target.name}\u0000'),
        },
        cwdResponses: const <int, List<String?>>{
          123: <String?>['/tmp', '/tmp', '/tmp', '/tmp'],
        },
      ),
      expectedObservations: (Project target) => <(String, Object?)>[
        ...processObservations(
          executable: projectExecutable(target),
          cmdline: '${target.name}\u0000',
          cwd: '/tmp',
          finalStartTime: 99,
        ),
        ...processObservations(
          startTime: 99,
          executable: '/usr/bin/other',
          cmdline: '${target.name}\u0000',
          cwd: '/tmp',
        ),
      ],
    );
  });

  test('SAFE-13: complete unrelated evidence permits a refresh', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson(
        'c01_p001_a_inactive_refresh',
      );
      final Project target = await ProjectStore(
        fixture.path,
      ).ensureDefinitiveSandbox(lesson);
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: '/usr/bin/code',
        cmdline: 'code\u0000/home/bb/dev/repos/unrelated\u0000',
        cwd: '/home/bb/dev/repos/unrelated',
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: LinuxProjectActivityMonitor(
          procReader: proc,
          processInspector: inspector,
          resolveDirectory: (String path) async => path,
        ),
      );
      await target.sourceFile.writeAsString('replace during refresh\n');

      final Project restored = await store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      );

      expect(
        await restored.sourceFile.readAsString(),
        await File(p.join(lesson.directory.path, 'src', 'app.d')).readAsString(),
      );
      expect(inspector.operations, <String>['listPids', 'listPids']);
    } finally {
      await fixture.dispose();
    }
  });

  test('SAFE-13A: controller refreshes and launches after Inactive', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson(
        'c01_p001_a_controller_inactive',
      );
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: '/usr/bin/code',
        cmdline: 'code\u0000/home/bb/dev/repos/unrelated\u0000',
        cwd: '/home/bb/dev/repos/unrelated',
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: LinuxProjectActivityMonitor(
          procReader: proc,
          processInspector: ScriptedProcessInspector(
            const <List<int>>[<int>[123], <int>[123]],
          ),
          resolveDirectory: (String path) async => path,
        ),
      );
      final Project target = await store.ensureDefinitiveSandbox(lesson);
      final RecordingLinuxVsCode vsCode = RecordingLinuxVsCode();
      final PidController controller = PidController(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File(p.join(fixture.path, 'settings.json')),
        ),
        projects: store,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: vsCode,
      );
      addTearDown(controller.dispose);
      controller
        ..busy = false
        ..selectedLesson = lesson
        ..selectedProject = target
        ..availableProjects = <Project>[target]
        ..selectedProjectActivity = ProjectActivityState.inactive
        ..toolStatus = const ToolStatus(
          codePath: '/usr/bin/code',
          compilerPath: '/usr/bin/dmd',
          debuggerPath: '/usr/bin/gdb',
          debuggerReady: true,
          missingExtensions: <String>[],
          platform: ToolPlatform.linux,
        );
      await target.sourceFile.writeAsString('stale learner edit\n');

      await controller.launchSelectedProject();

      expect(vsCode.configurations, 1);
      expect(vsCode.launches, 1);
      expect(vsCode.launchedProject?.id, target.id);
      expect(
        await target.sourceFile.readAsString(),
        await File(p.join(lesson.directory.path, 'src', 'app.d')).readAsString(),
      );
    } finally {
      await fixture.dispose();
    }
  });

  test('SAFE-13B: controller does not mutate or launch for Unknown', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson(
        'c01_p001_a_controller_unknown',
      );
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: '/usr/bin/code',
        cmdline: 'code\u0000',
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:123') {
            throw const FileSystemException('Permission denied');
          }
        },
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: LinuxProjectActivityMonitor(
          procReader: proc,
          processInspector: evidenceInspector(),
          resolveDirectory: (String path) async => path,
        ),
      );
      final Project target = await store.ensureDefinitiveSandbox(lesson);
      final RecordingLinuxVsCode vsCode = RecordingLinuxVsCode();
      final PidController controller = PidController(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File(p.join(fixture.path, 'settings.json')),
        ),
        projects: store,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: vsCode,
      );
      addTearDown(controller.dispose);
      controller
        ..busy = false
        ..selectedLesson = lesson
        ..selectedProject = target
        ..availableProjects = <Project>[target]
        ..selectedProjectActivity = ProjectActivityState.inactive
        ..toolStatus = const ToolStatus(
          codePath: '/usr/bin/code',
          compilerPath: '/usr/bin/dmd',
          debuggerPath: '/usr/bin/gdb',
          debuggerReady: true,
          missingExtensions: <String>[],
          platform: ToolPlatform.linux,
        );
      await target.sourceFile.writeAsString('preserve unknown\n');

      await controller.launchSelectedProject();

      expect(vsCode.configurations, 0);
      expect(vsCode.launches, 0);
      expect(await target.sourceFile.readAsString(), 'preserve unknown\n');
      expect(
        controller.restoreFailure,
        contains('The definitive sandbox activity is unknown.'),
      );
    } finally {
      await fixture.dispose();
    }
  });

  test(
    'SAFE-14: activity is reassessed immediately before restoration',
    () async {
      await expectRestoreBlocked(
        id: 'SAFE-14',
        pids: const <int>[123],
        beforeRestore: ProjectActivityState.active,
        atRestore: ProjectActivityState.unknown,
        readerForProject: (Project target) {
          final String executable = projectExecutable(target);
          final String cmdline = '${target.name}\u0000';
          return ScriptedProcFilesystemReader(
            statResponses: <int, List<String?>>{
              123: List<String?>.filled(4, _statRecord(123, 'code', 'S', 42)),
            },
            exeResponses: <int, List<String?>>{
              123: <String?>[
                executable,
                executable,
                executable,
                '/usr/bin/other',
              ],
            },
            cmdlineResponses: <int, List<String?>>{
              123: List<String?>.filled(4, cmdline),
            },
            cwdResponses: const <int, List<String?>>{
              123: <String?>['/tmp', '/tmp', '/tmp', '/tmp'],
            },
          );
        },
        expectedObservations: (Project target) {
          final String executable = projectExecutable(target);
          final String cmdline = '${target.name}\u0000';
          return <(String, Object?)>[
            ...processObservations(
              executable: executable,
              cmdline: cmdline,
              cwd: '/tmp',
            ),
            ...processObservations(
              executable: executable,
              cmdline: cmdline,
              cwd: '/tmp',
              finalExecutable: '/usr/bin/other',
            ),
          ];
        },
      );
    },
  );

  test(
    'SAFE-15: unrelated process cannot cancel a verified active process',
    () async {
      await expectRestoreBlocked(
        id: 'SAFE-15',
        pids: const <int>[456, 123],
        beforeRestore: ProjectActivityState.active,
        atRestore: ProjectActivityState.active,
        readerForProject: (Project target) => ScriptedProcFilesystemReader(
          statResponses: <int, List<String?>>{
            456: <String?>[
              _statRecord(456, 'other', 'S', 73),
              _statRecord(456, 'other', 'S', 73),
            ],
            123: <String?>[
              _statRecord(123, 'code', 'S', 42),
              _statRecord(123, 'code', 'S', 42),
            ],
          },
          exeResponses: <int, List<String?>>{
            456: const <String?>['/usr/bin/other', '/usr/bin/other'],
            123: <String?>[
              projectExecutable(target),
              projectExecutable(target),
            ],
          },
          cmdlineResponses: <int, List<String?>>{
            456: const <String?>['other\u0000', 'other\u0000'],
            123: <String?>['${target.name}\u0000', '${target.name}\u0000'],
          },
          cwdResponses: const <int, List<String?>>{
            456: <String?>['/tmp', '/tmp'],
            123: <String?>['/tmp', '/tmp'],
          },
        ),
        expectedObservations: (Project target) {
          final List<(String, Object?)> scan = <(String, Object?)>[
            ...processObservations(
              pid: 456,
              commandName: 'other',
              startTime: 73,
              executable: '/usr/bin/other',
              cmdline: 'other\u0000',
              cwd: '/tmp',
            ),
            ...processObservations(
              executable: projectExecutable(target),
              cmdline: '${target.name}\u0000',
              cwd: '/tmp',
            ),
          ];
          return twice(scan);
        },
      );
    },
  );

  test('SAFE-14B: Active on the second Linux scan blocks publication', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson(
        'c01_p001_a_second_activity_check',
      );
      final Project target = await ProjectStore(
        fixture.path,
      ).ensureDefinitiveSandbox(lesson);
      final String stat = _statRecord(123, 'code', 'S', 42);
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: List<String?>.filled(4, stat),
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[
            '/usr/bin/code',
            '/usr/bin/code',
            projectExecutable(target),
            projectExecutable(target),
          ],
        },
        cmdlineResponses: <int, List<String?>>{
          123: <String?>[
            'code\u0000',
            'code\u0000',
            '${target.name}\u0000',
            '${target.name}\u0000',
          ],
        },
        cwdResponses: <int, List<String?>>{
          123: <String?>['/tmp', '/tmp', '/tmp', '/tmp'],
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: LinuxProjectActivityMonitor(
          procReader: proc,
          processInspector: inspector,
          resolveDirectory: (String path) async => path,
        ),
      );
      await target.sourceFile.writeAsString('preserve before publication\n');
      bool staged = false;

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {
            staged = true;
          },
        ),
        throwsA(
          isA<RestoreException>().having(
            (RestoreException error) => error.message,
            'message',
            'The definitive sandbox became active.',
          ),
        ),
      );

      expect(staged, isTrue);
      expect(
        await target.sourceFile.readAsString(),
        'preserve before publication\n',
      );
      expect(inspector.operations, <String>['listPids', 'listPids']);
    } finally {
      await fixture.dispose();
    }
  });

  test(
    'SAFE-16: historical VS Code arguments are not Original activity',
    () async {
      final ScriptedProcFilesystemReader proc = completeEvidence(
        executable: '/usr/bin/code',
        cmdline: 'code\u0000--new-window\u0000${project.directory.path}\u0000',
        cwd: project.directory.path,
      );

      expect(
        await evidenceMonitor(proc, evidenceInspector()).inspect(project),
        ProjectActivityState.inactive,
      );
    },
  );

  void expectDiagnostic({
    required LinuxProjectActivityMonitor monitor,
    required String code,
    required ProjectActivityState classification,
    required String summary,
    required String? uncertaintyReason,
    required String nextAction,
    String? expectedEvidence,
  }) {
    final dynamic diagnostic = (monitor as dynamic).latestDiagnostic;
    expect(diagnostic.code, code);
    expect(diagnostic.classification, classification);
    expect(diagnostic.summary, summary);
    expect(diagnostic.uncertaintyReason, uncertaintyReason);
    expect(diagnostic.nextAction, nextAction);
    final List<String> evidence = List<String>.from(
      diagnostic.evidence as Iterable<dynamic>,
    );
    expect(evidence, isNotEmpty);
    if (expectedEvidence != null) {
      expect(evidence, <String>[expectedEvidence]);
    }
    final String allText = <String>[
      diagnostic.summary as String,
      ...evidence,
      diagnostic.uncertaintyReason as String? ?? '',
      diagnostic.nextAction as String,
    ].join('\n');
    expect(allText, isNot(contains(project.directory.path)));
    expect(allText, isNot(contains('/usr/bin')));
    expect(allText, isNot(contains('--new-window')));
  }

  test('DIAG-01: verified executable diagnostic reports Active', () async {
    final String executable = projectExecutable(project);
    final ScriptedProcFilesystemReader proc = completeEvidence(
      executable: executable,
      cmdline: '${project.name}\u0000',
    );
    final ScriptedProcessInspector inspector = evidenceInspector();
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      proc,
      inspector,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-01',
      classification: ProjectActivityState.active,
      summary: 'Project executable is running; restoration is disabled.',
      uncertaintyReason: null,
      nextAction: 'Close the project program or debugger before restoring.',
    );
  });

  test('DIAG-02: process-list failure reports Unknown', () async {
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: ScriptedProcFilesystemReader(),
      processInspector: ThrowingProcessInspector(
        const FileSystemException('Process enumeration unavailable'),
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-02',
      classification: ProjectActivityState.unknown,
      summary: 'Process inspection is unavailable.',
      uncertaintyReason: 'Linux process evidence could not be read.',
      nextAction: 'Retry when process inspection is available.',
    );
  });

  test(
    'DIAG-03: permission denial is Unknown unless another process is Active',
    () async {
      final ScriptedProcFilesystemReader deniedProc =
          ScriptedProcFilesystemReader(
            stats: <int, String?>{123: _statRecord(123, 'code', 'S', 42)},
            exes: <int, String?>{
              123: projectExecutable(project),
            },
            cmdlines: <int, String?>{
              123: '${project.name}\u0000',
            },
            onOperation: (String operation, int occurrence) {
              if (operation == 'exe:123' && occurrence == 3) {
                throw const FileSystemException('Permission denied');
              }
            },
          );
      final LinuxProjectActivityMonitor deniedMonitor =
          LinuxProjectActivityMonitor(
            procReader: deniedProc,
            processInspector: ScriptedProcessInspector(
              const <List<int>>[<int>[123], <int>[123]],
            ),
            resolveDirectory: (String path) async => path,
          );

      expect(
        await deniedMonitor.inspect(project),
        ProjectActivityState.active,
      );
      expect(
        await deniedMonitor.inspect(project),
        ProjectActivityState.unknown,
      );
      expectDiagnostic(
        monitor: deniedMonitor,
        code: 'DIAG-03',
        classification: ProjectActivityState.unknown,
        summary: 'Some process evidence is inaccessible. PiD cannot establish whether the selected project is active.',
        expectedEvidence:
            'Linux restricted access to one or more process observations.',
        uncertaintyReason: "The available evidence cannot establish the selected project's activity status.",
        nextAction: 'No action required. Restoration remains unavailable until project inactivity can be verified.',
      );

      final String executable = projectExecutable(project);
      final ScriptedProcFilesystemReader partlyDeniedProc =
          ScriptedProcFilesystemReader(
            stats: <int, String?>{
              123: _statRecord(123, 'code', 'S', 42),
              456: _statRecord(456, 'code', 'S', 73),
            },
            exes: <int, String?>{123: '/usr/bin/private', 456: executable},
            cmdlines: const <int, String?>{
              123: 'private\u0000',
              456: 'hello_world\u0000',
            },
            onOperation: (String operation, int occurrence) {
              if (operation == 'exe:123') {
                throw const FileSystemException('Permission denied');
              }
            },
          );
      final LinuxProjectActivityMonitor partlyDeniedMonitor =
          LinuxProjectActivityMonitor(
            procReader: partlyDeniedProc,
            processInspector: ScriptedProcessInspector(const <List<int>>[
              <int>[123, 456],
            ]),
            resolveDirectory: (String path) async => path,
          );

      expect(
        await partlyDeniedMonitor.inspect(project),
        ProjectActivityState.active,
      );
      expectDiagnostic(
        monitor: partlyDeniedMonitor,
        code: 'DIAG-01',
        classification: ProjectActivityState.active,
        summary: 'Project executable is running; restoration is disabled.',
        uncertaintyReason: null,
        nextAction: 'Close the project program or debugger before restoring.',
      );
    },
  );

  test('DIAG-04: process disappearance reports Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'code', 'S', 42);
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: <String?>[stat, stat, null],
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[executable, executable],
        },
        cmdlineResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '${project.name}\u0000'),
        },
        cwdResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '/tmp'),
        },
      ),
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-04',
      classification: ProjectActivityState.unknown,
      summary: 'A process disappeared during inspection.',
      uncertaintyReason: 'The process snapshot was incomplete.',
      nextAction: 'Retry activity inspection.',
    );
  });

  test('DIAG-05: PID reuse reports Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat42 = _statRecord(123, 'code', 'S', 42);
    final String stat99 = _statRecord(123, 'code', 'S', 99);
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      statResponses: <int, List<String?>>{
        123: <String?>[stat42, stat99],
      },
      exes: <int, String?>{123: executable},
      cmdlines: <int, String?>{123: '${project.name}\u0000'},
    );
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      proc,
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-05',
      classification: ProjectActivityState.unknown,
      summary: 'A PID changed identity during inspection.',
      uncertaintyReason: 'PID reuse prevents a safe process match.',
      nextAction: 'Retry activity inspection.',
    );
  });

  test('DIAG-06: malformed process record reports Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'code', 'S', 42);
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: <String?>[stat, stat, 'malformed process record'],
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[executable, executable],
        },
        cmdlineResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '${project.name}\u0000'),
        },
        cwdResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '/tmp'),
        },
      ),
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-06',
      classification: ProjectActivityState.unknown,
      summary: 'A Linux process record was malformed.',
      uncertaintyReason: 'The process identity could not be verified.',
      nextAction: 'Retry activity inspection.',
    );
  });

  test('DIAG-07: missing executable evidence reports Unknown', () async {
    final String executable = projectExecutable(project);
    final String stat = _statRecord(123, 'code', 'S', 42);
    final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
      procReader: ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{
          123: List<String?>.filled(3, stat),
        },
        exeResponses: <int, List<String?>>{
          123: <String?>[executable, executable, null],
        },
        cmdlineResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '${project.name}\u0000'),
        },
        cwdResponses: <int, List<String?>>{
          123: List<String?>.filled(2, '/tmp'),
        },
      ),
      processInspector: ScriptedProcessInspector(
        const <List<int>>[<int>[123], <int>[123]],
      ),
      resolveDirectory: (String path) async => path,
    );

    expect(await monitor.inspect(project), ProjectActivityState.active);
    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-07',
      classification: ProjectActivityState.unknown,
      summary: 'Executable evidence is missing.',
      uncertaintyReason: 'The process executable could not be verified.',
      nextAction: 'Retry activity inspection.',
    );
  });

  test('DIAG-08: missing command line evidence reports Unknown', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      ScriptedProcFilesystemReader(
        stats: <int, String?>{123: _statRecord(123, 'code', 'S', 42)},
        exes: <int, String?>{123: projectExecutable(project)},
        cmdlines: const <int, String?>{123: null},
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-08',
      classification: ProjectActivityState.unknown,
      summary: 'Command-line evidence is missing.',
      uncertaintyReason: 'The process snapshot is incomplete.',
      nextAction: 'Retry activity inspection.',
    );
  });

  test('DIAG-09: contradictory observations report Unknown', () async {
    final String executable = projectExecutable(project);
    final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
      stats: <int, String?>{123: _statRecord(123, 'code', 'S', 42)},
      exeResponses: <int, List<String?>>{
        123: <String?>[executable, '/usr/bin/other'],
      },
      cmdlines: <int, String?>{123: '${project.name}\u0000'},
    );
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      proc,
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.unknown);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-09',
      classification: ProjectActivityState.unknown,
      summary: 'Process observations contradicted each other.',
      uncertaintyReason: 'The process changed during inspection.',
      nextAction: 'Retry activity inspection.',
    );
  });

  test('DIAG-12: complete scan without Original activity is Inactive', () async {
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      completeEvidence(executable: '/usr/bin/other', cmdline: 'other\u0000'),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-12',
      classification: ProjectActivityState.inactive,
      summary: 'No Original-specific activity was verified.',
      uncertaintyReason: null,
      nextAction: 'The Original sandbox may be refreshed.',
    );
  });

  test('DIAG-12: unrelated VS Code is Inactive after complete scan', () async {
    final String cmdline =
        'code\u0000--new-window\u0000${project.directory.path}\u0000';
    final LinuxProjectActivityMonitor monitor = evidenceMonitor(
      completeEvidence(
        executable: '/usr/bin/code',
        cmdline: cmdline,
        cwd: project.directory.path,
      ),
      evidenceInspector(),
    );

    expect(await monitor.inspect(project), ProjectActivityState.inactive);
    expectDiagnostic(
      monitor: monitor,
      code: 'DIAG-12',
      classification: ProjectActivityState.inactive,
      summary: 'No Original-specific activity was verified.',
      uncertaintyReason: null,
      nextAction: 'The Original sandbox may be refreshed.',
    );
  });

  test('DIAG-12: restore reports the latest reinspection rejection', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
      final Project target = await ProjectStore(fixture.path)
          .ensureDefinitiveSandbox(lesson);
      final String executable = projectExecutable(target);
      final String cmdline = '${target.name}\u0000';
      final String stat = _statRecord(123, 'code', 'S', 42);
      final ScriptedProcFilesystemReader proc = ScriptedProcFilesystemReader(
        statResponses: <int, List<String?>>{123: List<String?>.filled(4, stat)},
        exeResponses: <int, List<String?>>{
          123: <String?>[executable, executable, executable, '/usr/bin/other'],
        },
        cmdlineResponses: <int, List<String?>>{
          123: List<String?>.filled(4, cmdline),
        },
        cwdResponses: const <int, List<String?>>{
          123: <String?>['/tmp', '/tmp', '/tmp', '/tmp'],
        },
      );
      final ScriptedProcessInspector inspector = ScriptedProcessInspector(
        const <List<int>>[
          <int>[123],
          <int>[123],
        ],
      );
      final LinuxProjectActivityMonitor monitor = LinuxProjectActivityMonitor(
        procReader: proc,
        processInspector: inspector,
        resolveDirectory: (String path) async => path,
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: monitor,
      );
      final PidController controller = PidController(
        lessons: LessonRepository(fixture.path),
        settings: FileSettingsRepository(
          File(p.join(fixture.path, 'settings.json')),
        ),
        projects: store,
        customLessons: CustomLessonStore(fixture.path),
        vsCode: VsCodeIntegration(platform: ToolPlatform.linux),
      );
      controller.busy = false;
      controller.selectedLesson = lesson;
      controller.selectedProject = target;
      controller.selectedProjectActivity = ProjectActivityState.inactive;
      controller.toolStatus = const ToolStatus(
        codePath: '/usr/bin/code',
        compilerPath: '/usr/bin/dmd',
        debuggerPath: '/usr/bin/gdb',
        debuggerReady: true,
        missingExtensions: <String>[],
        platform: ToolPlatform.linux,
      );
      await target.sourceFile.writeAsString('keep this learner content\n');
      final Map<String, String> before = await snapshotFiles(target.directory);

      expect(await monitor.inspect(target), ProjectActivityState.active);
      await controller.restoreOriginalAndOpen();

      final dynamic diagnostic = (controller as dynamic).activityDiagnostic;
      expect(diagnostic.code, 'DIAG-09');
      expect(diagnostic.classification, ProjectActivityState.unknown);
      expect(controller.selectedProjectActivity, ProjectActivityState.unknown);
      expect(controller.canRestoreOriginal, isTrue);
      expect(controller.restoreFailure, contains('Restore failed.'));
      expect(inspector.operations, <String>['listPids', 'listPids']);
      expect(proc.observations, <(String, Object?)>[
        ...processObservations(
          executable: executable,
          cmdline: cmdline,
          cwd: '/tmp',
        ),
        ...processObservations(
          executable: executable,
          cmdline: cmdline,
          cwd: '/tmp',
          finalExecutable: '/usr/bin/other',
        ),
      ]);
      expect(await snapshotFiles(target.directory), before);
    } finally {
      await fixture.dispose();
    }
  });

  test('REL-01: verified project executable is Relevant and Active', () async {
    final _RelProcessEvidence executable = relProcess(
      pid: 123,
      executable: projectExecutable(project),
      commandName: 'unrelated-name',
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[executable],
      ],
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[executable]);
    expect(harness.inspector.operations, <String>['listPids']);
  });

  test(
    'REL-02: complete unrelated executable evidence is Inactive',
    () async {
      final _RelProcessEvidence unrelated = relProcess(
        pid: 123,
        executable: '/usr/bin/other',
        commandName: 'other',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[unrelated],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[unrelated]);
      expect(harness.inspector.operations, <String>['listPids']);
    },
  );

  test(
    'REL-03: executable identity matches despite a different process name',
    () async {
      final _RelProcessEvidence executable = relProcess(
        pid: 123,
        executable: projectExecutable(project),
        commandName: 'different-process-name',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[executable],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[executable]);
    },
  );

  test(
    'REL-04: matching process name does not verify an unrelated executable',
    () async {
      final _RelProcessEvidence unrelated = relProcess(
        pid: 123,
        executable: '/usr/bin/other',
        commandName: project.name,
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[unrelated],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[unrelated]);
    },
  );

  test('REL-05: denied unlinked executable evidence is Inactive', () async {
    final _RelProcessEvidence inaccessible = relProcess(
      pid: 123,
      executable: projectExecutable(project),
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[inaccessible],
      ],
      onOperation: (String operation, int occurrence) {
        if (operation == 'exe:123') {
          throw const FileSystemException('Permission denied');
        }
      },
    );

    expect(
      await harness.monitor.inspect(project),
      ProjectActivityState.inactive,
    );
    expect(harness.inspector.operations, <String>['listPids']);
    expect(harness.reader.observations, <(String, Object?)>[
      ('stat:123', inaccessible.firstStat),
      ('exe:123', inaccessible.executable),
    ]);
  });

  test('REL-06: PID reuse rejects mixed executable evidence', () async {
    final _RelProcessEvidence reused = relProcess(
      pid: 123,
      executable: projectExecutable(project),
      finalStartTime: 99,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[reused],
      ],
    );

    expect(
      await harness.monitor.inspect(project),
      ProjectActivityState.unknown,
    );
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[reused]);
  });

  test(
    'REL-07: inaccessible unrelated process does not hide verified activity',
    () async {
      final _RelProcessEvidence inaccessible = relProcess(
        pid: 101,
        executable: '/usr/bin/other',
      );
      final _RelProcessEvidence executable = relProcess(
        pid: 202,
        executable: projectExecutable(project),
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[inaccessible, executable],
        ],
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:101') {
            throw const FileSystemException('Permission denied');
          }
        },
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expect(
        harness.reader.observations,
        contains(('exe:101', inaccessible.executable)),
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[executable]);
    },
  );

  test(
    'REL-08: complete empty scan permits transactional refresh',
    () async {
      final RepositoryFixture fixture = await RepositoryFixture.create();
      try {
        final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
        final Project target = await ProjectStore(fixture.path)
            .ensureDefinitiveSandbox(lesson);
        final _RelMonitorHarness harness = _relMonitorHarness(
          <List<_RelProcessEvidence>>[<_RelProcessEvidence>[]],
        );
        final ProjectStore store = ProjectStore(
          fixture.path,
          activityMonitor: harness.monitor,
        );
        await target.sourceFile.writeAsString('preserve this source\n');
        final File learnerData = File(
          p.join(target.directory.path, 'learner-data.txt'),
        );
        await learnerData.writeAsString('preserve this file\n');
        bool staged = false;

        final Project restored = await store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {
            staged = true;
          },
        );
        expect(staged, isTrue);
        expect(
          await restored.sourceFile.readAsString(),
          await File(p.join(lesson.directory.path, 'src', 'app.d'))
              .readAsString(),
        );
        expect(harness.inspector.operations, <String>['listPids', 'listPids']);
        expect(harness.reader.observations, isEmpty);
      } finally {
        await fixture.dispose();
      }
    },
  );

  test('REL-09: verified project executable with child is Active', () async {
    final _RelProcessEvidence child = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
    );
    final _RelProcessEvidence executable = relProcess(
      pid: 101,
      executable: projectExecutable(project),
      commandName: project.name,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[child, executable],
        <_RelProcessEvidence>[child],
      ],
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expectRelAncestry(harness, child, executable);
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[
      child,
      executable,
    ]);
  });

  test('REL-10: verified child with grandchild is Active', () async {
    final _RelProcessEvidence grandchild = relProcess(
      pid: 303,
      parentPid: 202,
      executable: '/usr/bin/grandchild-worker',
    );
    final _RelProcessEvidence parent = relProcess(
      pid: 101,
      executable: '/usr/bin/launcher',
    );
    final _RelProcessEvidence child = relProcess(
      pid: 202,
      parentPid: 101,
      executable: projectExecutable(project),
      commandName: project.name,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[grandchild, parent, child],
        <_RelProcessEvidence>[grandchild],
      ],
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expectRelAncestry(harness, child, parent);
    expectRelAncestry(harness, grandchild, child);
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[
      grandchild,
      parent,
      child,
    ]);
  });

  test(
    'REL-11: unrelated executable descendant remains Active via lineage',
    () async {
      final _RelProcessEvidence descendant = relProcess(
        pid: 303,
        parentPid: 202,
        executable: '/usr/bin/unrelated-descendant',
      );
      final _RelProcessEvidence child = relProcess(
        pid: 202,
        parentPid: 101,
        executable: '/usr/bin/child-worker',
      );
      final _RelProcessEvidence executable = relProcess(
        pid: 101,
        executable: projectExecutable(project),
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[descendant, child, executable],
          <_RelProcessEvidence>[descendant],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expectRelAncestry(harness, child, executable);
      expectRelAncestry(harness, descendant, child);
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[
        descendant,
        child,
        executable,
      ]);
    },
  );

  test(
    'REL-12: surviving descendant remains Active only with retained lineage',
    () async {
      final _RelProcessEvidence childBeforeExit = relProcess(
        pid: 202,
        parentPid: 101,
        executable: '/usr/bin/child-worker',
        startTime: 73,
      );
      final _RelProcessEvidence parent = relProcess(
        pid: 101,
        executable: projectExecutable(project),
        startTime: 42,
      );
      final _RelProcessEvidence childAfterExit = relProcess(
        pid: 202,
        parentPid: 1,
        executable: '/usr/bin/child-worker',
        startTime: 73,
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[childBeforeExit, parent],
          <_RelProcessEvidence>[childAfterExit],
        ],
        screeningConcurrency: 8,
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.unknown,
        reason: 'retained Original ancestry cannot change safely',
      );
      expectRelAncestry(harness, childBeforeExit, parent);
      final LinuxProcStatRecord? reparentedStat = const LinuxProcStatParser()
          .parse(childAfterExit.firstStat, expectedPid: childAfterExit.pid);
      expect(reparentedStat, isNotNull);
      expect(reparentedStat!.parentPid, 1);
      expect(reparentedStat.startTimeTicks, childBeforeExit.startTime);
      expect(harness.inspector.operations, <String>['listPids', 'listPids']);
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[
        childBeforeExit,
        parent,
        childAfterExit,
      ]);
    },
  );

  test('REL-13: PID reuse in ancestry rejects mixed lineage', () async {
    final _RelProcessEvidence childBeforeReuse = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelProcessEvidence parentBeforeReuse = relProcess(
      pid: 101,
      executable: projectExecutable(project),
      startTime: 42,
    );
    final _RelProcessEvidence reusedParent = relProcess(
      pid: 101,
      executable: '/usr/bin/unrelated',
      startTime: 99,
    );
    final _RelProcessEvidence childAfterReuse = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      startTime: 73,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[childBeforeReuse, parentBeforeReuse],
        <_RelProcessEvidence>[reusedParent, childAfterReuse],
      ],
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(
      await harness.monitor.inspect(project),
      ProjectActivityState.unknown,
    );
    expectRelAncestry(harness, childBeforeReuse, parentBeforeReuse);
    expectRelAncestry(harness, childAfterReuse, reusedParent);
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[
      childBeforeReuse,
      parentBeforeReuse,
      reusedParent,
      childAfterReuse,
    ]);
  });

  test(
    'retained child identity is invalidated when its PID is reused',
    () async {
      final _RelProcessEvidence originalChild = relProcess(
        pid: 202,
        parentPid: 101,
        executable: '/usr/bin/child-worker',
        startTime: 73,
      );
      final _RelProcessEvidence root = relProcess(
        pid: 101,
        executable: projectExecutable(project),
        startTime: 42,
      );
      final _RelProcessEvidence reusedChild = relProcess(
        pid: 202,
        parentPid: 101,
        executable: '/usr/bin/child-worker',
        startTime: 99,
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[originalChild, root],
          <_RelProcessEvidence>[reusedChild],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.unknown,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[
        originalChild,
        root,
        reusedChild,
      ]);
    },
  );

  test(
    'retained lineage expires instead of authorizing indefinitely',
    () async {
      final _RelProcessEvidence root = relProcess(
        pid: 101,
        executable: projectExecutable(project),
      );
      final _RelProcessEvidence child = relProcess(
        pid: 202,
        parentPid: 101,
        executable: '/usr/bin/child-worker',
      );
      final List<List<_RelProcessEvidence>> scans = <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[root, child],
        ...List<List<_RelProcessEvidence>>.generate(
          9,
          (_) => <_RelProcessEvidence>[child],
        ),
      ];
      final _RelMonitorHarness harness = _relMonitorHarness(scans);

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      for (int scan = 0; scan < 8; scan++) {
        expect(
          await harness.monitor.inspect(project),
          ProjectActivityState.active,
        );
      }
      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
    },
  );

  test(
    'REL-14: unrelated changed ancestry is Inactive',
    () async {
      final _RelProcessEvidence changedChild = relProcess(
        pid: 202,
        parentPid: 101,
        finalParentPid: 1,
        executable: '/usr/bin/child-worker',
        commandName: project.name,
      );
      final _RelMonitorHarness changedOnly = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[changedChild],
        ],
      );

      expect(
        await changedOnly.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelProcessesObserved(changedOnly, <_RelProcessEvidence>[
        changedChild,
      ]);

      final _RelProcessEvidence direct = relProcess(
        pid: 303,
        executable: projectExecutable(project),
      );
      final _RelMonitorHarness changedWithDirect = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[changedChild, direct],
        ],
      );
      expect(
        await changedWithDirect.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expectRelProcessesObserved(changedWithDirect, <_RelProcessEvidence>[
        changedChild,
        direct,
      ]);
    },
  );

  test('REL-15: unrelated process tree does not become Active', () async {
    final _RelProcessEvidence child = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/other-child',
      commandName: project.name,
    );
    final _RelProcessEvidence parent = relProcess(
      pid: 101,
      executable: '/usr/bin/other-parent',
      commandName: project.name,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[child, parent],
      ],
    );

    expect(
      await harness.monitor.inspect(project),
      ProjectActivityState.inactive,
    );
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[child, parent]);
  });

  test(
    'REL-16: inaccessible unlinked descendant does not block direct activity',
    () async {
      final _RelProcessEvidence inaccessible = relProcess(
        pid: 101,
        parentPid: 100,
        executable: '/usr/bin/child-worker',
      );
      final _RelMonitorHarness unknownHarness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[inaccessible],
        ],
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:101') {
            throw const FileSystemException('Permission denied');
          }
        },
      );
      expect(
        await unknownHarness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expect(
        unknownHarness.reader.observations,
        contains(('exe:101', inaccessible.executable)),
      );

      final _RelProcessEvidence independent = relProcess(
        pid: 202,
        executable: projectExecutable(project),
      );
      final _RelMonitorHarness activeHarness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[inaccessible, independent],
        ],
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:101') {
            throw const FileSystemException('Permission denied');
          }
        },
      );
      expect(
        await activeHarness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expect(
        activeHarness.reader.observations,
        contains(('exe:101', inaccessible.executable)),
      );
      expectRelProcessesObserved(activeHarness, <_RelProcessEvidence>[
        independent,
      ]);
    },
  );

  test(
    'REL-17: verified project executable stopped at breakpoint is Active',
    () async {
      final _RelProcessEvidence stopped = relProcess(
        pid: 123,
        executable: projectExecutable(project),
        state: 't',
        tracerPid: 200,
      );
      final _RelProcessEvidence debugger = relProcess(
        pid: 200,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[stopped, debugger],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.active,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[stopped]);
      expectRelDebuggerEvidence(harness, stopped, <_RelProcessEvidence>[
        debugger,
      ]);
      expect(stopped.firstStat, contains(' t '));
    },
  );

  test('REL-18: resumed verified project executable remains Active', () async {
    final _RelProcessEvidence stopped = relProcess(
      pid: 123,
      executable: projectExecutable(project),
      state: 't',
      tracerPid: 200,
    );
    final _RelProcessEvidence debugger = relProcess(
      pid: 200,
      executable: '/usr/bin/gdb',
      commandName: 'gdb',
    );
    final _RelProcessEvidence resumed = relProcess(
      pid: 123,
      executable: projectExecutable(project),
      state: 'R',
      startTime: 42,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[stopped, debugger],
        <_RelProcessEvidence>[resumed],
      ],
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[
      stopped,
      resumed,
    ]);
    expectRelDebuggerEvidence(harness, stopped, <_RelProcessEvidence>[
      debugger,
    ]);
  });

  test('REL-19: verified descendant paused under debugger is Active', () async {
    final _RelProcessEvidence root = relProcess(
      pid: 101,
      executable: projectExecutable(project),
    );
    final _RelProcessEvidence descendant = relProcess(
      pid: 202,
      parentPid: 101,
      executable: '/usr/bin/child-worker',
      state: 't',
      tracerPid: 300,
    );
    final _RelProcessEvidence debugger = relProcess(
      pid: 300,
      executable: '/usr/bin/gdb',
      commandName: 'gdb',
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[descendant, debugger, root],
        <_RelProcessEvidence>[descendant, debugger],
      ],
      screeningConcurrency: 8,
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expectRelAncestry(harness, descendant, root);
    expectRelDebuggerEvidence(harness, descendant, <_RelProcessEvidence>[
      debugger,
    ]);
    expect(
      harness.reader.observations
          .where((observation) => observation.$1 == 'status:202')
          .length,
      4,
    );
  });

  test(
    'REL-20: debugger without verified project association is not Active',
    () async {
      final _RelProcessEvidence debugger = relProcess(
        pid: 123,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
        cmdline: 'gdb\u0000--args\u0000/tmp/unrelated\u0000',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[debugger],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[debugger]);
    },
  );

  test('REL-21: historical VS Code project arguments are Inactive', () async {
    final _RelProcessEvidence code = relProcess(
      pid: 123,
      executable: '/usr/bin/code',
      commandName: 'code',
      cmdline: 'code\u0000--new-window\u0000${project.directory.path}\u0000',
      cwd: project.directory.path,
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[code],
      ],
    );

    expect(
      await harness.monitor.inspect(project),
      ProjectActivityState.inactive,
    );
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[code]);
  });

  test('REL-22: detached debugger leaves running project Active', () async {
    final _RelProcessEvidence debugger = relProcess(
      pid: 100,
      executable: '/usr/bin/gdb',
      commandName: 'gdb',
    );
    final _RelProcessEvidence targetBeforeDetach = relProcess(
      pid: 202,
      parentPid: 100,
      executable: projectExecutable(project),
      commandName: project.name,
      state: 't',
      tracerPid: 100,
    );
    final _RelProcessEvidence targetAfterDetach = relProcess(
      pid: 202,
      parentPid: 1,
      executable: projectExecutable(project),
      commandName: project.name,
      state: 'R',
    );
    final _RelMonitorHarness harness = _relMonitorHarness(
      <List<_RelProcessEvidence>>[
        <_RelProcessEvidence>[debugger, targetBeforeDetach],
        <_RelProcessEvidence>[targetAfterDetach],
      ],
    );

    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expect(await harness.monitor.inspect(project), ProjectActivityState.active);
    expectRelProcessesObserved(harness, <_RelProcessEvidence>[
      debugger,
      targetBeforeDetach,
      targetAfterDetach,
    ]);
    expectRelDebuggerEvidence(
      harness,
      targetBeforeDetach,
      <_RelProcessEvidence>[debugger],
    );
  });

  test(
    'REL-23: complete unrelated debugger exit is Inactive',
    () async {
      final _RelProcessEvidence debugger = relProcess(
        pid: 100,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
      );
      final _RelProcessEvidence unrelated = relProcess(
        pid: 202,
        parentPid: 100,
        executable: '/usr/bin/unrelated',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[debugger, unrelated],
          <_RelProcessEvidence>[],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[
        debugger,
        unrelated,
      ]);
      expect(harness.inspector.operations, <String>['listPids', 'listPids']);
    },
  );

  test(
    'REL-24: PID reuse during debugger inspection rejects mixed evidence',
    () async {
      final _RelProcessEvidence reused = relProcess(
        pid: 123,
        executable: projectExecutable(project),
        commandName: project.name,
        state: 't',
        tracerPid: 200,
        finalExecutable: '/usr/bin/gdb',
        finalStartTime: 99,
      );
      final _RelProcessEvidence debugger = relProcess(
        pid: 200,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[reused, debugger],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.unknown,
      );
      expectRelProcessesObserved(harness, <_RelProcessEvidence>[
        reused,
        debugger,
      ]);
      expectRelDebuggerEvidence(harness, reused, <_RelProcessEvidence>[
        debugger,
      ]);

      final _RelProcessEvidence traced = relProcess(
        pid: 124,
        executable: '/usr/bin/unrelated',
        state: 't',
        tracerPid: 201,
      );
      final _RelProcessEvidence reusedTracer = relProcess(
        pid: 201,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
      );
      final _RelMonitorHarness reusedTracerHarness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[traced, reusedTracer],
        ],
      );
      reusedTracerHarness.reader.startTimeResponses[201] = <int?>[42, 99];
      expect(
        await reusedTracerHarness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelDebuggerEvidence(
        reusedTracerHarness,
        traced,
        <_RelProcessEvidence>[reusedTracer],
      );
      expect(
        reusedTracerHarness.reader.observations,
        contains(('start:201', 42)),
      );
      expect(
        reusedTracerHarness.reader.observations,
        contains(('start:201', 99)),
      );
    },
  );

  test(
    'REL-25: debugger relationship changes during inspection are Unknown',
    () async {
      final _RelProcessEvidence debuggee = relProcess(
        pid: 123,
        executable: '/usr/bin/unrelated',
        state: 't',
        tracerPid: 300,
        finalTracerPid: 301,
      );
      final _RelProcessEvidence firstTracer = relProcess(
        pid: 300,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
      );
      final _RelProcessEvidence secondTracer = relProcess(
        pid: 301,
        executable: '/usr/bin/gdb',
        commandName: 'gdb',
        startTime: 84,
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[debuggee, firstTracer, secondTracer],
        ],
      );

      expect(
        await harness.monitor.inspect(project),
        ProjectActivityState.inactive,
      );
      expectRelDebuggerEvidence(harness, debuggee, <_RelProcessEvidence>[
        firstTracer,
        secondTracer,
      ]);
      expect(
        harness.reader.observations,
        contains(('status:123', debuggee.lastStatus)),
      );
    },
  );

  test('REL-26: repeated Active and Unknown transitions keep restoration prohibited', () async {
    final RepositoryFixture fixture = await RepositoryFixture.create();
    try {
      final Lesson lesson = await fixture.addLesson('c01_p001_a_hello_world');
      final Project target = await ProjectStore(fixture.path)
          .ensureDefinitiveSandbox(lesson);
      final _RelProcessEvidence activeBefore = relProcess(
        pid: 201,
        executable: projectExecutable(target),
      );
      final _RelProcessEvidence activeAtRestore = relProcess(
        pid: 201,
        executable: projectExecutable(target),
      );
      final _RelProcessEvidence activeAgainBefore = relProcess(
        pid: 202,
        executable: projectExecutable(target),
        startTime: 73,
      );
      final _RelProcessEvidence activeAgainAtRestore = relProcess(
        pid: 202,
        executable: projectExecutable(target),
        startTime: 73,
      );
      final _RelProcessEvidence inaccessible = relProcess(
        pid: 300,
        executable: '/usr/bin/other',
      );
      final _RelMonitorHarness harness = _relMonitorHarness(
        <List<_RelProcessEvidence>>[
          <_RelProcessEvidence>[activeBefore],
          <_RelProcessEvidence>[activeAtRestore],
          <_RelProcessEvidence>[inaccessible],
          <_RelProcessEvidence>[inaccessible],
          <_RelProcessEvidence>[activeAgainBefore],
          <_RelProcessEvidence>[activeAgainAtRestore],
          <_RelProcessEvidence>[inaccessible],
          <_RelProcessEvidence>[inaccessible],
        ],
        onOperation: (String operation, int occurrence) {
          if (operation == 'exe:300') {
            throw const FileSystemException('Permission denied');
          }
        },
      );
      final ProjectStore store = ProjectStore(
        fixture.path,
        activityMonitor: harness.monitor,
      );
      await target.sourceFile.writeAsString('F5/F10 learner content\n');
      final File learnerData = File(
        p.join(target.directory.path, 'learner-data.txt'),
      );
      await learnerData.writeAsString('do not replace\n');
      final Map<String, String> before = await snapshotFiles(target.directory);
      const List<ProjectActivityState> transitions = <ProjectActivityState>[
        ProjectActivityState.active,
        ProjectActivityState.unknown,
        ProjectActivityState.active,
        ProjectActivityState.unknown,
      ];

      for (final ProjectActivityState expected in transitions) {
        expect(await store.inspectActivity(target), expected);
        final String expectedMessage = expected == ProjectActivityState.active
            ? 'The definitive sandbox is active.'
            : 'The definitive sandbox activity is unknown.';
        await expectLater(
          store.restoreDefinitiveSandbox(
            lesson,
            prepareStagedProject: (_) async {
              fail('A rejected restore must not prepare a stage.');
            },
          ),
          throwsA(
            isA<RestoreException>()
                .having(
                  (RestoreException error) => error.message,
                  'message',
                  expectedMessage,
                )
                .having(
                  (RestoreException error) => error.sandboxUnchanged,
                  'sandboxUnchanged',
                  isTrue,
                ),
          ),
        );
        expect(await snapshotFiles(target.directory), before);
      }

      expect(harness.inspector.operations, List<String>.filled(8, 'listPids'));
    } finally {
      await fixture.dispose();
    }
  });

  for (final String id in <String>[
    'WIN-01',
    'WIN-02',
    'WIN-03',
    'WIN-04',
    'WIN-05',
    'WIN-06',
    'WIN-07',
    'WIN-08',
    'WIN-09',
    'WIN-10',
  ]) {
    test('$id: existing Windows monitor contract remains unchanged', () async {
      final Map<String, ProjectActivityState> expectations =
          <String, ProjectActivityState>{
            'WIN-01': ProjectActivityState.active,
            'WIN-02': ProjectActivityState.active,
            'WIN-03': ProjectActivityState.inactive,
            'WIN-04': ProjectActivityState.active,
            'WIN-05': ProjectActivityState.inactive,
            'WIN-06': ProjectActivityState.unknown,
            'WIN-07': ProjectActivityState.unknown,
            'WIN-08': ProjectActivityState.inactive,
            'WIN-09': ProjectActivityState.unknown,
            'WIN-10': ProjectActivityState.unknown,
          };
      final Map<String, WindowsActivityRunner>
      runners = <String, WindowsActivityRunner>{
        'WIN-01': WindowsActivityRunner(
          processJson: jsonEncode(<Object?>[
            <String, Object?>{
              'Name': 'Code.exe',
              'CommandLine': 'code.exe ${project.directory.path}',
            },
          ]),
        ),
        'WIN-02': WindowsActivityRunner(
          processJson: jsonEncode(<Object?>[
            <String, Object?>{
              'Name': 'hello_world.exe',
              'CommandLine':
                  '${project.directory.path}${Platform.pathSeparator}hello_world.exe',
            },
          ]),
        ),
        'WIN-03': WindowsActivityRunner(
          processJson: '[{"Name":"Code.exe","CommandLine":null}]',
          statusOutput: 'window [1] (unrelated - Visual Studio Code)',
        ),
        'WIN-04': WindowsActivityRunner(
          processJson: '[{"Name":"Code.exe","CommandLine":null}]',
          statusOutput: 'window [1] (${project.name} - Visual Studio Code)',
        ),
        'WIN-05': WindowsActivityRunner(
          processJson: '[{"Name":"Code.exe","CommandLine":null}]',
          statusOutput: 'window [1] (other - Visual Studio Code)',
        ),
        'WIN-06': WindowsActivityRunner(processExitCode: 1),
        'WIN-07': WindowsActivityRunner(processJson: '{invalid'),
        'WIN-08': WindowsActivityRunner(processJson: 'null'),
        'WIN-09': WindowsActivityRunner(
          processJson: '[{"Name":"Code.exe","CommandLine":null}]',
          statusExitCode: 1,
        ),
        'WIN-10': WindowsActivityRunner(
          processJson: '[{"Name":"Code.exe","CommandLine":null}]',
        ),
      };
      final WindowsCodeLocator? locator =
          id == 'WIN-03' || id == 'WIN-04' || id == 'WIN-05' || id == 'WIN-09'
          ? const WindowsCodeLocator()
          : null;
      final WindowsProjectActivityMonitor monitor =
          WindowsProjectActivityMonitor(locator: locator, runner: runners[id]!);

      expect(await monitor.inspect(project), expectations[id]);
    });
  }
}

String _statRecord(int pid, String comm, String state, int startTime) {
  final List<String> fields = <String>[pid.toString(), '($comm)', state];
  while (fields.length < 21) {
    fields.add('1');
  }
  fields.add(startTime.toString());
  return fields.join(' ');
}
