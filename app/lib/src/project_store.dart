import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';
import 'models.dart';
import 'project_activity_monitor.dart';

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
       _activityMonitor = activityMonitor ?? WindowsProjectActivityMonitor(),
       _restoreFaultInjector = restoreFaultInjector ?? const NoRestoreFaults();

  static const String manifestFileName = '.pid-project.json';

  static final RegExp projectNamePattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9_-]*$',
  );

  final String repositoryRoot;
  final DateTime Function() _clock;
  final String Function() _idFactory;
  final ProjectActivityMonitor _activityMonitor;
  final RestoreFaultInjector _restoreFaultInjector;

  Directory get devDirectory => Directory(p.join(repositoryRoot, 'dev'));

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

  Future<ProjectActivityState> inspectActivity(Project project) {
    return _activityMonitor.inspect(project);
  }

  Future<Project> restoreDefinitiveSandbox(
    Lesson lesson, {
    required Future<void> Function(Project stagedProject) prepareStagedProject,
  }) async {
    final Directory destination = Directory(
      p.join(devDirectory.path, lesson.id),
    );
    final Project original = await _readOrAttachDefinitive(destination, lesson);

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
      await _copyDirectory(lesson.directory, stage, includeDisposable: true);
      final Project stagedProject = Project(
        id: original.id,
        name: original.name,
        originLessonId: original.originLessonId,
        createdAt: original.createdAt,
        kind: ProjectKind.definitive,
        directory: stage,
      );
      await _writeManifest(stage, stagedProject);
      await _validateAuthoritativeCopy(lesson.directory, stage);
      await prepareStagedProject(stagedProject);
      await _validateAuthoritativeCopy(lesson.directory, stage);
      _restoreFaultInjector.check(RestoreFaultPoint.staging);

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
      );
      await _deleteBackupAfterSuccess(backup);
      return restored;
    } on RestoreException {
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
      if (entity is! Directory ||
          p.basename(entity.path).startsWith('.pid-tmp-')) {
        continue;
      }

      try {
        final Project project = await _readProject(entity);
        if (project.originLessonId == lesson.id) {
          projects.add(project);
        }
      } on PidException {
        if (p.basename(entity.path) == lesson.id) {
          projects.add(await _readOrAttachDefinitive(entity, lesson));
          continue;
        }
        rethrow;
      }
    }

    projects.sort((Project left, Project right) {
      if (left.kind != right.kind) {
        return left.kind == ProjectKind.definitive ? -1 : 1;
      }
      return left.name.toLowerCase().compareTo(right.name.toLowerCase());
    });
    return projects;
  }

  Future<Project> saveAs(Project source, String requestedName) async {
    final String name = requestedName.trim();
    if (!projectNamePattern.hasMatch(name)) {
      throw const PidException(
        'The project name is not valid.',
        'Use letters, digits, underscores, or hyphens, and begin with a letter or digit.',
      );
    }

    await devDirectory.create(recursive: true);
    final Directory destination = Directory(p.join(devDirectory.path, name));
    final List<FileSystemEntity> existing = await devDirectory
        .list(followLinks: false)
        .toList();
    final bool duplicate = existing.any(
      (FileSystemEntity entity) =>
          entity is Directory &&
          p.basename(entity.path).toLowerCase() == name.toLowerCase(),
    );
    if (duplicate) {
      throw PidException(
        'A project named "$name" already exists.',
        'Choose a different project name. Existing projects are never overwritten.',
      );
    }

    final Directory temporary = await _newTemporaryDirectory('saving-$name');

    try {
      await _copyDirectory(source.directory, temporary);
      final Project project = Project(
        id: _idFactory(),
        name: name,
        originLessonId: source.originLessonId,
        createdAt: _clock().toUtc(),
        kind: ProjectKind.saved,
        directory: destination,
      );
      await _writeManifest(temporary, project);
      await temporary.rename(destination.path);
      return project;
    } catch (error) {
      await _deleteIfPresent(temporary);
      if (error is PidException) {
        rethrow;
      }
      throw PidException('The project could not be saved.', error.toString());
    }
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
      return Project(
        id: decoded['id'] as String,
        name: decoded['name'] as String,
        originLessonId: decoded['originLessonId'] as String,
        createdAt: DateTime.parse(decoded['createdAt'] as String),
        kind: kind,
        directory: directory,
      );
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
      }),
      flush: true,
    );
  }

  Future<Directory> _newTemporaryDirectory(String label) async {
    await devDirectory.create(recursive: true);
    final String safeLabel = label.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '-');
    return Directory(
      p.join(devDirectory.path, '.pid-tmp-$safeLabel-${_idFactory()}'),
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

    if (!_sameKeys(expected, staged)) {
      throw FileSystemException(
        'The staged replacement does not match the authoritative lesson.',
        stage.path,
      );
    }

    for (final MapEntry<String, bool> entry in expected.entries) {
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

  bool _sameKeys(Map<String, bool> left, Map<String, bool> right) {
    if (left.length != right.length) {
      return false;
    }
    for (final MapEntry<String, bool> entry in left.entries) {
      if (right[entry.key] != entry.value) {
        return false;
      }
    }
    return true;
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
        fileName.endsWith('.exe') ||
        fileName.endsWith('.obj') ||
        fileName.endsWith('.o') ||
        fileName.endsWith('.pdb') ||
        fileName.endsWith('.ilk') ||
        fileName == manifestFileName;
  }

  Future<void> _deleteIfPresent(Directory directory) async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }
}
