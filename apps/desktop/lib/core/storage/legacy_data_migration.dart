import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Windows 旧版本应用数据迁移。
///
/// path_provider_windows 用 VERSIONINFO 的 `CompanyName\ProductName` 作为应用
/// 数据目录。`Downie6` 改名 `Downie4` 后目录从
/// `%APPDATA%\com.downlo\Downie6` 变成 `...\com.downlo\Downie4`，旧设置和
/// Cookie 不会自动被读到。升级后首次启动只迁移设置/Cookie 等文件；
/// 旧下载数据库不迁移（旧历史清空，新历史从新库重新记录）。
class LegacyDataMigration {
  LegacyDataMigration._();

  static const markerName = 'legacy_data_migration_v1.done';

  /// 历史版本用过的 ProductName（新→旧）。
  static const _legacyProductNames = [
    'Downie6',
    '4KDownle 6',
    '4KDownle',
  ];

  /// 可重新生成或体积较大的目录，不迁移。
  static const _skipTopLevelDirs = {
    'bin',
    'logs',
    'WebView2',
    'extensions-cache',
  };

  /// 在 Hive / SQLite 初始化前调用：拷贝旧目录里新目录还没有的文件。
  static Future<void> runBeforeStorageInit() async {
    if (!Platform.isWindows) return;
    try {
      final current = await getApplicationSupportDirectory();
      final marker = File(p.join(current.path, markerName));
      if (await marker.exists()) return;
      final legacyDirs = discoverLegacyDirectories(current);
      if (legacyDirs.isNotEmpty) {
        await migrateFiles(currentDir: current, legacyDirs: legacyDirs);
      }
      await marker.writeAsString(DateTime.now().toIso8601String());
    } catch (e) {
      debugPrint('[数据迁移] 拷贝旧数据失败: $e');
    }
  }

  /// 找出当前数据目录旁边的旧版本数据目录。
  static List<Directory> discoverLegacyDirectories(Directory current) {
    final parentPath = p.dirname(current.path);
    final result = <Directory>[];
    final seen = <String>{p.canonicalize(current.path).toLowerCase()};
    void add(String path) {
      final key = p.canonicalize(path).toLowerCase();
      if (!seen.add(key)) return;
      final dir = Directory(path);
      if (dir.existsSync()) result.add(dir);
    }

    for (final name in _legacyProductNames) {
      add(p.join(parentPath, name));
    }
    // 更早版本没有 CompanyName 时目录直接落在 %APPDATA%\<ProductName>。
    final appData = Platform.environment['APPDATA'];
    if (appData != null && appData.isNotEmpty) {
      for (final name in _legacyProductNames) {
        add(p.join(appData, name));
      }
    }
    return result;
  }

  /// 递归拷贝旧目录文件到当前目录。
  ///
  /// - 不覆盖当前目录已有的非空文件（避免覆盖新版刚写入的数据）。
  /// - `downlo_settings.hive` 目标为 0 字节时用旧文件替换（新版首次启动会建空 box）。
  /// - 数据库文件、锁文件、日志和引擎二进制不拷贝；旧下载历史不迁移。
  /// - `uge_state.json` 只保留书签/偏好，地址栏历史清空。
  static Future<void> migrateFiles({
    required Directory currentDir,
    required List<Directory> legacyDirs,
  }) async {
    for (final legacy in legacyDirs) {
      await _copyTree(legacy, currentDir, topLevel: true);
    }
  }

  static Future<void> _copyTree(
    Directory source,
    Directory dest, {
    bool topLevel = false,
  }) async {
    if (!await source.exists()) return;
    await for (final entity in source.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.endsWith('.lock') || name == markerName) continue;
      if (name == 'downlo_pro.db' || name.startsWith('downlo_pro.db-')) {
        continue;
      }
      if (topLevel && _skipTopLevelDirs.contains(name)) continue;

      if (entity is Directory) {
        await _copyTree(
          entity,
          Directory(p.join(dest.path, name)),
        );
      } else if (entity is File) {
        try {
          final target = File(p.join(dest.path, name));
          if (!await target.exists()) {
            await target.parent.create(recursive: true);
            if (name == 'uge_state.json') {
              await _copyUgeStateWithoutHistory(entity, target);
            } else {
              await entity.copy(target.path);
            }
            debugPrint('[数据迁移] 拷贝 ${entity.path}');
          } else if (name == 'downlo_settings.hive' &&
              await target.length() == 0 &&
              await entity.length() > 0) {
            await entity.copy(target.path);
            debugPrint('[数据迁移] 替换空设置文件 ${target.path}');
          }
        } catch (e) {
          debugPrint('[数据迁移] 拷贝 ${entity.path} 失败: $e');
        }
      }
    }
  }

  static Future<void> _copyUgeStateWithoutHistory(
    File source,
    File target,
  ) async {
    final raw = jsonDecode(await source.readAsString());
    if (raw is! Map) return;
    final map = Map<String, dynamic>.from(raw)..['history'] = <dynamic>[];
    await target.writeAsString(jsonEncode(map));
  }
}
