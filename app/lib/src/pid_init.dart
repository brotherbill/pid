import 'dart:io';

enum PidInitChangeKind { delete, edit, add }

class PidInitChange {
  const PidInitChange({
    required this.kind,
    required this.path,
    this.reason,
  });

  final PidInitChangeKind kind;
  final String path;
  final String? reason;
}

class PidInitResult {
  const PidInitResult({
    required this.changes,
    required this.destructiveConfirmationRequired,
    required this.resetInvoked,
  });

  final List<PidInitChange> changes;
  final bool destructiveConfirmationRequired;
  final bool resetInvoked;

  String renderPreview() {
    final StringBuffer output = StringBuffer();
    for (final PidInitChangeKind kind in PidInitChangeKind.values) {
      output.writeln(kind.name.toUpperCase());
      for (final PidInitChange change
          in changes.where((PidInitChange change) => change.kind == kind)) {
        output.writeln(change.path);
      }
    }
    return output.toString();
  }
}

class PidInitCommand {
  const PidInitCommand({
    required this.installationRoot,
    required this.settingsFile,
    this.resetInvoker,
  });

  final Directory installationRoot;
  final File settingsFile;
  final Future<void> Function()? resetInvoker;

  Future<PidInitResult> run({bool preview = false}) {
    throw UnimplementedError('pid-init production behavior is not implemented.');
  }
}
