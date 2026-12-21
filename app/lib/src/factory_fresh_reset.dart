import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';
import 'custom_lesson_store.dart';
import 'models.dart';
import 'project_store.dart';
import 'settings_repository.dart';

enum FactoryFreshResetFaultPoint {
  journalCreated,
  variantsQuarantined,
  customLessonsQuarantined,
  settingsQuarantined,
  defaultsWritten,
  beforeCommit,
  committed,
  rollback,
}

abstract interface class FactoryFreshResetFaultInjector {
  void check(FactoryFreshResetFaultPoint point);
  bool get simulateInterruption;
}

class NoFactoryFreshResetFaults implements FactoryFreshResetFaultInjector {
  const NoFactoryFreshResetFaults();

  @override
  void check(FactoryFreshResetFaultPoint point) {}

  @override
  bool get simulateInterruption => false;
}

class FactoryFreshResetCoordinator {
  FactoryFreshResetCoordinator({
    required this.projects,
    required this.customLessons,
    required this.settings,
    FactoryFreshResetFaultInjector? faultInjector,
  }) : _faultInjector =
           faultInjector ?? const NoFactoryFreshResetFaults();

  static const String journalFileName = '.pid-factory-fresh-reset.json';
  static const String transactionPrefix =
      '.pid-factory-fresh-reset-transaction-';
  static const String committedFileName =
      '.pid-factory-fresh-reset.committed.json';

  final ProjectStore projects;
  final CustomLessonStore customLessons;
  final FileSettingsRepository settings;
  final FactoryFreshResetFaultInjector _faultInjector;

  File get journal => File(
    p.join(projects.devDirectory.path, journalFileName),
  );
  File get committedJournal => File(
    p.join(projects.devDirectory.path, committedFileName),
  );

  Future<void> recoverInterruptedReset() async {
    final FileSystemEntityType committedType = await FileSystemEntity.type(
      committedJournal.path,
      followLinks: false,
    );
    if (committedType == FileSystemEntityType.file) {
      await _finishCommitted(await _readJournalFile(committedJournal));
      return;
    }
    if (committedType != FileSystemEntityType.notFound) {
      throw PidException(
        'Factory Fresh Reset recovery is unsafe.',
        committedJournal.path,
      );
    }
    final FileSystemEntityType journalType = await FileSystemEntity.type(
      journal.path,
      followLinks: false,
    );
    if (journalType == FileSystemEntityType.notFound) {
      final File journalTemporary = File('${journal.path}.tmp');
      if (await journalTemporary.exists()) {
        await journalTemporary.delete();
      }
      final File committedTemporary = File('${committedJournal.path}.tmp');
      if (await committedTemporary.exists()) {
        await committedTemporary.delete();
      }
      if (await projects.devDirectory.exists()) {
        await for (final FileSystemEntity entity
            in projects.devDirectory.list(followLinks: false)) {
          if (!p.basename(entity.path).startsWith(transactionPrefix)) {
            continue;
          }
          if (entity is! Directory) {
            throw PidException(
              'Factory Fresh Reset has unjournaled recovery data.',
              entity.path,
            );
          }
          if (!(await entity.list(followLinks: false).isEmpty)) {
            throw PidException(
              'Factory Fresh Reset has unjournaled recovery data.',
              entity.path,
            );
          }
          await entity.delete();
        }
      }
      return;
    }
    if (journalType != FileSystemEntityType.file) {
      throw PidException(
        'Factory Fresh Reset recovery is unsafe.',
        journal.path,
      );
    }
    await _rollback(await _readJournalFile(journal));
  }

  Future<void> reset() async {
    await recoverInterruptedReset();
    final _ResetInventory inventory = await _preflight();
    final String transactionId = _newId();
    final Directory transaction = Directory(
      p.join(
        projects.devDirectory.path,
        '$transactionPrefix$transactionId',
      ),
    );
    final File settingsBackup = File(
      '${settings.file.path}.pid-reset-backup-$transactionId',
    );
    var state = _ResetJournal(
      schemaVersion: 1,
      transactionId: transactionId,
      phase: _ResetPhase.prepared,
      variantsPath: projects.variantsDirectory.path,
      variantsBackupPath: p.join(transaction.path, 'variants'),
      variantsExisted: inventory.variantsExisted,
      directVariantPaths: inventory.directVariantPaths,
      directVariantBackupPaths: <String>[
        for (int index = 0;
            index < inventory.directVariantPaths.length;
            index++)
          p.join(transaction.path, 'direct', 'variant-$index'),
      ],
      customPath: customLessons.customDirectory.path,
      customBackupPath: p.join(transaction.path, 'custom'),
      customExisted: inventory.customExisted,
      settingsPath: settings.file.path,
      settingsBackupPath: settingsBackup.path,
      settingsMarkerPath:
          '${settings.file.path}.pid-reset-marker-$transactionId',
      settingsExisted: inventory.settingsExisted,
    );

    try {
      await transaction.create(recursive: true);
      await _writeJournal(state);
      _checkFault(FactoryFreshResetFaultPoint.journalCreated);
      if (state.variantsExisted) {
        await projects.variantsDirectory.rename(state.variantsBackupPath);
      }
      await _quarantineDirectVariants(state);
      _checkFault(FactoryFreshResetFaultPoint.variantsQuarantined);
      if (state.customExisted) {
        await customLessons.customDirectory.rename(state.customBackupPath);
        _checkFault(FactoryFreshResetFaultPoint.customLessonsQuarantined);
      }
      if (state.settingsExisted) {
        await settings.file.rename(settingsBackup.path);
        _checkFault(FactoryFreshResetFaultPoint.settingsQuarantined);
      }
      await settings.writeFactoryFreshDefaults();
      await File(state.settingsMarkerPath).writeAsString(
        state.transactionId,
        flush: true,
      );
      _checkFault(FactoryFreshResetFaultPoint.defaultsWritten);
      state = state.withPhase(_ResetPhase.committed);
      _checkFault(FactoryFreshResetFaultPoint.beforeCommit);
      await _writeCommittedJournal(state);
      _checkFault(FactoryFreshResetFaultPoint.committed);
      await _finishCommitted(state);
    } catch (error) {
      if (_faultInjector.simulateInterruption) {
        rethrow;
      }
      if (await committedJournal.exists()) {
        throw PidException(
          'Factory Fresh Reset committed but recovery cleanup is incomplete.',
          '$error\nRecovery journal: ${committedJournal.path}',
        );
      }
      if (!await journal.exists()) {
        if (await transaction.exists()) {
          await transaction.delete(recursive: true);
        }
        final File journalTemporary = File('${journal.path}.tmp');
        if (await journalTemporary.exists()) {
          await journalTemporary.delete();
        }
        final File committedTemporary = File('${committedJournal.path}.tmp');
        if (await committedTemporary.exists()) {
          await committedTemporary.delete();
        }
        throw PidException(
          'Factory Fresh Reset failed before mutation.',
          error.toString(),
        );
      }
      try {
        await _rollback(await _readJournal());
      } catch (rollbackError) {
        _checkFault(FactoryFreshResetFaultPoint.rollback);
        throw PidException(
          'Factory Fresh Reset could not be completed or rolled back.',
          '$error\nRollback error: $rollbackError\nRecovery journal: ${journal.path}',
        );
      }
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'Factory Fresh Reset failed; all validated changes were rolled back.',
        error.toString(),
      );
    }
  }

  Future<_ResetInventory> _preflight() async {
    await _ensureManagedDevPath();
    await _rejectPendingResetArtifacts();
    final List<Project> projectsToReset =
        await projects.validateFactoryFreshResetOwnership();
    final List<Project> customProjects =
        await customLessons.validateFactoryFreshResetOwnership();
    for (final Project project in <Project>[
      ...projectsToReset,
      ...customProjects,
    ]) {
      final ProjectActivityState activity = await projects.inspectActivity(
        project,
      );
      if (activity != ProjectActivityState.inactive) {
        throw PidException(
          'Factory Fresh Reset is blocked by project activity.',
          '${project.directory.path}\nActivity: ${activity.name}',
        );
      }
    }
    final bool settingsExisted = await _validateSettingsTarget();
    return _ResetInventory(
      variantsExisted: await projects.variantsDirectory.exists(),
      directVariantPaths: projectsToReset
          .where(
            (Project project) =>
                p.dirname(
                      p.normalize(p.absolute(project.directory.path)),
                    ) ==
                    p.normalize(p.absolute(projects.devDirectory.path)),
          )
          .map((Project project) => project.directory.path)
          .toList(growable: false),
      customExisted: await customLessons.customDirectory.exists(),
      settingsExisted: settingsExisted,
    );
  }

  Future<void> _quarantineDirectVariants(_ResetJournal state) async {
    for (int index = 0; index < state.directVariantPaths.length; index++) {
      await Directory(state.directVariantBackupPaths[index]).parent
          .create(recursive: true);
      await Directory(
        state.directVariantPaths[index],
      ).rename(state.directVariantBackupPaths[index]);
    }
  }

  Future<void> _ensureManagedDevPath() async {
    final String repository = p.normalize(p.absolute(projects.repositoryRoot));
    final String dev = p.normalize(p.absolute(projects.devDirectory.path));
    if (!p.isWithin(repository, dev)) {
      throw const PidException('Developer storage escapes the PiD repository.');
    }
    final List<String> parts = p.split(p.relative(dev, from: repository));
    Directory current = Directory(repository);
    for (final String part in parts) {
      current = Directory(p.join(current.path, part));
      final FileSystemEntityType type = await FileSystemEntity.type(
        current.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.link) {
        throw PidException(
          'Developer storage contains a filesystem link.',
          current.path,
        );
      }
    }
  }

  Future<void> _rejectPendingResetArtifacts() async {
    if (!await projects.devDirectory.exists()) {
      return;
    }
    await for (final FileSystemEntity entity
        in projects.devDirectory.list(followLinks: false)) {
      final String name = p.basename(entity.path);
      if (name.startsWith(transactionPrefix)) {
        throw PidException(
          'Factory Fresh Reset recovery must be completed first.',
          entity.path,
        );
      }
    }
  }

  Future<bool> _validateSettingsTarget() async {
    final Directory parent = settings.file.parent;
    final FileSystemEntityType parentType = await FileSystemEntity.type(
      parent.path,
      followLinks: false,
    );
    if (parentType == FileSystemEntityType.link) {
      throw PidException(
        'The PiD configuration directory is a filesystem link.',
        parent.path,
      );
    }
    if (parentType != FileSystemEntityType.notFound &&
        parentType != FileSystemEntityType.directory) {
      throw PidException('The PiD configuration path is not a directory.', parent.path);
    }
    for (final String suffix in <String>['.tmp', '.bak']) {
      final File pending = File('${settings.file.path}$suffix');
      final FileSystemEntityType type = await FileSystemEntity.type(
        pending.path,
        followLinks: false,
      );
      if (type != FileSystemEntityType.notFound) {
        throw PidException(
          'Settings recovery must be completed before Factory Fresh Reset.',
          pending.path,
        );
      }
    }
    if (await parent.exists()) {
      await for (final FileSystemEntity entity in parent.list(
        followLinks: false,
      )) {
        if (p.basename(entity.path).startsWith(
              '${p.basename(settings.file.path)}.pid-reset-backup-',
              ) ||
            p.basename(entity.path).startsWith(
              '${p.basename(settings.file.path)}.pid-reset-marker-',
            )) {
          throw PidException(
            'A Settings reset recovery file already exists.',
            entity.path,
          );
        }
      }
    }
    final FileSystemEntityType fileType = await FileSystemEntity.type(
      settings.file.path,
      followLinks: false,
    );
    if (fileType == FileSystemEntityType.link) {
      throw PidException(
        'The PiD Settings file is a filesystem link.',
        settings.file.path,
      );
    }
    if (fileType != FileSystemEntityType.notFound &&
        fileType != FileSystemEntityType.file) {
      throw PidException('The PiD Settings path is not a regular file.', settings.file.path);
    }
    return fileType == FileSystemEntityType.file;
  }

  Future<void> _rollback(_ResetJournal state) async {
    if (state.phase != _ResetPhase.prepared) {
      throw const PidException(
        'The Factory Fresh Reset journal phase is inconsistent.',
      );
    }
    _validateJournalPaths(state);
    if (await FileSystemEntity.type(
          state.settingsBackupPath,
          followLinks: false,
        ) ==
        FileSystemEntityType.file) {
      if (await settings.file.exists()) {
        await _validateResetSettingsOwnership(state);
        await settings.file.delete();
      }
      await settings.file.parent.create(recursive: true);
      await File(state.settingsBackupPath).rename(state.settingsPath);
    } else if (!state.settingsExisted && await settings.file.exists()) {
      await _validateResetSettingsOwnership(state);
      await settings.file.delete();
    } else if (state.settingsExisted &&
        !await settings.file.exists()) {
      throw PidException('The original Settings file is missing.', state.settingsPath);
    }
    final File settingsMarker = File(state.settingsMarkerPath);
    if (await settingsMarker.exists()) {
      await settingsMarker.delete();
    }
    await _restoreQuarantined(
      state.customBackupPath,
      state.customPath,
      state.customExisted,
    );
    await _restoreQuarantined(
      state.variantsBackupPath,
      state.variantsPath,
      state.variantsExisted,
    );
    for (int index = state.directVariantPaths.length - 1;
        index >= 0;
        index--) {
      await _restoreQuarantined(
        state.directVariantBackupPaths[index],
        state.directVariantPaths[index],
        true,
      );
    }
    final Directory transaction = Directory(
      p.dirname(state.variantsBackupPath),
    );
    if (await transaction.exists()) {
      await transaction.delete(recursive: true);
    }
    if (await journal.exists()) {
      await journal.delete();
    }
    if (await committedJournal.exists()) {
      await committedJournal.delete();
    }
    final File journalTemporary = File('${journal.path}.tmp');
    if (await journalTemporary.exists()) {
      await journalTemporary.delete();
    }
    final File committedTemporary = File('${committedJournal.path}.tmp');
    if (await committedTemporary.exists()) {
      await committedTemporary.delete();
    }
  }

  Future<void> _restoreQuarantined(
    String backupPath,
    String originalPath,
    bool existed,
  ) async {
    final FileSystemEntityType backupType = await FileSystemEntity.type(
      backupPath,
      followLinks: false,
    );
    final FileSystemEntityType originalType = await FileSystemEntity.type(
      originalPath,
      followLinks: false,
    );
    if (backupType == FileSystemEntityType.directory) {
      if (!existed) {
        throw PidException('Unexpected reset recovery data.', backupPath);
      }
      if (originalType != FileSystemEntityType.notFound) {
        throw PidException('Reset rollback destination is occupied.', originalPath);
      }
      await Directory(backupPath).rename(originalPath);
    } else if (backupType != FileSystemEntityType.notFound) {
      throw PidException('Reset recovery data is unsafe.', backupPath);
    } else if (existed &&
        originalType == FileSystemEntityType.notFound) {
      throw PidException('The original reset target is missing.', originalPath);
    } else if (!existed &&
        originalType != FileSystemEntityType.notFound) {
      throw PidException('An unexpected reset target appeared.', originalPath);
    }
  }

  Future<void> _finishCommitted(_ResetJournal state) async {
    if (state.phase != _ResetPhase.committed) {
      throw const PidException(
        'The committed reset journal phase is inconsistent.',
      );
    }
    _validateJournalPaths(state);
    final Directory transaction = Directory(
      p.dirname(state.variantsBackupPath),
    );
    if (await transaction.exists()) {
      await transaction.delete(recursive: true);
    }
    final File settingsBackup = File(state.settingsBackupPath);
    if (await settingsBackup.exists()) {
      await settingsBackup.delete();
    }
    final File settingsMarker = File(state.settingsMarkerPath);
    if (await settingsMarker.exists()) {
      await settingsMarker.delete();
    }
    if (await journal.exists()) {
      await journal.delete();
    }
    if (await committedJournal.exists()) {
      await committedJournal.delete();
    }
    final File journalTemporary = File('${journal.path}.tmp');
    if (await journalTemporary.exists()) {
      await journalTemporary.delete();
    }
    final File committedTemporary = File('${committedJournal.path}.tmp');
    if (await committedTemporary.exists()) {
      await committedTemporary.delete();
    }
  }

  void _validateJournalPaths(_ResetJournal state) {
    final String variants = p.normalize(p.absolute(projects.variantsDirectory.path));
    final String custom = p.normalize(p.absolute(customLessons.customDirectory.path));
    final String settingsPath = p.normalize(p.absolute(settings.file.path));
    final String settingsBackup = p.normalize(
      p.absolute(state.settingsBackupPath),
    );
    final String settingsMarker = p.normalize(
      p.absolute(state.settingsMarkerPath),
    );
    final String transactionParent = p.normalize(
      p.absolute(p.dirname(state.variantsBackupPath)),
    );
    if (p.normalize(p.absolute(state.variantsPath)) != variants ||
        p.normalize(p.absolute(state.customPath)) != custom ||
        state.directVariantPaths.length !=
            state.directVariantBackupPaths.length ||
        p.normalize(p.absolute(state.settingsPath)) != settingsPath ||
        !p.isWithin(
          p.normalize(p.absolute(projects.devDirectory.path)),
          transactionParent,
        ) ||
        !p.basename(transactionParent).startsWith(transactionPrefix) ||
        p.normalize(
              p.absolute(state.variantsBackupPath),
            ) !=
            p.join(transactionParent, 'variants') ||
        p.normalize(p.absolute(state.customBackupPath)) !=
            p.join(transactionParent, 'custom') ||
        !_directVariantJournalPathsAreValid(state, transactionParent) ||
        p.dirname(settingsBackup) !=
            p.normalize(p.absolute(settings.file.parent.path)) ||
        !p.basename(settingsBackup).startsWith(
          '${p.basename(settings.file.path)}.pid-reset-backup-',
        ) ||
        p.dirname(settingsMarker) !=
            p.normalize(p.absolute(settings.file.parent.path)) ||
        !p.basename(settingsMarker).startsWith(
          '${p.basename(settings.file.path)}.pid-reset-marker-',
        )) {
      throw const PidException('The Factory Fresh Reset journal is not trusted.');
    }
  }

  Future<void> _validateResetSettingsOwnership(_ResetJournal state) async {
    if (!await settings.containsFactoryFreshDefaults()) {
      throw PidException(
        'The current Settings file is not proven reset-owned.',
        settings.file.path,
      );
    }
    final File marker = File(state.settingsMarkerPath);
    if (await marker.exists()) {
      if (await marker.readAsString() != state.transactionId) {
        throw PidException(
          'The reset Settings marker is invalid.',
          marker.path,
        );
      }
      return;
    }
  }

  bool _directVariantJournalPathsAreValid(
    _ResetJournal state,
    String transactionParent,
  ) {
    final String dev = p.normalize(p.absolute(projects.devDirectory.path));
    for (int index = 0; index < state.directVariantPaths.length; index++) {
      final String original = p.normalize(
        p.absolute(state.directVariantPaths[index]),
      );
      final String backup = p.normalize(
        p.absolute(state.directVariantBackupPaths[index]),
      );
      if (p.dirname(original) != dev ||
          backup != p.join(transactionParent, 'direct', 'variant-$index')) {
        return false;
      }
    }
    return true;
  }

  void _checkFault(FactoryFreshResetFaultPoint point) {
    try {
      _faultInjector.check(point);
    } catch (error) {
      throw PidException('Injected Factory Fresh Reset failure.', error.toString());
    }
  }

  Future<void> _writeJournal(_ResetJournal state) async {
    await projects.devDirectory.create(recursive: true);
    final File temporary = File('${journal.path}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(state.toJson())}\n',
      flush: true,
    );
    await temporary.rename(journal.path);
  }

  Future<void> _writeCommittedJournal(_ResetJournal state) async {
    final File temporary = File('${committedJournal.path}.tmp');
    await temporary.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(state.toJson())}\n',
      flush: true,
    );
    await temporary.rename(committedJournal.path);
  }

  Future<_ResetJournal> _readJournal() => _readJournalFile(journal);

  Future<_ResetJournal> _readJournalFile(File source) async {
    try {
      final Object? decoded = jsonDecode(await source.readAsString());
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('Invalid reset journal.');
      }
      return _ResetJournal.fromJson(decoded);
    } catch (error) {
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'The Factory Fresh Reset journal could not be read.',
        '${source.path}\n$error',
      );
    }
  }

  static String _newId() {
    final Random random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
        '${random.nextInt(0x7fffffff).toRadixString(36)}';
  }
}

class _ResetInventory {
  const _ResetInventory({
    required this.variantsExisted,
    required this.directVariantPaths,
    required this.customExisted,
    required this.settingsExisted,
  });

  final bool variantsExisted;
  final List<String> directVariantPaths;
  final bool customExisted;
  final bool settingsExisted;
}

enum _ResetPhase { prepared, committed }

class _ResetJournal {
  const _ResetJournal({
    required this.schemaVersion,
    required this.transactionId,
    required this.phase,
    required this.variantsPath,
    required this.variantsBackupPath,
    required this.variantsExisted,
    required this.directVariantPaths,
    required this.directVariantBackupPaths,
    required this.customPath,
    required this.customBackupPath,
    required this.customExisted,
    required this.settingsPath,
    required this.settingsBackupPath,
    required this.settingsMarkerPath,
    required this.settingsExisted,
  });

  final int schemaVersion;
  final String transactionId;
  final _ResetPhase phase;
  final String variantsPath;
  final String variantsBackupPath;
  final bool variantsExisted;
  final List<String> directVariantPaths;
  final List<String> directVariantBackupPaths;
  final String customPath;
  final String customBackupPath;
  final bool customExisted;
  final String settingsPath;
  final String settingsBackupPath;
  final String settingsMarkerPath;
  final bool settingsExisted;

  _ResetJournal withPhase(_ResetPhase next) => _ResetJournal(
    schemaVersion: schemaVersion,
    transactionId: transactionId,
    phase: next,
    variantsPath: variantsPath,
    variantsBackupPath: variantsBackupPath,
    variantsExisted: variantsExisted,
    directVariantPaths: directVariantPaths,
    directVariantBackupPaths: directVariantBackupPaths,
    customPath: customPath,
    customBackupPath: customBackupPath,
    customExisted: customExisted,
    settingsPath: settingsPath,
    settingsBackupPath: settingsBackupPath,
    settingsMarkerPath: settingsMarkerPath,
    settingsExisted: settingsExisted,
  );

  Map<String, Object?> toJson() => <String, Object?>{
    'schemaVersion': schemaVersion,
    'transactionId': transactionId,
    'phase': phase.name,
    'variantsPath': variantsPath,
    'variantsBackupPath': variantsBackupPath,
    'variantsExisted': variantsExisted,
    'directVariantPaths': directVariantPaths,
    'directVariantBackupPaths': directVariantBackupPaths,
    'customPath': customPath,
    'customBackupPath': customBackupPath,
    'customExisted': customExisted,
    'settingsPath': settingsPath,
    'settingsBackupPath': settingsBackupPath,
    'settingsMarkerPath': settingsMarkerPath,
    'settingsExisted': settingsExisted,
  };

  factory _ResetJournal.fromJson(Map<String, Object?> json) {
    final String? transactionId = json['transactionId'] as String?;
    final String? phaseName = json['phase'] as String?;
    final Object? directVariantPaths = json['directVariantPaths'];
    final Object? directVariantBackupPaths = json['directVariantBackupPaths'];
    if (json['schemaVersion'] != 1 ||
        transactionId == null ||
        !RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(transactionId) ||
        phaseName == null ||
        json['variantsPath'] is! String ||
        json['variantsBackupPath'] is! String ||
        json['variantsExisted'] is! bool ||
        directVariantPaths is! List ||
        directVariantBackupPaths is! List ||
        json['customPath'] is! String ||
        json['customBackupPath'] is! String ||
        json['customExisted'] is! bool ||
        json['settingsPath'] is! String ||
        json['settingsBackupPath'] is! String ||
        json['settingsMarkerPath'] is! String ||
        json['settingsExisted'] is! bool) {
      throw const FormatException('Invalid Factory Fresh Reset journal.');
    }
    if (directVariantPaths.any((Object? value) => value is! String) ||
        directVariantBackupPaths.any((Object? value) => value is! String)) {
      throw const FormatException('Invalid direct-variant journal paths.');
    }
    return _ResetJournal(
      schemaVersion: 1,
      transactionId: transactionId,
      phase: _ResetPhase.values.singleWhere(
        (_ResetPhase phase) => phase.name == phaseName,
        orElse: () => throw const FormatException('Invalid reset phase.'),
      ),
      variantsPath: json['variantsPath'] as String,
      variantsBackupPath: json['variantsBackupPath'] as String,
      variantsExisted: json['variantsExisted'] as bool,
      directVariantPaths: directVariantPaths.cast<String>(),
      directVariantBackupPaths: directVariantBackupPaths.cast<String>(),
      customPath: json['customPath'] as String,
      customBackupPath: json['customBackupPath'] as String,
      customExisted: json['customExisted'] as bool,
      settingsPath: json['settingsPath'] as String,
      settingsBackupPath: json['settingsBackupPath'] as String,
      settingsMarkerPath: json['settingsMarkerPath'] as String,
      settingsExisted: json['settingsExisted'] as bool,
    );
  }
}
