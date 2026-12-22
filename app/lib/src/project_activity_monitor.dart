import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:path/path.dart' as p;

import 'models.dart';
import 'vscode_integration.dart';

abstract interface class ProjectActivityMonitor {
  Future<ProjectActivityState> inspect(Project project);
}

abstract interface class ProjectActivityDiagnosticSource {
  ProjectActivityDiagnostic? get latestDiagnostic;
}

abstract interface class ProcFilesystemReader {
  Future<String?> readStat(int pid);
  Future<String?> readStatus(int pid);
  Future<String?> readExe(int pid);
  Future<String?> readCmdline(int pid);
  Future<String?> readCwd(int pid);
  Future<int?> readStartTime(int pid);
}

abstract interface class ProcessInspector {
  Future<List<int>> listPids();
}

class LinuxProcStatRecord {
  const LinuxProcStatRecord({
    required this.pid,
    required this.commandName,
    required this.state,
    required this.parentPid,
    required this.startTimeTicks,
  });

  final int pid;
  final String commandName;
  final String state;
  final int parentPid;
  final int startTimeTicks;
}

class LinuxProcStatParser {
  const LinuxProcStatParser();

  LinuxProcStatRecord? parse(String record, {int? expectedPid}) {
    final Match? match = RegExp(
      r'^(\d+) \((.*)\) ([A-Za-z]) (.*)$',
      dotAll: true,
    ).firstMatch(record.trimRight());
    if (match == null) return null;
    final int? pid = int.tryParse(match[1]!);
    final String state = match[3]!;
    if (pid == null ||
        pid <= 0 ||
        (expectedPid != null && pid != expectedPid) ||
        !'RSDZTXxKWPI'.contains(state) && state != 't') {
      return null;
    }
    final List<String> fields = match[4]!.trim().split(RegExp(r'\s+'));
    if (fields.length < 19 ||
        fields
            .take(19)
            .any((String field) => !RegExp(r'^-?\d+$').hasMatch(field))) {
      return null;
    }
    final int? parentPid = int.tryParse(fields[0]);
    final int? startTime = int.tryParse(fields[18]);
    if (parentPid == null ||
        parentPid < 0 ||
        startTime == null ||
        startTime < 0) {
      return null;
    }
    return LinuxProcStatRecord(
      pid: pid,
      commandName: match[2]!,
      state: state,
      parentPid: parentPid,
      startTimeTicks: startTime,
    );
  }
}

class LinuxProcFilesystemReader
    implements ProcFilesystemReader, ProcessInspector {
  LinuxProcFilesystemReader({Directory? procDirectory})
    : _procDirectory = procDirectory ?? Directory('/proc');

  final Directory _procDirectory;

  String _path(int pid, String name) => '${_procDirectory.path}/$pid/$name';

  @override
  Future<List<int>> listPids() async {
    final List<int> pids = <int>[];
    await for (final FileSystemEntity entity in _procDirectory.list(
      followLinks: false,
    )) {
      if (entity is! Directory) continue;
      final String name = entity.uri.pathSegments
          .where((String segment) => segment.isNotEmpty)
          .last;
      if (!RegExp(r'^\d+$').hasMatch(name)) continue;
      final int? pid = int.tryParse(name);
      if (pid != null && pid > 0) pids.add(pid);
    }
    pids.sort();
    return pids;
  }

  @override
  Future<String> readStat(int pid) => File(_path(pid, 'stat')).readAsString();

  @override
  Future<String> readStatus(int pid) =>
      File(_path(pid, 'status')).readAsString();

  @override
  Future<String> readExe(int pid) => Link(_path(pid, 'exe')).target();

  @override
  Future<String> readCwd(int pid) => Link(_path(pid, 'cwd')).target();

  @override
  Future<String> readCmdline(int pid) async =>
      utf8.decode(await File(_path(pid, 'cmdline')).readAsBytes());

  @override
  Future<int?> readStartTime(int pid) async => const LinuxProcStatParser()
      .parse(await readStat(pid), expectedPid: pid)
      ?.startTimeTicks;
}

class LinuxProcessSnapshot {
  const LinuxProcessSnapshot({
    required this.stat,
    required this.executable,
    required this.arguments,
    required this.workingDirectory,
    required this.parentPidStable,
    this.tracerPid,
    this.tracerStartTimeTicks,
    this.debuggerFailure,
  });

  final LinuxProcStatRecord stat;
  final String executable;
  final List<String> arguments;
  final String workingDirectory;
  final bool parentPidStable;
  final int? tracerPid;
  final int? tracerStartTimeTicks;
  final LinuxProcInspectionFailureKind? debuggerFailure;
}

enum LinuxProcInspectionFailureKind {
  processDisappeared,
  malformedRecord,
  permissionDenied,
  pidReused,
  missingExecutable,
  missingCommandLine,
  contradictoryObservations,
  debuggerEvidenceUnavailable,
  unavailable,
}

class LinuxProcStatusParser {
  const LinuxProcStatusParser();

  int parseTracerPid(String status) {
    final List<String> entries = status
        .split('\n')
        .where((String line) => line.startsWith('TracerPid:'))
        .toList();
    if (entries.length != 1) {
      throw const FormatException('status has no unique TracerPid field');
    }
    final String value = entries.single.substring('TracerPid:'.length).trim();
    if (!RegExp(r'^\d+$').hasMatch(value)) {
      throw const FormatException('status TracerPid is malformed');
    }
    final int? tracerPid = int.tryParse(value);
    if (tracerPid == null || tracerPid < 0) {
      throw const FormatException('status TracerPid is invalid');
    }
    return tracerPid;
  }
}

class _TracerPidObservation {
  const _TracerPidObservation(this.pid, this.startTimeTicks, this.failure);

  final int? pid;
  final int? startTimeTicks;
  final LinuxProcInspectionFailureKind? failure;
}

class LinuxProcInspectionException implements Exception {
  const LinuxProcInspectionException(
    this.pid,
    this.reason, {
    this.kind = LinuxProcInspectionFailureKind.unavailable,
    this.observedExecutable,
  });

  final int pid;
  final String reason;
  final LinuxProcInspectionFailureKind kind;
  final String? observedExecutable;

  @override
  String toString() => 'Process $pid: $reason';
}

class LinuxProcProcessInspector {
  const LinuxProcProcessInspector(this.reader);

  final ProcFilesystemReader reader;

  bool _isStopped(String state) => state == 'T' || state == 't';

  LinuxProcInspectionFailureKind _failureKind(FileSystemException error) {
    final String message = '${error.message} ${error.osError?.message ?? ''}'
        .toLowerCase();
    if (error.osError?.errorCode == 13 ||
        message.contains('permission denied')) {
      return LinuxProcInspectionFailureKind.permissionDenied;
    }
    if (error.osError?.errorCode == 2 ||
        message.contains('no such file') ||
        message.contains('does not exist')) {
      return LinuxProcInspectionFailureKind.processDisappeared;
    }
    return LinuxProcInspectionFailureKind.unavailable;
  }

  Future<_TracerPidObservation> _readTracerPid(int pid) async {
    try {
      final String? status = await reader.readStatus(pid);
      if (status == null) {
        return const _TracerPidObservation(
          null,
          null,
          LinuxProcInspectionFailureKind.debuggerEvidenceUnavailable,
        );
      }
      final int tracerPid = const LinuxProcStatusParser().parseTracerPid(
        status,
      );
      if (tracerPid == 0) {
        return const _TracerPidObservation(0, null, null);
      }
      final int? tracerStartTime = await reader.readStartTime(tracerPid);
      if (tracerStartTime == null) {
        return const _TracerPidObservation(
          null,
          null,
          LinuxProcInspectionFailureKind.debuggerEvidenceUnavailable,
        );
      }
      return _TracerPidObservation(tracerPid, tracerStartTime, null);
    } on FileSystemException catch (error) {
      final String message = '${error.message} ${error.osError?.message ?? ''}'
          .toLowerCase();
      final bool permissionDenied =
          error.osError?.errorCode == 13 ||
          message.contains('permission denied');
      return _TracerPidObservation(
        null,
        null,
        permissionDenied
            ? LinuxProcInspectionFailureKind.permissionDenied
            : LinuxProcInspectionFailureKind.debuggerEvidenceUnavailable,
      );
    } on FormatException {
      return const _TracerPidObservation(
        null,
        null,
        LinuxProcInspectionFailureKind.malformedRecord,
      );
    }
  }

  Future<LinuxProcessSnapshot> inspect(
    int pid, {
    LinuxProcStatRecord? initialStat,
    String? initialExecutable,
  }) async {
    const LinuxProcStatParser parser = LinuxProcStatParser();
    final LinuxProcStatRecord first;
    if (initialStat != null) {
      first = initialStat;
    } else {
      final String? firstStat = await reader.readStat(pid);
      final LinuxProcStatRecord? parsed = firstStat == null
          ? null
          : parser.parse(firstStat, expectedPid: pid);
      if (firstStat == null) {
        throw LinuxProcInspectionException(
          pid,
          'process disappeared before stat',
          kind: LinuxProcInspectionFailureKind.processDisappeared,
        );
      }
      if (parsed == null) {
        throw LinuxProcInspectionException(
          pid,
          'malformed stat',
          kind: LinuxProcInspectionFailureKind.malformedRecord,
        );
      }
      first = parsed;
    }
    final bool firstStopped = _isStopped(first.state);
    final _TracerPidObservation? firstTracer = firstStopped
        ? await _readTracerPid(pid)
        : null;
    final String? executable =
        initialExecutable ?? await reader.readExe(pid);
    final String? cmdline;
    final String? cwd;
    try {
      cmdline = await reader.readCmdline(pid);
      cwd = await reader.readCwd(pid);
    } on FileSystemException catch (error) {
      throw LinuxProcInspectionException(
        pid,
        'process evidence became inaccessible',
        kind: _failureKind(error),
        observedExecutable: executable,
      );
    }
    if (executable == null || executable.isEmpty) {
      throw LinuxProcInspectionException(
        pid,
        'missing executable evidence',
        kind: LinuxProcInspectionFailureKind.missingExecutable,
      );
    }
    if (cmdline == null) {
      throw LinuxProcInspectionException(
        pid,
        'missing command-line evidence',
        kind: LinuxProcInspectionFailureKind.missingCommandLine,
        observedExecutable: executable,
      );
    }
    if (cwd == null || cwd.isEmpty) {
      throw LinuxProcInspectionException(
        pid,
        'missing working-directory evidence',
        kind: LinuxProcInspectionFailureKind.unavailable,
        observedExecutable: executable,
      );
    }
    if (cmdline.isNotEmpty && !cmdline.endsWith('\u0000')) {
      throw LinuxProcInspectionException(
        pid,
        'malformed command-line record',
        kind: LinuxProcInspectionFailureKind.malformedRecord,
        observedExecutable: executable,
      );
    }
    final String? finalExecutable;
    final String? finalCmdline;
    final String? finalCwd;
    final _TracerPidObservation? lastTracer;
    final String? lastStat;
    try {
      finalExecutable = await reader.readExe(pid);
      finalCmdline = await reader.readCmdline(pid);
      finalCwd = await reader.readCwd(pid);
      lastTracer = firstStopped ? await _readTracerPid(pid) : null;
      lastStat = await reader.readStat(pid);
    } on FileSystemException catch (error) {
      throw LinuxProcInspectionException(
        pid,
        'process identity evidence became inaccessible',
        kind: _failureKind(error),
        observedExecutable: executable,
      );
    }
    final LinuxProcStatRecord? last = lastStat == null
        ? null
        : parser.parse(lastStat, expectedPid: pid);
    if (lastStat == null) {
      throw LinuxProcInspectionException(
        pid,
        'process disappeared during final identity check',
        kind: LinuxProcInspectionFailureKind.processDisappeared,
        observedExecutable: executable,
      );
    }
    if (last == null) {
      throw LinuxProcInspectionException(
        pid,
        'malformed final stat',
        kind: LinuxProcInspectionFailureKind.malformedRecord,
        observedExecutable: executable,
      );
    }
    if (first.startTimeTicks != last.startTimeTicks) {
      throw LinuxProcInspectionException(
        pid,
        'PID start identity changed',
        kind: LinuxProcInspectionFailureKind.pidReused,
        observedExecutable: executable,
      );
    }
    if (executable != finalExecutable ||
        cmdline != finalCmdline ||
        cwd != finalCwd) {
      throw LinuxProcInspectionException(
        pid,
        'process identity changed during inspection',
        kind: LinuxProcInspectionFailureKind.contradictoryObservations,
        observedExecutable: executable,
      );
    }
    LinuxProcInspectionFailureKind? debuggerFailure;
    int? tracerPid;
    int? tracerStartTimeTicks;
    if (firstStopped) {
      final _TracerPidObservation firstObservation = firstTracer!;
      final _TracerPidObservation lastObservation = lastTracer!;
      debuggerFailure = firstObservation.failure ?? lastObservation.failure;
      if (debuggerFailure == null) {
        if (firstObservation.pid != lastObservation.pid ||
            firstObservation.startTimeTicks != lastObservation.startTimeTicks ||
            (first.state == 't' && firstObservation.pid == 0)) {
          debuggerFailure =
              LinuxProcInspectionFailureKind.contradictoryObservations;
        } else {
          tracerPid = lastObservation.pid;
          tracerStartTimeTicks = lastObservation.startTimeTicks;
        }
      }
    } else if (_isStopped(last.state)) {
      debuggerFailure =
          LinuxProcInspectionFailureKind.debuggerEvidenceUnavailable;
    }
    return LinuxProcessSnapshot(
      stat: last,
      executable: executable,
      arguments: cmdline.isEmpty
          ? const <String>[]
          : List<String>.unmodifiable(
              cmdline.substring(0, cmdline.length - 1).split('\u0000'),
            ),
      workingDirectory: cwd,
      parentPidStable: first.parentPid == last.parentPid,
      tracerPid: tracerPid,
      tracerStartTimeTicks: tracerStartTimeTicks,
      debuggerFailure: debuggerFailure,
    );
  }
}

class _LinuxProcessIdentity {
  const _LinuxProcessIdentity(this.pid, this.startTimeTicks);

  final int pid;
  final int startTimeTicks;

  @override
  bool operator ==(Object other) =>
      other is _LinuxProcessIdentity &&
      other.pid == pid &&
      other.startTimeTicks == startTimeTicks;

  @override
  int get hashCode => Object.hash(pid, startTimeTicks);
}

class _ProjectLineageState {
  int generation = 0;
  int nextInspection = 0;
  int latestCommittedInspection = 0;
  final Map<int, _LinuxProcessIdentity> knownIdentityByPid =
      <int, _LinuxProcessIdentity>{};
  final Map<int, int> knownPidGeneration = <int, int>{};
  final Map<_LinuxProcessIdentity, Set<_LinuxProcessIdentity>> rootsByProcess =
      <_LinuxProcessIdentity, Set<_LinuxProcessIdentity>>{};
  final Map<_LinuxProcessIdentity, int> parentPidByProcess =
      <_LinuxProcessIdentity, int>{};
  final Map<_LinuxProcessIdentity, _LinuxProcessIdentity?>
  parentIdentityByProcess = <_LinuxProcessIdentity, _LinuxProcessIdentity?>{};
  final Map<_LinuxProcessIdentity, int> lastSeenGeneration =
      <_LinuxProcessIdentity, int>{};
}

class _LinuxProcessScreen {
  const _LinuxProcessScreen({
    required this.pid,
    this.stat,
    this.executable,
    this.failure,
  });

  final int pid;
  final LinuxProcStatRecord? stat;
  final String? executable;
  final LinuxProcInspectionException? failure;
}

class LinuxProjectActivityMonitor
    implements ProjectActivityMonitor, ProjectActivityDiagnosticSource {
  LinuxProjectActivityMonitor({
    ProcFilesystemReader? procReader,
    ProcessInspector? processInspector,
    Future<String> Function(String)? resolveDirectory,
    int? screeningConcurrency,
  }) : _reader = procReader ?? LinuxProcFilesystemReader(),
       _processInspector = processInspector ?? LinuxProcFilesystemReader(),
       _resolveDirectory =
           resolveDirectory ??
           ((String path) => Directory(path).resolveSymbolicLinks()),
       _screeningConcurrency =
           screeningConcurrency ??
           (procReader == null && processInspector == null ? 32 : 0);

  final ProcFilesystemReader _reader;
  final ProcessInspector _processInspector;
  final Future<String> Function(String) _resolveDirectory;
  final int _screeningConcurrency;
  final Map<String, _ProjectLineageState> _lineageByExecutable =
      <String, _ProjectLineageState>{};
  ProjectActivityDiagnostic? _latestDiagnostic;
  static const int _lineageRetentionScans = 8;
  static const int _maxTrackedProjects = 8;
  static const int _maxTrackedProcesses = 2048;
  static const int _maxLineageRootsPerProcess = 64;

  @override
  ProjectActivityDiagnostic? get latestDiagnostic => _latestDiagnostic;

  ProjectActivityDiagnostic _diagnostic(
    String code,
    ProjectActivityState classification,
  ) {
    return switch (code) {
      'DIAG-01' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Project executable is running; restoration is disabled.',
        evidence: const <String>['Verified matching project executable.'],
        nextAction: 'Close the project program or debugger before restoring.',
      ),
      'DIAG-02' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Process inspection is unavailable.',
        evidence: const <String>[
          'Required Linux process evidence could not be read.',
        ],
        uncertaintyReason: 'Linux process evidence could not be read.',
        nextAction: 'Retry when process inspection is available.',
      ),
      'DIAG-03' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Some process evidence is inaccessible. PiD cannot establish whether the selected project is active.',
        evidence: const <String>[
          'Linux restricted access to one or more process observations.',
        ],
        uncertaintyReason: "The available evidence cannot establish the selected project's activity status.",
        nextAction: 'No action required. Restoration remains unavailable until project inactivity can be verified.',
      ),
      'DIAG-04' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'A process disappeared during inspection.',
        evidence: const <String>[
          'A process changed while its evidence was being read.',
        ],
        uncertaintyReason: 'The process snapshot was incomplete.',
        nextAction: 'Retry activity inspection.',
      ),
      'DIAG-05' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'A PID changed identity during inspection.',
        evidence: const <String>['The process start identity changed.'],
        uncertaintyReason: 'PID reuse prevents a safe process match.',
        nextAction: 'Retry activity inspection.',
      ),
      'DIAG-06' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'A Linux process record was malformed.',
        evidence: const <String>['A process record could not be parsed.'],
        uncertaintyReason: 'The process identity could not be verified.',
        nextAction: 'Retry activity inspection.',
      ),
      'DIAG-07' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Executable evidence is missing.',
        evidence: const <String>['A process executable could not be verified.'],
        uncertaintyReason: 'The process executable could not be verified.',
        nextAction: 'Retry activity inspection.',
      ),
      'DIAG-08' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Command-line evidence is missing.',
        evidence: const <String>[
          'A complete process snapshot was unavailable.',
        ],
        uncertaintyReason: 'The process snapshot is incomplete.',
        nextAction: 'Retry activity inspection.',
      ),
      'DIAG-09' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Process observations contradicted each other.',
        evidence: const <String>[
          'Repeated process identity observations did not match.',
        ],
        uncertaintyReason: 'The process changed during inspection.',
        nextAction: 'Retry activity inspection.',
      ),
      'DIAG-10' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'No project executable was verified.',
        evidence: const <String>[
          'Process scan completed without a verified project executable.',
        ],
        uncertaintyReason:
            'Process evidence cannot establish current workspace status.',
        nextAction: 'Verify the workspace state before restoring.',
      ),
      'DIAG-11' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'Current VS Code workspace status is unavailable.',
        evidence: const <String>[
          'VS Code is running, but current workspace state is unavailable.',
        ],
        uncertaintyReason:
            'Process arguments do not prove which workspace is currently open.',
        nextAction:
            'Verify that the project workspace is closed before restoring.',
      ),
      'DIAG-12' => ProjectActivityDiagnostic(
        code: code,
        classification: classification,
        summary: 'No Original-specific activity was verified.',
        evidence: const <String>[
          'Process inspection completed without a verified project executable or lineage.',
        ],
        nextAction: 'The Original sandbox may be refreshed.',
      ),
      _ => throw ArgumentError.value(code, 'code', 'Unknown diagnostic code'),
    };
  }

  ProjectActivityState _complete(
    String code,
    ProjectActivityState classification,
  ) {
    _latestDiagnostic = _diagnostic(code, classification);
    return classification;
  }

  String _diagnosticCodeForFailure(LinuxProcInspectionFailureKind kind) =>
      switch (kind) {
        LinuxProcInspectionFailureKind.processDisappeared => 'DIAG-04',
        LinuxProcInspectionFailureKind.malformedRecord => 'DIAG-06',
        LinuxProcInspectionFailureKind.permissionDenied => 'DIAG-03',
        LinuxProcInspectionFailureKind.pidReused => 'DIAG-05',
        LinuxProcInspectionFailureKind.missingExecutable => 'DIAG-07',
        LinuxProcInspectionFailureKind.missingCommandLine => 'DIAG-08',
        LinuxProcInspectionFailureKind.contradictoryObservations => 'DIAG-09',
        LinuxProcInspectionFailureKind.debuggerEvidenceUnavailable => 'DIAG-02',
        LinuxProcInspectionFailureKind.unavailable => 'DIAG-02',
      };

  void _pruneLineage(_ProjectLineageState state, int generation) {
    final Set<_LinuxProcessIdentity> expired = state.lastSeenGeneration.entries
        .where(
          (MapEntry<_LinuxProcessIdentity, int> entry) =>
              generation - entry.value > _lineageRetentionScans,
        )
        .map((MapEntry<_LinuxProcessIdentity, int> entry) => entry.key)
        .toSet();
    for (final _LinuxProcessIdentity identity in expired) {
      state.lastSeenGeneration.remove(identity);
      state.rootsByProcess.remove(identity);
      state.parentPidByProcess.remove(identity);
      state.parentIdentityByProcess.remove(identity);
      state.knownIdentityByPid.remove(identity.pid);
      state.knownPidGeneration.remove(identity.pid);
    }
    for (final Set<_LinuxProcessIdentity> roots
        in state.rootsByProcess.values) {
      roots.removeAll(expired);
    }
    final List<_LinuxProcessIdentity> tracked =
        state.lastSeenGeneration.keys.toList()..sort(
          (_LinuxProcessIdentity left, _LinuxProcessIdentity right) => state
              .lastSeenGeneration[left]!
              .compareTo(state.lastSeenGeneration[right]!),
        );
    if (tracked.length > _maxTrackedProcesses) {
      final Set<_LinuxProcessIdentity> excess = tracked
          .take(tracked.length - _maxTrackedProcesses)
          .toSet();
      for (final _LinuxProcessIdentity identity in excess) {
        state.lastSeenGeneration.remove(identity);
        state.rootsByProcess.remove(identity);
        state.parentPidByProcess.remove(identity);
        state.parentIdentityByProcess.remove(identity);
        if (state.knownIdentityByPid[identity.pid] == identity) {
          state.knownIdentityByPid.remove(identity.pid);
          state.knownPidGeneration.remove(identity.pid);
        }
      }
      for (final Set<_LinuxProcessIdentity> roots
          in state.rootsByProcess.values) {
        roots.removeAll(excess);
      }
    }
  }

  Set<_LinuxProcessIdentity> _recordLineage(
    _ProjectLineageState state,
    int inspection,
    List<LinuxProcessSnapshot> processes,
    String projectExecutable,
  ) {
    if (inspection < state.latestCommittedInspection) {
      return <_LinuxProcessIdentity>{
        for (final LinuxProcessSnapshot process in processes)
          if ((state.rootsByProcess[_LinuxProcessIdentity(
                    process.stat.pid,
                    process.stat.startTimeTicks,
                  )] ??
                  const <_LinuxProcessIdentity>{})
              .isNotEmpty)
            _LinuxProcessIdentity(
              process.stat.pid,
              process.stat.startTimeTicks,
            ),
      };
    }
    state.latestCommittedInspection = inspection;
    state.generation++;
    final int generation = state.generation;
    _pruneLineage(state, generation);

    final Map<int, _LinuxProcessIdentity> identitiesByPid =
        <int, _LinuxProcessIdentity>{
          for (final LinuxProcessSnapshot process in processes)
            process.stat.pid: _LinuxProcessIdentity(
              process.stat.pid,
              process.stat.startTimeTicks,
            ),
        };
    final Set<int> reusedPids = <int>{};
    final Set<_LinuxProcessIdentity> invalidated = <_LinuxProcessIdentity>{};
    for (final MapEntry<int, _LinuxProcessIdentity> entry
        in identitiesByPid.entries) {
      final _LinuxProcessIdentity? previous =
          state.knownIdentityByPid[entry.key];
      final int? previousGeneration = state.knownPidGeneration[entry.key];
      if (previous != null &&
          previous != entry.value &&
          previousGeneration != null &&
          generation - previousGeneration <= _lineageRetentionScans) {
        reusedPids.add(entry.key);
        invalidated.add(previous);
      }
      state.knownIdentityByPid[entry.key] = entry.value;
      state.knownPidGeneration[entry.key] = generation;
    }
    for (final _LinuxProcessIdentity identity in invalidated) {
      state.rootsByProcess.remove(identity);
      state.parentPidByProcess.remove(identity);
      state.parentIdentityByProcess.remove(identity);
      state.lastSeenGeneration.remove(identity);
    }
    for (final Set<_LinuxProcessIdentity> roots
        in state.rootsByProcess.values) {
      roots.removeAll(invalidated);
    }

    final Set<_LinuxProcessIdentity> unstable = <_LinuxProcessIdentity>{};
    for (final LinuxProcessSnapshot process in processes) {
      final _LinuxProcessIdentity identity = identitiesByPid[process.stat.pid]!;
      final int? previousParentPid = state.parentPidByProcess[identity];
      final _LinuxProcessIdentity? previousParentIdentity =
          state.parentIdentityByProcess[identity];
      bool stableRelation = process.parentPidStable;
      if (previousParentPid != null &&
          previousParentPid != process.stat.parentPid) {
        final bool oldParentStillSame =
            previousParentIdentity != null &&
            identitiesByPid[previousParentPid] == previousParentIdentity;
        if (oldParentStillSame || reusedPids.contains(previousParentPid)) {
          stableRelation = false;
        }
      }
      if (reusedPids.contains(process.stat.parentPid)) {
        stableRelation = false;
      }
      if (!stableRelation) {
        unstable.add(identity);
        state.rootsByProcess.remove(identity);
      } else {
        state.rootsByProcess.putIfAbsent(
          identity,
          () => <_LinuxProcessIdentity>{},
        );
      }
      state.lastSeenGeneration[identity] = generation;
    }

    for (final LinuxProcessSnapshot process in processes) {
      final _LinuxProcessIdentity identity = identitiesByPid[process.stat.pid]!;
      if (p.posix.normalize(_stripDeleted(process.executable)) ==
          projectExecutable) {
        state.rootsByProcess
            .putIfAbsent(identity, () => <_LinuxProcessIdentity>{})
            .add(identity);
      }
    }
    for (int pass = 0; pass < processes.length; pass++) {
      bool changed = false;
      for (final LinuxProcessSnapshot process in processes) {
        final _LinuxProcessIdentity identity =
            identitiesByPid[process.stat.pid]!;
        if (unstable.contains(identity)) continue;
        final int parentPid = process.stat.parentPid;
        final _LinuxProcessIdentity? parentIdentity =
            identitiesByPid[parentPid];
        if (parentIdentity == null || reusedPids.contains(parentPid)) continue;
        final Set<_LinuxProcessIdentity> parentRoots =
            state.rootsByProcess[parentIdentity] ??
            const <_LinuxProcessIdentity>{};
        if (parentRoots.isEmpty) continue;
        final Set<_LinuxProcessIdentity> processRoots = state.rootsByProcess
            .putIfAbsent(identity, () => <_LinuxProcessIdentity>{});
        for (final _LinuxProcessIdentity root in parentRoots) {
          if (processRoots.length >= _maxLineageRootsPerProcess) break;
          if (processRoots.add(root)) changed = true;
        }
      }
      if (!changed) break;
    }
    for (final LinuxProcessSnapshot process in processes) {
      final _LinuxProcessIdentity identity = identitiesByPid[process.stat.pid]!;
      if (!process.parentPidStable) continue;
      state.parentPidByProcess[identity] = process.stat.parentPid;
      final _LinuxProcessIdentity? parentIdentity =
          identitiesByPid[process.stat.parentPid];
      if (parentIdentity != null) {
        state.parentIdentityByProcess[identity] = parentIdentity;
      } else if (!state.parentIdentityByProcess.containsKey(identity)) {
        state.parentIdentityByProcess[identity] = null;
      }
    }
    return <_LinuxProcessIdentity>{
      for (final LinuxProcessSnapshot process in processes)
        if ((state.rootsByProcess[identitiesByPid[process.stat.pid]] ??
                const <_LinuxProcessIdentity>{})
            .isNotEmpty)
          identitiesByPid[process.stat.pid]!,
    };
  }

  String _stripDeleted(String executable) => executable.endsWith(' (deleted)')
      ? executable.substring(0, executable.length - ' (deleted)'.length)
      : executable;

  _ProjectLineageState _lineageFor(String projectExecutable) {
    _ProjectLineageState? state = _lineageByExecutable[projectExecutable];
    if (state != null) return state;
    if (_lineageByExecutable.length >= _maxTrackedProjects) {
      _lineageByExecutable.remove(_lineageByExecutable.keys.first);
    }
    state = _ProjectLineageState();
    _lineageByExecutable[projectExecutable] = state;
    return state;
  }

  String _diagnosticCodeForFileSystemError(
    FileSystemException error, {
    required bool processEntry,
  }) {
    final String message = '${error.message} ${error.osError?.message ?? ''}'
        .toLowerCase();
    if (error.osError?.errorCode == 13 ||
        message.contains('permission denied')) {
      return 'DIAG-03';
    }
    if (processEntry &&
        (error.osError?.errorCode == 2 ||
            message.contains('no such file') ||
            message.contains('does not exist'))) {
      return 'DIAG-04';
    }
    return 'DIAG-02';
  }

  Future<_LinuxProcessScreen> _screenProcess(int pid) async {
    final LinuxProcStatRecord stat;
    try {
      final String? statText = await _reader.readStat(pid);
      if (statText == null) {
        return _LinuxProcessScreen(
          pid: pid,
          failure: LinuxProcInspectionException(
            pid,
            'process disappeared before stat',
            kind: LinuxProcInspectionFailureKind.processDisappeared,
          ),
        );
      }
      final LinuxProcStatRecord? parsed = const LinuxProcStatParser().parse(
        statText,
        expectedPid: pid,
      );
      if (parsed == null) {
        return _LinuxProcessScreen(
          pid: pid,
          failure: LinuxProcInspectionException(
            pid,
            'malformed stat',
            kind: LinuxProcInspectionFailureKind.malformedRecord,
          ),
        );
      }
      stat = parsed;
    } on FileSystemException catch (error) {
      final String code = _diagnosticCodeForFileSystemError(
        error,
        processEntry: true,
      );
      final LinuxProcInspectionFailureKind kind = code == 'DIAG-03'
          ? LinuxProcInspectionFailureKind.permissionDenied
          : code == 'DIAG-04'
          ? LinuxProcInspectionFailureKind.processDisappeared
          : LinuxProcInspectionFailureKind.unavailable;
      return _LinuxProcessScreen(
        pid: pid,
        failure: LinuxProcInspectionException(
          pid,
          'process screen failed',
          kind: kind,
        ),
      );
    } on FormatException {
      return _LinuxProcessScreen(
        pid: pid,
        failure: LinuxProcInspectionException(
          pid,
          'malformed stat',
          kind: LinuxProcInspectionFailureKind.malformedRecord,
        ),
      );
    }
    try {
      final String? executable = await _reader.readExe(pid);
      if (executable == null || executable.isEmpty) {
        return _LinuxProcessScreen(
          pid: pid,
          stat: stat,
          failure: LinuxProcInspectionException(
            pid,
            'missing executable evidence',
            kind: LinuxProcInspectionFailureKind.missingExecutable,
          ),
        );
      }
      return _LinuxProcessScreen(
        pid: pid,
        stat: stat,
        executable: executable,
      );
    } on FileSystemException catch (error) {
      final String code = _diagnosticCodeForFileSystemError(
        error,
        processEntry: true,
      );
      final LinuxProcInspectionFailureKind kind = code == 'DIAG-03'
          ? LinuxProcInspectionFailureKind.permissionDenied
          : code == 'DIAG-04'
          ? LinuxProcInspectionFailureKind.processDisappeared
          : LinuxProcInspectionFailureKind.unavailable;
      return _LinuxProcessScreen(
        pid: pid,
        stat: stat,
        failure: LinuxProcInspectionException(
          pid,
          'process screen failed',
          kind: kind,
        ),
      );
    } on FormatException {
      return _LinuxProcessScreen(
        pid: pid,
        stat: stat,
        failure: LinuxProcInspectionException(
          pid,
          'malformed stat',
          kind: LinuxProcInspectionFailureKind.malformedRecord,
        ),
      );
    }
  }

  Future<List<_LinuxProcessScreen>> _screenProcesses(List<int> pids) async {
    final List<_LinuxProcessScreen> screens = <_LinuxProcessScreen>[];
    final int concurrency = _screeningConcurrency < 1
        ? 1
        : _screeningConcurrency > 64
        ? 64
        : _screeningConcurrency;
    for (int offset = 0; offset < pids.length; offset += concurrency) {
      final int end = offset + concurrency > pids.length
          ? pids.length
          : offset + concurrency;
      screens.addAll(
        await Future.wait(
          pids.sublist(offset, end).map(_screenProcess),
        ),
      );
    }
    return screens;
  }

  bool _matchesExecutableCommand(String? commandName, String executableName) =>
      commandName != null &&
      (commandName == executableName ||
          (commandName.length == 15 && executableName.startsWith(commandName)));

  Future<ProjectActivityState> _inspectScreenedProcesses(
    List<int> pids,
    String projectExecutable,
    _ProjectLineageState lineage,
    int inspection,
  ) async {
    final List<_LinuxProcessScreen> screens = await _screenProcesses(pids);
    final Map<int, _LinuxProcessScreen> screensByPid = <int, _LinuxProcessScreen>{
      for (final _LinuxProcessScreen screen in screens) screen.pid: screen,
    };
    final Set<int> relevantPids = <int>{};
    String? failureCode;

    for (final _LinuxProcessScreen screen in screens) {
      final _LinuxProcessIdentity? retainedIdentity =
          lineage.knownIdentityByPid[screen.pid];
      final bool retained = _hasRetainedOriginalLineage(
        lineage,
        screen.pid,
      );
      final bool exact =
          _isOriginalExecutable(screen.executable, projectExecutable);
      final LinuxProcInspectionFailureKind? failureKind =
          screen.failure?.kind;
      final bool inaccessiblePossibleProject =
          (failureKind ==
                  LinuxProcInspectionFailureKind.permissionDenied ||
              failureKind ==
                  LinuxProcInspectionFailureKind.missingExecutable ||
              failureKind == LinuxProcInspectionFailureKind.unavailable) &&
          screen.executable == null &&
          _matchesExecutableCommand(
            screen.stat?.commandName,
            p.posix.basename(projectExecutable),
          );
      if (retained || exact || inaccessiblePossibleProject) {
        relevantPids.add(screen.pid);
        if (retainedIdentity != null &&
            screen.stat != null &&
            screen.stat!.startTimeTicks != retainedIdentity.startTimeTicks) {
          failureCode ??= 'DIAG-05';
        }
        if (screen.failure != null) {
          failureCode ??= _diagnosticCodeForFailure(screen.failure!.kind);
        }
      }
    }

    bool addedDescendant;
    do {
      addedDescendant = false;
      for (final _LinuxProcessScreen screen in screens) {
        if (screen.stat != null &&
            relevantPids.contains(screen.stat!.parentPid) &&
            relevantPids.add(screen.pid)) {
          addedDescendant = true;
        }
      }
    } while (addedDescendant);

    final List<LinuxProcessSnapshot> snapshots = <LinuxProcessSnapshot>[];
    bool directActivity = false;
    final LinuxProcProcessInspector inspector = LinuxProcProcessInspector(
      _reader,
    );
    Future<void> inspectRelevant(int pid) async {
      final _LinuxProcessScreen? screen = screensByPid[pid];
      try {
        final LinuxProcessSnapshot process = await inspector.inspect(
          pid,
          initialStat: screen?.stat,
          initialExecutable: screen?.executable,
        );
        snapshots.add(process);
        if (p.posix.normalize(_stripDeleted(process.executable)) ==
            projectExecutable) {
          directActivity = true;
        }
      } on LinuxProcInspectionException catch (error) {
        failureCode ??= _diagnosticCodeForFailure(error.kind);
      } on FileSystemException catch (error) {
        failureCode ??= _diagnosticCodeForFileSystemError(
          error,
          processEntry: true,
        );
      } on FormatException {
        failureCode ??= 'DIAG-06';
      }
    }

    final List<int> relevant = relevantPids.toList()..sort();
    for (final int pid in relevant) {
      await inspectRelevant(pid);
    }

    final Map<int, LinuxProcessSnapshot> snapshotsByPid =
        <int, LinuxProcessSnapshot>{
          for (final LinuxProcessSnapshot snapshot in snapshots)
            snapshot.stat.pid: snapshot,
        };
    final Set<int> tracerPids = <int>{
      for (final LinuxProcessSnapshot process in snapshots)
        if (process.tracerPid != null && process.tracerPid! > 0)
          process.tracerPid!,
    };
    tracerPids.removeAll(snapshotsByPid.keys);
    for (final int tracerPid in tracerPids) {
      final _LinuxProcessScreen? screen = screensByPid[tracerPid];
      try {
        snapshots.add(
          await inspector.inspect(
            tracerPid,
            initialStat: screen?.stat,
            initialExecutable: screen?.executable,
          ),
        );
      } on LinuxProcInspectionException catch (error) {
        failureCode ??= _diagnosticCodeForFailure(error.kind);
      } on FileSystemException catch (error) {
        failureCode ??= _diagnosticCodeForFileSystemError(
          error,
          processEntry: true,
        );
      } on FormatException {
        failureCode ??= 'DIAG-06';
      }
    }
    snapshotsByPid
      ..clear()
      ..addAll(<int, LinuxProcessSnapshot>{
        for (final LinuxProcessSnapshot snapshot in snapshots)
          snapshot.stat.pid: snapshot,
      });

    for (final LinuxProcessSnapshot process in snapshots) {
      final _LinuxProcessIdentity identity = _LinuxProcessIdentity(
        process.stat.pid,
        process.stat.startTimeTicks,
      );
      final bool matchingOriginal =
          p.posix.normalize(_stripDeleted(process.executable)) ==
          projectExecutable;
      final bool retained = _hasRetainedOriginalLineage(
        lineage,
        process.stat.pid,
      );
      final bool retainedRoot =
          retained &&
          (lineage.rootsByProcess[identity]?.contains(identity) ?? false);
      if (retainedRoot && !matchingOriginal) {
        failureCode ??= 'DIAG-09';
      }
      if (!process.parentPidStable && (retained || matchingOriginal)) {
        failureCode ??= 'DIAG-09';
      }
      final int? previousParent = lineage.parentPidByProcess[identity];
      if (retained &&
          previousParent != null &&
          previousParent != process.stat.parentPid) {
        failureCode ??= 'DIAG-09';
      }
      if (process.debuggerFailure != null &&
          (retained || matchingOriginal)) {
        failureCode ??= _diagnosticCodeForFailure(process.debuggerFailure!);
      }
      final int? tracerPid = process.tracerPid;
      if (tracerPid != null && tracerPid > 0) {
        if (tracerPid == process.stat.pid &&
            (retained || matchingOriginal)) {
          failureCode ??= 'DIAG-09';
        }
        final LinuxProcessSnapshot? tracer = snapshotsByPid[tracerPid];
        if (tracer == null ||
            tracer.stat.startTimeTicks != process.tracerStartTimeTicks) {
          failureCode ??= 'DIAG-04';
        }
      }
    }

    final Set<_LinuxProcessIdentity> relevantProcesses = _recordLineage(
      lineage,
      inspection,
      snapshots,
      projectExecutable,
    );
    if (directActivity) {
      return _complete('DIAG-01', ProjectActivityState.active);
    }
    if (failureCode != null) {
      return _complete(failureCode!, ProjectActivityState.unknown);
    }
    if (relevantProcesses.isNotEmpty) {
      return _complete('DIAG-01', ProjectActivityState.active);
    }
    return _complete('DIAG-12', ProjectActivityState.inactive);
  }

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    _latestDiagnostic = null;
    if (project.name.isEmpty ||
        project.name == '.' ||
        project.name == '..' ||
        p.posix.basename(project.name) != project.name) {
      developer.log('Linux activity inspection received an invalid project.');
      return _complete('DIAG-02', ProjectActivityState.unknown);
    }
    final String projectDirectory;
    final List<int> pids;
    try {
      projectDirectory = await _resolveDirectory(
        project.directory.absolute.path,
      );
      if (!p.posix.isAbsolute(projectDirectory)) {
        developer.log('Linux activity inspection received a relative path.');
        return _complete('DIAG-02', ProjectActivityState.unknown);
      }
      pids = await _processInspector.listPids();
    } on FileSystemException catch (error) {
      final String code = _diagnosticCodeForFileSystemError(
        error,
        processEntry: false,
      );
      developer.log('Linux activity inspection could not start ($code).');
      return _complete(code, ProjectActivityState.unknown);
    }

    final String projectExecutable = p.posix.normalize(
      p.posix.join(projectDirectory, project.name),
    );
    final _ProjectLineageState lineage = _lineageFor(projectExecutable);
    final int inspection = ++lineage.nextInspection;
    if (_screeningConcurrency > 0) {
      return _inspectScreenedProcesses(
        pids,
        projectExecutable,
        lineage,
        inspection,
      );
    }
    final LinuxProcProcessInspector inspector = LinuxProcProcessInspector(
      _reader,
    );
    String? failureCode;
    final List<LinuxProcessSnapshot> snapshots = <LinuxProcessSnapshot>[];
    bool directActivity = false;
    for (final int pid in pids) {
      try {
        final LinuxProcessSnapshot process = await inspector.inspect(pid);
        snapshots.add(process);
        final String executable = _stripDeleted(process.executable);
        final bool matchingOriginal =
            p.posix.normalize(executable) == projectExecutable;
        if (matchingOriginal) {
          directActivity = true;
        }
        final bool retainedOriginal = _hasRetainedOriginalLineage(
          lineage,
          pid,
        );
        final _LinuxProcessIdentity identity = _LinuxProcessIdentity(
          process.stat.pid,
          process.stat.startTimeTicks,
        );
        final bool retainedOriginalRoot =
            retainedOriginal &&
            (lineage.rootsByProcess[identity]?.contains(identity) ?? false);
        if (retainedOriginalRoot && !matchingOriginal) {
          failureCode ??= 'DIAG-09';
        }
        if (!process.parentPidStable &&
            (retainedOriginal || matchingOriginal)) {
          failureCode ??= 'DIAG-09';
        }
        final _LinuxProcessIdentity? previousIdentity =
            lineage.knownIdentityByPid[process.stat.pid];
        final int? previousGeneration =
            lineage.knownPidGeneration[process.stat.pid];
        final int? previousParentPid =
            lineage.parentPidByProcess[identity];
        if (retainedOriginal &&
            previousParentPid != null &&
            previousParentPid != process.stat.parentPid) {
          failureCode ??= 'DIAG-09';
        }
        if (previousIdentity != null &&
            previousIdentity != identity &&
            previousGeneration != null &&
            lineage.generation - previousGeneration <=
                _lineageRetentionScans &&
            (retainedOriginal || matchingOriginal)) {
          failureCode ??= 'DIAG-05';
        }
        if (process.debuggerFailure != null &&
            (retainedOriginal || matchingOriginal)) {
          failureCode ??= _diagnosticCodeForFailure(process.debuggerFailure!);
        }
        if (process.tracerPid != null &&
            process.tracerPid! > 0 &&
            (retainedOriginal || matchingOriginal)) {
          if (process.tracerPid == process.stat.pid) {
            failureCode ??= 'DIAG-09';
          }
        }
      } on LinuxProcInspectionException catch (error) {
        if (_hasRetainedOriginalLineage(lineage, pid) ||
            _isOriginalExecutable(
              error.observedExecutable,
              projectExecutable,
            )) {
          failureCode ??= _diagnosticCodeForFailure(error.kind);
        }
      } on FileSystemException catch (error) {
        if (_hasRetainedOriginalLineage(lineage, pid)) {
          failureCode ??= _diagnosticCodeForFileSystemError(
            error,
            processEntry: true,
          );
        }
      } on FormatException {
        if (_hasRetainedOriginalLineage(lineage, pid)) {
          failureCode ??= 'DIAG-06';
        }
      }
    }
    final Map<int, LinuxProcessSnapshot> snapshotsByPid =
        <int, LinuxProcessSnapshot>{
          for (final LinuxProcessSnapshot snapshot in snapshots)
            snapshot.stat.pid: snapshot,
        };
    for (final LinuxProcessSnapshot process in snapshots) {
      final int? tracerPid = process.tracerPid;
      if (tracerPid == null || tracerPid <= 0) continue;
      final LinuxProcessSnapshot? tracer = snapshotsByPid[tracerPid];
      if (tracer == null ||
          tracer.stat.startTimeTicks != process.tracerStartTimeTicks) {
        final bool originalRelevant =
            _hasRetainedOriginalLineage(lineage, process.stat.pid) ||
            p.posix.normalize(_stripDeleted(process.executable)) ==
                projectExecutable;
        if (originalRelevant) {
          failureCode ??= 'DIAG-04';
        }
      }
    }
    final Set<_LinuxProcessIdentity> relevantProcesses = _recordLineage(
      lineage,
      inspection,
      snapshots,
      projectExecutable,
    );
    if (directActivity) {
      return _complete('DIAG-01', ProjectActivityState.active);
    }
    if (failureCode != null) {
      developer.log(
        'Linux activity inspection encountered incomplete evidence ($failureCode).',
      );
      return _complete(failureCode, ProjectActivityState.unknown);
    }
    if (relevantProcesses.isNotEmpty) {
      return _complete('DIAG-01', ProjectActivityState.active);
    }
    return _complete('DIAG-12', ProjectActivityState.inactive);
  }

  bool _hasRetainedOriginalLineage(_ProjectLineageState lineage, int pid) {
    final _LinuxProcessIdentity? identity = lineage.knownIdentityByPid[pid];
    return identity != null &&
        (lineage.rootsByProcess[identity] ??
                const <_LinuxProcessIdentity>{})
            .isNotEmpty;
  }

  bool _isOriginalExecutable(String? observed, String projectExecutable) =>
      observed != null &&
      p.posix.normalize(_stripDeleted(observed)) == projectExecutable;
}

class WindowsProjectActivityMonitor implements ProjectActivityMonitor {
  WindowsProjectActivityMonitor({
    ExecutableLocator? locator,
    CommandRunner? runner,
  }) : _locator = locator ?? WindowsExecutableLocator(runner: runner),
       _runner = runner ?? const ProcessCommandRunner();

  final ExecutableLocator _locator;
  final CommandRunner _runner;

  @override
  Future<ProjectActivityState> inspect(Project project) async {
    final ProcessResult processes = await _runner.run(
      'powershell.exe',
      <String>[
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'& { $items = @(Get-CimInstance Win32_Process | Select-Object Name,CommandLine); $items | ConvertTo-Json -Compress }',
      ],
    );
    if (processes.exitCode != 0) {
      return ProjectActivityState.unknown;
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(processes.stdout.toString());
    } on FormatException {
      return ProjectActivityState.unknown;
    }

    final List<Map<String, Object?>> rows = decoded is List
        ? decoded.whereType<Map<String, Object?>>().toList()
        : decoded is Map<String, Object?>
        ? <Map<String, Object?>>[decoded]
        : <Map<String, Object?>>[];
    if (decoded != null && rows.isEmpty) {
      return ProjectActivityState.unknown;
    }

    final String projectPath = _normalize(project.directory.path);
    final String executablePath = _normalize(
      '${project.directory.path}${Platform.pathSeparator}${project.name}.exe',
    );
    bool vsCodeRunning = false;
    for (final Map<String, Object?> row in rows) {
      final String processName = (row['Name']?.toString() ?? '').toLowerCase();
      final String commandLine = _normalize(
        row['CommandLine']?.toString() ?? '',
      );
      if (processName == 'code.exe') {
        vsCodeRunning = true;
      }
      if (commandLine.contains(projectPath) ||
          commandLine.contains(executablePath)) {
        return ProjectActivityState.active;
      }
    }

    if (!vsCodeRunning) {
      return ProjectActivityState.inactive;
    }

    final String? codePath = await _locator.locate('code');
    if (codePath == null) {
      return ProjectActivityState.unknown;
    }
    try {
      final ProcessResult status = await _runner.run(codePath, <String>[
        '--status',
      ], runInShell: codePath.toLowerCase().endsWith('.cmd'));
      if (status.exitCode != 0) {
        return ProjectActivityState.unknown;
      }
      final String output = _normalize(status.stdout.toString());
      if (output.contains(_normalize(project.name))) {
        return ProjectActivityState.active;
      }
      return ProjectActivityState.inactive;
    } on ProcessException {
      return ProjectActivityState.unknown;
    }
  }

  String _normalize(String value) {
    return value.replaceAll('/', '\\').toLowerCase();
  }
}
