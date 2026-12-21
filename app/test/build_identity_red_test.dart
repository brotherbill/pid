import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:pid/src/build_identity.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

class _Settings implements SettingsRepository {
  @override
  Future<String> loadSelectedChapter() async => '01';

  @override
  Future<void> saveSelectedChapter(String chapter) async {}

  @override
  Future<CustomLessonSort> loadCustomLessonSort() async =>
      CustomLessonSort.name;

  @override
  Future<void> saveCustomLessonSort(CustomLessonSort sort) async {}

  @override
  Future<CustomLessonSort> loadCustomProjectSort() async =>
      CustomLessonSort.name;

  @override
  Future<void> saveCustomProjectSort(CustomLessonSort sort) async {}

  @override
  Future<bool> loadShowOriginalEditingReminder() async => true;

  @override
  Future<void> saveShowOriginalEditingReminder(bool show) async {}

  @override
  Future<PidTheme> loadPidTheme() async => PidTheme.sun;

  @override
  Future<void> savePidTheme(PidTheme theme) async {}
}

class _VsCode extends VsCodeIntegration {
  _VsCode();
}

class _Controller extends PidController {
  _Controller(String root)
    : super(
        lessons: LessonRepository(root),
        settings: _Settings(),
        projects: ProjectStore(root),
        customLessons: CustomLessonStore(root),
        vsCode: _VsCode(),
      );

  @override
  Future<void> initialize() async {}
}

void main() {
  group('BUILD-NUMBER-RED formatting', () {
    test('BUILD-NUMBER-RED-01 first number renders 000001', () {
      expect(BuildNumber.format(1), '000001');
    });

    test('BUILD-NUMBER-RED-02 second number renders 000002', () {
      expect(BuildNumber.format(2), '000002');
    });

    test('BUILD-NUMBER-RED-03 999999 renders unchanged', () {
      expect(BuildNumber.format(999999), '999999');
    });

    test('BUILD-NUMBER-RED-04 numbers above 999999 are not truncated', () {
      expect(BuildNumber.format(1000000), '1000000');
    });

    test('BUILD-NUMBER-RED-05 invalid numbers are rejected', () {
      expect(() => BuildNumber.format(0), throwsA(isA<BuildIdentityError>()));
      expect(() => BuildNumber.format(-1), throwsA(isA<BuildIdentityError>()));
    });
  });

  group('BUILD-TIME-RED formatting and immutability', () {
    test('BUILD-TIME-RED-01 formats exact local time with leading zeros', () {
      expect(
        BuildTimestamp.format(DateTime(2026, 7, 3, 4, 5, 6)),
        '07/03/26 04:05:06',
      );
    });

    test('BUILD-TIME-RED-02 formats a 24-hour time and seconds', () {
      expect(
        BuildTimestamp.format(DateTime(2026, 12, 20, 23, 9, 58)),
        '12/20/26 23:09:58',
      );
    });

    test('BUILD-TIME-RED-03 captured local time stays fixed', () {
      DateTime now = DateTime(2026, 12, 20, 6, 45, 32);
      final BuildTimestamp captured = BuildTimestamp.capture(() => now);

      now = DateTime(2027);

      expect(captured.value, '12/20/26 06:45:32');
    });

    test('BUILD-TIME-RED-04 runtime clock changes do not alter identity', () {
      DateTime now = DateTime(2026, 12, 20, 6, 45, 32);
      final BuildIdentity identity = BuildIdentity.capture(
        number: 1,
        clock: () => now,
      );

      now = DateTime(2027, 1, 2, 3, 4, 5);

      expect(identity.numberText, '000001');
      expect(identity.timestampText, '12/20/26 06:45:32');
    });
  });

  group('BUILD-IDENTITY-RED validation and presentation', () {
    test('BUILD-IDENTITY-RED-01 reads compile-time values', () {
      final BuildIdentity identity = BuildIdentity.fromValues(
        number: '000001',
        timestamp: '12/20/26 06:45:32',
      );

      expect(identity.numberText, '000001');
      expect(identity.timestampText, '12/20/26 06:45:32');
    });

    test('BUILD-IDENTITY-RED-02 missing identity fails explicitly', () {
      expect(
        () => BuildIdentity.fromValues(number: '', timestamp: ''),
        throwsA(
          isA<BuildIdentityError>().having(
            (BuildIdentityError error) => error.toString(),
            'diagnostic',
            allOf(contains('build number'), contains('timestamp')),
          ),
        ),
      );
    });

    test('BUILD-IDENTITY-RED-03 malformed identity fails explicitly', () {
      expect(
        () => BuildIdentity.fromValues(
          number: '1A',
          timestamp: '12/20/26 6:45:32',
        ),
        throwsA(isA<BuildIdentityError>()),
      );
    });

    test('BUILD-IDENTITY-RED-04 reopening preserves identical values', () {
      final BuildIdentity first = BuildIdentity.fromValues(
        number: '000042',
        timestamp: '12/20/26 06:45:32',
      );
      final BuildIdentity reopened = BuildIdentity.fromValues(
        number: '000042',
        timestamp: '12/20/26 06:45:32',
      );

      expect(reopened.numberText, first.numberText);
      expect(reopened.timestampText, first.timestampText);
      expect(reopened.displayText, first.displayText);
    });
  });

  testWidgets('BUILD-UI-RED-01 title retains product name and build identity', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final Directory root = Directory.systemTemp.createTempSync('pid-build-ui-');
    addTearDown(() => root.deleteSync(recursive: true));
    final _Controller controller = _Controller(root.path);
    final BuildIdentity identity = BuildIdentity.fromValues(
      number: '000001',
      timestamp: '12/20/26 06:45:32',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(
          controller: controller,
          startupError: null,
          buildIdentity: identity,
        ),
      ),
    );

    final Finder title = find.text('PiD — Programming in D');
    final Finder build = find.text('Build 000001 | 12/20/26 06:45:32');
    expect(title, findsOneWidget);
    expect(build, findsOneWidget);

    final Row titleRow = tester.widget<Row>(
      find.ancestor(of: title, matching: find.byType(Row)).first,
    );
    expect(titleRow.crossAxisAlignment, CrossAxisAlignment.center);
    expect(titleRow.children[1], isA<SizedBox>());
    expect((titleRow.children[1] as SizedBox).width, 24);

    final Text titleWidget = tester.widget<Text>(title);
    final Text buildWidget = tester.widget<Text>(build);
    final TextStyle titleStyle = DefaultTextStyle.of(tester.element(title))
        .style
        .merge(titleWidget.style);
    final TextStyle buildStyle = DefaultTextStyle.of(tester.element(build))
        .style
        .merge(buildWidget.style);
    expect(buildStyle.fontSize, closeTo(titleStyle.fontSize! * 0.6, 0.01));
  });
}
