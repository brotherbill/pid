import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'core/pid_exception.dart';
import 'models.dart';
import 'project_name_rules.dart';
import 'project_sequence_store.dart';

enum CustomLessonSort { name, mostRecent }

class CustomLessonStore {
  CustomLessonStore(
    this.repositoryRoot, {
    DateTime Function()? clock,
    String Function()? idFactory,
  }) : _clock = clock ?? DateTime.now,
       _idFactory = idFactory ?? _newId;

  static const String directoryName = 'custom';
  static const String lessonManifestFileName = '.pid-custom-lesson.json';
  static const String projectManifestFileName = '.pid-project.json';
  static final RegExp namePattern = RegExp(
    r'^[A-Za-z](?:[A-Za-z0-9 _-]*[A-Za-z0-9])?$',
  );

  final String repositoryRoot;
  final DateTime Function() _clock;
  final String Function() _idFactory;

  Directory get customDirectory =>
      Directory(p.join(repositoryRoot, 'dev', directoryName));

  static String _newId() {
    final Random random = Random.secure();
    return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-'
        '${random.nextInt(0x7fffffff).toRadixString(36)}-'
        '${random.nextInt(0x7fffffff).toRadixString(36)}';
  }

  Future<CustomLesson> createLesson(
    String requestedLessonName,
    String requestedProjectName, {
    Future<void> Function(Project project)? prepareProject,
  }) async {
    final String lessonName = _validateName(requestedLessonName, 'lesson');
    final String projectName = _validateName(requestedProjectName, 'project');
    await _ensureCustomDirectory();
    await _ensureLessonNameAvailable(lessonName);

    final String lessonId = _newSafeId();
    final String projectId = _newSafeId();
    final Directory destination = Directory(
      p.join(customDirectory.path, lessonId),
    );
    final Directory temporary = await _temporaryDirectory('creating-lesson');
    final DateTime createdAt = _clock().toUtc();

    try {
      final Project project = Project(
        id: projectId,
        name: projectName,
        originLessonId: lessonId,
        createdAt: createdAt,
        kind: ProjectKind.custom,
        directory: Directory(p.join(temporary.path, projectId)),
        isOriginal: true,
      );
      await _writeHelloWorldProject(project);
      if (prepareProject != null) {
        await prepareProject(project);
      }
      await _writeLessonManifest(
        temporary,
        id: lessonId,
        name: lessonName,
        createdAt: createdAt,
        lastOpenedAt: null,
        originalProjectId: projectId,
      );
      await temporary.rename(destination.path);
      final Project published = _withProjectDirectory(
        project,
        Directory(p.join(destination.path, projectId)),
      );
      return CustomLesson(
        id: lessonId,
        name: lessonName,
        createdAt: createdAt,
        lastOpenedAt: null,
        directory: destination,
        projects: <Project>[published],
      );
    } catch (error) {
      await _deleteIfPresent(temporary);
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'The custom lesson could not be created.',
        error.toString(),
      );
    }
  }

  Future<CustomLesson> create(String lessonName, String projectName) =>
      createLesson(lessonName, projectName);

  Future<List<CustomLesson>> discoverLessons({
    CustomLessonSort sortBy = CustomLessonSort.name,
  }) async {
    if (!await _customDirectoryExists()) {
      return <CustomLesson>[];
    }
    await _rejectLinksInPath(customDirectory);
    final List<CustomLesson> lessons = <CustomLesson>[];
    await for (final FileSystemEntity entity in customDirectory.list(
      followLinks: false,
    )) {
      if (entity is! Directory || p.basename(entity.path).startsWith('.pid-')) {
        if (entity is Link) {
          throw PidException(
            'The custom lesson store contains a filesystem link.',
            entity.path,
          );
        }
        continue;
      }
      await _rejectLinksRecursively(entity);
      lessons.add(await _readLesson(entity));
    }

    if (sortBy == CustomLessonSort.name) {
      lessons.sort(_compareNames);
    } else {
      final Map<String, DateTime> activity = <String, DateTime>{};
      for (final CustomLesson lesson in lessons) {
        activity[lesson.id] = await _latestActivity(lesson);
      }
      lessons.sort((CustomLesson left, CustomLesson right) {
        final int recent = activity[right.id]!.compareTo(activity[left.id]!);
        return recent != 0 ? recent : _compareNames(left, right);
      });
    }
    return lessons;
  }

  Future<List<CustomLesson>> discover({
    CustomLessonSort sortBy = CustomLessonSort.name,
  }) => discoverLessons(sortBy: sortBy);

  Future<List<CustomLesson>> listLessons({
    CustomLessonSort sortBy = CustomLessonSort.name,
  }) => discoverLessons(sortBy: sortBy);

  Future<List<Project>> discoverProjects(
    CustomLesson lesson, {
    CustomLessonSort sortBy = CustomLessonSort.name,
  }) async {
    final CustomLesson persisted = await _readLesson(
      await _validatedLessonDirectory(lesson),
    );
    final List<Project> projects = List<Project>.of(persisted.projects);
    if (sortBy == CustomLessonSort.name) {
      projects.sort(_compareProjects);
    } else {
      final Map<String, DateTime> activity = <String, DateTime>{};
      for (final Project project in projects) {
        activity[project.id] = await _latestProjectActivity(project);
      }
      projects.sort((Project left, Project right) {
        final int recent = activity[right.id]!.compareTo(activity[left.id]!);
        return recent != 0 ? recent : _compareProjects(left, right);
      });
    }
    return List<Project>.unmodifiable(projects);
  }

  Future<List<Project>> validateFactoryFreshResetOwnership() async {
    final List<Project> projects = <Project>[];
    final FileSystemEntityType customType = await FileSystemEntity.type(
      customDirectory.path,
      followLinks: false,
    );
    if (customType == FileSystemEntityType.notFound) {
      return projects;
    }
    if (customType == FileSystemEntityType.link ||
        customType != FileSystemEntityType.directory) {
      throw PidException(
        'Factory Fresh Reset found unsafe My Lessons storage.',
        customDirectory.path,
      );
    }
    await _rejectLinksInPath(customDirectory);
    await for (final FileSystemEntity entity in customDirectory.list(
      followLinks: false,
    )) {
      final String name = p.basename(entity.path);
      if (entity is Link || entity is! Directory) {
        throw PidException(
          'Factory Fresh Reset found an unknown My Lessons entry.',
          entity.path,
        );
      }
      if (name.startsWith('.pid-')) {
        throw PidException(
          'My Lessons contains pending or recovery data.',
          entity.path,
        );
      }
      final CustomLesson lesson = await _readLesson(entity);
      await _validatedLessonDirectory(lesson);
      projects.addAll(lesson.projects);
    }
    return projects;
  }

  Future<String> nextVariantPrefix(Project selected) async {
    _validateId(selected.originLessonId);
    final CustomLesson lesson = await _lessonForProject(selected);
    return ProjectSequenceStore(
      lesson.directory,
      lessonId: selected.originLessonId,
    ).nextPrefixForPreview(
      highestSurvivingSequence: () async {
        final CustomLesson persisted = await _lessonForProject(selected);
        return _highestSurvivingSequence(persisted);
      },
    );
  }

  Future<DateTime> recordOpened(Project project) async {
    final CustomLesson lesson = await _lessonForProject(project);
    final DateTime openedAt = _clock().toUtc();
    await _writeLessonManifest(
      lesson.directory,
      id: lesson.id,
      name: lesson.name,
      createdAt: lesson.createdAt,
      lastOpenedAt: openedAt,
      originalProjectId: lesson.projects
          .singleWhere((Project value) => value.isOriginal)
          .id,
    );
    final Project selected = lesson.projects.singleWhere(
      (Project candidate) => candidate.id == project.id,
    );
    await _writeProjectManifest(
      selected.directory,
      _withProjectLastOpenedAt(selected, openedAt),
    );
    return openedAt;
  }

  Future<DateTime> markOpened(Project project) => recordOpened(project);

  Future<void> deleteLesson(CustomLesson lesson) async {
    final Directory directory = await _validatedLessonDirectory(lesson);
    await _rejectLinksRecursively(directory);
    final CustomLesson persisted = await _readLesson(directory);
    if (persisted.id != lesson.id || persisted.name != lesson.name) {
      throw const PidException(
        'The selected custom lesson no longer matches its metadata.',
        'Refresh the lesson list and try again.',
      );
    }
    await directory.delete(recursive: true);
  }

  Future<void> delete(CustomLesson lesson) => deleteLesson(lesson);

  Future<void> deleteProject(Project project) async {
    final CustomLesson lesson = await _lessonForProject(project);
    final Project persisted = lesson.projects.singleWhere(
      (Project candidate) => candidate.id == project.id,
      orElse: () => throw const PidException(
        'The selected custom project was not found.',
        'Refresh the lesson list and try again.',
      ),
    );
    if (persisted.isOriginal) {
      throw const PidException(
        'The Original project cannot be deleted.',
        'Create and delete named variants instead.',
      );
    }
    final Directory directory = await _validatedProjectDirectory(
      persisted,
      lesson,
    );
    await _rejectLinksRecursively(directory);
    await directory.delete(recursive: true);
  }

  Future<Project> cloneProject(
    Project selected,
    String requestedName, {
    Future<void> Function(Project project)? prepareProject,
  }) async {
    CustomLesson lesson = await _lessonForProject(selected);
    Project source = lesson.projects.singleWhere(
      (Project project) => project.id == selected.id,
    );
    final ProjectSequenceStore sequenceStore = ProjectSequenceStore(
      lesson.directory,
      lessonId: lesson.id,
    );
    final String normalizedName = ProjectNameRules.validateDescriptiveName(
      requestedName,
      prefixLength: 1,
    );
    late DateTime createdAt;
    try {
      return await sequenceStore.createNext<Project>(
        createProjectId: _newSafeId,
        validateProjectId: _validateId,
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
        highestSurvivingSequence: () async {
          lesson = await _lessonForProject(selected);
          return _highestSurvivingSequence(lesson);
        },
        ensureNameAvailable: (_) async {
          lesson = await _lessonForProject(selected);
          source = lesson.projects.singleWhere(
            (Project project) => project.id == selected.id,
          );
        },
        prepareProject:
            (
              Directory stagingDirectory,
              int sequence,
              String projectId,
              String name,
            ) async {
              await _copyProjectDirectory(source.directory, stagingDirectory);
              createdAt = _clock().toUtc();
              final Project staged = Project(
                id: projectId,
                name: name,
                originLessonId: lesson.id,
                createdAt: createdAt,
                kind: ProjectKind.custom,
                directory: stagingDirectory,
                isOriginal: false,
                allocatedSequence: sequence,
              );
              await _writeProjectManifest(stagingDirectory, staged);
              if (prepareProject != null) {
                await prepareProject(staged);
                await _writeProjectManifest(stagingDirectory, staged);
              }
            },
        createResult:
            (
              Directory destination,
              int sequence,
              String projectId,
              String name,
            ) => Project(
              id: projectId,
              name: name,
              originLessonId: lesson.id,
              createdAt: createdAt,
              kind: ProjectKind.custom,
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
        'The custom project variant could not be created.',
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
    final CustomLesson lesson = await _lessonForProject(selected);
    final Project project = lesson.projects.singleWhere(
      (Project candidate) => candidate.id == selected.id,
    );
    if (project.isOriginal) {
      throw const PidException(
        'The Original project cannot be renamed.',
        'Create a named variant to use a different name.',
      );
    }
    final String name;
    final String? prefix = project.allocatedPrefix;
    if (prefix == null) {
      name = _validateName(requestedName, 'project');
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
    if (lesson.projects.any(
      (Project candidate) =>
          candidate.id != project.id &&
          ProjectNameRules.equalsIgnoringAsciiCase(
            candidate.isOriginal ? 'Original' : candidate.name,
            name,
          ),
    )) {
      throw PidException(
        'A project named "$name" already exists in this lesson.',
        'Choose a different project name.',
      );
    }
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
    await _writeProjectManifestAtomically(project.directory, renamed);
    return renamed;
  }

  Future<CustomLesson> _readLesson(Directory directory) async {
    final File manifest = File(p.join(directory.path, lessonManifestFileName));
    if (!await manifest.exists()) {
      throw PidException('Custom lesson metadata is missing.', manifest.path);
    }

    try {
      final Object? decoded = jsonDecode(await manifest.readAsString());
      if (decoded is! Map<String, Object?> || decoded['schemaVersion'] != 1) {
        throw const FormatException('Invalid custom lesson manifest.');
      }
      final String id = decoded['id'] as String;
      final String name = decoded['name'] as String;
      _validateId(id);
      if (p.basename(directory.path) != id) {
        throw const FormatException(
          'Custom lesson id does not match its directory.',
        );
      }
      final String validName = _validateName(name, 'lesson');
      if (validName != name) {
        throw const FormatException('Unnormalized lesson name.');
      }
      final DateTime createdAt = DateTime.parse(decoded['createdAt'] as String)
          .toUtc();
      final String? opened = decoded['lastOpenedAt'] as String?;
      final DateTime? lastOpenedAt = opened == null
          ? null
          : DateTime.parse(opened).toUtc();
      final List<Project> projects = <Project>[];
      await for (final FileSystemEntity entity in directory.list(
        followLinks: false,
      )) {
        if (entity is Link) {
          throw const FormatException(
            'Filesystem links are not supported in custom lessons.',
          );
        }
        if (entity is Directory && !p.basename(entity.path).startsWith('.')) {
          projects.add(await _readProject(entity, id));
        }
      }
      if (projects.isEmpty) {
        throw const FormatException('Custom lesson contains no projects.');
      }
      final String? manifestOriginalId =
          decoded.containsKey('originalProjectId')
          ? decoded['originalProjectId'] as String?
          : null;
      String originalId;
      if (manifestOriginalId != null) {
        _validateId(manifestOriginalId);
        if (!projects.any(
          (Project project) => project.id == manifestOriginalId,
        )) {
          throw const FormatException(
            'Original project id does not identify a project.',
          );
        }
        originalId = manifestOriginalId;
      } else if (projects.length == 1) {
        originalId = projects.single.id;
      } else {
        final List<Project> chronological = List<Project>.of(projects)
          ..sort((Project left, Project right) {
            final int created = left.createdAt.compareTo(right.createdAt);
            return created != 0 ? created : left.id.compareTo(right.id);
          });
        originalId = chronological.first.id;
      }
      for (int index = 0; index < projects.length; index++) {
        final Project project = projects[index];
        projects[index] = Project(
          id: project.id,
          name: project.name,
          originLessonId: project.originLessonId,
          createdAt: project.createdAt,
          lastOpenedAt: project.lastOpenedAt,
          kind: project.kind,
          directory: project.directory,
          isOriginal: project.id == originalId,
          allocatedSequence: project.allocatedSequence,
        );
      }
      projects.sort(_compareProjects);
      return CustomLesson(
        id: id,
        name: name,
        createdAt: createdAt,
        lastOpenedAt: lastOpenedAt,
        directory: directory,
        projects: List<Project>.unmodifiable(projects),
      );
    } catch (error) {
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'Custom lesson metadata could not be read.',
        '${manifest.path}\n$error',
      );
    }
  }

  int _highestSurvivingSequence(CustomLesson lesson) => lesson.projects.fold(
    0,
    (int highest, Project project) =>
        project.allocatedSequence == null ||
            project.allocatedSequence! <= highest
        ? highest
        : project.allocatedSequence!,
  );

  Future<Project> _readProject(Directory directory, String lessonId) async {
    final File manifest = File(p.join(directory.path, projectManifestFileName));
    if (!await manifest.exists()) {
      throw PidException('Custom project metadata is missing.', manifest.path);
    }
    try {
      final Object? decoded = jsonDecode(await manifest.readAsString());
      if (decoded is! Map<String, Object?> || decoded['schemaVersion'] != 1) {
        throw const FormatException('Invalid project manifest.');
      }
      final String id = decoded['id'] as String;
      _validateId(id);
      if (p.basename(directory.path) != id) {
        throw const FormatException('Project id does not match its directory.');
      }
      final String name = _validateName(decoded['name'] as String, 'project');
      if (name != decoded['name'] ||
          decoded['originLessonId'] != lessonId ||
          decoded['kind'] != ProjectKind.custom.name) {
        throw const FormatException('Invalid custom project metadata.');
      }
      final Object? sequenceValue = decoded['allocatedSequence'];
      if (sequenceValue != null &&
          (sequenceValue is! int || sequenceValue < 1 || sequenceValue > 702)) {
        throw const FormatException('Invalid allocated project sequence.');
      }
      final Project project = Project(
        id: id,
        name: name,
        originLessonId: lessonId,
        createdAt: DateTime.parse(decoded['createdAt'] as String).toUtc(),
        lastOpenedAt: decoded['lastOpenedAt'] == null
            ? null
            : DateTime.parse(decoded['lastOpenedAt'] as String).toUtc(),
        kind: ProjectKind.custom,
        directory: directory,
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
      if (error is PidException) {
        rethrow;
      }
      throw PidException(
        'Custom project metadata could not be read.',
        '${manifest.path}\n$error',
      );
    }
  }

  Future<void> _writeHelloWorldProject(Project project) async {
    final Directory source = await Directory(
      p.join(project.directory.path, 'src'),
    ).create(recursive: true);
    await File(p.join(source.path, 'app.d')).writeAsString(
      'import std.stdio;\n\nvoid main()\n{\n'
      '    writeln("Hello World");\n'
      '}\n',
      flush: true,
    );
    await _writeProjectManifest(project.directory, project);
  }

  Future<void> _writeProjectManifest(
    Directory directory,
    Project project,
  ) async {
    await _writeJson(
      File(p.join(directory.path, projectManifestFileName)),
      <String, Object?>{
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
      },
    );
  }

  Future<void> _writeLessonManifest(
    Directory directory, {
    required String id,
    required String name,
    required DateTime createdAt,
    required DateTime? lastOpenedAt,
    required String originalProjectId,
  }) async {
    await _writeJson(
      File(p.join(directory.path, lessonManifestFileName)),
      <String, Object?>{
        'schemaVersion': 1,
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'lastOpenedAt': lastOpenedAt?.toIso8601String(),
        'originalProjectId': originalProjectId,
      },
    );
  }

  Future<void> _writeProjectManifestAtomically(
    Directory directory,
    Project project,
  ) async {
    final File manifest = File(p.join(directory.path, projectManifestFileName));
    final File temporary = File(
      p.join(directory.path, '.pid-project-${_newId()}.tmp'),
    );
    try {
      await _writeJson(temporary, <String, Object?>{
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
      });
      await temporary.rename(manifest.path);
    } catch (_) {
      if (await temporary.exists()) {
        await temporary.delete();
      }
      rethrow;
    }
  }

  Future<void> _copyProjectDirectory(
    Directory source,
    Directory destination,
  ) async {
    await for (final FileSystemEntity entity in source.list(
      followLinks: false,
    )) {
      final String relative = p.relative(entity.path, from: source.path);
      if (_isDisposableProjectPath(relative)) {
        continue;
      }
      final String targetPath = p.join(destination.path, relative);
      if (entity is File) {
        await Directory(p.dirname(targetPath)).create(recursive: true);
        await entity.copy(targetPath);
      } else if (entity is Directory) {
        final Directory target = await Directory(targetPath)
            .create(recursive: true);
        await _copyProjectDirectory(entity, target);
      } else {
        throw PidException(
          'The project contains an unsupported filesystem link.',
          entity.path,
        );
      }
    }
  }

  static bool _isDisposableProjectPath(String relativePath) {
    final String normalized = relativePath.replaceAll('\\', '/').toLowerCase();
    final String basename = p.basename(relativePath).toLowerCase();
    return normalized == '.vscode' ||
        normalized.startsWith('.vscode/') ||
        normalized == 'build' ||
        normalized.startsWith('build/') ||
        normalized == 'obj' ||
        normalized.startsWith('obj/') ||
        basename == projectManifestFileName ||
        basename.endsWith('.exe') ||
        basename.endsWith('.obj') ||
        basename.endsWith('.pdb') ||
        basename.endsWith('.ilk');
  }

  Future<void> _writeJson(File file, Object? value) async {
    await file.writeAsString(
      '${const JsonEncoder.withIndent('  ').convert(value)}\n',
      flush: true,
    );
  }

  Future<DateTime> _latestActivity(CustomLesson lesson) async {
    DateTime latest = lesson.createdAt;
    if (lesson.lastOpenedAt != null && lesson.lastOpenedAt!.isAfter(latest)) {
      latest = lesson.lastOpenedAt!;
    }
    final DateTime rootModified = (await lesson.directory.stat()).modified
        .toUtc();
    if (rootModified.isAfter(latest)) {
      latest = rootModified;
    }
    await for (final FileSystemEntity entity in lesson.directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is Link) {
        throw PidException(
          'The custom lesson contains a filesystem link.',
          entity.path,
        );
      }
      final DateTime modified = (await entity.stat()).modified.toUtc();
      if (modified.isAfter(latest)) {
        latest = modified;
      }
    }
    return latest;
  }

  Future<DateTime> _latestProjectActivity(Project project) async {
    DateTime latest = project.createdAt;
    if (project.lastOpenedAt != null && project.lastOpenedAt!.isAfter(latest)) {
      latest = project.lastOpenedAt!;
    }
    final DateTime rootModified = (await project.directory.stat()).modified
        .toUtc();
    if (rootModified.isAfter(latest)) {
      latest = rootModified;
    }
    await for (final FileSystemEntity entity in project.directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is Link) {
        throw PidException(
          'The custom project contains a filesystem link.',
          entity.path,
        );
      }
      final DateTime modified = (await entity.stat()).modified.toUtc();
      if (modified.isAfter(latest)) {
        latest = modified;
      }
    }
    return latest;
  }

  Future<CustomLesson> _lessonForProject(Project project) async {
    final CustomLesson lesson = (await discoverLessons()).firstWhere(
      (CustomLesson candidate) => candidate.id == project.originLessonId,
      orElse: () => throw const PidException(
        'The custom lesson for this project was not found.',
        'Refresh the lesson list and try again.',
      ),
    );
    lesson.projects.singleWhere(
      (Project candidate) =>
          candidate.id == project.id &&
          _samePath(candidate.directory.path, project.directory.path),
      orElse: () => throw const PidException(
        'The selected custom project was not found.',
        'Refresh the lesson list and try again.',
      ),
    );
    return lesson;
  }

  Future<Directory> _validatedLessonDirectory(CustomLesson lesson) async {
    _validateId(lesson.id);
    final Directory expected = Directory(
      p.join(customDirectory.path, lesson.id),
    );
    if (!_samePath(expected.path, lesson.directory.path) ||
        await FileSystemEntity.type(expected.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const PidException(
        'The custom lesson path is not valid.',
        'PiD will only modify lessons inside the repository custom lesson directory.',
      );
    }
    await _ensurePathContainedAndLinkFree(expected);
    return expected;
  }

  Future<Directory> _validatedProjectDirectory(
    Project project,
    CustomLesson lesson,
  ) async {
    _validateId(project.id);
    final Directory expected = Directory(
      p.join(lesson.directory.path, project.id),
    );
    if (!_samePath(expected.path, project.directory.path) ||
        await FileSystemEntity.type(expected.path, followLinks: false) !=
            FileSystemEntityType.directory) {
      throw const PidException(
        'The custom project path is not valid.',
        'PiD will only modify projects inside their custom lesson.',
      );
    }
    await _ensurePathContainedAndLinkFree(expected);
    return expected;
  }

  Future<void> _ensurePathContainedAndLinkFree(Directory candidate) async {
    await _rejectLinksInPath(customDirectory);
    await _rejectLinksRecursively(candidate);
    final String root = await customDirectory.resolveSymbolicLinks();
    final String resolved = await candidate.resolveSymbolicLinks();
    if (!p.isWithin(root, resolved)) {
      throw PidException(
        'The custom lesson path escapes its storage directory.',
        candidate.path,
      );
    }
  }

  Future<void> _rejectLinksInPath(Directory directory) async {
    final String repository = p.normalize(p.absolute(repositoryRoot));
    final String custom = p.normalize(p.absolute(directory.path));
    if (custom != repository && !p.isWithin(repository, custom)) {
      throw PidException(
        'The custom lesson storage path escapes the repository.',
        directory.path,
      );
    }
    final String relative = p.relative(custom, from: repository);
    Directory current = Directory(repository);
    for (final String part in p.split(relative)) {
      current = Directory(p.join(current.path, part));
      final FileSystemEntityType type = await FileSystemEntity.type(
        current.path,
        followLinks: false,
      );
      if (type == FileSystemEntityType.link) {
        throw PidException(
          'The custom lesson store contains a filesystem link.',
          current.path,
        );
      }
      if (type == FileSystemEntityType.notFound) {
        return;
      }
    }
  }

  Future<void> _rejectLinksRecursively(Directory directory) async {
    final FileSystemEntityType rootType = await FileSystemEntity.type(
      directory.path,
      followLinks: false,
    );
    if (rootType == FileSystemEntityType.link) {
      throw PidException(
        'Filesystem links are not supported in custom lessons.',
        directory.path,
      );
    }
    if (rootType != FileSystemEntityType.directory) {
      throw PidException(
        'The custom lesson directory is missing.',
        directory.path,
      );
    }
    await for (final FileSystemEntity entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is Link) {
        throw PidException(
          'Filesystem links are not supported in custom lessons.',
          entity.path,
        );
      }
    }
  }

  Future<void> _ensureLessonNameAvailable(String name) async {
    if (!await _customDirectoryExists()) {
      return;
    }
    await for (final FileSystemEntity entity in customDirectory.list(
      followLinks: false,
    )) {
      if (entity is! Directory || p.basename(entity.path).startsWith('.pid-')) {
        continue;
      }
      final CustomLesson lesson = await _readLesson(entity);
      if (lesson.name.toLowerCase() == name.toLowerCase()) {
        throw PidException(
          'A custom lesson named "$name" already exists.',
          'Choose a different lesson name. Existing lessons are never overwritten.',
        );
      }
    }
  }

  Future<void> _ensureCustomDirectory() async {
    await _rejectLinksInPath(customDirectory);
    await customDirectory.create(recursive: true);
    await _rejectLinksInPath(customDirectory);
  }

  Future<bool> _customDirectoryExists() async {
    final FileSystemEntityType type = await FileSystemEntity.type(
      customDirectory.path,
      followLinks: false,
    );
    if (type == FileSystemEntityType.link) {
      throw PidException(
        'The custom lesson store is a filesystem link.',
        customDirectory.path,
      );
    }
    return type == FileSystemEntityType.directory;
  }

  Future<Directory> _temporaryDirectory(String label) async {
    await _ensureCustomDirectory();
    return Directory(
      p.join(customDirectory.path, '.pid-tmp-$label-${_newId()}'),
    ).create();
  }

  String _newSafeId() {
    final String id = _idFactory();
    _validateId(id);
    return id;
  }

  static String _validateName(String requested, String kind) {
    final String name = requested;
    final bool valid = name.length <= 80 && namePattern.hasMatch(name);
    if (!valid) {
      final PidException error = PidException(
        'The $kind name is not valid.',
        'Use 1-80 characters. Begin with a letter and end with a letter or digit; interior characters may be letters, digits, spaces, underscores, or hyphens.',
      );
      throw error;
    }
    return name;
  }

  static void _validateId(String id) {
    if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9_-]*$').hasMatch(id) ||
        id.length > 100) {
      throw PidException('The custom lesson identifier is not valid.', id);
    }
  }

  static int _compareNames(CustomLesson left, CustomLesson right) {
    final int ignoredCase = left.name.toLowerCase().compareTo(
      right.name.toLowerCase(),
    );
    return ignoredCase != 0 ? ignoredCase : left.name.compareTo(right.name);
  }

  static int _compareProjects(Project left, Project right) {
    return compareProjectsForDisplay(left, right);
  }

  static Project _withProjectDirectory(Project project, Directory directory) {
    return Project(
      id: project.id,
      name: project.name,
      originLessonId: project.originLessonId,
      createdAt: project.createdAt,
      lastOpenedAt: project.lastOpenedAt,
      kind: project.kind,
      directory: directory,
      isOriginal: project.isOriginal,
      allocatedSequence: project.allocatedSequence,
    );
  }

  static Project _withProjectLastOpenedAt(Project project, DateTime openedAt) {
    return Project(
      id: project.id,
      name: project.name,
      originLessonId: project.originLessonId,
      createdAt: project.createdAt,
      lastOpenedAt: openedAt,
      kind: project.kind,
      directory: project.directory,
      isOriginal: project.isOriginal,
      allocatedSequence: project.allocatedSequence,
    );
  }

  static bool _samePath(String left, String right) {
    final String leftPath = p.normalize(p.absolute(left));
    final String rightPath = p.normalize(p.absolute(right));
    if (Platform.isWindows) {
      return leftPath.toLowerCase() == rightPath.toLowerCase();
    }
    return leftPath == rightPath;
  }

  static Future<void> _deleteIfPresent(Directory directory) async {
    if (await directory.exists()) {
      await directory.delete(recursive: true);
    }
  }
}
