class PidException implements Exception {
  const PidException(this.message, [this.detail]);

  final String message;
  final String? detail;

  @override
  String toString() {
    return detail == null ? message : '$message\n\n$detail';
  }
}

class RestoreException extends PidException {
  const RestoreException(
    super.message,
    super.detail, {
    required this.sandboxUnchanged,
  });

  final bool sandboxUnchanged;
}
