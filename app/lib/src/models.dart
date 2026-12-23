import 'dart:io';

enum ProjectKind { definitive, saved, custom }

enum ProjectActivityState { inactive, active, unknown }

class ProjectActivityDiagnostic {
  const ProjectActivityDiagnostic({
    required this.code,
    required this.classification,
    required this.summary,
    required this.evidence,
    required this.nextAction,
    this.uncertaintyReason,
  });

  final String code;
  final ProjectActivityState classification;
  final String summary;
  final List<String> evidence;
  final String? uncertaintyReason;
  final String nextAction;

  String get details => <String>[
    ...evidence.map((String item) => 'Evidence: $item'),
    if (uncertaintyReason != null) 'Reason: $uncertaintyReason',
    if (nextAction.isNotEmpty) 'Next action: $nextAction',
  ].join('\n');
}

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
    this.allocatedSequence,
  });

  final String id;
  final String name;
  final String originLessonId;
  final DateTime createdAt;
  final DateTime? lastOpenedAt;
  final ProjectKind kind;
  final Directory directory;
  final bool isOriginal;
  final int? allocatedSequence;

  String get stableId => id;
  bool get isOriginalProject => isOriginal || kind == ProjectKind.definitive;
  String get displayName {
    final String? prefix = allocatedPrefix;
    if (prefix == null) {
      return name;
    }
    final String structural = '${prefix}_';
    return name.startsWith(structural)
        ? '$prefix ${name.substring(structural.length)}'
        : name;
  }

  String? get allocatedPrefix {
    final int? sequence = allocatedSequence;
    if (sequence == null || sequence < 1 || sequence > 702) {
      return null;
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

  File get sourceFile => File(
    '${directory.path}${Platform.pathSeparator}src${Platform.pathSeparator}app.d',
  );
  String get kindLabel => switch (kind) {
    ProjectKind.definitive => 'Definitive sandbox',
    ProjectKind.saved => 'Saved sibling',
    ProjectKind.custom => 'Custom project',
  };
}

int compareProjectsForDisplay(Project left, Project right) {
  if (left.isOriginal != right.isOriginal) {
    return left.isOriginal ? -1 : 1;
  }
  if (left.allocatedSequence != null && right.allocatedSequence != null) {
    final int sequence = right.allocatedSequence!.compareTo(
      left.allocatedSequence!,
    );
    if (sequence != 0) {
      return sequence;
    }
  } else {
    final int created = right.createdAt.compareTo(left.createdAt);
    if (created != 0) {
      return created;
    }
  }
  final int ignoredCase = left.name.toLowerCase().compareTo(
    right.name.toLowerCase(),
  );
  return ignoredCase != 0 ? ignoredCase : left.id.compareTo(right.id);
}

class CustomLesson {
  const CustomLesson({
    required this.id,
    required this.name,
    required this.chapter,
    required this.createdAt,
    required this.lastOpenedAt,
    required this.directory,
    required this.projects,
  });

  final String id;
  final String name;
  final String chapter;
  final DateTime createdAt;
  final DateTime? lastOpenedAt;
  final Directory directory;
  final List<Project> projects;

  Project? get firstProject => projects.isEmpty ? null : projects.first;
}

enum ToolPlatform { windows, linux }

class ToolStatus {
  const ToolStatus({
    required this.codePath,
    required this.compilerPath,
    required this.debuggerReady,
    required this.missingExtensions,
    this.debuggerPath,
    this.platform = ToolPlatform.windows,
  });

  final String? codePath;
  final String? compilerPath;
  final bool debuggerReady;
  final List<String> missingExtensions;
  final String? debuggerPath;
  final ToolPlatform platform;

  bool get isReady =>
      codePath != null &&
      compilerPath != null &&
      debuggerReady &&
      (platform == ToolPlatform.windows || debuggerPath != null) &&
      missingExtensions.isEmpty;

  String get problemMessage {
    final List<String> problems = <String>[];

    if (codePath == null) {
      problems.add('VS Code "code" command was not found on PATH.');
    }
    if (compilerPath == null) {
      problems.add('The DMD compiler command "dmd" was not found on PATH.');
    }
    if (platform == ToolPlatform.linux && debuggerPath == null) {
      problems.add('The GDB debugger command "gdb" was not found on PATH.');
    }
    if (!debuggerReady && platform == ToolPlatform.windows) {
      problems.add(
        'The VS Code Windows debugger (ms-vscode.cpptools) is not available.',
      );
    }
    if (!debuggerReady && platform == ToolPlatform.linux) {
      problems.add(
        'The VS Code GDB debugger support (ms-vscode.cpptools) is not available.',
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
