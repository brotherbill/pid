import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:pid/src/pid_init.dart';
import 'package:pid/src/settings_repository.dart';

class _PidInitFixture {
  _PidInitFixture(this.root, this.settingsFile);

  final Directory root;
  final File settingsFile;

  Directory get dev => Directory(p.join(root.path, 'dev'));

  static Future<_PidInitFixture> create() async {
    final Directory root = await Directory.systemTemp.createTemp(
      'pid-init-tests-',
    );
    await Directory(p.join(root.path, 'app')).create();
    await Directory(p.join(root.path, 'chapter')).create();
    await File(p.join(root.path, 'app', 'pubspec.yaml'))
        .writeAsString('name: pid\n');
    return _PidInitFixture(
      root,
      File(p.join(root.path, 'config', 'PiD', 'settings.json')),
    );
  }

  PidInitCommand command({
    Future<void> Function()? resetInvoker,
  }) => PidInitCommand(
    installationRoot: root,
    settingsFile: settingsFile,
    resetInvoker: resetInvoker,
  );

  Future<void> dispose() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  }

  Future<Map<String, _FileSnapshot>> snapshot() async {
    final Map<String, _FileSnapshot> result = <String, _FileSnapshot>{};
    await for (final FileSystemEntity entity in root.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is File) {
        final String relative = p.relative(entity.path, from: root.path);
        result[relative] = _FileSnapshot(
          bytes: await entity.readAsBytes(),
          modified: (await entity.stat()).modified,
        );
      }
    }
    return result;
  }
}

class _FileSnapshot {
  const _FileSnapshot({required this.bytes, required this.modified});

  final List<int> bytes;
  final DateTime modified;
}

Matcher _snapshotEquals(Map<String, _FileSnapshot> expected) {
  return predicate<Map<String, _FileSnapshot>>((Map<String, _FileSnapshot> actual) {
    if (actual.keys.length != expected.keys.length) {
      return false;
    }
    for (final MapEntry<String, _FileSnapshot> entry in expected.entries) {
      final _FileSnapshot? candidate = actual[entry.key];
      if (candidate == null ||
          candidate.modified != entry.value.modified ||
          !_sameBytes(candidate.bytes, entry.value.bytes)) {
        return false;
      }
    }
    return true;
  }, 'an unchanged filesystem snapshot');
}

bool _sameBytes(List<int> left, List<int> right) {
  if (left.length != right.length) {
    return false;
  }
  for (var index = 0; index < left.length; index++) {
    if (left[index] != right[index]) {
      return false;
    }
  }
  return true;
}

void main() {
  late _PidInitFixture fixture;

  setUp(() async {
    fixture = await _PidInitFixture.create();
  });

  tearDown(() async {
    await fixture.dispose();
  });

  test('INIT-01 empty installation creates only required infrastructure', () async {
    final PidInitResult result = await fixture.command().run();

    expect(await fixture.dev.exists(), isTrue);
    expect(await fixture.settingsFile.exists(), isTrue);
    expect(
      result.changes
          .map(
            (PidInitChange change) => (change.kind, change.path),
          )
          .toSet(),
      <(PidInitChangeKind, String)>{
        (PidInitChangeKind.add, fixture.dev.path),
        (
          PidInitChangeKind.add,
          fixture.settingsFile.parent.parent.path,
        ),
        (PidInitChangeKind.add, fixture.settingsFile.parent.path),
        (PidInitChangeKind.add, fixture.settingsFile.path),
      },
    );
    expect(
      await fixture.dev.list(followLinks: false).isEmpty,
      isTrue,
    );
  });

  test('INIT-02 initialization establishes Factory Fresh defaults', () async {
    await fixture.command().run();

    final Map<String, Object?> settings =
        jsonDecode(await fixture.settingsFile.readAsString())
            as Map<String, Object?>;
    expect(settings, FileSettingsRepository.factoryFreshDefaults);
    expect(settings['selectedChapter'], '01');
    expect(settings['pidTheme'], PidTheme.sun.name);
    expect(settings['showOriginalEditingReminder'], isTrue);
    expect(settings['customLessonSort'], 'name');
    expect(settings['customProjectSort'], 'name');
  });

  test('INIT-04 running twice is idempotent and preserves identities', () async {
    await fixture.dev.create();
    final Directory variant = Directory(
      p.join(fixture.dev.path, '.pid-variants', 'lesson-one', 'stable-id'),
    );
    await variant.create(recursive: true);
    final File manifest = File(p.join(variant.path, '.pid-project.json'));
    await manifest.writeAsString('stable project identity\n');
    await fixture.command().run();
    final Map<String, _FileSnapshot> initialized = await fixture.snapshot();
    final PidInitResult second = await fixture.command().run();

    expect(second.changes, isEmpty);
    expect(await fixture.snapshot(), _snapshotEquals(initialized));
    expect(await manifest.readAsString(), 'stable project identity\n');
  });

  test('INIT-07 preserves Program Variants byte-for-byte', () async {
    final Directory variant = Directory(
      p.join(fixture.dev.path, '.pid-variants', 'lesson-one', 'stable-id'),
    );
    await Directory(p.join(variant.path, 'src')).create(recursive: true);
    final Map<String, List<int>> expected = <String, List<int>>{
      p.join(variant.path, '.pid-project.json'):
          utf8.encode('{"id":"stable-id","kind":"saved"}\n'),
      p.join(variant.path, 'src', 'app.d'):
          <int>[0, 1, 2, 3, 254, 255],
    };
    for (final MapEntry<String, List<int>> entry in expected.entries) {
      await File(entry.key).writeAsBytes(entry.value);
    }

    await fixture.command().run();

    for (final MapEntry<String, List<int>> entry in expected.entries) {
      expect(await File(entry.key).readAsBytes(), entry.value);
    }
  });

  test('INIT-09 preserves valid nondefault preferences', () async {
    await fixture.settingsFile.parent.create(recursive: true);
    final String existing = jsonEncode(<String, Object?>{
      'selectedChapter': '19',
      'pidTheme': 'moon',
      'showOriginalEditingReminder': false,
      'customLessonSort': 'mostRecent',
      'customProjectSort': 'mostRecent',
    });
    await fixture.settingsFile.writeAsString(existing);

    final PidInitResult result = await fixture.command().run();

    expect(result.changes, isEmpty);
    expect(await fixture.settingsFile.readAsString(), existing);
  });

  test('INIT-11 preview reports without mutating or journaling', () async {
    final Map<String, _FileSnapshot> before = await fixture.snapshot();

    final PidInitResult result = await fixture.command().run(preview: true);

    expect(result.changes, isNotEmpty);
    expect(await fixture.snapshot(), _snapshotEquals(before));
    expect(await fixture.dev.exists(), isFalse);
    expect(await fixture.settingsFile.exists(), isFalse);
    expect(
      await fixture.root
          .list(recursive: true, followLinks: false)
          .where((FileSystemEntity entity) => p
              .basename(entity.path)
              .startsWith('.pid-'))
          .isEmpty,
      isTrue,
    );
  });

  test('INIT-12 preview classifies ordinary initialization changes', () async {
    final PidInitResult result = await fixture.command().run(preview: true);
    final String preview = result.renderPreview();

    expect(
      result.changes.map((PidInitChange change) => change.kind),
      everyElement(PidInitChangeKind.add),
    );
    expect(preview, startsWith('DELETE\nEDIT\nADD\n'));
    expect(preview, contains(fixture.dev.path));
    expect(preview, contains(fixture.settingsFile.path));
  });

  test('INIT-20 ordinary initialization requires no reset or confirmation',
      () async {
    var resetCalls = 0;
    final PidInitResult result = await fixture.command(
      resetInvoker: () async {
        resetCalls++;
      },
    ).run();

    expect(result.destructiveConfirmationRequired, isFalse);
    expect(result.resetInvoked, isFalse);
    expect(resetCalls, 0);
  });
}
