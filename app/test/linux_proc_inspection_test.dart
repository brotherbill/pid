import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/project_activity_monitor.dart';

String stat(int pid, String name, int start) =>
    '$pid ($name) S ${List<String>.filled(18, '1').join(' ')} $start';

class ScriptedReader implements ProcFilesystemReader {
  ScriptedReader(this.steps);

  final List<(String, Object?)> steps;
  int index = 0;

  String? next(String operation) {
    expect(index, lessThan(steps.length), reason: 'Unexpected $operation');
    final (String, Object?) step = steps[index++];
    expect(operation, step.$1);
    if (step.$2 is FileSystemException) throw step.$2 as FileSystemException;
    return step.$2 as String?;
  }

  @override
  Future<String?> readStat(int pid) async => next('stat:$pid');
  @override
  Future<String?> readStatus(int pid) async => next('status:$pid');
  @override
  Future<String?> readExe(int pid) async => next('exe:$pid');
  @override
  Future<String?> readCmdline(int pid) async => next('cmdline:$pid');
  @override
  Future<String?> readCwd(int pid) async => next('cwd:$pid');
  @override
  Future<int?> readStartTime(int pid) async =>
      int.tryParse(next('start:$pid') ?? '');
}

class ScriptedPids implements ProcessInspector {
  ScriptedPids(this.scans);
  final List<List<int>> scans;
  int index = 0;

  @override
  Future<List<int>> listPids() async => scans[index++];
}

List<(String, Object?)> stableSteps({
  Object? firstStat,
  Object? firstExe,
  Object? firstCmdline,
  Object? firstCwd,
  Object? secondExe,
  Object? secondCmdline,
  Object? secondCwd,
  Object? secondStat,
}) => <(String, Object?)>[
  ('stat:123', firstStat ?? stat(123, 'name ) ( space', 42)),
  ('exe:123', firstExe ?? '/tmp/世界 dir/program (deleted)'),
  ('cmdline:123', firstCmdline ?? 'program\u0000a b\u0000\u0000'),
  ('cwd:123', firstCwd ?? '/tmp/世界 dir'),
  ('exe:123', secondExe ?? '/tmp/世界 dir/program (deleted)'),
  ('cmdline:123', secondCmdline ?? 'program\u0000a b\u0000\u0000'),
  ('cwd:123', secondCwd ?? '/tmp/世界 dir'),
  ('stat:123', secondStat ?? stat(123, 'name ) ( space', 42)),
];

void main() {
  const LinuxProcStatParser parser = LinuxProcStatParser();

  test('stat parses embedded delimiters and field 22', () {
    final LinuxProcStatRecord? result = parser.parse(
      stat(123, 'name ) ( space', 987654),
      expectedPid: 123,
    );
    expect(result, isNotNull);
    expect(result!.pid, 123);
    expect(result.commandName, 'name ) ( space');
    expect(result.state, 'S');
    expect(result.parentPid, 1);
    expect(result.startTimeTicks, 987654);
  });

  test('status parses one non-negative TracerPid field', () {
    const LinuxProcStatusParser parser = LinuxProcStatusParser();
    expect(parser.parseTracerPid('Name:\tworker\nTracerPid:\t456\n'), 456);
    expect(parser.parseTracerPid('Name:\tworker\nTracerPid:\t0\n'), 0);
    expect(
      () => parser.parseTracerPid('Name:\tworker\nTracerPid:\tbad\n'),
      throwsFormatException,
    );
    expect(
      () => parser.parseTracerPid(
        'Name:\tworker\nTracerPid:\t1\nTracerPid:\t2\n',
      ),
      throwsFormatException,
    );
  });

  test('stopped snapshot verifies stable debugger identity', () async {
    final ScriptedReader reader = ScriptedReader(<(String, Object?)>[
      ('stat:123', stat(123, 'worker', 42).replaceFirst(' S ', ' t ')),
      ('status:123', 'Name:\tworker\nTracerPid:\t456\n'),
      ('start:456', '87'),
      ('exe:123', '/tmp/worker'),
      ('cmdline:123', 'worker\u0000'),
      ('cwd:123', '/tmp'),
      ('exe:123', '/tmp/worker'),
      ('cmdline:123', 'worker\u0000'),
      ('cwd:123', '/tmp'),
      ('status:123', 'Name:\tworker\nTracerPid:\t456\n'),
      ('start:456', '87'),
      ('stat:123', stat(123, 'worker', 42).replaceFirst(' S ', ' t ')),
    ]);

    final LinuxProcessSnapshot result = await LinuxProcProcessInspector(reader)
        .inspect(123);
    expect(result.stat.state, 't');
    expect(result.tracerPid, 456);
    expect(result.tracerStartTimeTicks, 87);
    expect(result.debuggerFailure, isNull);
    expect(reader.index, reader.steps.length);
  });

  test('stat rejects mismatched identity, malformed fields and truncation', () {
    expect(parser.parse(stat(124, 'name', 42), expectedPid: 123), isNull);
    expect(parser.parse(stat(0, 'name', 42)), isNull);
    expect(parser.parse('123 (name) S 1 2'), isNull);
    expect(
      parser.parse(stat(123, 'name', 42).replaceFirst(' S ', ' ? ')),
      isNull,
    );
    expect(
      parser.parse(stat(123, 'name', 42).replaceFirst(' 1 ', ' x ')),
      isNull,
    );
    expect(parser.parse(stat(123, 'name', -1)), isNull);
  });

  test(
    'snapshot retains argument boundaries and rechecks every observation',
    () async {
      final ScriptedReader reader = ScriptedReader(stableSteps());
      final LinuxProcessSnapshot result = await LinuxProcProcessInspector(
        reader,
      ).inspect(123);
      expect(result.executable, '/tmp/世界 dir/program (deleted)');
      expect(result.workingDirectory, '/tmp/世界 dir');
      expect(result.arguments, <String>['program', 'a b', '']);
      expect(result.stat.startTimeTicks, 42);
      expect(reader.index, reader.steps.length);
    },
  );

  for (final (String, List<(String, Object?)>) scenario
      in <(String, List<(String, Object?)>)>[
        ('PID reuse', stableSteps(secondStat: stat(123, 'name', 43))),
        ('PID mismatch', stableSteps(secondStat: stat(124, 'name', 42))),
        ('executable changed', stableSteps(secondExe: '/usr/bin/other')),
        ('arguments changed', stableSteps(secondCmdline: 'other\u0000')),
        ('working directory changed', stableSteps(secondCwd: '/tmp/other')),
        ('truncated cmdline', stableSteps(firstCmdline: 'program')),
      ]) {
    test('snapshot rejects ${scenario.$1}', () async {
      final ScriptedReader reader = ScriptedReader(scenario.$2);
      await expectLater(
        LinuxProcProcessInspector(reader).inspect(123),
        throwsA(isA<LinuxProcInspectionException>()),
      );
    });
  }

  for (final (String, List<(String, Object?)>) scenario
      in <(String, List<(String, Object?)>)>[
        ('before stat', <(String, Object?)>[('stat:123', null)]),
        (
          'before executable',
          <(String, Object?)>[
            ('stat:123', stat(123, 'program', 42)),
            ('exe:123', null),
            ('cmdline:123', 'program\u0000'),
            ('cwd:123', '/tmp'),
          ],
        ),
        (
          'before command line',
          <(String, Object?)>[
            ('stat:123', stat(123, 'program', 42)),
            ('exe:123', '/tmp/program'),
            ('cmdline:123', null),
            ('cwd:123', '/tmp'),
          ],
        ),
        (
          'before final identity',
          <(String, Object?)>[...stableSteps().take(7), ('stat:123', null)],
        ),
      ]) {
    test('snapshot rejects disappearance ${scenario.$1}', () async {
      final ScriptedReader reader = ScriptedReader(scenario.$2);
      await expectLater(
        LinuxProcProcessInspector(reader).inspect(123),
        throwsA(isA<LinuxProcInspectionException>()),
      );
      expect(reader.index, reader.steps.length);
    });
  }

  test(
    'permission errors before executable identity propagate',
    () async {
      final ScriptedReader reader = ScriptedReader(<(String, Object?)>[
        ('stat:123', stat(123, 'name', 42)),
        ('exe:123', const FileSystemException('Permission denied')),
      ]);
      await expectLater(
        LinuxProcProcessInspector(reader).inspect(123),
        throwsA(isA<FileSystemException>()),
      );
      expect(reader.index, reader.steps.length);
    },
  );

  test('permission errors after executable identity retain that identity', () async {
    final ScriptedReader reader = ScriptedReader(<(String, Object?)>[
      ('stat:123', stat(123, 'name', 42)),
      ('exe:123', '/tmp/program'),
      ('cmdline:123', const FileSystemException('Permission denied')),
    ]);

    await expectLater(
      LinuxProcProcessInspector(reader).inspect(123),
      throwsA(
        isA<LinuxProcInspectionException>()
            .having(
              (LinuxProcInspectionException error) =>
                  error.observedExecutable,
              'observedExecutable',
              '/tmp/program',
            )
            .having(
              (LinuxProcInspectionException error) => error.kind,
              'kind',
              LinuxProcInspectionFailureKind.permissionDenied,
            ),
      ),
    );
    expect(reader.index, reader.steps.length);
  });

  test(
    'native reader inspects this process without external helpers',
    () async {
      if (!Platform.isLinux) return;
      final LinuxProcFilesystemReader reader = LinuxProcFilesystemReader();
      expect(await reader.listPids(), contains(pid));
      final LinuxProcessSnapshot snapshot = await LinuxProcProcessInspector(
        reader,
      ).inspect(pid);
      expect(snapshot.stat.pid, pid);
      expect(snapshot.executable, isNotEmpty);
      expect(snapshot.workingDirectory, isNotEmpty);
      expect(snapshot.arguments, isNotEmpty);
    },
  );

  test('native monitor detects an owned running executable', () async {
    if (!Platform.isLinux) return;
    final Directory directory = await Directory.systemTemp.createTemp(
      'pid-proc-test-',
    );
    Process? child;
    try {
      final File executable = await File('/bin/cat')
          .copy('${directory.path}/program');
      child = await Process.start(executable.path, <String>[]);
      final Project project = Project(
        id: 'native-test',
        name: 'program',
        originLessonId: 'native-test',
        createdAt: DateTime.utc(2026),
        kind: ProjectKind.definitive,
        directory: directory,
      );
      expect(
        await LinuxProjectActivityMonitor().inspect(project),
        ProjectActivityState.active,
      );
    } finally {
      child?.kill();
      if (child != null) await child.exitCode;
      await directory.delete(recursive: true);
    }
  });

  group('project activity', () {
    final Project project = Project(
      id: 'test',
      name: 'program',
      originLessonId: 'test',
      createdAt: DateTime.utc(2026),
      kind: ProjectKind.definitive,
      directory: Directory('/tmp/世界 dir'),
    );

    LinuxProjectActivityMonitor monitor(
      ScriptedReader reader,
      ScriptedPids pids,
    ) => LinuxProjectActivityMonitor(
      procReader: reader,
      processInspector: pids,
      resolveDirectory: (String path) async => path,
    );

    test('verified running project executable is active', () async {
      final ScriptedReader reader = ScriptedReader(stableSteps());
      expect(
        await monitor(
          reader,
          ScriptedPids(<List<int>>[
            <int>[123],
          ]),
        ).inspect(project),
        ProjectActivityState.active,
      );
      expect(reader.index, reader.steps.length);
    });

    test(
      'historical VS Code arguments are not live workspace evidence',
      () async {
        const String codeArgs = 'code\u0000/tmp/世界 dir\u0000';
        final ScriptedReader reader = ScriptedReader(
          stableSteps(
            firstExe: '/usr/bin/code',
            secondExe: '/usr/bin/code',
            firstCmdline: codeArgs,
            secondCmdline: codeArgs,
          ),
        );
        expect(
          await monitor(
            reader,
            ScriptedPids(<List<int>>[
              <int>[123],
            ]),
          ).inspect(project),
          ProjectActivityState.inactive,
        );
        expect(reader.index, reader.steps.length);
      },
    );

    for (final String unrelated in <String>[
      '/tmp/世界 dir/Program',
      '/tmp/世界 dir-copy/program',
    ]) {
      test('unrelated executable $unrelated is not Active', () async {
        final ScriptedReader reader = ScriptedReader(
          stableSteps(firstExe: unrelated, secondExe: unrelated),
        );
        expect(
          await monitor(
            reader,
            ScriptedPids(<List<int>>[
              <int>[123],
            ]),
          ).inspect(project),
          ProjectActivityState.inactive,
        );
        expect(reader.index, reader.steps.length);
      });
    }

    test('verified active overrides an unrelated permission failure', () async {
      final ScriptedReader reader = ScriptedReader(<(String, Object?)>[
        ('stat:456', const FileSystemException('Permission denied')),
        ...stableSteps(),
      ]);
      expect(
        await monitor(
          reader,
          ScriptedPids(<List<int>>[
            <int>[456, 123],
          ]),
        ).inspect(project),
        ProjectActivityState.active,
      );
      expect(reader.index, reader.steps.length);
    });

    test('PID reuse prevents an apparent executable match', () async {
      final ScriptedReader reader = ScriptedReader(
        stableSteps(secondStat: stat(123, 'program', 43)),
      );
      expect(
        await monitor(
          reader,
          ScriptedPids(<List<int>>[
            <int>[123],
          ]),
        ).inspect(project),
        ProjectActivityState.unknown,
      );
      expect(reader.index, reader.steps.length);
    });

    test('repeated scans do not reuse old activity', () async {
      final ScriptedReader reader = ScriptedReader(stableSteps());
      final ScriptedPids pids = ScriptedPids(<List<int>>[
        <int>[123],
        <int>[],
      ]);
      final LinuxProjectActivityMonitor activity = monitor(reader, pids);
      expect(await activity.inspect(project), ProjectActivityState.active);
      expect(await activity.inspect(project), ProjectActivityState.inactive);
      expect(pids.index, 2);
      expect(reader.index, reader.steps.length);
    });
  });
}
