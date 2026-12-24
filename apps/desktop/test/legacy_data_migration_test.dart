import 'dart:convert';
import 'dart:io';

import 'package:downie_test/core/storage/legacy_data_migration.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<void> _writeFile(String path, String content) async {
  final file = File(path);
  await file.parent.create(recursive: true);
  await file.writeAsString(content);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempRoot;
  late Directory currentDir;
  late Directory legacyDir;

  setUp(() async {
    tempRoot = await Directory.systemTemp.createTemp('legacy_migration_test_');
    currentDir = Directory(p.join(tempRoot.path, 'Downie4'));
    legacyDir = Directory(p.join(tempRoot.path, 'Downie6'));
    await currentDir.create(recursive: true);
    await legacyDir.create(recursive: true);
  });

  tearDown(() async {
    if (await tempRoot.exists()) await tempRoot.delete(recursive: true);
  });

  test('discovers sibling legacy product directories', () async {
    final older = Directory(p.join(tempRoot.path, '4KDownle 6'));
    await older.create();
    final dirs = LegacyDataMigration.discoverLegacyDirectories(currentDir);
    expect(dirs.map((d) => p.basename(d.path)).toSet(), {'Downie6', '4KDownle 6'});
  });

  test('copies legacy files without clobbering new data or old history', () async {
    await _writeFile(p.join(legacyDir.path, 'hive', 'downlo_settings.hive'), 'old-settings');
    await _writeFile(p.join(legacyDir.path, 'hive', 'downlo_license.hive'), 'old-license');
    await _writeFile(p.join(legacyDir.path, 'cookies', 'bilibili.txt'), 'old-cookie');
    await _writeFile(p.join(legacyDir.path, 'cookies', 'youtube.txt'), 'youtube-cookie');
    await _writeFile(
      p.join(legacyDir.path, 'uge_state.json'),
      jsonEncode({
        'bookmarks': [
          {'name': 'b', 'url': 'https://example.com', 'pageTitle': 'Example'},
        ],
        'history': [
          {
            'url': 'https://old.example.com',
            'title': 'Old',
            'host': 'old.example.com',
            'lastAccess': 1,
          },
        ],
        'preferences': {'muted': true},
      }),
    );
    await _writeFile(p.join(legacyDir.path, 'bin', 'ffmpeg.exe'), 'huge-binary');
    await _writeFile(p.join(legacyDir.path, 'logs', 'app_old.log'), 'log');
    await _writeFile(p.join(legacyDir.path, 'downlo_pro.db'), 'sqlite');

    // 新版已建好的空设置文件应被旧设置替换；其他已有文件不覆盖。
    await _writeFile(p.join(currentDir.path, 'hive', 'downlo_settings.hive'), '');
    await _writeFile(p.join(currentDir.path, 'cookies', 'bilibili.txt'), 'new-cookie');
    await _writeFile(p.join(currentDir.path, 'hive', 'downlo_license.hive'), 'new-license');

    await LegacyDataMigration.migrateFiles(
      currentDir: currentDir,
      legacyDirs: [legacyDir],
    );

    expect(
      await File(p.join(currentDir.path, 'hive', 'downlo_settings.hive')).readAsString(),
      'old-settings',
    );
    expect(
      await File(p.join(currentDir.path, 'hive', 'downlo_license.hive')).readAsString(),
      'new-license',
    );
    expect(
      await File(p.join(currentDir.path, 'cookies', 'bilibili.txt')).readAsString(),
      'new-cookie',
    );
    expect(
      await File(p.join(currentDir.path, 'cookies', 'youtube.txt')).readAsString(),
      'youtube-cookie',
    );
    final uge = jsonDecode(
      await File(p.join(currentDir.path, 'uge_state.json')).readAsString(),
    ) as Map<String, dynamic>;
    expect(uge['history'], isEmpty);
    expect((uge['bookmarks'] as List).length, 1);
    expect((uge['preferences'] as Map)['muted'], true);
    expect(await Directory(p.join(currentDir.path, 'bin')).exists(), isFalse);
    expect(await Directory(p.join(currentDir.path, 'logs')).exists(), isFalse);
    expect(await File(p.join(currentDir.path, 'downlo_pro.db')).exists(), isFalse);
  });
}
