import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';
import 'package:pid/src/workspace_activity.dart';

const String projectRoot = '/home/learner/projects/example';
const String otherRoot = '/home/learner/projects/other';
const String aliasRoot = '/home/learner/project-link';

class ScriptedCanonicalPathResolver implements CanonicalPathResolver {
  ScriptedCanonicalPathResolver(this.paths);

  final Map<String, String> paths;

  @override
  Future<String> canonicalize(String path) async {
    final String? resolved = paths[path];
    if (resolved == null) {
      throw StateError('Unexpected canonicalization request: $path');
    }
    return resolved;
  }
}

WorkspaceObservation current(String id, List<String> roots) =>
    WorkspaceObservation(
      workspaceId: id,
      roots: roots,
      completeness: WorkspaceObservationCompleteness.complete,
      origin: WorkspaceObservationOrigin.current,
    );

const WorkspaceObservation unavailable = WorkspaceObservation(
  workspaceId: 'unavailable',
  roots: <String>[],
  completeness: WorkspaceObservationCompleteness.unavailable,
  origin: WorkspaceObservationOrigin.current,
);

PidController controllerFor(ProjectActivityState activity) {
  final PidController controller = PidController(
    lessons: LessonRepository('/unused'),
    settings: FileSettingsRepository(File('/unused/settings.json')),
    projects: ProjectStore('/unused'),
    customLessons: CustomLessonStore('/unused'),
    vsCode: VsCodeIntegration(platform: ToolPlatform.linux),
  );
  controller.busy = false;
  controller.selectedProject = Project(
    id: 'example',
    name: 'example',
    originLessonId: 'example',
    createdAt: DateTime.utc(2026),
    kind: ProjectKind.definitive,
    directory: Directory(projectRoot),
  );
  controller.selectedProjectActivity = activity;
  controller.toolStatus = const ToolStatus(
    codePath: '/usr/bin/code',
    compilerPath: '/usr/bin/dmd',
    debuggerReady: true,
    missingExtensions: <String>[],
  );
  return controller;
}

void main() {
  late WorkspaceIdentityMatcher matcher;
  late WorkspaceActivityAssessment assessment;

  setUp(() {
    matcher = WorkspaceIdentityMatcher(
      resolver: ScriptedCanonicalPathResolver(<String, String>{
        projectRoot: projectRoot,
        '$projectRoot-copy': '$projectRoot-copy',
        '/home/learner/projects/Example': '/home/learner/projects/Example',
        aliasRoot: projectRoot,
        '/home/learner/projects': '/home/learner/projects',
        '$projectRoot/src': '$projectRoot/src',
        otherRoot: otherRoot,
      }),
    );
    assessment = WorkspaceActivityAssessment(matcher: matcher);
  });

  test('WS-09: Exact canonical project root matches.', () async {
    expect(
      await matcher.match(projectRoot, <String>[projectRoot]),
      WorkspaceMatch.matches,
    );
  });

  test('WS-10: Similar directory prefix does not match.', () async {
    expect(
      await matcher.match(projectRoot, <String>['$projectRoot-copy']),
      WorkspaceMatch.doesNotMatch,
    );
  });

  test('WS-11: Linux path comparison remains case-sensitive.', () async {
    expect(
      await matcher.match(projectRoot, <String>[
        '/home/learner/projects/Example',
      ]),
      WorkspaceMatch.doesNotMatch,
    );
  });

  test('WS-12: Valid symlink alias resolves to the same project.', () async {
    expect(
      await matcher.match(projectRoot, <String>[aliasRoot]),
      WorkspaceMatch.matches,
    );
  });

  test('WS-13: Parent directory is not an exact project match.', () async {
    expect(
      await matcher.match(projectRoot, <String>['/home/learner/projects']),
      WorkspaceMatch.doesNotMatch,
    );
  });

  test('WS-14: Child directory is not an exact project match.', () async {
    expect(
      await matcher.match(projectRoot, <String>['$projectRoot/src']),
      WorkspaceMatch.doesNotMatch,
    );
  });

  test(
    'WS-15: Multi-root workspace explicitly includes the project.',
    () async {
      expect(
        await matcher.match(projectRoot, <String>[otherRoot, projectRoot]),
        WorkspaceMatch.matches,
      );
    },
  );

  test('WS-16: Historical launch does not prove current activity.', () async {
    const WorkspaceObservation historical = WorkspaceObservation(
      workspaceId: 'old-launch',
      roots: <String>[projectRoot],
      completeness: WorkspaceObservationCompleteness.complete,
      origin: WorkspaceObservationOrigin.historicalLaunch,
    );
    final ProjectActivityState historicalState = await assessment.assess(
      projectRoot,
      <WorkspaceObservation>[historical],
    );
    expect(historicalState, ProjectActivityState.unknown);
    final PidController controller = controllerFor(historicalState);
    addTearDown(controller.dispose);
    expect(controller.canRestoreOriginal, isTrue);
    expect(
      await assessment.assess(projectRoot, <WorkspaceObservation>[
        current('live', <String>[projectRoot]),
      ]),
      ProjectActivityState.active,
    );
  });

  test('WS-17: Unrelated workspace does not match the project.', () async {
    expect(
      await matcher.match(projectRoot, <String>[otherRoot]),
      WorkspaceMatch.doesNotMatch,
    );
    final ProjectActivityState state = await assessment.assess(
      projectRoot,
      <WorkspaceObservation>[
        current('other', <String>[otherRoot]),
      ],
    );
    expect(state, ProjectActivityState.unknown);
    final PidController controller = controllerFor(state);
    addTearDown(controller.dispose);
    expect(controller.canRestoreOriginal, isTrue);
  });

  test('WS-18: Unavailable workspace inspection returns Unknown.', () async {
    final ProjectActivityState state = await assessment.assess(
      projectRoot,
      <WorkspaceObservation>[unavailable],
    );
    expect(state, ProjectActivityState.unknown);
    final PidController controller = controllerFor(state);
    addTearDown(controller.dispose);
    expect(controller.canRestoreOriginal, isTrue);
    expect(
      await assessment.assess(projectRoot, <WorkspaceObservation>[
        current('live', <String>[projectRoot]),
      ]),
      ProjectActivityState.active,
    );
  });

  test('WS-19: Contradictory workspace observations return Unknown.', () async {
    final ProjectActivityState state = await assessment.assess(
      projectRoot,
      <WorkspaceObservation>[
        current('same-window', <String>[projectRoot]),
        current('same-window', <String>[otherRoot]),
      ],
    );
    expect(state, ProjectActivityState.unknown);
    final PidController controller = controllerFor(state);
    addTearDown(controller.dispose);
    expect(controller.canRestoreOriginal, isTrue);
    expect(
      await assessment.assess(projectRoot, <WorkspaceObservation>[
        current('live', <String>[projectRoot]),
      ]),
      ProjectActivityState.active,
    );
  });

  test(
    'WS-20: Verified Active survives unrelated inspection failure.',
    () async {
      final ProjectActivityState state = await assessment.assess(
        projectRoot,
        <WorkspaceObservation>[
          current('verified', <String>[projectRoot]),
          unavailable,
        ],
      );
      expect(state, ProjectActivityState.active);
      final PidController controller = controllerFor(state);
      addTearDown(controller.dispose);
      expect(controller.canRestoreOriginal, isFalse);
    },
  );
}
