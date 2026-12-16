import 'dart:io';

enum ProjectKind { definitive, saved }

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
    required this.kind,
    required this.directory,
  });

  final String id;
  final String name;
  final String originLessonId;
  final DateTime createdAt;
  final ProjectKind kind;
  final Directory directory;

  File get sourceFile => File(
    '${directory.path}${Platform.pathSeparator}src${Platform.pathSeparator}app.d',
  );
  String get kindLabel =>
      kind == ProjectKind.definitive ? 'Definitive sandbox' : 'Saved sibling';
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
