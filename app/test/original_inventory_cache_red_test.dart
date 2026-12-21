import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/ui/home_page.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _Settings implements SettingsRepository {
  @override
  Future<String> loadSelectedChapter() async => '00';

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
}

class _Controller extends PidController {
  _Controller(RepositoryFixture fixture)
    : super(
        lessons: LessonRepository(fixture.path),
        settings: _Settings(),
        projects: ProjectStore(fixture.path),
        customLessons: CustomLessonStore(fixture.path),
        vsCode: VsCodeIntegration(),
      );

  @override
  Future<void> initialize() async {}
}

class _IdleResumeController extends _Controller {
  _IdleResumeController(super.fixture);

  int scheduleCalls = 0;
  int activeRuns = 0;
  int maxActiveRuns = 0;
  final List<Future<void> Function()> scheduled = <Future<void> Function()>[];

  @override
  Future<void> scheduleOriginalInventoryScan({
    bool Function()? shouldYield,
    void Function()? onYield,
    int workUnits = 1,
    Future<void> Function(Future<void> Function() work)? schedule,
    Directory? cacheRoot,
  }) async {
    scheduleCalls++;
    await super.scheduleOriginalInventoryScan(
      shouldYield: shouldYield,
      onYield: onYield,
      workUnits: workUnits,
      schedule: (Future<void> Function() work) async {
        scheduled.add(work);
      },
      cacheRoot: cacheRoot,
    );
  }

  Future<void> runScheduled() async {
    final List<Future<void> Function()> ready =
        List<Future<void> Function()>.of(scheduled);
    scheduled.clear();
    for (final Future<void> Function() work in ready) {
      activeRuns++;
      if (activeRuns > maxActiveRuns) {
        maxActiveRuns = activeRuns;
      }
      try {
        await work();
      } finally {
        activeRuns--;
      }
    }
  }
}

void main() {
  late RepositoryFixture fixture;
  late dynamic repository;
  late dynamic controller;
  late Directory cacheRoot;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    repository = LessonRepository(fixture.path);
    controller = _Controller(fixture);
    cacheRoot = await Directory(
      p.join(fixture.path, 'dev', '.pid-original-inventory'),
    ).create(recursive: true);
  });

  tearDown(() async {
    await fixture.dispose();
  });

  Future<File> write(
    String relativePath,
    String content, {
    DateTime? modified,
  }) async {
    final File file = File(p.join(fixture.path, 'chapter', relativePath));
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    if (modified != null) {
      await file.setLastModified(modified);
    }
    return file;
  }

  test('CACHE-01 traverses chapters starting at c00', () async {
    for (final String chapter in <String>['02', '00', '01']) {
      await write('c$chapter/c${chapter}_p001_a_demo/src/app.d', chapter);
    }

    final List<String> order =
        (await repository.inventoryOriginalProjects())['chapterOrder']
            as List<String>;

    expect(order, <String>['00', '01', '02']);
  });

  test('CACHE-02 preserves ascending chapter order', () async {
    for (final String chapter in <String>['09', '10', '02']) {
      await write('c$chapter/c${chapter}_p001_a_demo/src/app.d', chapter);
    }

    final Map<String, Object?> inventory =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;

    expect(inventory['chapterOrder'], <String>['02', '09', '10']);
  });

  test('CACHE-03 includes authored source and configuration files', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'void main() {}');
    await write('c00/c00_p001_a_demo/dub.json', '{}');
    await write('c00/c00_p001_a_demo/doc/lesson.md', '# Lesson');
    await write('c00/c00_p001_a_demo/student_records.txt', 'record');

    final Map<String, Object?> inventory =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;
    final List<String> paths = (inventory['files'] as List<Object?>)
        .map((Object? item) => (item as Map<String, Object?>)['path'] as String)
        .toList();

    expect(
      paths,
      containsAll(<String>[
        'c00/c00_p001_a_demo/src/app.d',
        'c00/c00_p001_a_demo/dub.json',
        'c00/c00_p001_a_demo/doc/lesson.md',
        'c00/c00_p001_a_demo/student_records.txt',
      ]),
    );
  });

  test('CACHE-04 excludes known generated files and directories', () async {
    for (final String path in <String>[
      'c00/c00_p001_a_demo/src/app.d',
      'c00/c00_p001_a_demo/build/app.exe',
      'c00/c00_p001_a_demo/obj/app.obj',
      'c00/c00_p001_a_demo/.vscode/launch.json',
      'c00/c00_p001_a_demo/app.tmp',
      'c00/c00_p001_a_demo/.pid-project.json',
      'c00/c00_p001_a_demo/app.pdb',
    ]) {
      await write(path, path);
    }

    final Map<String, Object?> inventory =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;
    final List<String> paths = (inventory['files'] as List<Object?>)
        .map((Object? item) => (item as Map<String, Object?>)['path'] as String)
        .toList();

    expect(paths, <String>['c00/c00_p001_a_demo/src/app.d']);
  });

  test('CACHE-05 handles unfamiliar file categories explicitly', () async {
    await write('c00/c00_p001_a_demo/source.unknown-extension', 'content');

    expect(
      () => repository.classifyOriginalInventoryPath(
        'c00/c00_p001_a_demo/source.unknown-extension',
      ),
      throwsA(isA<UnsupportedError>()),
    );
  });

  test('CACHE-06 records path, size, timestamps, and SHA-256', () async {
    final DateTime modified = DateTime.utc(2026, 1, 2, 3, 4, 5);
    final File file = await write(
      'c00/c00_p001_a_demo/src/app.d',
      'abc',
      modified: modified,
    );
    final Map<String, Object?> inventory =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;
    final Map<String, Object?> record =
        (inventory['files'] as List<Object?>).single as Map<String, Object?>;
    final int size = await file.length();

    expect(record['path'], 'c00/c00_p001_a_demo/src/app.d');
    expect(record['size'], size);
    expect(record['modifiedAt'], modified.toIso8601String());
    expect(record['createdAt'], isA<String>());
    expect(
      record['sha256'],
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    expect(record['chapter'], '00');
    expect(record['project'], 'c00_p001_a_demo');
  });

  test('CACHE-07 detects added, edited, and deleted included files', () async {
    final File original = await write('c00/c00_p001_a_demo/src/app.d', 'one');
    final File deleted = await write(
      'c00/c00_p001_a_demo/remove.txt',
      'remove',
    );
    final Map<String, Object?> before =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;
    await original.writeAsString('two');
    await write('c00/c00_p001_a_demo/doc/new.md', 'new');
    await deleted.delete();
    final Map<String, Object?> after =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;

    final Map<String, Object?> changes =
        await repository.diffOriginalInventories(before, after)
            as Map<String, Object?>;

    expect(changes['added'], contains('c00/c00_p001_a_demo/doc/new.md'));
    expect(changes['edited'], contains('c00/c00_p001_a_demo/src/app.d'));
    expect(changes['deleted'], contains('c00/c00_p001_a_demo/remove.txt'));
  });

  test('CACHE-08 detects renamed included files', () async {
    final File old = await write('c00/c00_p001_a_demo/src/old.d', 'same');
    final Map<String, Object?> before =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;
    await old.rename(p.join(old.parent.path, 'new.d'));
    final Map<String, Object?> after =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;

    final Map<String, Object?> changes =
        await repository.diffOriginalInventories(before, after)
            as Map<String, Object?>;

    expect(
      changes['renamed'],
      containsPair(
        'c00/c00_p001_a_demo/src/old.d',
        'c00/c00_p001_a_demo/src/new.d',
      ),
    );
  });

  test('CACHE-09 persists completed chapter inventories atomically', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'content');
    final Map<String, Object?> inventory =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;

    await repository.writeOriginalInventoryChapter(
      cacheRoot,
      inventory,
      chapter: '00',
    );

    final File cache = File(p.join(cacheRoot.path, 'c00.json'));
    expect(await cache.exists(), isTrue);
    expect(
      await Directory(cacheRoot.path)
          .list()
          .where((FileSystemEntity entity) => entity is File)
          .any(
            (FileSystemEntity entity) =>
                p.basename(entity.path).contains('tmp'),
          ),
      isFalse,
    );
    expect(jsonDecode(await cache.readAsString()), contains('schemaVersion'));
  });

  test(
    'CACHE-10 resumes interrupted scanning with completed chapters',
    () async {
      for (final String chapter in <String>['00', '01']) {
        await write('c$chapter/c${chapter}_p001_a_demo/src/app.d', chapter);
      }
      await repository.writeCompletedOriginalInventory(
        cacheRoot,
        chapter: '00',
        generatedAt: DateTime.utc(2026, 1, 1),
      );

      final Map<String, Object?> resumed =
          await repository.resumeOriginalInventory(cacheRoot, maxChapters: 1)
              as Map<String, Object?>;

      expect(resumed['completedChapter'], '01');
      expect(resumed['scannedChapters'], <String>['01']);
    },
  );

  test('CACHE-11 revalidates completed inventory only after one day', () async {
    final DateTime generated = DateTime.utc(2026, 1, 1);
    final dynamic fresh = repository.originalInventoryRevalidationEligible(
      generatedAt: generated,
      now: DateTime.utc(2026, 1, 1, 23, 59),
    );
    final dynamic stale = repository.originalInventoryRevalidationEligible(
      generatedAt: generated,
      now: DateTime.utc(2026, 1, 2),
    );

    expect(fresh, isFalse);
    expect(stale, isTrue);
  });

  test('CACHE-12 does not continuously rescan completed chapters', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'source');
    var scans = 0;
    final dynamic completed = await repository.scanOriginalInventory(
      onChapterScanned: (String _) {
        scans++;
      },
      now: DateTime.utc(2026, 1, 1),
    );
    await repository.persistOriginalInventory(cacheRoot, completed);

    await repository.scanOriginalInventory(
      cacheRoot: cacheRoot,
      onChapterScanned: (String _) {
        scans++;
      },
      now: DateTime.utc(2026, 1, 1, 12),
    );

    expect(scans, greaterThan(0));
    expect(scans, completed['chapterCount']);
  });

  test(
    'CACHE-13 yields scanning immediately when Developer is active',
    () async {
      var yielded = false;

      await controller.scheduleOriginalInventoryScan(
        shouldYield: () => true,
        onYield: () {
          yielded = true;
        },
        workUnits: 10,
      );

      expect(yielded, isTrue);
    },
  );

  test('CACHE-14 scanning is bounded and does not block UI', () async {
    controller.busy = false;
    final List<String> scheduled = <String>[];

    await controller.scheduleOriginalInventoryScan(
      shouldYield: () => false,
      workUnits: 1,
      schedule: (Future<void> Function() work) async {
        scheduled.add('scheduled');
        await work();
      },
    );

    expect(controller.busy, isFalse);
    expect(scheduled, isNotEmpty);
  });

  testWidgets('CACHE-IDLE-RESUME-RED-01 resumes after busy returns to idle', (
    WidgetTester tester,
  ) async {
    for (final String chapter in <String>['00', '01', '02']) {
      await tester.runAsync(
        () => write('c$chapter/c${chapter}_p001_a_demo/src/app.d', chapter),
      );
    }
    for (final String chapter in <String>['00', '01']) {
      await tester.runAsync(
        () => repository.writeCompletedOriginalInventory(
          cacheRoot,
          chapter: chapter,
          generatedAt: DateTime.now(),
        ),
      );
    }
    final _IdleResumeController resumeController = _IdleResumeController(
      fixture,
    );
    addTearDown(resumeController.dispose);
    resumeController.completedOriginalInventoryChapter = '01';
    resumeController.busy = false;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: HomePage(controller: resumeController, startupError: null),
      ),
    );
    await tester.pump();

    await tester.runAsync(
      () =>
          resumeController.scheduleOriginalInventoryScan(cacheRoot: cacheRoot),
    );
    expect(resumeController.scheduleCalls, 1);
    expect(resumeController.scheduled, hasLength(1));

    resumeController.busy = true;
    resumeController.notifyListeners();
    await tester.runAsync(resumeController.runScheduled);
    expect(File(p.join(cacheRoot.path, 'c02.json')).existsSync(), isFalse);

    resumeController.busy = false;
    resumeController.notifyListeners();
    await tester.pump();
    expect(resumeController.scheduled, hasLength(1));
    await tester.runAsync(resumeController.runScheduled);
    await tester.pump();

    final File c02 = File(p.join(cacheRoot.path, 'c02.json'));
    expect(await tester.runAsync(() => c02.exists()), isTrue);
    expect(resumeController.completedOriginalInventoryChapter, '02');
    expect(
      (jsonDecode((await tester.runAsync(() => c02.readAsString()))!)
          as Map<String, Object?>)['complete'],
      isTrue,
    );
    expect(resumeController.maxActiveRuns, 1);
    expect(find.text('c02 is cached.'), findsOneWidget);
    final Map<String, String> originals = (await tester.runAsync(
      () => _snapshot(Directory(p.join(fixture.path, 'chapter'))),
    ))!;
    expect(originals['c02/c02_p001_a_demo/src/app.d'], isNotNull);
  });

  test('CACHE-15 recovers corrupt or incompatible cache entries', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'source');
    await File(p.join(cacheRoot.path, 'c00.json')).writeAsString('{corrupt');

    final Map<String, Object?> result =
        await repository.recoverOriginalInventory(cacheRoot, chapter: '00')
            as Map<String, Object?>;

    expect(result['rebuiltChapter'], '00');
    expect(result['compatible'], isTrue);
  });

  test('CACHE-16 continues after a chapter-level failure', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'zero');
    await write('c01/c01_p001_a_demo/src/app.d', 'one');

    final Map<String, Object?> result = await repository.scanOriginalInventory(
      scanChapter: (String chapter) async {
        if (chapter == '00') {
          throw StateError('chapter failure');
        }
        return <String, Object?>{'chapter': chapter};
      },
    ) as Map<String, Object?>;

    expect(result['failedChapters'], contains('00'));
    expect(result['completedChapters'], contains('01'));
  });

  testWidgets('CACHE-17 displays exact completed chapter indicator', (
    WidgetTester tester,
  ) async {
    await controller.setOriginalInventoryCompletion(completedChapter: '04');
    controller.busy = false;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pump();

    expect(find.text('c04 is cached.'), findsOneWidget);
  });

  testWidgets('CACHE-18 never reports partial chapter work as complete', (
    WidgetTester tester,
  ) async {
    await controller.setOriginalInventoryCompletion(completedChapter: null);
    controller.busy = false;
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    await tester.pumpWidget(
      MaterialApp(home: HomePage(controller: controller, startupError: null)),
    );
    await tester.pump();

    expect(
      find.byWidgetPredicate(
        (Widget widget) =>
            widget is Text && widget.data?.endsWith('is cached.') == true,
      ),
      findsNothing,
    );
  });

  test('CACHE-19 preserves PiD Lessons-only scope', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'source');
    await write(
      '../dev/custom/custom-lesson/custom-original/src/app.d',
      'custom',
    );

    final Map<String, Object?> inventory =
        await repository.inventoryOriginalProjects() as Map<String, Object?>;

    expect(
      (inventory['files'] as List<Object?>).map(
        (Object? file) => (file as Map<String, Object?>)['path'],
      ),
      isNot(contains(startsWith('../dev'))),
    );
  });

  test('CACHE-20 never modifies authoritative or learner files', () async {
    await write('c00/c00_p001_a_demo/src/app.d', 'authoritative');
    final Map<String, String> before = await _snapshot(fixture.root);

    await repository.inventoryOriginalProjects();

    expect(await _snapshot(fixture.root), before);
  });
}

Future<Map<String, String>> _snapshot(Directory root) async {
  final Map<String, String> result = <String, String>{};
  await for (final FileSystemEntity entity in root.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File) {
      result[p.relative(entity.path, from: root.path)] = base64Encode(
        await entity.readAsBytes(),
      );
    }
  }
  return result;
}
