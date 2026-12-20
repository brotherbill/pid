class BuildIdentityError implements Exception {
  const BuildIdentityError(this.message);

  final String message;

  @override
  String toString() => 'Build identity error: $message';
}

class BuildNumber {
  const BuildNumber._(this.value);

  final int value;

  static BuildNumber parse(String text) {
    if (!RegExp(r'^[0-9]{6,}$').hasMatch(text)) {
      throw const BuildIdentityError(
        'build number must contain at least six decimal digits',
      );
    }

    final int? value = int.tryParse(text);
    if (value == null || value < 1) {
      throw const BuildIdentityError('build number must be positive');
    }
    return BuildNumber._(value);
  }

  static String format(int value) {
    if (value < 1) {
      throw const BuildIdentityError('build number must be positive');
    }
    return value.toString().padLeft(6, '0');
  }

  String get displayText => format(value);
}

class BuildTimestamp {
  const BuildTimestamp._(this.value);

  final String value;

  static BuildTimestamp capture(DateTime Function() clock) {
    return BuildTimestamp._(format(clock().toLocal()));
  }

  static BuildTimestamp parse(String text) {
    final RegExpMatch? match = RegExp(
      r'^(\d{2})/(\d{2})/(\d{2}) (\d{2}):(\d{2}):(\d{2})$',
    ).firstMatch(text);
    if (match == null) {
      throw const BuildIdentityError(
        'timestamp must use MM/DD/YY HH:mm:SS local time',
      );
    }

    final int month = int.parse(match[1]!);
    final int day = int.parse(match[2]!);
    final int year = 2000 + int.parse(match[3]!);
    final int hour = int.parse(match[4]!);
    final int minute = int.parse(match[5]!);
    final int second = int.parse(match[6]!);
    final DateTime parsed = DateTime(year, month, day, hour, minute, second);
    if (parsed.year != year ||
        parsed.month != month ||
        parsed.day != day ||
        parsed.hour != hour ||
        parsed.minute != minute ||
        parsed.second != second) {
      throw const BuildIdentityError('timestamp is not a valid local time');
    }
    return BuildTimestamp._(text);
  }

  static String format(DateTime value) {
    final DateTime local = value.toLocal();
    String two(int component) => component.toString().padLeft(2, '0');
    return '${two(local.month)}/${two(local.day)}/'
        '${two(local.year % 100)} ${two(local.hour)}:'
        '${two(local.minute)}:${two(local.second)}';
  }
}

class BuildIdentity {
  const BuildIdentity._(this._number, this.timestamp);

  static const String _compileNumber = String.fromEnvironment(
    'PID_BUILD_NUMBER',
  );
  static const String _compileTimestamp = String.fromEnvironment(
    'PID_BUILD_TIMESTAMP',
  );

  final BuildNumber _number;
  final BuildTimestamp timestamp;

  static BuildIdentity fromCompileTime() {
    return fromValues(number: _compileNumber, timestamp: _compileTimestamp);
  }

  static BuildIdentity fromValues({
    required String number,
    required String timestamp,
  }) {
    final List<String> missing = <String>[];
    if (number.isEmpty) {
      missing.add('build number');
    }
    if (timestamp.isEmpty) {
      missing.add('timestamp');
    }
    if (missing.isNotEmpty) {
      throw BuildIdentityError('missing ${missing.join(' and ')}');
    }

    return BuildIdentity._(
      BuildNumber.parse(number),
      BuildTimestamp.parse(timestamp),
    );
  }

  static BuildIdentity capture({
    required int number,
    required DateTime Function() clock,
  }) {
    return BuildIdentity._(
      BuildNumber.parse(BuildNumber.format(number)),
      BuildTimestamp.capture(clock),
    );
  }

  int get number => _number.value;
  int get numberValue => number;
  String get numberText => _number.displayText;
  String get timestampText => timestamp.value;
  String get displayText => 'Build $numberText | $timestampText';
}
