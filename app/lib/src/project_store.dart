import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';
import 'models.dart';
import 'lesson_repository.dart';
import 'project_activity_monitor.dart';
import 'project_name_rules.dart';
import 'project_sequence_store.dart';

enum RestoreFaultPoint { staging, publication, rollback }

abstract interface class RestoreFaultInjector {
  void check(RestoreFaultPoint point);
}

class NoRestoreFaults implements RestoreFaultInjector {
  const NoRestoreFaults();

  @override
  void check(RestoreFaultPoint point) {}
}

class ProjectStore {
  ProjectStore(
    this.repositoryRoot, {
    DateTime Function()? clock,
    String Function()? idFactory,
    ProjectActivityMonitor? activityMonitor,
    RestoreFaultInjector? restoreFaultInjector,
  }) : _clock = clock ?? DateTime.now,
       _idFactory = idFactory ?? _newId,
       _activityMonitor =
           activityMonitor ??
           (Platform.isLinux
               ? LinuxProjectActivityMonitor()
               : WindowsProjectActivityMonitor()),
       _restoreFaultInjector = restoreFaultInjector ?? const NoRestoreFaults();

  static const String manifestFileName = '.pid-project.json';

  final String repositoryRoot;
  final DateTime Function() _clock;
  final String Function() _idFactory;
  final ProjectActivityMonitor _activityMonitor;
  final RestoreFaultInjector _restoreFaultInjector;
  ProjectActivityState? _latestActivityState;

  Directory get devDirectory => Directory(p.join(repositoryRoot, 'dev'));
  Directory get variantsDirectory =>
      Directory(p.join(devDirectory.path, '.pid-variants'));

  static String _newId() {
    final Random random = Random.secure();
    final int first = random.nextInt(0x7fffffff);
    final int second = random.nextInt(0x7fffffff);
    return '$first-$second-${DateTime.now().microsecondsSinceEpoch}';
  }

  Future<Project> ensureDefinitiveSandbox(Lesson lesson) async {
    await devDirectory.create(recursive: true);
    final Directory destination = Directory(
      p.join(devDirectory.path, lesson.id),
    );

    if (await destination.exists()) {
      return _readOrAttachDefinitive(destination, lesson);
    }

    final Directory temporary = await _newTemporaryDirectory(
      'creating-${lesson.id}',
    );

    try {
      await _copyDirectory(lesson.directory, temporary);
      final Project project = Project(
        id: _idFactory(),
        name: lesson.id,
        originLessonId: lesson.id,
        createdAt: _clock().toUtc(),
        kind: ProjectKind.definitive,
        directory: destination,
        isOriginal: true,
      );
      await _writeManifest(temporary, project);
      await temporary.rename(destination.path);
      return project;
    } catch (error) {
      await _deleteIfPresent(temporary);
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'The definitive sandbox could not be created.',
        error.toString(),
      );
    }
  }

  Future<ProjectActivityState> inspectActivity(Project project) async {
    _latestActivityState = null;
    final ProjectActivityState activity = await _activityMonitor.inspect(
      project,
    );
    _latestActivityState = activity;
    return activity;
  }

  ProjectActivityState? get latestActivityState => _latestActivityState;

  ProjectActivityDiagnostic? get latestActivityDiagnostic {
    final Object monitor = _activityMonitor;
    return monitor is ProjectActivityDiagnosticSource
        ? monitor.latestDiagnostic
        : null;
  }

  Future<List<Project>> validateFactoryFreshResetOwnership() async {
    final List<Project> resetProjects = <Project>[];
    if (!await devDirectory.exists()) {
      return resetProjects;
    }
    if (await FileSystemEntity.type(devDirectory.path, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw PidException(
        'Developer storage is not a directory.',
        devDirectory.path,
      );
    }
    await for (final FileSystemEntity entity in devDirectory.list(
      followLinks: false,
    )) {
      final String name = p.basename(entity.path);
      if (entity is File && name == '.gitkeep') {
        continue;
      }
      if (name == p.basename(customLessonResetDirectory.path) ||
          name == '.pid-original-inventory' ||
          name == '.pid-factory-fresh-reset.json' ||
          name == '.pid-factory-fresh-reset.committed.json' ||
          name.startsWith('.pid-factory-fresh-reset-transaction-')) {
        continue;
      }
      if (entity is Link) {
        throw PidException(
          'Factory Fresh Reset found a filesystem link in Developer storage.',
          entity.path,
        );
      }
      if (name == p.basename(variantsDirectory.path)) {
        resetProjects.addAll(await _validateVariantResetOwnership());
        continue;
      }
      if (entity is! Directory) {
        throw PidException(
          'Factory Fresh Reset found an unrecognized Developer-storage entry.',
          entity.path,
        );
      }
      final File manifest = File(p.join(entity.path, manifestFileName));
      if (!await manifest.exists()) {
        throw PidException(
          'Factory Fresh Reset cannot prove ownership of a Developer directory.',
          entity.path,
        );
      }
      final Project project = await _readProject(entity);
      if (project.kind == ProjectKind.definitive) {
        continue;
      }
      await _ensurePathContainedAndLinkFree(entity);
      if (project.kind != ProjectKind.saved ||
          p.basename(entity.path) != project.id) {
        throw PidException(
          'Factory Fresh Reset found invalid project ownership metadata.',
          entity.path,
        );
      }
      resetProjects.add(project);
    }
    return resetProjects;
  }

  Directory get customLessonResetDirectory =>
      Directory(p.join(devDirectory.path, 'custom'));

  Future<List<Project>> _validateVariantResetOwnership() async {
    await _ensureStoragePathLinkFree(variantsDirectory);
    final List<Project> projects = <Project>[];
    if (!await variantsDirectory.exists()) {
      return projects;
    }
    await for (final FileSystemEntity lessonEntity
        in variantsDirectory.list(followLinks: false)) {
      if (lessonEntity is! Directory || lessonEntity is Link) {
        throw PidException(
          'Factory Fresh Reset found unsafe variant storage.',
          lessonEntity.path,
        );
      }
      final String lessonId = p.basename(lessonEntity.path);
      _validateProjectId(lessonId);
      await _ensurePathContainedAndLinkFree(lessonEntity);
      bool hasState = false;
      bool hasLock = false;
      await for (final FileSystemEntity entity
          in lessonEntity.list(followLinks: false)) {
        final String name = p.basename(entity.path);
        if (entity is Link) {
          throw PidException(
            'Factory Fresh Reset found a link in variant storage.',
            entity.path,
          );
        }
        if (entity is File &&
            name == ProjectSequenceStore.stateFileName) {
          hasState = true;
          continue;
        }
        if (entity is File && name == ProjectSequenceStore.lockFileName) {
          hasLock = true;
          continue;
        }
        if (entity is! Directory) {
          throw PidException(
            'Factory Fresh Reset found an unknown variant-storage entry.',
            entity.path,
          );
        }
        await _ensurePathContainedAndLinkFree(entity);
        final Project project = await _readProject(entity);
        if (project.kind != ProjectKind.saved ||
            project.originLessonId != lessonId ||
            project.isOriginal ||
            project.id != p.basename(entity.path)) {
          throw PidException(
            'Factory Fresh Reset found invalid Program Variant metadata.',
            entity.path,
          );
        }
        projects.add(project);
      }
      if (!hasState && projects.isNotEmpty) {
        throw PidException(
          'Program Variant sequence metadata is missing.',
          lessonEntity.path,
        );
      }
      if (hasState) {
        await ProjectSequenceStore(
          lessonEntity,
          lessonId: lessonId,
        ).validateFactoryFreshResetState();
      }
      if (!hasState && !hasLock && projects.isEmpty) {
        throw PidException(
          'Factory Fresh Reset found empty or unknown variant storage.',
          lessonEntity.path,
        );
      }
    }
    return projects;
  }

  Future<Project> restoreDefinitiveSandbox(
    Lesson lesson, {
    required Future<void> Function(Project stagedProject) prepareStagedProject,
    Project? expectedOriginal,
  }) async {
    _latestActivityState = null;
    final Directory destination = Directory(
      p.join(devDirectory.path, lesson.id),
    );
    if (expectedOriginal != null &&
        !await File(p.join(destination.path, manifestFileName)).exists()) {
      throw const RestoreException(
        'The selected Original metadata is missing.',
        'Refresh the project list and try again.',
        sandboxUnchanged: true,
      );
    }
    final Project original = expectedOriginal == null
        ? await _readOrAttachDefinitive(destination, lesson)
        : await _readProject(destination);
    if (expectedOriginal != null &&
        (original.id != expectedOriginal.id ||
            original.name != expectedOriginal.name ||
            original.originLessonId != expectedOriginal.originLessonId ||
            original.createdAt != expectedOriginal.createdAt ||
            original.kind != ProjectKind.definitive ||
            expectedOriginal.kind != ProjectKind.definitive ||
            !expectedOriginal.isOriginal ||
            !_samePath(
              original.directory.path,
              expectedOriginal.directory.path,
            ))) {
      throw const RestoreException(
        'The selected Original changed before refresh.',
        'Refresh the project list and try again.',
        sandboxUnchanged: true,
      );
    }

    final ProjectActivityState activity;
    try {
      activity = await inspectActivity(original);
    } catch (error) {
      throw RestoreException(
        'Project activity could not be determined.',
        error.toString(),
        sandboxUnchanged: true,
      );
    }
    if (activity == ProjectActivityState.active) {
      throw const RestoreException(
        'The definitive sandbox is active.',
        'Close VS Code and any running debugger or program for this project, then try again.',
        sandboxUnchanged: true,
      );
    }
    if (activity == ProjectActivityState.unknown) {
      throw const RestoreException(
        'The definitive sandbox activity is unknown.',
        'PiD cannot safely prove that VS Code or the project debugger is closed.',
        sandboxUnchanged: true,
      );
    }

    final Directory stage = await _newTemporaryDirectory(
      'restoring-${lesson.id}',
    );
    final Directory backup = Directory(
      p.join(
        devDirectory.path,
        '.pid-tmp-restore-backup-${lesson.id}-${_idFactory()}',
      ),
    );
    bool originalMoved = false;

    try {
      await _copyDirectory(destination, stage);
      await _removeStaleIncludedFiles(stage, lesson.directory);
      await _copyDirectory(lesson.directory, stage, includeDisposable: true);
      final Project stagedProject = Project(
        id: original.id,
        name: original.name,
        originLessonId: original.originLessonId,
        createdAt: original.createdAt,
        kind: ProjectKind.definitive,
        directory: stage,
        isOriginal: true,
      );
      await _writeManifest(stage, stagedProject);
      await _validateAuthoritativeCopy(lesson.directory, stage);
      await prepareStagedProject(stagedProject);
      await _validateAuthoritativeCopy(lesson.directory, stage);
      _restoreFaultInjector.check(RestoreFaultPoint.staging);

      final ProjectActivityState finalActivity;
      try {
        finalActivity = await inspectActivity(original);
      } catch (error) {
        throw RestoreException(
          'Project activity could not be determined before replacement.',
          error.toString(),
          sandboxUnchanged: true,
        );
      }
      if (finalActivity == ProjectActivityState.active) {
        throw const RestoreException(
          'The definitive sandbox became active.',
          'Close VS Code and any running debugger or program for this project, then try again.',
          sandboxUnchanged: true,
        );
      }
      if (finalActivity == ProjectActivityState.unknown) {
        throw const RestoreException(
          'The definitive sandbox activity became unknown.',
          'PiD cannot safely prove that VS Code or the project debugger is closed.',
          sandboxUnchanged: true,
        );
      }

      try {
        await destination.rename(backup.path);
        originalMoved = true;
        _restoreFaultInjector.check(RestoreFaultPoint.publication);
        await stage.rename(destination.path);
      } catch (publicationError) {
        if (originalMoved) {
          try {
            _restoreFaultInjector.check(RestoreFaultPoint.rollback);
            await backup.rename(destination.path);
            originalMoved = false;
          } catch (rollbackError) {
            await _deleteIfPresent(stage);
            throw RestoreException(
              'Restore failed and recovery rollback could not be proven.',
              'Publication error: $publicationError\n'
                  'Rollback error: $rollbackError\n'
                  'Recovery copy: ${backup.path}',
              sandboxUnchanged: false,
            );
          }
        }
        await _deleteIfPresent(stage);
        throw RestoreException(
          'The definitive sandbox could not be published.',
          publicationError.toString(),
          sandboxUnchanged: true,
        );
      }

      final Project restored = Project(
        id: original.id,
        name: original.name,
        originLessonId: original.originLessonId,
        createdAt: original.createdAt,
        kind: ProjectKind.definitive,
        directory: destination,
        isOriginal: true,
      );
      await _deleteBackupAfterSuccess(backup);
      return restored;
    } on RestoreException {
      await _deleteIfPresent(stage);
      rethrow;
    } catch (stagingError) {
      await _deleteIfPresent(stage);
      throw RestoreException(
        'The definitive sandbox could not be staged.',
        stagingError.toString(),
        sandboxUnchanged: true,
      );
    }
  }

  Future<List<Project>> discoverProjects(Lesson lesson) async {
    if (!await devDirectory.exists()) {
      return <Project>[];
    }

    final List<Project> projects = <Project>[];
    for (final FileSystemEntity entity
        in await devDirectory.list(followLinks: false).toList()) {
      final String basename = p.basename(entity.path);
      if (entity is! Directory) {
        continue;
      }
      if (basename == p.basename(variantsDirectory.path)) {
        projects.addAll(await _discoverVariantProjects(entity, lesson.id));
        continue;
      }
      if (basename.startsWith('.pid-')) {
        continue;
      }
      if (basename == 'custom' &&
          !await File(p.join(entity.path, manifestFileName)).exists()) {
        continue;
      }

      try {
        final Project project = await _readProject(entity);
        if (project.originLessonId == lesson.id) {
          projects.add(project);
        }
      } on PidException {
        if (basename == lesson.id) {
          projects.add(await _readOrAttachDefinitive(entity, lesson));
          continue;
        }
        rethrow;
      }
    }

    projects.sort(compareProjectsForDisplay);
    return projects;
  }

  Future<String> nextVariantPrefix(Project selected) async {
    _validateProjectId(selected.originLessonId);
    return ProjectSequenceStore(
      Directory(p.join(variantsDirectory.path, selected.originLessonId)),
      lessonId: selected.originLessonId,
    ).nextPrefixForPreview(
      highestSurvivingSequence: () =>
          _highestSurvivingSequence(selected.originLessonId),
    );
  }

  Future<Project> cloneProject(
    Project selected,
    String requestedName, {
    Future<void> Function(Project project)? prepareProject,
  }) async {
    Project source = await _findProject(selected);
    final Directory parent = Directory(
      p.join(variantsDirectory.path, source.originLessonId),
    );
    final ProjectSequenceStore sequenceStore = ProjectSequenceStore(
      parent,
      lessonId: source.originLessonId,
    );
    final String normalizedName = ProjectNameRules.validateDescriptiveName(
      requestedName,
      prefixLength: 1,
    );
    await _ensureStoragePathLinkFree(parent);
    await parent.create(recursive: true);
    await _ensureStoragePathLinkFree(parent);
    late DateTime createdAt;
    try {
      return await sequenceStore.createNext<Project>(
        createProjectId: () => _idFactory(),
        validateProjectId: _validateProjectId,
        nameForSequence: (int sequence) {
          final String prefix = ProjectSequenceStore.prefixForSequence(
            sequence,
          );
          final String description = ProjectNameRules.validateDescriptiveName(
            normalizedName,
            prefixLength: prefix.length,
          );
          return '$prefix $description';
        },
        highestSurvivingSequence: () =>
            _highestSurvivingSequence(source.originLessonId),
        ensureNameAvailable: (_) async {
          source = await _findProject(selected);
        },
        prepareProject:
            (
              Directory stagingDirectory,
              int sequence,
              String id,
              String name,
            ) async {
              await _copyDirectory(source.directory, stagingDirectory);
              createdAt = _clock().toUtc();
              final Project staged = Project(
                id: id,
                name: name,
                originLessonId: source.originLessonId,
                createdAt: createdAt,
                kind: ProjectKind.saved,
                directory: stagingDirectory,
                isOriginal: false,
                allocatedSequence: sequence,
              );
              await _writeManifest(stagingDirectory, staged);
              if (prepareProject != null) {
                await prepareProject(staged);
                await _writeManifest(stagingDirectory, staged);
              }
            },
        createResult:
            (Directory destination, int sequence, String id, String name) =>
                Project(
                  id: id,
                  name: name,
                  originLessonId: source.originLessonId,
                  createdAt: createdAt,
                  kind: ProjectKind.saved,
                  directory: destination,
                  isOriginal: false,
                  allocatedSequence: sequence,
                ),
      );
    } catch (error) {
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'The project variant could not be created.',
        error.toString(),
      );
    }
  }

  Future<Project> createVariant(
    Project selected,
    String requestedName, {
    Future<void> Function(Project project)? prepareProject,
  }) => cloneProject(selected, requestedName, prepareProject: prepareProject);

  Future<Project> renameProject(Project selected, String requestedName) async {
    final Project project = await _findProject(selected);
    if (project.isOriginal) {
      throw const PidException(
        'The Original project cannot be renamed.',
        'Create a named variant to use a different name.',
      );
    }
    final String name;
    final String? prefix = project.allocatedPrefix;
    if (prefix == null) {
      name = _validateProjectName(requestedName);
    } else {
      final String description = ProjectNameRules.validateRenameDescription(
        requestedName,
        prefixLength: prefix.length,
      );
      name = '$prefix $description';
    }
    if (name == project.name) {
      return project;
    }
    await _ensureProjectNameAvailable(
      project.originLessonId,
      name,
      excludingProjectId: project.id,
    );
    final Project renamed = Project(
      id: project.id,
      name: name,
      originLessonId: project.originLessonId,
      createdAt: project.createdAt,
      lastOpenedAt: project.lastOpenedAt,
      kind: project.kind,
      directory: project.directory,
      isOriginal: false,
      allocatedSequence: project.allocatedSequence,
    );
    await _writeManifestAtomically(project.directory, renamed);
    return renamed;
  }

  Future<void> deleteProject(Project selected) async {
    final Project project = await _findProject(selected);
    if (project.isOriginal) {
      throw const PidException(
        'The Original project cannot be deleted.',
        'Create and delete named variants instead.',
      );
    }
    final Directory directory = project.directory;
    await _ensurePathContainedAndLinkFree(directory);
    await directory.delete(recursive: true);
  }

  Future<Project> _readOrAttachDefinitive(
    Directory directory,
    Lesson lesson,
  ) async {
    final File manifest = File(p.join(directory.path, manifestFileName));
    if (!await manifest.exists()) {
      final Project project = Project(
        id: _idFactory(),
        name: lesson.id,
        originLessonId: lesson.id,
        createdAt: (await directory.stat()).changed.toUtc(),
        kind: ProjectKind.definitive,
        directory: directory,
        isOriginal: true,
      );
      await _writeManifest(directory, project);
      return project;
    }

    final Project project = await _readProject(directory);
    if (project.kind != ProjectKind.definitive ||
        project.originLessonId != lesson.id) {
      throw PidException(
        'The definitive sandbox has invalid project metadata.',
        'PiD will not overwrite ${directory.path}. Rename or repair the project directory manually.',
      );
    }
    return project;
  }

  Future<Project> _readProject(Directory directory) async {
    final File file = File(p.join(directory.path, manifestFileName));
    if (!await file.exists()) {
      throw PidException('Missing project metadata in ${directory.path}.');
    }

    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('Project manifest root is not an object.');
      }

      final String? kindName = decoded['kind'] as String?;
      final ProjectKind kind = ProjectKind.values.firstWhere(
        (ProjectKind value) => value.name == kindName,
        orElse: () => throw const FormatException('Unknown project kind.'),
      );
      final Object? sequenceValue = decoded['allocatedSequence'];
      if (sequenceValue != null &&
          (sequenceValue is! int || sequenceValue < 1 || sequenceValue > 702)) {
        throw const FormatException('Invalid allocated project sequence.');
      }
      final Project project = Project(
        id: decoded['id'] as String,
        name: decoded['name'] as String,
        originLessonId: decoded['originLessonId'] as String,
        createdAt: DateTime.parse(decoded['createdAt'] as String),
        kind: kind,
        directory: directory,
        isOriginal: kind == ProjectKind.definitive,
        allocatedSequence: sequenceValue as int?,
      );
      final String? allocatedPrefix = project.allocatedPrefix;
      if (allocatedPrefix != null &&
          !project.name.startsWith('$allocatedPrefix ') &&
          !project.name.startsWith('${allocatedPrefix}_')) {
        throw const FormatException(
          'Allocated project sequence does not match its name.',
        );
      }
      return project;
    } catch (error) {
      throw PidException(
        'Project metadata could not be read.',
        '${file.path}\n$error',
      );
    }
  }

  Future<void> _writeManifest(Directory directory, Project project) async {
    final File file = File(p.join(directory.path, manifestFileName));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(<String, Object?>{
        'schemaVersion': 1,
        'id': project.id,
        'name': project.name,
        'originLessonId': project.originLessonId,
        'createdAt': project.createdAt.toIso8601String(),
        'kind': project.kind.name,
        'isOriginal': project.isOriginal,
        if (project.allocatedSequence != null)
          'allocatedSequence': project.allocatedSequence,
      }),
      flush: true,
    );
  }

  Future<List<Project>> _discoverVariantProjects(
    Directory root,
    String lessonId,
  ) async {
    final List<Project> projects = <Project>[];
    final Directory lessonDirectory = Directory(p.join(root.path, lessonId));
    if (!await lessonDirectory.exists()) {
      return projects;
    }

    await for (final FileSystemEntity entity in lessonDirectory.list(
      followLinks: false,
    )) {
      if (entity is! Directory) {
        continue;
      }
      if (p.basename(entity.path).startsWith('.pid-')) {
        continue;
      }
      final Project project = await _readProject(entity);
      if (project.originLessonId != lessonId ||
          project.isOriginal ||
          p.basename(entity.path) != project.id) {
        throw PidException(
          'The project variant has invalid project metadata.',
          entity.path,
        );
      }
      projects.add(project);
    }
    return projects;
  }

  Future<int> _highestSurvivingSequence(String lessonId) async {
    final List<Project> projects = await _discoverVariantProjects(
      variantsDirectory,
      lessonId,
    );
    return projects.fold<int>(
      0,
      (int highest, Project project) =>
          project.allocatedSequence == null ||
              project.allocatedSequence! <= highest
          ? highest
          : project.allocatedSequence!,
    );
  }

  Future<Project> _findProject(Project selected) async {
    if (!await devDirectory.exists()) {
      throw const PidException(
        'The selected project was not found.',
        'Refresh the project list and try again.',
      );
    }
    final List<Project> candidates = <Project>[];
    for (final FileSystemEntity entity
        in await devDirectory.list(followLinks: false).toList()) {
      if (entity is! Directory) {
        continue;
      }
      final String basename = p.basename(entity.path);
      if (basename == p.basename(variantsDirectory.path)) {
        final Directory parent = Directory(
          p.join(entity.path, selected.originLessonId),
        );
        if (await parent.exists()) {
          for (final FileSystemEntity variant
              in await parent.list(followLinks: false).toList()) {
            if (variant is Directory &&
                !p.basename(variant.path).startsWith('.pid-')) {
              candidates.add(await _readProject(variant));
            }
          }
        }
        continue;
      }
      if (basename.startsWith('.pid-') ||
          (basename == 'custom' &&
              !await File(p.join(entity.path, manifestFileName)).exists())) {
        continue;
      }
      try {
        candidates.add(await _readProject(entity));
      } on PidException {
        continue;
      }
    }
    return candidates.singleWhere(
      (Project candidate) =>
          candidate.id == selected.id &&
          candidate.originLessonId == selected.originLessonId &&
          _samePath(candidate.directory.path, selected.directory.path),
      orElse: () => throw const PidException(
        'The selected project was not found.',
        'Refresh the project list and try again.',
      ),
    );
  }

  Future<void> _ensureProjectNameAvailable(
    String lessonId,
    String name, {
    String? excludingProjectId,
  }) async {
    final List<Project> projects = <Project>[];
    if (!await devDirectory.exists()) {
      return;
    }
    for (final FileSystemEntity entity
        in await devDirectory.list(followLinks: false).toList()) {
      if (entity is! Directory) {
        continue;
      }
      if (p.basename(entity.path) == p.basename(variantsDirectory.path)) {
        projects.addAll(await _discoverVariantProjects(entity, lessonId));
        continue;
      }
      if (p.basename(entity.path).startsWith('.pid-')) {
        continue;
      }
      try {
        final Project project = await _readProject(entity);
        if (project.originLessonId == lessonId) {
          projects.add(project);
        }
      } on PidException {
        if (p.basename(entity.path) != lessonId) {
          continue;
        }
        rethrow;
      }
    }
    if (projects.any(
      (Project project) =>
          project.id != excludingProjectId &&
          ProjectNameRules.equalsIgnoringAsciiCase(
            project.isOriginal ? 'Original' : project.name,
            name,
          ),
    )) {
      throw PidException(
        'A project named "$name" already exists in this lesson.',
        'Choose a different project name.',
      );
    }
  }

  Future<void> _writeManifestAtomically(
    Directory directory,
    Project project,
  ) async {
    final File manifest = File(p.join(directory.path, manifestFileName));
    final File temporary = File(
      p.join(directory.path, '.$manifestFileName.${_newId()}.tmp'),
    );
    try {
      await temporary.writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'schemaVersion': 1,
          'id': project.id,
          'name': project.name,
          'originLessonId': project.originLessonId,
          'createdAt': project.createdAt.toIso8601String(),
          'lastOpenedAt': project.lastOpenedAt?.toIso8601String(),
          'kind': project.kind.name,
          'isOriginal': project.isOriginal,
          if (project.allocatedSequence != null)
            'allocatedSequence': project.allocatedSequence,
        }),
        flush: true,
      );
      await temporary.rename(manifest.path);
    } catch (_) {
      if (await temporary.exists()) {
        await temporary.delete();
      }
      rethrow;
    }
  }

  String _validateProjectName(String requested) {
    final String name = requested.trim();
    if (name.length > 80 ||
        name.isEmpty ||
        name.contains('--') ||
        !RegExp(r'^[A-Za-z][A-Za-z0-9 _-]*[A-Za-z0-9]$|^[A-Za-z]$')
            .hasMatch(name)) {
      throw PidException(
        'The project name is not valid.',
        'Use 1-80 characters, beginning with a letter and ending with a letter or digit. Hyphens must be interior and non-consecutive.',
      );
    }
    return name;
  }

  void _validateProjectId(String id) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(id) ||
        id.length > 100) {
      throw PidException('The project identifier is not valid.', id);
    }
  }

  Future<void> _ensurePathContainedAndLinkFree(Directory candidate) async {
    final String expectedRoot = p.normalize(p.absolute(devDirectory.path));
    final String resolved = p.normalize(p.absolute(candidate.path));
    if (resolved != expectedRoot && !p.isWithin(expectedRoot, resolved)) {
      throw PidException(
        'The project path is not inside dev storage.',
        candidate.path,
      );
    }
    for (final FileSystemEntity entity
        in await candidate.list(recursive: true, followLinks: false).toList()) {
      if (entity is Link) {
        throw PidException(
          'The project contains a filesystem link.',
          entity.path,
        );
      }
    }
  }

  Future<void> _ensureStoragePathLinkFree(Directory candidate) async {
    final String root = p.normalize(p.absolute(devDirectory.path));
    final String path = p.normalize(p.absolute(candidate.path));
    if (!p.isWithin(root, path)) {
      throw PidException(
        'The project path is not inside dev storage.',
        candidate.path,
      );
    }
    final String relative = p.relative(path, from: root);
    Directory current = devDirectory;
    for (final String part in p.split(relative)) {
      current = Directory(p.join(current.path, part));
      final FileSystemEntityType type = await FileSystemEntity.type(
        current.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.link) {
        throw PidException(
          'The project storage path contains a filesystem link.',
          current.path,
        );
      }
      if (type == FileSystemEntityType.notFound) {
        return;
      }
    }
  }

  bool _samePath(String left, String right) {
    final String a = p.normalize(p.absolute(left));
    final String b = p.normalize(p.absolute(right));
    return Platform.isWindows ? a.toLowerCase() == b.toLowerCase() : a == b;
  }

  Future<Directory> _newTemporaryDirectory(String label) async {
    await devDirectory.create(recursive: true);
    final String safeLabel = label.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-');
    return Directory(
      p.join(devDirectory.path, '.pid-tmp-$safeLabel-${_newId()}'),
    ).create();
  }

  Future<void> _copyDirectory(
    Directory source,
    Directory destination, {
    bool includeDisposable = false,
  }) async {
    await for (final FileSystemEntity entity in source.list(
      followLinks: false,
    )) {
      final String relative = p.relative(entity.path, from: source.path);
      if (!includeDisposable && _isDisposable(relative)) {
        continue;
      }

      final String targetPath = p.join(destination.path, relative);
      if (entity is File) {
        await Directory(p.dirname(targetPath)).create(recursive: true);
        await entity.copy(targetPath);
      } else if (entity is Directory) {
        final Directory target = await Directory(targetPath)
            .create(recursive: true);
        await _copyDirectory(
          entity,
          target,
          includeDisposable: includeDisposable,
        );
      } else {
        throw PidException(
          'The project contains an unsupported filesystem link.',
          entity.path,
        );
      }
    }
  }

  Future<void> _validateAuthoritativeCopy(
    Directory authoritative,
    Directory stage,
  ) async {
    final Map<String, bool> expected = await _directoryEntries(authoritative);
    final Map<String, bool> staged = await _directoryEntries(
      stage,
      ignoredRoots: <String>{'.vscode', 'build'},
      ignoredFileNames: <String>{manifestFileName},
    );

    for (final MapEntry<String, bool> entry in expected.entries) {
      if (staged[entry.key] != entry.value) {
        throw FileSystemException(
          'The staged replacement is missing or changed authoritative entry: '
          '${entry.key}',
          stage.path,
        );
      }
      if (entry.value) {
        continue;
      }
      final List<int> source = await File(p.join(authoritative.path, entry.key))
          .readAsBytes();
      final List<int> copy = await File(p.join(stage.path, entry.key))
          .readAsBytes();
      if (source.length != copy.length) {
        throw FileSystemException(
          'The staged file size does not match: ${entry.key}',
          stage.path,
        );
      }
      for (int index = 0; index < source.length; index++) {
        if (source[index] != copy[index]) {
          throw FileSystemException(
            'The staged file content does not match: ${entry.key}',
            stage.path,
          );
        }
      }
    }
  }

  Future<Map<String, bool>> _directoryEntries(
    Directory directory, {
    Set<String> ignoredRoots = const <String>{},
    Set<String> ignoredFileNames = const <String>{},
  }) async {
    final Map<String, bool> entries = <String, bool>{};
    await for (final FileSystemEntity entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      final String relative = p.relative(entity.path, from: directory.path);
      final List<String> parts = p.split(relative);
      if (parts.isNotEmpty && ignoredRoots.contains(parts.first)) {
        continue;
      }
      if (ignoredFileNames.contains(p.basename(entity.path))) {
        continue;
      }
      if (entity is Link) {
        throw FileSystemException(
          'Filesystem links are not supported in lesson projects.',
          entity.path,
        );
      }
      entries[relative] = entity is Directory;
    }
    return entries;
  }

  Future<void> _deleteBackupAfterSuccess(Directory backup) async {
    try {
      await _deleteIfPresent(backup);
    } catch (error) {
      stderr.writeln(
        'PiD restored the sandbox but could not remove the recovery copy '
        '${backup.path}: $error',
      );
    }
  }

  bool _isDisposable(String relativePath) {
    final String normalized = relativePath.replaceAll('\\', '/').toLowerCase();
    final String fileName = p.basename(relativePath).toLowerCase();
    return normalized == '.vscode' ||
        normalized.startsWith('.vscode/') ||
        normalized == 'build' ||
        normalized.startsWith('build/') ||
        normalized == 'obj' ||
        normalized.startsWith('obj/') ||
        fileName.endsWith('.exe') ||
        fileName.endsWith('.obj') ||
        fileName.endsWith('.o') ||
        fileName.endsWith('.pdb') ||
        fileName.endsWith('.ilk') ||
        fileName == manifestFileName;
  }

  Future<void> _removeStaleIncludedFiles(
    Directory staged,
    Directory authoritative,
  ) async {
    final LessonRepository repository = LessonRepository(repositoryRoot);
    final Map<String, List<int>> expected = await _includedFileContents(
      authoritative,
      repository,
    );
    final List<FileSystemEntity> entries = await staged
        .list(recursive: true, followLinks: false)
        .toList();
    for (final FileSystemEntity entity in entries.reversed) {
      final String relative = p
          .relative(entity.path, from: staged.path)
          .replaceAll('\\', '/');
      if (entity is File &&
          !_isDisposable(relative) &&
          repository.classifyAuthoritativePath(relative) == 'included' &&
          !expected.containsKey(relative)) {
        await entity.delete();
      }
    }
  }

  Future<Map<String, List<int>>> _includedFileContents(
    Directory directory,
    LessonRepository repository,
  ) async {
    final Map<String, List<int>> result = <String, List<int>>{};
    await for (final FileSystemEntity entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is Link) {
        throw PidException(
          'The project contains an unsupported filesystem link.',
          entity.path,
        );
      }
      if (entity is! File) {
        continue;
      }
      final String relative = p
          .relative(entity.path, from: directory.path)
          .replaceAll('\\', '/');
      if (_isDisposable(relative) ||
          repository.classifyAuthoritativePath(relative) == 'excluded') {
        continue;
      }
      result[relative] = await entity.readAsBytes();
    }
    return result;
  }

  Future<void> _deleteIfPresent(Directory directory) async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }
}
