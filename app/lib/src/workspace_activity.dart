import 'dart:io';

import 'models.dart';

enum WorkspaceMatch { matches, doesNotMatch, unknown }

enum WorkspaceObservationCompleteness { complete, incomplete, unavailable }

enum WorkspaceObservationOrigin { current, historicalLaunch }

abstract interface class CanonicalPathResolver {
  Future<String> canonicalize(String path);
}

class WorkspaceObservation {
  const WorkspaceObservation({
    required this.workspaceId,
    required this.roots,
    required this.completeness,
    required this.origin,
  });

  final String workspaceId;
  final List<String> roots;
  final WorkspaceObservationCompleteness completeness;
  final WorkspaceObservationOrigin origin;
}

class WorkspaceIdentityMatcher {
  const WorkspaceIdentityMatcher({required this.resolver});

  final CanonicalPathResolver resolver;

  Future<WorkspaceMatch> match(String projectRoot, List<String> roots) async {
    try {
      final String project = await resolver.canonicalize(projectRoot);
      bool incomplete = false;
      for (final String root in roots) {
        try {
          if (await resolver.canonicalize(root) == project) {
            return WorkspaceMatch.matches;
          }
        } on FileSystemException {
          incomplete = true;
        }
      }
      return incomplete ? WorkspaceMatch.unknown : WorkspaceMatch.doesNotMatch;
    } on FileSystemException {
      return WorkspaceMatch.unknown;
    }
  }
}

class WorkspaceActivityAssessment {
  const WorkspaceActivityAssessment({required this.matcher});

  final WorkspaceIdentityMatcher matcher;

  Future<ProjectActivityState> assess(
    String projectRoot,
    List<WorkspaceObservation> observations,
  ) async {
    final Map<String, List<WorkspaceObservation>> byId =
        <String, List<WorkspaceObservation>>{};
    for (final WorkspaceObservation observation in observations) {
      if (observation.origin == WorkspaceObservationOrigin.current) {
        byId
            .putIfAbsent(
              observation.workspaceId,
              () => <WorkspaceObservation>[],
            )
            .add(observation);
      }
    }
    for (final List<WorkspaceObservation> group in byId.values) {
      if (group.any(
        (WorkspaceObservation item) =>
            item.completeness != WorkspaceObservationCompleteness.complete,
      )) {
        continue;
      }
      final List<String> roots = List<String>.of(group.first.roots)..sort();
      if (group.skip(1).any((WorkspaceObservation item) {
        final List<String> other = List<String>.of(item.roots)..sort();
        return roots.length != other.length ||
            Iterable<int>.generate(roots.length)
                .any((int i) => roots[i] != other[i]);
      })) {
        continue;
      }
      if (await matcher.match(projectRoot, roots) == WorkspaceMatch.matches) {
        return ProjectActivityState.active;
      }
    }
    return ProjectActivityState.unknown;
  }
}
