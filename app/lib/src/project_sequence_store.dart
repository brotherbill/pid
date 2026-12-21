import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';

class ProjectSequenceStore {
  ProjectSequenceStore(this.directory, {required this.lessonId});

  static const int maximumProjects = 702;
  static const String stateFileName = '.pid-project-sequence.json';
  static const String lockFileName = '.pid-project-sequence.lock';
  static const String projectManifestFileName = '.pid-project.json';

  final Directory directory;
  final String lessonId;

  static String prefixForSequence(int sequence) {
    if (sequence < 1 || sequence > maximumProjects) {
      throw ArgumentError.value(sequence, 'sequence');
    }
    var remaining = sequence;
    var prefix = '';
    while (remaining > 0) {
      remaining--;
      prefix = String.fromCharCode(65 + remaining % 26) + prefix;
      remaining ~/= 26;
    }
    return prefix;
  }

  Future<String> nextPrefixForPreview({
    Future<int> Function()? highestSurvivingSequence,
  }) async {
    final _SequenceState state = await _readState();
    if (state.pending != null) {
      return prefixForSequence(state.pending!.sequence);
    }
    final int sequence = highestSurvivingSequence == null
        ? state.lastSequence
        : await highestSurvivingSequence();
    if (sequence >= maximumProjects) {
      throw const PidException(
        'This lesson has reached its project limit.',
        'A lesson can contain at most 702 user-defined projects.',
      );
    }
    return prefixForSequence(sequence + 1);
  }

  String nextPrefixForPreviewSync() {
    final File stateFile = File(p.join(directory.path, stateFileName));
    final FileSystemEntityType type = FileSystemEntity.typeSync(
      stateFile.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      return prefixForSequence(1);
    }
    try {
      if (type != FileSystemEntityType.file) {
        throw const FormatException(
          'The project sequence metadata is not a regular file.',
        );
      }
      final Object? decoded = jsonDecode(stateFile.readAsStringSync());
      if (decoded is! Map<String, Object?> ||
          decoded['schemaVersion'] != 1 ||
          decoded['lessonId'] != lessonId ||
          decoded['lastSequence'] is! int) {
        throw const FormatException('Invalid project sequence metadata.');
      }
      final int lastSequence = decoded['lastSequence'] as int;
      if (lastSequence < 0 || lastSequence > maximumProjects) {
        throw const FormatException('Invalid project sequence value.');
      }
      final Object? pendingValue = decoded['pending'];
      final int nextSequence;
      if (pendingValue == null) {
        nextSequence = lastSequence + 1;
      } else if (pendingValue is Map<String, Object?> &&
          pendingValue['sequence'] is int &&
          pendingValue['previousSequence'] == lastSequence) {
        nextSequence = pendingValue['sequence'] as int;
      } else {
        throw const FormatException('Invalid pending project sequence.');
      }
      if (nextSequence < 1 || nextSequence > maximumProjects) {
        throw const PidException(
          'This lesson has reached its project limit.',
          'A lesson can contain at most 702 user-defined projects.',
        );
      }
      return prefixForSequence(nextSequence);
    } on PidException {
      rethrow;
    } catch (error) {
      throw PidException(
        'The project sequence metadata could not be read.',
        '${stateFile.path}\n$error',
      );
    }
  }

  Future<void> validateFactoryFreshResetState() async {
    final _SequenceState state = await _readState();
    if (state.pending != null) {
      throw PidException(
        'Program Variant creation is pending recovery.',
        directory.path,
      );
    }
    final String prefix = '.pid-tmp-project-';
    await for (final FileSystemEntity entity in directory.list(
      followLinks: false,
    )) {
      if (p.basename(entity.path).startsWith(prefix)) {
        throw PidException(
          'Program Variant staging must be recovered before reset.',
          entity.path,
        );
      }
    }
  }

  Future<T> createNext<T>({
    required String Function() createProjectId,
    required void Function(String id) validateProjectId,
    required String Function(int sequence) nameForSequence,
    required Future<int> Function() highestSurvivingSequence,
    required Future<void> Function(String name) ensureNameAvailable,
    required Future<void> Function(
      Directory stagingDirectory,
      int sequence,
      String projectId,
      String projectName,
    )
    prepareProject,
    required T Function(
      Directory destination,
      int sequence,
      String projectId,
      String projectName,
    )
    createResult,
  }) async {
    await directory.create(recursive: true);
    final File lockFile = File(p.join(directory.path, lockFileName));
    if (await FileSystemEntity.type(lockFile.path, followLinks: false) ==
        FileSystemEntityType.link) {
      throw PidException(
        'The project sequence lock is a filesystem link.',
        lockFile.path,
      );
    }
    final RandomAccessFile lock = await lockFile.open(mode: FileMode.append);
    var locked = false;
    try {
      await lock.lock(FileLock.exclusive);
      locked = true;

      await _recoverPending(await _readState());
      final int previousSequence = await highestSurvivingSequence();
      if (previousSequence < 0 || previousSequence > maximumProjects) {
        throw PidException(
          'The surviving project sequence is invalid.',
          'Highest sequence: $previousSequence',
        );
      }
      if (previousSequence >= maximumProjects) {
        throw const PidException(
          'This lesson has reached its project limit.',
          'A lesson can contain at most 702 user-defined projects.',
        );
      }

      final int sequence = previousSequence + 1;
      final String projectName = nameForSequence(sequence);
      await ensureNameAvailable(projectName);

      final String projectId = createProjectId();
      validateProjectId(projectId);
      final Directory stagingDirectory = Directory(
        p.join(directory.path, '.pid-tmp-project-$projectId'),
      );
      final Directory destination = Directory(
        p.join(directory.path, projectId),
      );
      await _ensureUnoccupied(stagingDirectory);
      await _ensureUnoccupied(destination);

      final _PendingProject pending = _PendingProject(
        sequence: sequence,
        previousSequence: previousSequence,
        projectId: projectId,
        projectName: projectName,
        transactionId: _newId(),
      );
      await _writeState(
        _SequenceState(lastSequence: previousSequence, pending: pending),
      );

      var stagingCreated = false;
      var published = false;
      try {
        await stagingDirectory.create();
        stagingCreated = true;
        await _writeTransactionMarker(stagingDirectory, pending);
        await prepareProject(
          stagingDirectory,
          sequence,
          projectId,
          projectName,
        );
        await _verifyTransactionMarker(stagingDirectory, pending);
        await stagingDirectory.rename(destination.path);
        published = true;
        await _removeTransactionMarker(destination, pending);
        await _writeState(_SequenceState(lastSequence: sequence));
        return createResult(destination, sequence, projectId, projectName);
      } catch (error) {
        Object? rollbackError;
        try {
          if (published) {
            await _verifyPublishedProject(pending, destination);
            await _deleteIfPresent(destination);
          } else if (stagingCreated) {
            await _deleteIfPresent(stagingDirectory);
          }
        } catch (cleanupError) {
          rollbackError = cleanupError;
        }
        if (rollbackError == null) {
          try {
            await _writeState(_SequenceState(lastSequence: previousSequence));
          } catch (stateError) {
            rollbackError = stateError;
          }
        }
        if (rollbackError != null) {
          throw PidException(
            'Project creation failed and rollback needs recovery.',
            '$error\nRollback error: $rollbackError',
          );
        }
        rethrow;
      }
    } finally {
      if (locked) {
        await lock.unlock();
      }
      await lock.close();
    }
  }

  Future<_SequenceState> _recoverPending(_SequenceState state) async {
    final _PendingProject? pending = state.pending;
    if (pending == null) {
      return state;
    }
    final Directory stagingDirectory = Directory(
      p.join(directory.path, '.pid-tmp-project-${pending.projectId}'),
    );
    final Directory destination = Directory(
      p.join(directory.path, pending.projectId),
    );
    final FileSystemEntityType destinationType = await FileSystemEntity.type(
      destination.path,
      followLinks: false,
    );

    if (destinationType == FileSystemEntityType.directory) {
      if (await FileSystemEntity.type(
            stagingDirectory.path,
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        throw PidException(
          'A project sequence transaction has conflicting destinations.',
          destination.path,
        );
      }
      await _verifyPublishedProject(pending, destination);
      final _SequenceState committed = _SequenceState(
        lastSequence: pending.sequence,
      );
      await _writeState(committed);
      return committed;
    }
    if (destinationType != FileSystemEntityType.notFound) {
      throw PidException(
        'A project sequence transaction has an occupied destination.',
        destination.path,
      );
    }

    await _validateStagingForRecovery(stagingDirectory, pending);
    await _deleteIfPresent(stagingDirectory);
    final _SequenceState rolledBack = _SequenceState(
      lastSequence: pending.previousSequence,
    );
    await _writeState(rolledBack);
    return rolledBack;
  }

  Future<void> _validateStagingForRecovery(
    Directory stagingDirectory,
    _PendingProject pending,
  ) async {
    final FileSystemEntityType stagingType = await FileSystemEntity.type(
      stagingDirectory.path,
      followLinks: false,
    );
    if (stagingType == FileSystemEntityType.notFound) {
      return;
    }
    if (stagingType != FileSystemEntityType.directory) {
      throw PidException(
        'A project sequence transaction has an unsafe staging path.',
        stagingDirectory.path,
      );
    }

    final File marker = _transactionMarker(stagingDirectory, pending);
    final FileSystemEntityType markerType = await FileSystemEntity.type(
      marker.path,
      followLinks: false,
    );
    if (markerType == FileSystemEntityType.notFound &&
        await stagingDirectory.list(followLinks: false).isEmpty) {
      return;
    }
    await _verifyTransactionMarker(stagingDirectory, pending);
  }

  Future<void> _writeTransactionMarker(
    Directory directory,
    _PendingProject pending,
  ) async {
    final File marker = _transactionMarker(directory, pending);
    await marker.writeAsString(pending.transactionId, flush: true);
  }

  Future<void> _verifyTransactionMarker(
    Directory directory,
    _PendingProject pending,
  ) async {
    final File marker = _transactionMarker(directory, pending);
    if (await FileSystemEntity.type(marker.path, followLinks: false) !=
            FileSystemEntityType.file ||
        await marker.readAsString() != pending.transactionId) {
      throw PidException(
        'A project sequence transaction needs manual recovery.',
        'The staging marker is missing or does not match: ${marker.path}',
      );
    }
  }

  Future<void> _removeTransactionMarker(
    Directory directory,
    _PendingProject pending,
  ) async {
    final File marker = _transactionMarker(directory, pending);
    final FileSystemEntityType type = await FileSystemEntity.type(
      marker.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      return;
    }
    if (type != FileSystemEntityType.file ||
        await marker.readAsString() != pending.transactionId) {
      throw PidException(
        'A project sequence transaction has an unsafe marker.',
        marker.path,
      );
    }
    await marker.delete();
  }

  File _transactionMarker(Directory directory, _PendingProject pending) => File(
    p.join(
      directory.path,
      '.pid-sequence-transaction-${pending.transactionId}',
    ),
  );

  Future<void> _verifyPublishedProject(
    _PendingProject pending,
    Directory destination,
  ) async {
    final File manifest = File(
      p.join(destination.path, projectManifestFileName),
    );
    if (await FileSystemEntity.type(manifest.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw PidException(
        'A project sequence transaction needs manual recovery.',
        'The published project manifest is missing or unsafe: ${manifest.path}',
      );
    }
    try {
      final Object? decoded = jsonDecode(await manifest.readAsString());
      if (decoded is! Map<String, Object?> ||
          decoded['schemaVersion'] != 1 ||
          decoded['id'] != pending.projectId ||
          decoded['name'] != pending.projectName ||
          decoded['originLessonId'] != lessonId ||
          decoded['isOriginal'] != false) {
        throw const FormatException('The published project does not match.');
      }
      await _removeTransactionMarker(destination, pending);
    } catch (error) {
      throw PidException(
        'A project sequence transaction needs manual recovery.',
        '${manifest.path}\n$error',
      );
    }
  }

  Future<_SequenceState> _readState() async {
    final File stateFile = File(p.join(directory.path, stateFileName));
    final FileSystemEntityType type = await FileSystemEntity.type(
      stateFile.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.notFound) {
      return const _SequenceState(lastSequence: 0);
    }
    if (type != FileSystemEntityType.file) {
      throw PidException(
        'The project sequence metadata is not a regular file.',
        stateFile.path,
      );
    }

    try {
      final Object? decoded = jsonDecode(await stateFile.readAsString());
      if (decoded is! Map<String, Object?> ||
          decoded['schemaVersion'] != 1 ||
          decoded['lessonId'] != lessonId ||
          decoded['lastSequence'] is! int) {
        throw const FormatException('Invalid project sequence metadata.');
      }
      final int lastSequence = decoded['lastSequence'] as int;
      if (lastSequence < 0 || lastSequence > maximumProjects) {
        throw const FormatException('Invalid project sequence value.');
      }
      final Object? pendingValue = decoded['pending'];
      final _PendingProject? pending;
      if (pendingValue == null) {
        pending = null;
      } else if (pendingValue is Map<String, Object?>) {
        pending = _PendingProject.fromJson(pendingValue);
        if (pending.sequence != pending.previousSequence + 1 ||
            pending.sequence > maximumProjects ||
            lastSequence != pending.previousSequence) {
          throw const FormatException('Invalid pending project sequence.');
        }
      } else {
        throw const FormatException('Invalid pending project sequence.');
      }
      return _SequenceState(lastSequence: lastSequence, pending: pending);
    } catch (error) {
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'The project sequence metadata could not be read.',
        '${stateFile.path}\n$error',
      );
    }
  }

  Future<void> _writeState(_SequenceState state) async {
    final File stateFile = File(p.join(directory.path, stateFileName));
    final File temporary = File(
      p.join(directory.path, '.pid-tmp-sequence-${_newId()}.json'),
    );
    try {
      await temporary.writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(<String, Object?>{'schemaVersion': 1, 'lessonId': lessonId, 'lastSequence': state.lastSequence, 'pending': state.pending?.toJson()})}\n',
        flush: true,
      );
      await temporary.rename(stateFile.path);
    } catch (_) {
      if (await temporary.exists()) {
        await temporary.delete();
      }
      rethrow;
    }
  }

  Future<void> _ensureUnoccupied(Directory candidate) async {
    if (await FileSystemEntity.type(candidate.path, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw PidException(
        'A project destination is already occupied.',
        candidate.path,
      );
    }
  }

  Future<void> _deleteIfPresent(Directory candidate) async {
    final FileSystemEntityType type = await FileSystemEntity.type(
      candidate.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.directory) {
      await candidate.delete(recursive: true);
    } else if (type == FileSystemEntityType.file) {
      await File(candidate.path).delete();
    } else if (type == FileSystemEntityType.link) {
      await Link(candidate.path).delete();
    }
  }

  static String _newId() {
    final Random random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
        '${random.nextInt(0x7fffffff).toRadixString(36)}';
  }
}

class _SequenceState {
  const _SequenceState({required this.lastSequence, this.pending});

  final int lastSequence;
  final _PendingProject? pending;
}

class _PendingProject {
  const _PendingProject({
    required this.sequence,
    required this.previousSequence,
    required this.projectId,
    required this.projectName,
    required this.transactionId,
  });

  final int sequence;
  final int previousSequence;
  final String projectId;
  final String projectName;
  final String transactionId;

  factory _PendingProject.fromJson(Map<String, Object?> json) {
    final Object? sequenceValue = json['sequence'];
    final Object? previousValue = json['previousSequence'];
    final Object? projectId = json['projectId'];
    final Object? projectName = json['projectName'];
    final Object? transactionId = json['transactionId'];
    if (sequenceValue is! int ||
        previousValue is! int ||
        projectId is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(projectId) ||
        projectName is! String ||
        transactionId is! String ||
        !RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(transactionId)) {
      throw const FormatException('Invalid pending project metadata.');
    }
    return _PendingProject(
      sequence: sequenceValue,
      previousSequence: previousValue,
      projectId: projectId,
      projectName: projectName,
      transactionId: transactionId,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'sequence': sequence,
    'previousSequence': previousSequence,
    'projectId': projectId,
    'projectName': projectName,
    'transactionId': transactionId,
  };
}
