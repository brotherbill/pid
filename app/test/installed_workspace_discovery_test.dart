import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pid/main.dart';
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/repository_locator.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';

void main() {
  late Directory sandbox;
  const RepositoryLocator locator = RepositoryLocator();

  setUp(() async {
    sandbox = await Directory.systemTemp.createTemp('pid-installed-test-');
  });

  tearDown(() async {
    await sandbox.delete(recursive: true);
  });

  String installedPath(String home) => p.join(home, 'dev', 'pid');
  String developmentPath(String home) => p.join(home, 'dev', 'repos', 'pid');

  Future<void> checkout(String root, {bool git = true}) async {
    for (final String directory in <String>[
      'app',
      'chapter',
      'dev',
      if (git) '.git',
    ]) {
      await Directory(p.join(root, directory)).create(recursive: true);
    }
    await File(p.join(root, 'app', 'pubspec.yaml'))
        .writeAsString('name: pid\n');
  }

  String locate(
    String home, {
    String? mode = 'installed',
    String? executable,
    String? current,
  }) {
    final Map<String, String> environment = <String, String>{'HOME': home};
    if (mode != null) {
      environment['PID_WORKSPACE_MODE'] = mode;
    }
    return locator.locate(
      isWindows: false,
      environment: environment,
      executablePath: executable,
      currentDirectory: current,
    );
  }

  PidException failure(void Function() operation) {
    try {
      operation();
    } on PidException catch (error) {
      return error;
    }
    fail('Expected a PiD startup error.');
  }

  test('INST-01 development mode retains existing discovery', () async {
    final String home = sandbox.path;
    await checkout(developmentPath(home));
    await checkout(installedPath(home));
    expect(locate(home, mode: null), developmentPath(home));
    expect(locate(home, mode: 'development'), developmentPath(home));
  });

  test('INST-02 installed mode selects the current home checkout', () async {
    final String home = sandbox.path;
    await checkout(installedPath(home));
    expect(locate(home), installedPath(home));
  });

  test('INST-03 missing installed checkout never falls back', () async {
    final String home = sandbox.path;
    await checkout(developmentPath(home));
    final PidException error = failure(
      () => locate(
        home,
        current: developmentPath(home),
        executable: p.join(developmentPath(home), 'app', 'pid'),
      ),
    );
    expect(error.toString(), contains('PiD Repository Required'));
    expect(Directory(installedPath(home)).existsSync(), isFalse);
  });

  test('INST-04 valid installed checkout starts the controller', () async {
    final String home = sandbox.path;
    await checkout(installedPath(home));
    final String root = locate(home);
    final PidController controller = PidController(
      lessons: LessonRepository(root),
      settings: FileSettingsRepository(
        File(p.join(home, 'config', 'settings.json')),
      ),
      projects: ProjectStore(root),
      customLessons: CustomLessonStore(root),
      vsCode: VsCodeIntegration(),
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.busy, isFalse);
    expect(controller.error, isNull);
    expect(controller.chapter, '01');
  });

  testWidgets(
    'INST-05 missing checkout diagnostic is selectable and copyable',
    (WidgetTester tester) async {
      final PidException error = failure(() => locate(sandbox.path));
      const String command =
          'mkdir -p "\$HOME/dev" &&\n'
          'git clone https://github.com/brotherbill/pid.git "\$HOME/dev/pid"';
      expect(error.toString(), contains('PiD Repository Required'));
      expect(
        error.toString(),
        contains('PiD requires a local repository at ~/dev/pid.'),
      );
      expect(error.toString(), contains(command));
      expect(error.toString(), contains('Restart PiD after cloning.'));

      await tester.pumpWidget(
        PidApp(controller: null, startupError: error, buildIdentity: null),
      );
      final Finder message = find.byWidgetPredicate(
        (Widget widget) =>
            widget is SelectableText && widget.data == error.toString(),
      );
      expect(message, findsOneWidget);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          if (call.method == 'Clipboard.setData') {
            copied =
                (call.arguments as Map<dynamic, dynamic>)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      final EditableTextState editable = tester.state<EditableTextState>(
        find.descendant(of: message, matching: find.byType(EditableText)),
      );
      editable.selectAll(SelectionChangedCause.toolbar);
      editable.copySelection(SelectionChangedCause.toolbar);
      await tester.pump();
      expect(copied, contains(command));
    },
  );

  test('INST-06 incomplete checkout reports missing requirements', () async {
    final String root = installedPath(sandbox.path);
    await checkout(root);
    await File(p.join(root, 'app', 'pubspec.yaml')).delete();
    final String text = failure(() => locate(sandbox.path)).toString();
    expect(text, contains('app/pubspec.yaml'));
    expect(text, contains('existing'));
    expect(text, isNot(contains('git clone')));
    expect(text, isNot(contains('PiD Repository Required')));
  });

  test('INST-07 incomplete existing checkout is not modified', () async {
    final String root = installedPath(sandbox.path);
    await Directory(root).create(recursive: true);
    final File studentFile = File(p.join(root, 'student.txt'));
    await studentFile.writeAsString('preserve');
    final List<String> before =
        Directory(root)
            .listSync(recursive: true, followLinks: false)
            .map((FileSystemEntity entity) => entity.path)
            .toList()
          ..sort();
    failure(() => locate(sandbox.path));
    final List<String> after =
        Directory(root)
            .listSync(recursive: true, followLinks: false)
            .map((FileSystemEntity entity) => entity.path)
            .toList()
          ..sort();
    expect(after, before);
    expect(await studentFile.readAsString(), 'preserve');
  });

  test('INST-08 missing checkout creates no directories', () {
    failure(() => locate(sandbox.path));
    expect(Directory(p.join(sandbox.path, 'dev')).existsSync(), isFalse);
  });

  test('INST-09 separate homes resolve independently', () async {
    final String first = p.join(sandbox.path, 'first');
    final String second = p.join(sandbox.path, 'second');
    await checkout(installedPath(first));
    await checkout(installedPath(second));
    expect(locate(first), installedPath(first));
    expect(locate(second), installedPath(second));
    await Directory(installedPath(second)).delete(recursive: true);
    expect(
      failure(() => locate(second)).toString(),
      contains('PiD Repository Required'),
    );
    expect(locate(first), installedPath(first));
  });

  test(
    'INST-10 installed mode ignores debug and release executable paths',
    () async {
      final String home = sandbox.path;
      await checkout(installedPath(home));
      await checkout(developmentPath(home));
      for (final String configuration in <String>['debug', 'release']) {
        expect(
          locate(
            home,
            executable: p.join(developmentPath(home), configuration, 'pid'),
          ),
          installedPath(home),
        );
      }
    },
  );

  test('INST-11 invalid mode and invalid home fail without fallback', () async {
    await checkout(developmentPath(sandbox.path));
    for (final String mode in <String>['', 'release', 'INSTALLED']) {
      expect(
        failure(() => locate(sandbox.path, mode: mode)).toString(),
        contains('PID_WORKSPACE_MODE'),
      );
    }
    expect(failure(() => locate('relative-home')).toString(), contains('HOME'));
    expect(
      failure(
        () => locator.locate(
          isWindows: true,
          environment: <String, String>{'PID_WORKSPACE_MODE': 'installed'},
        ),
      ).toString(),
      contains('Windows'),
    );
  });

  test('INST-12 installed checkout requires Git metadata', () async {
    await checkout(installedPath(sandbox.path), git: false);
    final String text = failure(() => locate(sandbox.path)).toString();
    expect(text, contains('.git'));
    expect(text, isNot(contains('git clone')));
  });

  test('INST-13 real process environment selects installed mode', () async {
    await checkout(installedPath(sandbox.path));
    final File probe = File(p.join(sandbox.path, 'probe.dart'));
    await probe.writeAsString(
      "import 'package:pid/src/repository_locator.dart';\n"
      'void main() => print(const RepositoryLocator().locate());\n',
    );
    final ProcessResult result = await Process.run(
      'dart',
      <String>[
        '--packages=${p.absolute('.dart_tool/package_config.json')}',
        probe.path,
      ],
      environment: <String, String>{
        ...Platform.environment,
        'HOME': sandbox.path,
        'PID_WORKSPACE_MODE': 'installed',
      },
    );
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect((result.stdout as String).trim(), installedPath(sandbox.path));
  });

  test('INST-14 checkout links do not redirect to another home', () async {
    final String first = p.join(sandbox.path, 'first');
    final String second = p.join(sandbox.path, 'second');
    await checkout(installedPath(second));
    await Directory(p.join(first, 'dev')).create(recursive: true);
    await Link(installedPath(first)).create(installedPath(second));
    final String text = failure(() => locate(first)).toString();
    expect(text, contains('symbolic link'));
    expect(text, isNot(contains('git clone')));
    expect(locate(second), installedPath(second));
  });

  test('INST-15 development mode never falls back to installed', () async {
    final String home = sandbox.path;
    await checkout(installedPath(home));
    final String text = failure(() => locate(home, mode: 'development'))
        .toString();
    expect(text, contains(developmentPath(home)));
    expect(text, isNot(contains('PiD Repository Required')));
  });

  test('INST-16 linked project storage is rejected', () async {
    final String first = p.join(sandbox.path, 'first');
    final String second = p.join(sandbox.path, 'second');
    await checkout(installedPath(first));
    await checkout(installedPath(second));
    final String projects = p.join(installedPath(first), 'dev');
    await Directory(projects).delete();
    await Link(projects).create(p.join(installedPath(second), 'dev'));
    final String text = failure(() => locate(first)).toString();
    expect(text, contains('dev/'));
    expect(text, isNot(contains('git clone')));
    expect(locate(second), installedPath(second));
  });
}
