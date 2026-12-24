import 'dart:convert';

import 'core/pid_exception.dart';

class ProjectNameRules {
  ProjectNameRules._();

  static const int maximumFullNameLength = 40;
  static final RegExp _descriptiveNamePattern = RegExp(
    r'^[A-Za-z](?:[A-Za-z0-9 -]*[A-Za-z0-9])?$',
  );
  static int maximumDescriptionLength(int prefixLength) {
    if (prefixLength < 1 || prefixLength > 2) {
      throw ArgumentError.value(prefixLength, 'prefixLength');
    }
    return maximumFullNameLength;
  }

  static String trimTrailingSpaces(String value) =>
      value.replaceFirst(RegExp(r' +$'), '');

  static String validateDescriptiveName(
    String requested, {
    required int prefixLength,
  }) {
    final String name = trimTrailingSpaces(requested);
    final String displayed = jsonEncode(requested);
    if (name.isEmpty) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The descriptive name is empty after trailing spaces are removed. '
            'Enter a name beginning with an ASCII letter.',
      );
    }
    if (name.length > maximumDescriptionLength(prefixLength)) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The descriptive name is limited to 40 characters.',
      );
    }
    if (!isAsciiLetter(name.codeUnitAt(0))) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The descriptive name must begin with an ASCII letter A-Z or a-z.',
      );
    }
    if (name.contains('_')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Underscores are not permitted in a descriptive project name.',
      );
    }
    if (name.endsWith('-') || name.contains('--')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Hyphens must be interior and non-consecutive.',
      );
    }
    if (name.startsWith(' ') || name.contains('  ')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Use single spaces only between words, with no leading spaces.',
      );
    }
    if (!_descriptiveNamePattern.hasMatch(name)) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Use only ASCII letters, digits, interior hyphens, and single spaces between words.',
      );
    }
    return name;
  }

  static String validateRenameDescription(
    String requested, {
    required int prefixLength,
  }) {
    final String name = trimTrailingSpaces(requested);
    final String displayed = jsonEncode(requested);
    if (equalsIgnoringAsciiCase(name, 'Original')) {
      throw PidException(
        'The project name $displayed is not valid.',
        '"Original" is reserved, regardless of capitalization. Choose another descriptive name.',
      );
    }
    return validateDescriptiveName(name, prefixLength: prefixLength);
  }

  static bool isAsciiLetter(int unit) =>
      (unit >= 0x41 && unit <= 0x5a) || (unit >= 0x61 && unit <= 0x7a);

  static bool isAllowedAfterFirst(int unit) =>
      isAsciiLetter(unit) || (unit >= 0x30 && unit <= 0x39) || unit == 0x20;

  static bool equalsIgnoringAsciiCase(String left, String right) =>
      asciiCaseFold(left) == asciiCaseFold(right);

  static String asciiCaseFold(String value) => String.fromCharCodes(
    value.codeUnits.map((int unit) {
      if (unit >= 0x41 && unit <= 0x5a) {
        return unit + 0x20;
      }
      return unit;
    }),
  );
}
