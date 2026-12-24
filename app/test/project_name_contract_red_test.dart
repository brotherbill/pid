import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/core/pid_exception.dart';
import 'package:pid/src/custom_lesson_store.dart';
import 'package:pid/src/lesson_repository.dart';
import 'package:pid/src/models.dart';
import 'package:pid/src/pid_controller.dart';
import 'package:pid/src/project_activity_monitor.dart';
import 'package:pid/src/project_name_rules.dart';
import 'package:pid/src/project_sequence_store.dart';
import 'package:pid/src/project_store.dart';
import 'package:pid/src/settings_repository.dart';
import 'package:pid/src/vscode_integration.dart';

import 'support/repository_fixture.dart';

class _InactiveActivity implements ProjectActivityMonitor {
  @override
  Future<ProjectActivityState> inspect(Project project) async =>
      ProjectActivityState.inactive;
}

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

class _PlatformVsCode extends VsCodeIntegration {
  _PlatformVsCode(ToolPlatform platform) : super(platform: platform);

  @override
  Future<ToolStatus> inspectTools() async => ToolStatus(
    codePath: platform == ToolPlatform.linux ? '/usr/bin/code' : r'C:\code.exe',
    compilerPath: platform == ToolPlatform.linux
        ? '/usr/bin/dmd'
        : r'C:\dmd.exe',
    debuggerPath: platform == ToolPlatform.linux ? '/usr/bin/gdb' : null,
    debuggerReady: true,
    missingExtensions: const <String>[],
    platform: platform,
  );

  @override
  Future<void> generateConfiguration(Project project, ToolStatus tools) async {}
}

class _ProjectCollection {
  _ProjectCollection({
    required this.name,
    required this.original,
    required this.otherOriginal,
    required this.create,
    required this.delete,
    required this.rename,
    required this.discover,
    required this.projectManifest,
    required this.seed,
    required this.sequenceDirectory,
  });

  final String name;
  final Project original;
  final Project otherOriginal;
  final Future<Project> Function(
    Project source,
    String name, {
    Future<void> Function(Project project)? prepareProject,
  })
  create;
  final Future<void> Function(Project project) delete;
  final Future<Project> Function(Project project, String name) rename;
  final Future<List<Project>> Function() discover;
  final File Function(Project project) projectManifest;
  final Directory sequenceDirectory;
  final Future<Project> Function(
    Project source,
    String id,
    String name,
    int sequence, {
    bool allocated,
  })
  seed;
}

Future<Project> _seedOrdinaryProject(
  ProjectStore store,
  Lesson lesson,
  Project source,
  String id,
  String name,
  int sequence, {
  bool allocated = false,
}) async {
  final Directory directory = Directory(
    p.join(store.variantsDirectory.path, lesson.id, id),
  );
  await Directory(p.join(directory.path, 'src')).create(recursive: true);
  await source.sourceFile.copy(p.join(directory.path, 'src', 'app.d'));
  final Project project = Project(
    id: id,
    name: name,
    originLessonId: lesson.id,
    createdAt: DateTime.utc(2020).add(Duration(seconds: sequence)),
    kind: ProjectKind.saved,
    directory: directory,
    allocatedSequence: allocated ? sequence : null,
  );
  await File(p.join(directory.path, ProjectStore.manifestFileName))
      .writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'schemaVersion': 1,
          'id': id,
          'name': name,
          'originLessonId': lesson.id,
          'createdAt': project.createdAt.toIso8601String(),
          'kind': ProjectKind.saved.name,
          'isOriginal': false,
          if (allocated) 'allocatedSequence': sequence,
        }),
      );
  return project;
}

Future<Project> _seedCustomProject(
  CustomLesson lesson,
  Project source,
  String id,
  String name,
  int sequence, {
  bool allocated = false,
}) async {
  final Directory directory = Directory(p.join(lesson.directory.path, id));
  await Directory(p.join(directory.path, 'src')).create(recursive: true);
  await source.sourceFile.copy(p.join(directory.path, 'src', 'app.d'));
  final Project project = Project(
    id: id,
    name: name,
    originLessonId: lesson.id,
    createdAt: DateTime.utc(2020).add(Duration(seconds: sequence)),
    kind: ProjectKind.custom,
    directory: directory,
    allocatedSequence: allocated ? sequence : null,
  );
  await File(p.join(directory.path, CustomLessonStore.projectManifestFileName))
      .writeAsString(
        const JsonEncoder.withIndent('  ').convert(<String, Object?>{
          'schemaVersion': 1,
          'id': id,
          'name': name,
          'originLessonId': lesson.id,
          'createdAt': project.createdAt.toIso8601String(),
          'lastOpenedAt': null,
          'kind': ProjectKind.custom.name,
          'isOriginal': false,
          if (allocated) 'allocatedSequence': sequence,
        }),
      );
  return project;
}

void main() {
  late RepositoryFixture fixture;
  late Lesson bookLesson;
  late Lesson otherBookLesson;
  late ProjectStore bookStore;
  late Project bookOriginal;
  late Project otherBookOriginal;
  late CustomLessonStore customStore;
  late CustomLesson customLesson;
  late CustomLesson otherCustomLesson;

  setUp(() async {
    fixture = await RepositoryFixture.create();
    bookLesson = await fixture.addLesson('c01_p001_a_first');
    otherBookLesson = await fixture.addLesson('c01_p002_a_second');
    bookStore = ProjectStore(
      fixture.path,
      activityMonitor: _InactiveActivity(),
    );
    bookOriginal = await bookStore.ensureDefinitiveSandbox(bookLesson);
    otherBookOriginal = await bookStore.ensureDefinitiveSandbox(
      otherBookLesson,
    );
    customStore = CustomLessonStore(fixture.path);
    customLesson = await customStore.createLesson('Custom one', 'Original');
    otherCustomLesson = await customStore.createLesson(
      'Custom two',
      'Original',
    );
  });

  tearDown(() => fixture.dispose());

  List<_ProjectCollection> collections() => <_ProjectCollection>[
    _ProjectCollection(
      name: 'ordinary',
      original: bookOriginal,
      otherOriginal: otherBookOriginal,
      create:
          (
            Project source,
            String name, {
            Future<void> Function(Project project)? prepareProject,
          }) => bookStore.createVariant(
            source,
            name,
            prepareProject: prepareProject,
          ),
      delete: bookStore.deleteProject,
      rename: bookStore.renameProject,
      discover: () => bookStore.discoverProjects(bookLesson),
      sequenceDirectory: Directory(
        p.join(bookStore.variantsDirectory.path, bookLesson.id),
      ),
      projectManifest: (Project project) =>
          File(p.join(project.directory.path, ProjectStore.manifestFileName)),
      seed:
          (
            Project source,
            String id,
            String name,
            int sequence, {
            bool allocated = false,
          }) => _seedOrdinaryProject(
            bookStore,
            bookLesson,
            source,
            id,
            name,
            sequence,
            allocated: allocated,
          ),
    ),
    _ProjectCollection(
      name: 'custom',
      original: customLesson.projects.single,
      otherOriginal: otherCustomLesson.projects.single,
      create:
          (
            Project source,
            String name, {
            Future<void> Function(Project project)? prepareProject,
          }) => customStore.createVariant(
            source,
            name,
            prepareProject: prepareProject,
          ),
      delete: customStore.deleteProject,
      rename: customStore.renameProject,
      discover: () => customStore.discoverProjects(customLesson),
      sequenceDirectory: customLesson.directory,
      projectManifest: (Project project) => File(
        p.join(
          project.directory.path,
          CustomLessonStore.projectManifestFileName,
        ),
      ),
      seed:
          (
            Project source,
            String id,
            String name,
            int sequence, {
            bool allocated = false,
          }) => _seedCustomProject(
            customLesson,
            source,
            id,
            name,
            sequence,
            allocated: allocated,
          ),
    ),
  ];

  Future<void> seedPendingSequence(
    _ProjectCollection collection, {
    required int sequence,
    required int previousSequence,
    required String projectId,
    required String projectName,
    required String transactionId,
  }) async {
    await collection.sequenceDirectory.create(recursive: true);
    await File(
      p.join(
        collection.sequenceDirectory.path,
        ProjectSequenceStore.stateFileName,
      ),
    ).writeAsString(
      jsonEncode(<String, Object?>{
        'schemaVersion': 1,
        'lessonId': collection.original.originLessonId,
        'lastSequence': previousSequence,
        'pending': <String, Object?>{
          'sequence': sequence,
          'previousSequence': previousSequence,
          'projectId': projectId,
          'projectName': projectName,
          'transactionId': transactionId,
        },
      }),
    );
  }

  Future<Map<String, String>> snapshot(Directory root) async {
    final Map<String, String> result = <String, String>{};
    if (!await root.exists()) {
      return result;
    }
    await for (final FileSystemEntity entity in root.list(
      recursive: true,
      followLinks: false,
    )) {
      final String relative = p.relative(entity.path, from: root.path);
      if (entity is File) {
        result[relative] = await entity.readAsString();
      } else {
        result['$relative/'] = '';
      }
    }
    return result;
  }

  bool sameSnapshot(Map<String, String> left, Map<String, String> right) =>
      left.length == right.length &&
      left.entries.every(
        (MapEntry<String, String> entry) => right[entry.key] == entry.value,
      );

  group('INTERIOR-HYPHENS project domain', () {
    const cases = <(String, bool)>[
      ('Alpha-Beta', true),
      ('Alpha-Beta-Gamma', true),
      ('A-B', true),
      ('Alpha-2', true),
      ('-Alpha', false),
      ('Alpha-', false),
      ('Alpha--Beta', false),
      ('Alpha---Beta', false),
      ('Alpha-Beta-', false),
      ('Alpha-Beta--Gamma', false),
      ('Alpha - Beta', true),
    ];

    for (final (String name, bool valid) in cases) {
      for (final bool rename in <bool>[false, true]) {
        test('${rename ? 'rename' : 'create'} description $name', () {
          for (final int prefixLength in <int>[1, 2]) {
            String validate() => rename
                ? ProjectNameRules.validateRenameDescription(
                    name,
                    prefixLength: prefixLength,
                  )
                : ProjectNameRules.validateDescriptiveName(
                    name,
                    prefixLength: prefixLength,
                  );
            if (valid) {
              expect(validate(), name);
            } else {
              expect(validate, throwsA(isA<PidException>()));
            }
          }
        });
      }

      test('initial custom project $name', () async {
        Future<CustomLesson> create() =>
            customStore.createLesson('Hyphen test', name);
        if (valid) {
          final CustomLesson created = await create();
          expect(created.projects.single.name, 'A $name');
          expect(
            (await customStore.discoverLessons())
                .singleWhere((lesson) => lesson.id == created.id)
                .projects
                .single
                .name,
            'A $name',
          );
        } else {
          await expectLater(create(), throwsA(isA<PidException>()));
        }
      });

      for (final String collectionName in <String>['ordinary', 'custom']) {
        test('legacy $collectionName rename $name', () async {
          final collection = collections().singleWhere(
            (value) => value.name == collectionName,
          );
          final Project legacy = await collection.seed(
            collection.original,
            'legacy-hyphen',
            'Legacy',
            1,
          );
          if (valid) {
            final Project renamed = await collection.rename(legacy, name);
            expect(renamed.name, name);
            expect(
              (await collection.discover())
                  .singleWhere((project) => project.id == legacy.id)
                  .name,
              name,
            );
          } else {
            await expectLater(
              collection.rename(legacy, name),
              throwsA(isA<PidException>()),
            );
          }
        });
      }
    }

    test('custom project hyphens can be adjacent to underscores', () async {
      final CustomLesson created = await customStore.createLesson(
        'Underscore adjacency',
        'Alpha-_Beta',
      );
      expect(created.projects.single.name, 'A Alpha-_Beta');
      final Project legacy = await _seedCustomProject(
        created,
        created.projects.single,
        'legacy-adjacency',
        'Legacy',
        1,
      );
      expect(
        (await customStore.renameProject(legacy, 'Alpha_-Beta')).name,
        'Alpha_-Beta',
      );
    });

    test('lesson-name validation remains unchanged', () async {
      final CustomLesson created = await customStore.createLesson(
        'Alpha--Beta',
        'Valid',
      );
      expect(created.name, 'Alpha--Beta');
    });
  });

  group('UOW 1 shared project-name rules', () {
    for (final (int, String) prefix in <(int, String)>[(1, 'A'), (2, 'AA')]) {
      final int prefixLength = prefix.$1;
      final String prefixValue = prefix.$2;
      final int maximumLength = ProjectNameRules.maximumDescriptionLength(
        prefixLength,
      );

      test(
        'accepts ASCII descriptions up to $maximumLength characters for a $prefixLength-letter prefix',
        () {
          final String maximumName = 'A${'x' * (maximumLength - 2)}9';
          expect(maximumLength, 40);
          expect(
            ProjectNameRules.validateDescriptiveName(
              maximumName,
              prefixLength: prefixLength,
            ),
            maximumName,
          );
          expect(
            '$prefixValue $maximumName'.length,
            prefixLength == 1 ? 42 : 43,
          );
          expect(
            ProjectNameRules.validateDescriptiveName(
              'A B',
              prefixLength: prefixLength,
            ),
            'A B',
          );
          expect(
            ProjectNameRules.validateDescriptiveName(
              'a1B9',
              prefixLength: prefixLength,
            ),
            'a1B9',
          );
          expect(
            ProjectNameRules.validateDescriptiveName(
              'Z',
              prefixLength: prefixLength,
            ),
            'Z',
          );
        },
      );

      test(
        'rejects invalid ASCII shapes and descriptions exceeding $maximumLength characters',
        () {
          for (final String invalid in <String>[
            '',
            'A' * (maximumLength + 1),
            '_Name',
            '1Name',
            'Name_',
            'Two  Words',
            'Nämé',
          ]) {
            expect(
              () => ProjectNameRules.validateDescriptiveName(
                invalid,
                prefixLength: prefixLength,
              ),
              throwsA(isA<PidException>()),
              reason: 'Expected $invalid to be invalid for $prefixValue.',
            );
          }
        },
      );

      test(
        'NAME-53..56 permits Original regardless of ASCII capitalization for $prefixValue',
        () {
          for (final String name in <String>[
            'Original',
            'original',
            'ORIGINAL',
            'oRiGiNaL',
          ]) {
            expect(
              ProjectNameRules.validateDescriptiveName(
                name,
                prefixLength: prefixLength,
              ),
              name,
            );
          }
        },
      );

      test('NAME-57 permits Original2 as a description', () {
        expect(
          ProjectNameRules.validateDescriptiveName(
            'Original2',
            prefixLength: prefixLength,
          ),
          'Original2',
        );
      });
    }

    test(
      'NAME-59 compares full names using ASCII case-insensitive equality only',
      () {
        expect(
          ProjectNameRules.equalsIgnoringAsciiCase(
            'A Mixed Name',
            'a mIXED nAME',
          ),
          isTrue,
        );
        expect(
          ProjectNameRules.equalsIgnoringAsciiCase('A ÄName', 'a äname'),
          isFalse,
        );
      },
    );
  });

  group('NEW-PROGRAM-VARIANT-RED domain contract', () {
    bool accepts(String name, {int prefixLength = 1}) {
      try {
        ProjectNameRules.validateDescriptiveName(
          name,
          prefixLength: prefixLength,
        );
        return true;
      } on PidException {
        return false;
      }
    }

    test('accepts and rejects the approved ASCII character shapes', () {
      const List<String> validNames = <String>[
        'Hello',
        'abc123',
        'A1 B2',
        'Z',
        'A-B',
      ];
      const List<String> invalidNames = <String>[
        '',
        ' Name',
        '1Name',
        'A_B',
        'Hello!',
        'Nämé',
        'A  B',
      ];

      expect(
        <String, bool>{
          for (final String name in validNames) name: accepts(name),
        },
        <String, bool>{for (final String name in validNames) name: true},
      );
      expect(
        <String, bool>{
          for (final String name in invalidNames) name: accepts(name),
        },
        <String, bool>{for (final String name in invalidNames) name: false},
      );
    });

    test(
      'allows 40 user characters independently of a one- or two-letter prefix',
      () {
        final String fortyCharacters = 'a' * 40;
        final List<(int, int, bool, bool, int)> observed =
            <(int, int, bool, bool, int)>[];

        for (final int prefixLength in <int>[1, 2]) {
          final String prefix = 'A' * prefixLength;
          observed.add((
            prefixLength,
            ProjectNameRules.maximumDescriptionLength(prefixLength),
            accepts(fortyCharacters, prefixLength: prefixLength),
            !accepts('${fortyCharacters}a', prefixLength: prefixLength),
            '$prefix $fortyCharacters'.length,
          ));
        }

        expect(observed, <(int, int, bool, bool, int)>[
          (1, 40, true, true, 42),
          (2, 40, true, true, 43),
        ]);
      },
    );
  });

  test(
    'NEW-PROGRAM-VARIANT-RED allows Original as a user-provided name',
    () async {
      final String structuralOriginalName = bookOriginal.name;
      String? validatedName;
      try {
        validatedName = ProjectNameRules.validateDescriptiveName(
          'Original',
          prefixLength: 1,
        );
      } on PidException {
        // Capture the current reserved-name rejection as a RED observation.
      }

      Project? createdVariant;
      var creationRejected = false;
      try {
        createdVariant = await bookStore.createVariant(
          bookOriginal,
          'Original',
        );
      } on PidException {
        creationRejected = true;
      }

      final List<Project> discovered = await bookStore.discoverProjects(
        bookLesson,
      );
      final List<Project> structuralOriginals = discovered
          .where((Project project) => project.id == bookOriginal.id)
          .toList();

      expect(
        <String, Object?>{
          'validatedName': validatedName,
          'creationRejected': creationRejected,
          'createdName': createdVariant?.name,
          'createdSequence': createdVariant?.allocatedSequence,
          'structuralOriginalIntact':
              bookOriginal.name == structuralOriginalName &&
              bookOriginal.isOriginal &&
              structuralOriginals.length == 1 &&
              structuralOriginals.single.name == structuralOriginalName &&
              structuralOriginals.single.isOriginal,
        },
        <String, Object?>{
          'validatedName': 'Original',
          'creationRejected': false,
          'createdName': 'A Original',
          'createdSequence': 1,
          'structuralOriginalIntact': true,
        },
      );
    },
  );

  for (final String collectionName in <String>['ordinary', 'custom']) {
    group('UOW 2 $collectionName prefix project-name contract', () {
      late _ProjectCollection collection;

      setUp(() {
        collection = collections().singleWhere(
          (_ProjectCollection value) => value.name == collectionName,
        );
      });

      test(
        'NEW-PROGRAM-VARIANT-RED permits repeated and case-different names',
        () async {
          final Project first = await collection.create(
            collection.original,
            'Shared',
          );
          final Project second = await collection.create(
            collection.original,
            'Shared',
          );
          final Project third = await collection.create(
            collection.original,
            'sHaReD',
          );

          expect(
            <String>[first.name, second.name, third.name],
            <String>['A Shared', 'B Shared', 'C sHaReD'],
          );
          expect(
            <int?>[
              first.allocatedSequence,
              second.allocatedSequence,
              third.allocatedSequence,
            ],
            <int?>[1, 2, 3],
          );
        },
      );

      test(
        'NEW-PROGRAM-VARIANT-RED excludes generated prefixes from the limit',
        () async {
          final String fortyCharacters = 'a' * 40;
          final Project oneLetter = await collection.create(
            collection.original,
            fortyCharacters,
          );
          await collection.seed(
            collection.original,
            'prefix-z-limit',
            'Z Boundary',
            26,
            allocated: true,
          );
          final Project twoLetters = await collection.create(
            oneLetter,
            fortyCharacters,
          );

          expect(
            <(String, int)>[
              (oneLetter.name, oneLetter.name.length),
              (twoLetters.name, twoLetters.name.length),
            ],
            <(String, int)>[
              ('A $fortyCharacters', 42),
              ('AA $fortyCharacters', 43),
            ],
          );
        },
      );

      test(
        'NEW-PROGRAM-VARIANT-RED retains A-to-ZZ allocation and capacity',
        () async {
          final Project first = await collection.create(
            collection.original,
            'First',
          );
          final Project second = await collection.create(first, 'Second');
          final Project z = await collection.seed(
            collection.original,
            'prefix-z-capacity',
            'Z Zed',
            26,
            allocated: true,
          );
          final Project aa = await collection.create(z, 'AfterZ');
          await collection.seed(
            collection.original,
            'prefix-zy-capacity',
            'ZY Boundary',
            701,
            allocated: true,
          );
          final Project zz = await collection.create(aa, 'Last');

          var overflowRejected = false;
          try {
            await collection.create(zz, 'Overflow');
          } on PidException {
            overflowRejected = true;
          }

          expect(
            <(String, int?)>[
              (first.name, first.allocatedSequence),
              (second.name, second.allocatedSequence),
              (z.name, z.allocatedSequence),
              (aa.name, aa.allocatedSequence),
              (zz.name, zz.allocatedSequence),
            ],
            <(String, int?)>[
              ('A First', 1),
              ('B Second', 2),
              ('Z Zed', 26),
              ('AA AfterZ', 27),
              ('ZZ Last', 702),
            ],
          );
          expect(overflowRejected, isTrue);
        },
      );

      test(
        'NAME-60 permits ASCII-case full-name collisions without skipping',
        () async {
          final Project legacy = await collection.seed(
            collection.original,
            'legacy-first-prefix',
            'a CaseName',
            1,
          );

          final Project sameName = await collection.create(
            collection.original,
            'CaseName',
          );
          final Project otherLesson = await collection.create(
            collection.otherOriginal,
            'casename',
          );

          expect(legacy.name, 'a CaseName');
          expect(sameName.name, 'A CaseName');
          expect(sameName.allocatedSequence, 1);
          expect(otherLesson.name, 'A casename');
          expect(otherLesson.originLessonId, isNot(legacy.originLessonId));
        },
      );

      test(
        'automatically prefixes descriptive names and preserves case',
        () async {
          final List<Project> created = <Project>[];
          for (final String description in <String>[
            'a',
            'Z',
            'Name',
            'name2',
            'A B',
            'A1B9',
          ]) {
            created.add(
              await collection.create(collection.original, description),
            );
          }

          expect(created.map((Project project) => project.name), <String>[
            'A a',
            'B Z',
            'C Name',
            'D name2',
            'E A B',
            'F A1B9',
          ]);
        },
      );

      test('the user-provided name is limited to 40 characters', () async {
        final String maximumDescription = 'x' * 40;
        final Project maximum = await collection.create(
          collection.original,
          maximumDescription,
        );
        final Map<String, String> before = await snapshot(fixture.root);
        var overBoundaryRejected = false;
        try {
          await collection.create(collection.original, 'x' * 41);
        } on PidException {
          overBoundaryRejected = true;
        }
        final bool overBoundaryWasAtomic = sameSnapshot(
          await snapshot(fixture.root),
          before,
        );

        expect(
          <String, Object>{
            'name': maximum.name,
            'length': maximum.name.length,
            'overBoundaryRejected': overBoundaryRejected,
            'overBoundaryWasAtomic': overBoundaryWasAtomic,
          },
          <String, Object>{
            'name': 'A $maximumDescription',
            'length': 42,
            'overBoundaryRejected': true,
            'overBoundaryWasAtomic': true,
          },
        );
      });

      test('allows 40 user characters with a two-letter prefix', () async {
        await collection.seed(
          collection.original,
          'prefix-z-max-name',
          'Z Boundary',
          26,
          allocated: true,
        );
        final Map<String, String> before = await snapshot(fixture.root);
        await expectLater(
          collection.create(collection.original, 'x' * 41),
          throwsA(isA<PidException>()),
        );
        expect(sameSnapshot(await snapshot(fixture.root), before), isTrue);

        final Project maximum = await collection.create(
          collection.original,
          'x' * 40,
        );
        expect(maximum.name, 'AA ${'x' * 40}');
        expect(maximum.name.length, 43);
      });

      for (final String invalid in <String>[
        '',
        'a' * 41,
        '_Name',
        '1Name',
        'Two  Words',
        'Name_',
        ' Name',
        'Nämé',
      ]) {
        test(
          'rejects invalid new name ${jsonEncode(invalid)} atomically',
          () async {
            final List<Project> beforeProjects = await collection.discover();
            final Map<String, String> before = await snapshot(fixture.root);
            final String sourceBefore = await collection.original.sourceFile
                .readAsString();

            await expectLater(
              collection.create(collection.original, invalid),
              throwsA(isA<PidException>()),
            );

            expect(
              (await collection.discover())
                  .map((Project project) => (project.id, project.name))
                  .toList(),
              beforeProjects
                  .map((Project project) => (project.id, project.name))
                  .toList(),
            );
            expect(await snapshot(fixture.root), before);
            expect(
              await collection.original.sourceFile.readAsString(),
              sourceBefore,
            );
          },
        );
      }

      for (final String reserved in <String>[
        'Original',
        'original',
        'ORIGINAL',
      ]) {
        test('permits ${jsonEncode(reserved)} ignoring ASCII case', () async {
          final Project variant = await collection.create(
            collection.original,
            reserved,
          );
          expect(variant.name, 'A $reserved');
        });
      }

      test(
        'NAME-58 permits duplicate descriptions under distinct prefixes',
        () async {
          final Project first = await collection.create(
            collection.original,
            'SharedName',
          );
          final Project second = await collection.create(
            collection.original,
            'sHaReDnAmE',
          );

          expect(first.name, 'A SharedName');
          expect(second.name, 'B sHaReDnAmE');
          expect(first.directory.path, isNot(second.directory.path));
        },
      );

      test('allows the same name in another lesson', () async {
        final Project first = await collection.create(
          collection.original,
          'SharedName',
        );
        final Project second = await collection.create(
          collection.otherOriginal,
          'sharedname',
        );

        expect(first.name, 'A SharedName');
        expect(second.name, 'A sharedname');
      });

      test(
        'allocates Excel prefixes through all specified sequence transitions',
        () async {
          final List<String> assigned = <String>[];
          final Project first = await collection.create(
            collection.original,
            'alpha',
          );
          assigned.add(first.name);

          final Project z = await collection.seed(
            collection.original,
            'prefix-z-transition',
            'Z zulu',
            26,
            allocated: true,
          );
          assigned.add(z.name);
          final Project aa = await collection.create(z, 'afterZ');
          assigned.add(aa.name);
          final Project ab = await collection.create(aa, 'afterAA');
          assigned.add(ab.name);

          final Project ay = await collection.seed(
            collection.original,
            'prefix-ay-transition',
            'AY Boundary',
            51,
            allocated: true,
          );
          final Project az = await collection.create(ay, 'afterAZ');
          assigned.add(az.name);
          final Project ba = await collection.create(az, 'afterBA');
          assigned.add(ba.name);

          final Project zy = await collection.seed(
            collection.original,
            'prefix-zy-transition',
            'ZY Boundary',
            701,
            allocated: true,
          );
          final Project zz = await collection.create(zy, 'last');
          assigned.add(zz.name);

          final Map<String, String> atCapacity = await snapshot(fixture.root);
          var overflowRejected = false;
          try {
            await collection.create(zz, 'overflow');
          } on PidException {
            overflowRejected = true;
          }
          final bool overflowWasAtomic = sameSnapshot(
            await snapshot(fixture.root),
            atCapacity,
          );

          expect(
            <String, Object>{
              'assigned': assigned,
              'ZZ': zz.name,
              'overflowRejected': overflowRejected,
              'overflowWasAtomic': overflowWasAtomic,
            },
            <String, Object>{
              'assigned': <String>[
                'A alpha',
                'Z zulu',
                'AA afterZ',
                'AB afterAA',
                'AZ afterAZ',
                'BA afterBA',
                'ZZ last',
              ],
              'ZZ': 'ZZ last',
              'overflowRejected': true,
              'overflowWasAtomic': true,
            },
          );
        },
      );

      test('ORDER-01..04 Original first; projects descend across sequence boundaries', () async {
        final Project a = await collection.seed(
          collection.original,
          'sequence-a',
          'A_Zulu',
          1,
        );
        final Project z = await collection.seed(
          collection.original,
          'sequence-z',
          'Z_Alpha',
          26,
        );
        final Project aa = await collection.seed(
          collection.original,
          'sequence-aa',
          'AA_Middle',
          27,
        );
        final Project ab = await collection.seed(
          collection.original,
          'sequence-ab',
          'AB_Next',
          28,
        );
        final Project az = await collection.seed(
          collection.original,
          'sequence-az',
          'AZ_Next',
          52,
        );
        final Project ba = await collection.seed(
          collection.original,
          'sequence-ba',
          'BA_Next',
          53,
        );
        final Project zz = await collection.seed(
          collection.original,
          'sequence-zz',
          'ZZ_Last',
          702,
        );

        final List<Project> discovered = await collection.discover();

        expect(discovered.first.isOriginal, isTrue);
        expect(
          discovered.skip(1).map((Project project) => project.id),
          <String>[zz.id, ba.id, az.id, ab.id, aa.id, z.id, a.id],
        );
        expect(discovered[1].id, zz.id);
        expect(
          discovered.indexWhere((Project project) => project.id == aa.id),
          lessThan(
            discovered.indexWhere((Project project) => project.id == z.id),
          ),
        );
      });

      test(
        'PREFIX-01..08 uses the successor of the highest surviving prefix',
        () async {
          final Project first = await collection.create(
            collection.original,
            'First',
          );
          final Project second = await collection.create(
            collection.original,
            'Second',
          );
          final Project fourth = await collection.seed(
            collection.original,
            'prefix-fourth',
            'D Fourth',
            4,
            allocated: true,
          );
          final Project fifth = await collection.seed(
            collection.original,
            'prefix-fifth',
            'E Fifth',
            5,
            allocated: true,
          );
          final List<(String, String, String)> survivingIdentity =
              <(String, String, String)>[
                (first.id, first.name, first.directory.path),
                (second.id, second.name, second.directory.path),
                (fourth.id, fourth.name, fourth.directory.path),
                (fifth.id, fifth.name, fifth.directory.path),
              ];
          final Project sixth = await collection.create(
            collection.original,
            'Sixth',
          );
          await collection.delete(sixth);
          final Project reusedSixth = await collection.create(
            collection.original,
            'Sixth again',
          );

          expect(
            <String>[
              ...survivingIdentity.map((record) => record.$2),
              sixth.name,
              reusedSixth.name,
            ],
            <String>[
              'A First',
              'B Second',
              'D Fourth',
              'E Fifth',
              'F Sixth',
              'F Sixth again',
            ],
          );
          expect(await sixth.directory.exists(), isFalse);
          expect((await collection.discover()).first.isOriginal, isTrue);
          expect((await collection.discover())[1].name, 'F Sixth again');

          await collection.delete(reusedSixth);
          await collection.delete(fifth);
          await collection.delete(fourth);
          final Project third = await collection.create(
            collection.original,
            'Third',
          );
          final List<Project> after = await collection.discover();

          expect(third.name, 'C Third');
          expect(after.first.isOriginal, isTrue);
          expect(after.skip(1).map((Project project) => project.name), <String>[
            'C Third',
            'B Second',
            'A First',
          ]);
          for (final (String id, String name, String directoryPath)
              in survivingIdentity.take(2)) {
            final Project survivor = after.singleWhere(
              (Project project) => project.id == id,
            );
            expect(
              (survivor.id, survivor.name, survivor.directory.path),
              (id, name, directoryPath),
            );
          }
        },
      );

      test(
        'ORDER-05..06 deletion and restart retain descending list order',
        () async {
          final Project first = await collection.create(
            collection.original,
            'First',
          );
          final Project deleted = await collection.create(
            collection.original,
            'Deleted',
          );
          final Project latest = await collection.create(
            collection.original,
            'Latest',
          );
          await collection.delete(deleted);

          Future<List<Project>> reopenedDiscovery() async {
            if (collection.name == 'ordinary') {
              return ProjectStore(
                fixture.path,
                activityMonitor: _InactiveActivity(),
              ).discoverProjects(bookLesson);
            }
            return CustomLessonStore(fixture.path)
                .discoverProjects(customLesson);
          }

          final List<String> expected = <String>[
            collection.original.id,
            latest.id,
            first.id,
          ];
          expect(
            (await collection.discover()).map((Project project) => project.id),
            expected,
          );
          expect(
            (await reopenedDiscovery()).map((Project project) => project.id),
            expected,
          );
        },
      );

      test('persists sequence advancement across store recreation', () async {
        await collection.create(collection.original, 'First');
        final Project second;
        if (collection.name == 'ordinary') {
          final ProjectStore reopened = ProjectStore(
            fixture.path,
            activityMonitor: _InactiveActivity(),
          );
          final Project original = (await reopened.discoverProjects(bookLesson))
              .singleWhere((Project project) => project.isOriginal);
          second = await reopened.createVariant(original, 'Second');
        } else {
          final CustomLessonStore reopened = CustomLessonStore(fixture.path);
          final CustomLesson lesson = (await reopened.discoverLessons())
              .singleWhere((CustomLesson value) => value.id == customLesson.id);
          final Project original = lesson.projects.singleWhere(
            (Project project) => project.isOriginal,
          );
          second = await reopened.createVariant(original, 'Second');
        }
        expect(second.name, 'B Second');
      });

      test(
        'rolls back failed creation and retries with the same prefix',
        () async {
          await collection.original.sourceFile.writeAsString('original saved');
          final Project first = await collection.create(
            collection.original,
            'First',
          );
          await first.sourceFile.writeAsString('first saved');
          final Map<String, String> before = await snapshot(fixture.root);

          await expectLater(
            collection.create(
              first,
              'Retry',
              prepareProject: (Project staged) async {
                await staged.sourceFile.writeAsString('partial staged data');
                throw StateError('injected preparation failure');
              },
            ),
            throwsA(isA<PidException>()),
          );

          expect(await snapshot(fixture.root), before);
          expect(await first.sourceFile.readAsString(), 'first saved');
          expect(
            await collection.original.sourceFile.readAsString(),
            'original saved',
          );
          final Project retry = await collection.create(first, 'Retry');
          expect(retry.name, 'B Retry');
          expect(await retry.sourceFile.readAsString(), 'first saved');
          expect(await first.sourceFile.readAsString(), 'first saved');
        },
      );

      test('recovers an interrupted staging transaction without consuming its prefix', () async {
        const String projectId = 'interrupted-project';
        await seedPendingSequence(
          collection,
          sequence: 1,
          previousSequence: 0,
          projectId: projectId,
          projectName: 'A_Abandoned',
          transactionId: 'transaction-one',
        );
        final Directory staging = Directory(
          p.join(
            collection.sequenceDirectory.path,
            '.pid-tmp-project-$projectId',
          ),
        );
        await staging.create();
        await File(p.join(staging.path, 'partial.txt'))
            .writeAsString('interrupted data');
        await File(
          p.join(staging.path, '.pid-sequence-transaction-transaction-one'),
        ).writeAsString('transaction-one');

        final Project recovered = await collection.create(
          collection.original,
          'Recovered',
        );

        expect(recovered.name, 'A Recovered');
        expect(await staging.exists(), isFalse);
      });

      test(
        'recovers a published transaction before allocating the next prefix',
        () async {
          const String projectId = 'published-project';
          final Project published = await collection.seed(
            collection.original,
            projectId,
            'A_Published',
            1,
            allocated: true,
          );
          await seedPendingSequence(
            collection,
            sequence: 1,
            previousSequence: 0,
            projectId: projectId,
            projectName: 'A_Published',
            transactionId: 'transaction-two',
          );
          await File(
            p.join(
              published.directory.path,
              '.pid-sequence-transaction-transaction-two',
            ),
          ).writeAsString('transaction-two');

          final Project next = await collection.create(
            collection.original,
            'Next',
          );

          expect(published.name, 'A_Published');
          expect(next.name, 'B Next');
          expect(await published.directory.exists(), isTrue);
          expect(
            await File(
              p.join(
                published.directory.path,
                '.pid-sequence-transaction-transaction-two',
              ),
            ).exists(),
            isFalse,
          );
        },
      );

      test('allows a duplicate user name despite a legacy project', () async {
        final Project legacy = await collection.seed(
          collection.original,
          'legacy-prefix-like',
          'A_Occupied',
          1,
        );
        final Project firstAllocated = await collection.create(
          collection.original,
          'occupied',
        );
        final Project next = await collection.create(
          firstAllocated,
          'Different',
        );

        expect(firstAllocated.name, 'A occupied');
        expect(next.name, 'B Different');
        expect(await legacy.directory.exists(), isTrue);
      });

      test('copies files from Original and from an existing project', () async {
        await collection.original.sourceFile.writeAsString('original edit\n');
        final Project first = await collection.create(
          collection.original,
          'First',
        );
        await first.sourceFile.writeAsString('first-project edit\n');
        final Project second = await collection.create(first, 'Second');

        expect(first.name, 'A First');
        expect(second.name, 'B Second');
        expect(
          await collection.original.sourceFile.readAsString(),
          'original edit\n',
        );
        expect(await second.sourceFile.readAsString(), 'first-project edit\n');
        await second.sourceFile.writeAsString('second-project edit\n');
        expect(await first.sourceFile.readAsString(), 'first-project edit\n');
      });

      test(
        'RENAME-04 rejects case-insensitive collisions atomically',
        () async {
          final Project target = await collection.seed(
            collection.original,
            'legacy-target',
            'A_Before',
            1,
            allocated: true,
          );
          await collection.seed(
            collection.original,
            'legacy-collision',
            'a oCCupied',
            2,
          );
          final Map<String, String> before = await snapshot(fixture.root);

          await expectLater(
            collection.rename(target, 'oCCupied'),
            throwsA(isA<PidException>()),
          );

          expect(await snapshot(fixture.root), before);
          expect(
            (await collection.discover())
                .singleWhere((Project project) => project.id == target.id)
                .name,
            'A_Before',
          );
        },
      );

      test(
        'RENAME-06 preserves the prefix and requested capitalization',
        () async {
          final Project target = await collection.create(
            collection.original,
            'Before',
          );
          final Project renamed = await collection.rename(
            target,
            'MiXeD Name9',
          );

          expect(renamed.name, 'A MiXeD Name9');
          expect(
            (await collection.discover())
                .singleWhere((Project project) => project.id == target.id)
                .name,
            'A MiXeD Name9',
          );
        },
      );

      test(
        'RENAME-07 allows capitalization-only renames with the prefix intact',
        () async {
          final Project target = await collection.create(
            collection.original,
            'Before',
          );

          final Project renamed = await collection.rename(target, 'bEFORE');

          expect(renamed.id, target.id);
          expect(renamed.name, 'A bEFORE');
        },
      );

      test('RENAME-08 identical-name rename is a no-op', () async {
        final Project target = await collection.create(
          collection.original,
          'SameName',
        );
        final Map<String, String> before = await snapshot(fixture.root);

        final Project renamed = await collection.rename(target, 'SameName');

        expect(renamed.id, target.id);
        expect(renamed.name, target.name);
        expect(await snapshot(fixture.root), before);
      });

      test(
        'RENAME-02 preserves prefix, identity, directory, and source files',
        () async {
          final Project target = await collection.seed(
            collection.original,
            'prefix-e-target',
            'E_Mixed_Case_Test',
            5,
            allocated: true,
          );
          const String source = 'preserve these learner edits\n';
          await target.sourceFile.writeAsString(source);
          final String id = target.id;
          final String directory = target.directory.path;

          final Project renamed = await collection.rename(
            target,
            'Changed Description',
          );

          expect(renamed.name, 'E Changed Description');
          expect(renamed.id, id);
          expect(renamed.directory.path, directory);
          expect(await renamed.sourceFile.readAsString(), source);
        },
      );

      test(
        'RENAME-09 accepts 40 description characters with a two-letter prefix',
        () async {
          final Project target = await collection.seed(
            collection.original,
            'prefix-aa-target',
            'AA_Before',
            27,
            allocated: true,
          );
          final String description = 'A' * 40;

          final Project renamed = await collection.rename(target, description);

          expect(renamed.name, 'AA $description');
          expect(renamed.name.length, 43);
        },
      );

      test('RENAME-10 rejects 41 description characters atomically', () async {
        final Project target = await collection.seed(
          collection.original,
          'prefix-aa-overflow',
          'AA_Before',
          27,
          allocated: true,
        );
        final Map<String, String> before = await snapshot(fixture.root);

        await expectLater(
          collection.rename(target, 'A' * 41),
          throwsA(isA<PidException>()),
        );

        expect(await snapshot(fixture.root), before);
      });

      test('RENAME-11 does not rename Original', () async {
        final Map<String, String> before = await snapshot(fixture.root);

        await expectLater(
          collection.rename(collection.original, 'Changed'),
          throwsA(isA<PidException>()),
        );

        expect(await snapshot(fixture.root), before);
      });

      for (final String reserved in <String>[
        'Original',
        'original',
        'ORIGINAL',
      ]) {
        test('does not rename to reserved ${jsonEncode(reserved)}', () async {
          final Project target = await collection.create(
            collection.original,
            'Before',
          );
          final Map<String, String> before = await snapshot(fixture.root);

          await expectLater(
            collection.rename(target, reserved),
            throwsA(isA<PidException>()),
          );

          expect(await snapshot(fixture.root), before);
        });
      }

      for (final String invalid in <String>[
        '',
        'a' * 41,
        '_Name',
        '1Name',
        'Name_',
        ' Name',
        'Two  Words',
        'Nämé',
      ]) {
        test(
          'UOW 3 rejects invalid rename ${jsonEncode(invalid)} without file changes',
          () async {
            final Project target = await collection.create(
              collection.original,
              'Before',
            );
            final Map<String, String> before = await snapshot(fixture.root);

            await expectLater(
              collection.rename(target, invalid),
              throwsA(isA<PidException>()),
            );

            expect(await snapshot(fixture.root), before);
          },
        );
      }

      test('ORDER-07..08 preserves legacy names without inferring sequence identity', () async {
        final Project prefixLikeLegacy = await collection.seed(
          collection.original,
          'legacy-prefix-like',
          'AA_old_name',
          27,
        );
        final Project firstAllocated = await collection.create(
          collection.original,
          'First',
        );
        expect(firstAllocated.name, 'A First');
        final Project legacy = await collection.create(
          collection.original,
          'LegacyName',
        );
        final File manifest = collection.projectManifest(legacy);
        final Map<String, Object?> decoded =
            jsonDecode(await manifest.readAsString()) as Map<String, Object?>;
        decoded['name'] = 'Legacy Name';
        decoded.remove('allocatedSequence');
        await manifest.writeAsString(jsonEncode(decoded));

        expect(
          (await collection.discover())
              .singleWhere((Project project) => project.id == legacy.id)
              .name,
          'Legacy Name',
        );

        final Map<String, String> beforeDiscovery = await snapshot(
          fixture.root,
        );
        final List<Project> discovered = await collection.discover();
        expect(
          discovered
              .singleWhere(
                (Project project) => project.id == prefixLikeLegacy.id,
              )
              .name,
          'AA_old_name',
        );
        expect(await snapshot(fixture.root), beforeDiscovery);
      });
    });
  }

  test(
    'UOW 2 controller creation prefixes are identical on Windows and Linux',
    () async {
      final Map<String, (String?, String?, bool, bool)> observed =
          <String, (String?, String?, bool, bool)>{};
      int lessonIndex = 0;
      for (final ToolPlatform platform in ToolPlatform.values) {
        for (final bool custom in <bool>[false, true]) {
          lessonIndex++;
          final CustomLessonStore customLessons = CustomLessonStore(
            fixture.path,
          );
          final ProjectStore projects = ProjectStore(
            fixture.path,
            activityMonitor: _InactiveActivity(),
          );
          final PidController controller = PidController(
            lessons: LessonRepository(fixture.path),
            settings: _Settings(),
            projects: projects,
            customLessons: customLessons,
            vsCode: _PlatformVsCode(platform),
          )..busy = false;
          addTearDown(controller.dispose);

          final Project source;
          final String scenario =
              '${platform.name}_${custom ? 'custom' : 'book'}';
          if (custom) {
            final CustomLesson selectedLesson = await customLessons
                .createLesson('Controller $scenario', 'Original');
            controller
              ..tab = LessonTab.myLessons
              ..selectedCustomLesson = selectedLesson
              ..availableCustomLessons = <CustomLesson>[selectedLesson]
              ..selectedCustomProject = selectedLesson.projects.single
              ..availableCustomProjects = selectedLesson.projects;
            source = selectedLesson.projects.single;
          } else {
            final Lesson selectedLesson = await fixture.addLesson(
              'c02_p${lessonIndex.toString().padLeft(3, '0')}_a_$scenario',
            );
            final Project original = await projects.ensureDefinitiveSandbox(
              selectedLesson,
            );
            controller
              ..selectedLesson = selectedLesson
              ..availableLessons = <Lesson>[selectedLesson]
              ..selectedProject = original
              ..availableProjects = <Project>[original];
            source = original;
          }

          await controller.createVariant('Shared');
          final String? firstName = controller.activeSelectedProject?.name;
          final String? firstId = controller.activeSelectedProject?.id;
          await controller.createVariant('Shared');
          final String? secondName = controller.activeSelectedProject?.name;
          final String? secondId = controller.activeSelectedProject?.id;
          observed['$platform/custom=$custom'] = (
            firstName,
            secondName,
            controller.error != null,
            secondId != firstId,
          );
          expect(source.directory.existsSync(), isTrue);
        }
      }
      expect(observed.values.toSet().length, 1);
      expect(observed, <String, (String?, String?, bool, bool)>{
        'ToolPlatform.windows/custom=false': (
          'A Shared',
          'B Shared',
          false,
          true,
        ),
        'ToolPlatform.windows/custom=true': (
          'A Shared',
          'B Shared',
          false,
          true,
        ),
        'ToolPlatform.linux/custom=false': (
          'A Shared',
          'B Shared',
          false,
          true,
        ),
        'ToolPlatform.linux/custom=true': ('A Shared', 'B Shared', false, true),
      });
    },
  );

  test(
    'RENAME-03 and RENAME-05 controller outcomes retain the allocated prefix',
    () async {
      final Map<String, (String?, String?, String?, bool, bool, bool)>
      observed = <String, (String?, String?, String?, bool, bool, bool)>{};
      int lessonIndex = 0;
      for (final ToolPlatform platform in ToolPlatform.values) {
        for (final bool custom in <bool>[false, true]) {
          lessonIndex++;
          final CustomLessonStore customLessons = CustomLessonStore(
            fixture.path,
          );
          final ProjectStore projects = ProjectStore(
            fixture.path,
            activityMonitor: _InactiveActivity(),
          );
          final PidController controller = PidController(
            lessons: LessonRepository(fixture.path),
            settings: _Settings(),
            projects: projects,
            customLessons: customLessons,
            vsCode: _PlatformVsCode(platform),
          )..busy = false;
          addTearDown(controller.dispose);

          final Project source;
          final String scenario =
              '${platform.name}_${custom ? 'custom' : 'book'}';
          if (custom) {
            final CustomLesson selectedLesson = await customLessons
                .createLesson('Controller $scenario', 'Original');
            controller
              ..tab = LessonTab.myLessons
              ..selectedCustomLesson = selectedLesson
              ..availableCustomLessons = <CustomLesson>[selectedLesson]
              ..selectedCustomProject = selectedLesson.projects.single
              ..availableCustomProjects = selectedLesson.projects;
            source = selectedLesson.projects.single;
          } else {
            final Lesson selectedLesson = await fixture.addLesson(
              'c02_p${lessonIndex.toString().padLeft(3, '0')}_a_$scenario',
            );
            final Project original = await projects.ensureDefinitiveSandbox(
              selectedLesson,
            );
            controller
              ..selectedLesson = selectedLesson
              ..availableLessons = <Lesson>[selectedLesson]
              ..selectedProject = original
              ..availableProjects = <Project>[original];
            source = original;
          }

          await controller.createVariant('Shared');
          final String? firstName = controller.activeSelectedProject?.name;
          final String? firstId = controller.activeSelectedProject?.id;
          await controller.createVariant('Shared');
          final String? secondName = controller.activeSelectedProject?.name;
          final String? secondId = controller.activeSelectedProject?.id;
          final bool duplicateRejected = controller.error != null;
          await controller.renameVariant('Renamed');
          final String? renamedName = controller.activeSelectedProject?.name;
          final bool renameKeptSelection =
              controller.activeSelectedProject?.id == secondId;
          observed['$platform/custom=$custom'] = (
            firstName,
            secondName,
            renamedName,
            duplicateRejected,
            secondId != firstId,
            renameKeptSelection,
          );
          expect(source.directory.existsSync(), isTrue);
        }
      }
      expect(observed.values.toSet().length, 1);
      expect(observed, <String, (String?, String?, String?, bool, bool, bool)>{
        'ToolPlatform.windows/custom=false': (
          'A Shared',
          'B Shared',
          'B Renamed',
          false,
          true,
          true,
        ),
        'ToolPlatform.windows/custom=true': (
          'A Shared',
          'B Shared',
          'B Renamed',
          false,
          true,
          true,
        ),
        'ToolPlatform.linux/custom=false': (
          'A Shared',
          'B Shared',
          'B Renamed',
          false,
          true,
          true,
        ),
        'ToolPlatform.linux/custom=true': (
          'A Shared',
          'B Shared',
          'B Renamed',
          false,
          true,
          true,
        ),
      });
    },
  );

  test('pre-existing variant destination cannot be overwritten', () async {
    final Lesson lesson = await fixture.addLesson('c01_p003_a_collision');
    final List<String> ids = <String>['original-id', 'fixed-id'];
    final ProjectStore store = ProjectStore(
      fixture.path,
      activityMonitor: _InactiveActivity(),
      idFactory: () => ids.removeAt(0),
    );
    final Project original = await store.ensureDefinitiveSandbox(lesson);
    final Project existing = await store.createVariant(original, 'Existing');
    final Directory destination = Directory(
      p.join(store.variantsDirectory.path, lesson.id, 'fixed-id'),
    );
    final File marker = File(p.join(destination.path, 'keep.txt'));
    await marker.writeAsString('do not overwrite');

    final ProjectStore competingStore = ProjectStore(
      fixture.path,
      activityMonitor: _InactiveActivity(),
      idFactory: () => 'fixed-id',
    );
    await expectLater(
      competingStore.createVariant(original, 'ValidName'),
      throwsA(isA<PidException>()),
    );

    expect(await marker.readAsString(), 'do not overwrite');
    expect(
      (await store.discoverProjects(lesson))
          .map((Project project) => project.id),
      <String>[original.id, existing.id],
    );
  });

  test(
    'pre-existing custom-project destination cannot be overwritten',
    () async {
      final List<String> ids = <String>['lesson-id', 'original-id', 'fixed-id'];
      final CustomLessonStore store = CustomLessonStore(
        fixture.path,
        idFactory: () => ids.removeAt(0),
      );
      final CustomLesson lesson = await store.createLesson(
        'Destination collision',
        'Original',
      );
      final Project existing = await store.createVariant(
        lesson.projects.single,
        'Existing',
      );
      final File marker = File(p.join(existing.directory.path, 'keep.txt'));
      await marker.writeAsString('do not overwrite');

      final CustomLessonStore competingStore = CustomLessonStore(
        fixture.path,
        idFactory: () => 'fixed-id',
      );
      await expectLater(
        competingStore.createVariant(lesson.projects.single, 'ValidName'),
        throwsA(isA<PidException>()),
      );

      expect(await marker.readAsString(), 'do not overwrite');
      expect(
        (await store.discoverProjects(lesson))
            .map((Project project) => project.id),
        unorderedEquals(<String>[lesson.projects.single.id, existing.id]),
      );
    },
  );
}
