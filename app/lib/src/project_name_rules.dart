import 'dart:convert';

import 'core/pid_exception.dart';

class ProjectNameRules {
  ProjectNameRules._();

  static const int maximumFullNameLength = 40;
  static final RegExp _descriptiveNamePattern = RegExp(
    r'^[A-Za-z][A-Za-z0-9]*(?: [A-Za-z0-9]+)*$',
  );
  static final RegExp _renameNamePattern = RegExp(
    r'^[A-Za-z](?:[A-Za-z0-9_]*[A-Za-z0-9])?$',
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
    if (name.contains('-')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Hyphens are not permitted in a descriptive project name.',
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
        'Use only ASCII letters, digits, and single spaces between words.',
      );
    }
    return name;
  }

  static String validateRenameDescription(
    String requested, {
    required int prefixLength,
  }) {
    final int maximumLength = maximumFullNameLength - prefixLength - 1;
    final String displayed = jsonEncode(requested);
    if (requested.isEmpty) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The descriptive name is empty. Enter a name beginning with an ASCII letter.',
      );
    }
    if (equalsIgnoringAsciiCase(requested, 'Original')) {
      throw PidException(
        'The project name $displayed is not valid.',
        '"Original" is reserved, regardless of capitalization. Choose another descriptive name.',
      );
    }
    if (requested.length > maximumLength) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The generated project name is limited to 40 characters, so this '
            '$prefixLength-letter prefix permits at most $maximumLength descriptive characters.',
      );
    }
    if (!isAsciiLetter(requested.codeUnitAt(0))) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The descriptive name must begin with an ASCII letter A-Z or a-z.',
      );
    }
    if (requested.endsWith('_')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'The descriptive name must end with an ASCII letter or digit, not an underscore.',
      );
    }
    if (requested.contains(' ')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Spaces are not permitted in a descriptive project name.',
      );
    }
    if (requested.contains('-')) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Hyphens are not permitted in a descriptive project name.',
      );
    }
    if (!_renameNamePattern.hasMatch(requested)) {
      throw PidException(
        'The project name $displayed is not valid.',
        'Use only ASCII letters, digits, and underscores; preserve a letter or digit at the end.',
      );
    }
    return requested;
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
