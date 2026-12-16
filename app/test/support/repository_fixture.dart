import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:pid/src/models.dart';

class RepositoryFixture {
  RepositoryFixture._(this.root);

  final Directory root;

  String get path => root.path;

  static Future<RepositoryFixture> create() async {
    final Directory root = await Directory.systemTemp.createTemp('pid-tests-');
    await Directory(p.join(root.path, 'chapter')).create();
    await Directory(p.join(root.path, 'dev')).create();
    await Directory(p.join(root.path, 'app')).create();
    await File(p.join(root.path, 'app', 'pubspec.yaml'))
        .writeAsString('name: pid\n');
    return RepositoryFixture._(root);
  }

  Future<Lesson> addLesson(String id) async {
    final RegExpMatch match = RegExp(r'^c(\d{2})_p(\d+)_([A-Za-z])_(.+)$')
        .firstMatch(id)!;
    final Directory directory = await Directory(
      p.join(path, 'chapter', 'c${match.group(1)}', id),
    ).create(recursive: true);
    final Directory source = await Directory(p.join(directory.path, 'src'))
        .create(recursive: true);
    await File(
      p.join(source.path, 'app.d'),
    ).writeAsString('// Start of $id\n\nvoid main()\n{\n}\n\n// End of $id\n');
    return Lesson(
      id: id,
      chapter: match.group(1)!,
      page: int.parse(match.group(2)!),
      projectLetter: match.group(3)!.toLowerCase(),
      title: match.group(4)!,
      directory: directory,
    );
  }

  Future<void> dispose() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  }
}
