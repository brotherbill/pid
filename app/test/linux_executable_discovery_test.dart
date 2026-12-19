import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:pid/src/models.dart';
import 'package:pid/src/vscode_integration.dart';

void main() {
  late Directory temporary;

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('pid-linux-discovery-');
  });

  tearDown(() async {
    if (await temporary.exists()) {
      await temporary.delete(recursive: true);
    }
  });

  test('searches PATH in order and returns an absolute executable', () async {
    final Directory first = await _directory(temporary, 'first');
    final Directory second = await _directory(temporary, 'second');
    await _executable(first, 'code');
    final File secondCode = await _executable(second, 'code');
    final LinuxExecutableLocator locator = LinuxExecutableLocator(
      environment: <String, String>{
        'PATH': <String>[first.path, second.path].join(':'),
      },
    );

    expect(await locator.locate('code'), p.join(first.path, 'code'));
    expect(await locator.locate('code'), isNot(secondCode.path));
  }, skip: !Platform.isLinux);

  test('discovers code, dmd, and gdb in paths containing spaces', () async {
    final Directory tools = await _directory(temporary, 'tools with spaces');
    for (final String command in <String>['code', 'dmd', 'gdb']) {
      await _executable(tools, command);
    }
    final LinuxExecutableLocator locator = LinuxExecutableLocator(
      environment: <String, String>{'PATH': tools.path},
    );

    expect(await locator.locate('code'), p.join(tools.path, 'code'));
    expect(await locator.locate('dmd'), p.join(tools.path, 'dmd'));
    expect(await locator.locate('gdb'), p.join(tools.path, 'gdb'));
  }, skip: !Platform.isLinux);

  test('accepts executable symlinks and rejects broken symlinks', () async {
    final Directory tools = await _directory(temporary, 'tools');
    final File target = await _executable(tools, 'real-code');
    await Link(p.join(tools.path, 'code')).create(target.path);
    await Link(p.join(tools.path, 'dmd')).create(p.join(tools.path, 'missing'));
    final LinuxExecutableLocator locator = LinuxExecutableLocator(
      environment: <String, String>{'PATH': tools.path},
    );

    expect(await locator.locate('code'), p.join(tools.path, 'code'));
    expect(await locator.locate('dmd'), isNull);
  }, skip: !Platform.isLinux);

  test('rejects missing, nonregular, and nonexecutable candidates', () async {
    final Directory tools = await _directory(temporary, 'tools');
    await Directory(p.join(tools.path, 'code')).create();
    await File(p.join(tools.path, 'dmd')).writeAsString('not executable\n');
    final LinuxExecutableLocator locator = LinuxExecutableLocator(
      environment: <String, String>{'PATH': tools.path},
    );

    expect(await locator.locate('code'), isNull);
    expect(await locator.locate('dmd'), isNull);
    expect(await locator.locate('gdb'), isNull);
  }, skip: !Platform.isLinux);

  test('handles empty, missing, relative, and invalid PATH entries', () async {
    final Directory valid = await _directory(temporary, 'valid');
    await _executable(valid, 'dmd');
    final LinuxExecutableLocator locator = LinuxExecutableLocator(
      environment: <String, String>{
        'PATH':
            ':relative:path::${p.join(temporary.path, 'missing')}::${valid.path}:',
      },
    );

    expect(await locator.locate('dmd'), p.join(valid.path, 'dmd'));
    expect(
      await LinuxExecutableLocator(environment: <String, String>{})
          .locate('code'),
      isNull,
    );
    expect(
      await LinuxExecutableLocator(environment: <String, String>{'PATH': ''})
          .locate('code'),
      isNull,
    );
  }, skip: !Platform.isLinux);

  test('does not substitute a different executable name', () async {
    final Directory tools = await _directory(temporary, 'tools');
    await _executable(tools, 'code-insiders');
    final LinuxExecutableLocator locator = LinuxExecutableLocator(
      environment: <String, String>{'PATH': tools.path},
    );

    expect(await locator.locate('code'), isNull);
  }, skip: !Platform.isLinux);

  test(
    'integration discovers GDB and reports a specific missing tool',
    () async {
      final Directory tools = await _directory(temporary, 'tools');
      final File code = await _executable(tools, 'code');
      final File dmd = await _executable(tools, 'dmd');
      final RecordingToolRunner runner = RecordingToolRunner();
      final VsCodeIntegration integration = VsCodeIntegration(
        locator: LinuxExecutableLocator(
          environment: <String, String>{'PATH': tools.path},
        ),
        runner: runner,
        platform: ToolPlatform.linux,
      );

      final ToolStatus missing = await integration.inspectTools();

      expect(missing.codePath, code.path);
      expect(missing.compilerPath, dmd.path);
      expect(missing.debuggerPath, isNull);
      expect(missing.isReady, isFalse);
      expect(missing.problemMessage, contains('GDB debugger command "gdb"'));
      expect(
        runner.invocations,
        everyElement(isNot(anyOf('where.exe', 'powershell.exe'))),
      );
    },
    skip: !Platform.isLinux,
  );

  test('integration is ready when Linux tools and extensions exist', () async {
    final Directory tools = await _directory(temporary, 'tools');
    for (final String command in <String>['code', 'dmd', 'gdb']) {
      await _executable(tools, command);
    }
    final RecordingToolRunner runner = RecordingToolRunner();
    final VsCodeIntegration integration = VsCodeIntegration(
      locator: LinuxExecutableLocator(
        environment: <String, String>{'PATH': tools.path},
      ),
      runner: runner,
      platform: ToolPlatform.linux,
    );

    final ToolStatus status = await integration.inspectTools();

    expect(status.isReady, isTrue);
    expect(status.debuggerPath, p.join(tools.path, 'gdb'));
    expect(status.problemMessage, isEmpty);
    expect(runner.invocations, <String>[p.join(tools.path, 'code')]);
  }, skip: !Platform.isLinux);
}

Future<Directory> _directory(Directory parent, String name) =>
    Directory(p.join(parent.path, name)).create();

Future<File> _executable(Directory directory, String name) async {
  final File file = File(p.join(directory.path, name));
  await file.writeAsString('#!/bin/sh\nexit 0\n');
  final ProcessResult result = await Process.run('chmod', <String>[
    '+x',
    file.path,
  ]);
  expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
  return file;
}

class RecordingToolRunner implements CommandRunner {
  final List<String> invocations = <String>[];

  @override
  Future<ProcessResult> run(
    String executable,
    List<String> arguments, {
    bool runInShell = false,
  }) async {
    invocations.add(executable);
    return ProcessResult(
      1,
      0,
      VsCodeIntegration.requiredExtensions.join('\n'),
      '',
    );
  }
}
