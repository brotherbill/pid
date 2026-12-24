import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/repository_locator.dart';

import 'support/repository_fixture.dart';

class _InactiveActivity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
}

class _FailAtStaging implements RestoreFaultInjector {
  @override
  void check(RestoreFaultPoint point) {
    if (point == RestoreFaultPoint.staging) {
      throw StateError('injected staging failure');
    }
  }
}

void main() {
  final dynamic locator = const RepositoryLocator();

  String requiredPath(String homeDirectory, {required bool windows}) =>
      locator.requiredPath(homeDirectory: homeDirectory, isWindows: windows)
          as String;

  String locate(
    String homeDirectory, {
    String? currentDirectory,
    String? executablePath,
  }) => locator.locate(
    homeDirectory: homeDirectory,
    isWindows: false,
    currentDirectory: currentDirectory,
    executablePath: executablePath,
  ) as String;

  Future<void> createRequiredStructure(String repositoryPath) async {
    await Directory(p.join(repositoryPath, 'chapter')).create(recursive: true);
    await Directory(p.join(repositoryPath, 'dev')).create(recursive: true);
    await Directory(p.join(repositoryPath, 'app')).create(recursive: true);
    await File(p.join(repositoryPath, 'app', 'pubspec.yaml'))
        .writeAsString('name: pid\n');
  }

  Future<Map<String, String>> snapshot(Directory directory) async {
    final Map<String, String> result = <String, String>{};
    if (!await directory.exists()) {
      return result;
    }
    await for (final FileSystemEntity entity in directory.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) {
        result[p.relative(entity.path, from: directory.path)] = await entity
            .readAsString();
      }
    }
    return result;
  }

  group('required repository location', () {
    test('Linux uses the current user home plus dev/repos/pid', () {
      expect(
        requiredPath('/home/current-user', windows: false),
        '/home/current-user/dev/repos/pid',
      );
    });

    test('Windows uses the current user profile plus dev repos pid', () {
      expect(
        requiredPath(r'C:\Users\Current User', windows: true),
        r'C:\Users\Current User\dev\repos\pid',
      );
    });

    test('different user homes produce independent repository paths', () {
      expect(
        requiredPath('/home/alice', windows: false),
        isNot(requiredPath('/home/bob', windows: false)),
      );
    });

    test(
      'working directory and executable location cannot redirect discovery',
      () async {
        final Directory home = await Directory.systemTemp.createTemp(
          'pid-required-home-',
        );
        final Directory elsewhere = await Directory.systemTemp.createTemp(
          'pid-elsewhere-',
        );
        addTearDown(() async {
          await home.delete(recursive: true);
          await elsewhere.delete(recursive: true);
        });
        final String required = p.join(home.path, 'dev', 'repos', 'pid');
        await createRequiredStructure(required);
        await createRequiredStructure(p.join(elsewhere.path, 'pid'));

        expect(
          locate(
            home.path,
            currentDirectory: elsewhere.path,
            executablePath: p.join(elsewhere.path, 'pid', 'build', 'pid.exe'),
          ),
          required,
        );
      },
    );

    test('a valid repository elsewhere is not substituted', () async {
      final Directory home = await Directory.systemTemp.createTemp(
        'pid-missing-home-',
      );
      final Directory elsewhere = await Directory.systemTemp.createTemp(
        'pid-valid-elsewhere-',
      );
      addTearDown(() async {
        await home.delete(recursive: true);
        await elsewhere.delete(recursive: true);
      });
      await createRequiredStructure(p.join(elsewhere.path, 'pid'));

      expect(
        () => locate(
          home.path,
          currentDirectory: elsewhere.path,
          executablePath: p.join(elsewhere.path, 'pid', 'build', 'pid'),
        ),
        throwsA(
          isA<PidException>().having(
            (PidException error) => error.toString(),
            'diagnostic',
            contains(p.join(home.path, 'dev', 'repos', 'pid')),
          ),
        ),
      );
    });
  });

  group('repository validity and diagnostics', () {
    test('missing required directory fails with its path', () async {
      final Directory home = await Directory.systemTemp.createTemp(
        'pid-required-missing-',
      );
      addTearDown(() => home.delete(recursive: true));
      final String required = p.join(home.path, 'dev', 'repos', 'pid');

      expect(
        () => locate(home.path),
        throwsA(
          isA<PidException>().having(
            (PidException error) => error.toString(),
            'diagnostic',
            contains(required),
          ),
        ),
      );
    });

    test(
      'required directory missing essential structure is rejected',
      () async {
        final Directory home = await Directory.systemTemp.createTemp(
          'pid-required-invalid-',
        );
        addTearDown(() => home.delete(recursive: true));
        final String required = p.join(home.path, 'dev', 'repos', 'pid');
        await Directory(required).create(recursive: true);

        expect(
          () => locate(home.path),
          throwsA(
            isA<PidException>().having(
              (PidException error) => error.toString(),
              'diagnostic',
              allOf(contains(required), contains('app/pubspec.yaml')),
            ),
          ),
        );
      },
    );

    test('a valid repository at the required location is accepted', () async {
      final Directory home = await Directory.systemTemp.createTemp(
        'pid-required-valid-',
      );
      addTearDown(() => home.delete(recursive: true));
      final String required = p.join(home.path, 'dev', 'repos', 'pid');
      await createRequiredStructure(required);

      expect(locate(home.path), required);
    });

    test('repository diagnostic presentation is selectable', () async {
      final String homePage = await File(
        p.join(Directory.current.path, 'lib', 'src', 'ui', 'home_page.dart'),
      ).readAsString();

      expect(
        homePage,
        contains('SelectableText(widget.startupError.toString())'),
      );
    });
  });

  group('authoritative Original source', () {
    late RepositoryFixture fixture;
    late Lesson lesson;
    late ProjectStore store;

    setUp(() async {
      fixture = await RepositoryFixture.create();
      lesson = await fixture.addLesson('c01_p301_a_required_local_source');
      store = ProjectStore(fixture.path, activityMonitor: _InactiveActivity());
    });

    tearDown(() => fixture.dispose());

    test('Original creation reads current local repository content', () async {
      final File authoritative = File(
        p.join(lesson.directory.path, 'src', 'app.d'),
      );
      await authoritative.writeAsString('// developer local source\n');

      final Project original = await store.ensureDefinitiveSandbox(lesson);

      expect(await original.sourceFile.readAsString(), contains('developer'));
    });

    test(
      'local developer modifications override no upstream revision',
      () async {
        final File authoritative = File(
          p.join(lesson.directory.path, 'src', 'app.d'),
        );
        await authoritative.writeAsString('// local modified Original\n');

        final Project original = await store.ensureDefinitiveSandbox(lesson);

        expect(
          await original.sourceFile.readAsString(),
          '// local modified Original\n',
        );
      },
    );

    test('working-project creation does not rewrite Original files', () async {
      final Project original = await store.ensureDefinitiveSandbox(lesson);
      final Map<String, String> before = await snapshot(lesson.directory);

      await store.createVariant(original, 'Working copy');

      expect(await snapshot(lesson.directory), before);
    });
  });

  group('Restore Original', () {
    late RepositoryFixture fixture;
    late Lesson lesson;
    late ProjectStore store;
    late Project original;

    setUp(() async {
      fixture = await RepositoryFixture.create();
      lesson = await fixture.addLesson('c01_p302_a_required_restore_source');
      store = ProjectStore(fixture.path, activityMonitor: _InactiveActivity());
      original = await store.ensureDefinitiveSandbox(lesson);
    });

    tearDown(() => fixture.dispose());

    test('restore uses a current local Original modification', () async {
      final File authoritative = File(
        p.join(lesson.directory.path, 'src', 'app.d'),
      );
      await authoritative.writeAsString('// developer modified for restore\n');
      await original.sourceFile.writeAsString('// stale learner edit\n');

      final Project restored = await store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      );

      expect(
        await restored.sourceFile.readAsString(),
        '// developer modified for restore\n',
      );
    });

    test('restore preserves authoritative repository files', () async {
      await original.sourceFile.writeAsString('// learner edit\n');
      final Map<String, String> before = await snapshot(lesson.directory);

      await store.restoreDefinitiveSandbox(
        lesson,
        prepareStagedProject: (_) async {},
      );

      expect(await snapshot(lesson.directory), before);
    });

    test(
      'active working project remains unchanged when restore is rejected',
      () async {
        final ProjectActivityMonitor active = _ActivityMonitor(
          ProjectActivityState.active,
        );
        store = ProjectStore(fixture.path, activityMonitor: active);
        await original.sourceFile.writeAsString('// preserve active work\n');

        await expectLater(
          store.restoreDefinitiveSandbox(
            lesson,
            prepareStagedProject: (_) async {},
          ),
          throwsA(isA<RestoreException>()),
        );

        expect(
          await original.sourceFile.readAsString(),
          '// preserve active work\n',
        );
      },
    );

    test('failed restore does not damage the working project', () async {
      store = ProjectStore(
        fixture.path,
        activityMonitor: _InactiveActivity(),
        restoreFaultInjector: _FailAtStaging(),
      );
      await original.sourceFile.writeAsString('// preserve failed restore\n');
      await File(p.join(original.directory.path, 'learner.txt'))
          .writeAsString('learner data\n');
      final Map<String, String> before = await snapshot(original.directory);

      await expectLater(
        store.restoreDefinitiveSandbox(
          lesson,
          prepareStagedProject: (_) async {},
        ),
        throwsA(isA<RestoreException>()),
      );

      expect(await snapshot(original.directory), before);
    });
  });

  group('Git ownership', () {
    final String repositoryRoot = p.normalize(
      p.join(Directory.current.path, '..'),
    );
    final RegExp synchronization = RegExp(
      r'Process\.run\s*\(\s*[r"'
      "'"
      "]*git|\\bgit\\s+(clone|fetch|pull|reset|checkout|checkout-index)\\b",
      caseSensitive: false,
    );

    Future<String> readProduction(List<String> relativePaths) async {
      final StringBuffer contents = StringBuffer();
      for (final String relative in relativePaths) {
        contents.writeln(
          await File(p.join(repositoryRoot, relative)).readAsString(),
        );
      }
      return contents.toString();
    }

    test('startup performs no automatic Git synchronization', () async {
      final String source = await readProduction(<String>[
        'app/lib/main.dart',
        'app/lib/src/repository_locator.dart',
        'app/lib/src/pid_controller.dart',
      ]);

      const String instruction =
          r"""'git clone https://github.com/brotherbill/pid.git "\$HOME/dev/pid"\n\n'""";
      expect(source, contains(instruction));
      expect(
        source.replaceFirst(instruction, "''"),
        isNot(contains(synchronization)),
      );
    });

    test('lesson loading performs no automatic Git synchronization', () async {
      final String source = await readProduction(<String>[
        'app/lib/src/lesson_repository.dart',
        'app/lib/src/pid_controller.dart',
      ]);

      expect(source, isNot(contains(synchronization)));
    });

    test(
      'working-project creation performs no automatic Git synchronization',
      () async {
        final String source = await readProduction(<String>[
          'app/lib/src/project_store.dart',
          'app/lib/src/custom_lesson_store.dart',
          'app/lib/src/pid_controller.dart',
        ]);

        expect(source, isNot(contains(synchronization)));
      },
    );

    test(
      'Restore Original performs no automatic Git synchronization',
      () async {
        final String source = await readProduction(<String>[
          'app/lib/src/project_store.dart',
          'app/lib/src/pid_controller.dart',
        ]);

        expect(source, isNot(contains(synchronization)));
      },
    );
  });
}

class _ActivityMonitor implements ProjectActivityMonitor {
  const _ActivityMonitor(this.state);

  final ProjectActivityState state;

  @override
  Future<ProjectActivityState> inspect(Project project) async => state;
}
