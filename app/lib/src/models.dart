import 'dart:io';

enum ProjectKind { definitive, saved, custom }

enum ProjectActivityState { inactive, active, unknown }

class Lesson {
  const Lesson({
    required this.id,
    required this.chapter,
    required this.page,
    required this.projectLetter,
    required this.title,
    required this.directory,
  });

  final String id;
  final String chapter;
  final int page;
  final String projectLetter;
  final String title;
  final Directory directory;

  String get displayName => title.replaceAll('_', ' ');
}

class Project {
  const Project({
    required this.id,
    required this.name,
    required this.originLessonId,
    required this.createdAt,
    this.lastOpenedAt,
    required this.kind,
    required this.directory,
    this.isOriginal = false,
  });

  final String id;
  final String name;
  final String originLessonId;
  final DateTime createdAt;
  final DateTime? lastOpenedAt;
  final ProjectKind kind;
  final Directory directory;
  final bool isOriginal;

  String get stableId => id;
  String get displayName => name;
  File get sourceFile => File(
    '${directory.path}${Platform.pathSeparator}src${Platform.pathSeparator}app.d',
  );
  String get kindLabel => switch (kind) {
    ProjectKind.definitive => 'Definitive sandbox',
    ProjectKind.saved => 'Saved sibling',
    ProjectKind.custom => 'Custom project',
  };
}

class CustomLesson {
  const CustomLesson({
    required this.id,
    required this.name,
    required this.createdAt,
    required this.lastOpenedAt,
    required this.directory,
    required this.projects,
  });

  final String id;
  final String name;
  final DateTime createdAt;
  final DateTime? lastOpenedAt;
  final Directory directory;
  final List<Project> projects;

  Project? get firstProject => projects.isEmpty ? null : projects.first;
}

class ToolStatus {
  const ToolStatus({
    required this.codePath,
    required this.compilerPath,
    required this.debuggerReady,
    required this.missingExtensions,
  });

  final String? codePath;
  final String? compilerPath;
  final bool debuggerReady;
  final List<String> missingExtensions;

  bool get isReady =>
      codePath != null &&
      compilerPath != null &&
      debuggerReady &&
      missingExtensions.isEmpty;

  String get problemMessage {
    final List<String> problems = <String>[];

    if (codePath == null) {
      problems.add('VS Code "code" command was not found on PATH.');
    }
    if (compilerPath == null) {
      problems.add('The DMD compiler command "dmd" was not found on PATH.');
    }
    if (!debuggerReady) {
      problems.add(
        'The VS Code Windows debugger (ms-vscode.cpptools) is not available.',
      );
    }
    if (missingExtensions.isNotEmpty) {
      problems.add(
        'Install these VS Code extensions: ${missingExtensions.join(', ')}.',
      );
    }

    return problems.join('\n');
  }
}
