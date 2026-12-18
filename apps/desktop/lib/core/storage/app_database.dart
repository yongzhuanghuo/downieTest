import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'settings_storage.dart';

/// SQLite 数据库封装
///
/// 桌面端 (macOS/Windows/Linux) 使用 sqflite_common_ffi，
/// 移动端可自动切换至原生 sqflite 实现。
class AppDatabase {
  AppDatabase._();

  static const _dbName = 'downlo_pro.db';
  static const _dbVersion = 10;

  static Database? _instance;

  /// 获取数据库单例（桌面端 FFI 初始化）
  static Future<Database> get instance async {
    if (_instance != null) return _instance!;

    // 桌面平台：初始化 FFI 工厂
    try {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    } catch (_) {
      // 非桌面平台忽略
    }

    // 使用可写的存储目录
    final dir = await SettingsStorage.getStorageDir();
    final dbPath = p.join(dir.path, _dbName);
    _instance = await openDatabase(
      dbPath,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
      onConfigure: (db) async {
        await db.execute('PRAGMA foreign_keys = ON');
      },
    );
    return _instance!;
  }

  /// 数据库结构
  static Future<void> _onCreate(Database db, int version) async {
    // 下载历史表（所有任务，含未完成）
    await db.execute('''
      CREATE TABLE IF NOT EXISTS downloads (
        id TEXT PRIMARY KEY,
        url TEXT NOT NULL,
        title TEXT,
        duration INTEGER DEFAULT 0,
        thumb_url TEXT,
        format_id TEXT NOT NULL,
        format_label TEXT,
        available_formats TEXT,
        postprocessing TEXT DEFAULT 'none',
        priority INTEGER DEFAULT 1,
        height INTEGER DEFAULT 0,
        ext TEXT,
        download_subtitles INTEGER DEFAULT 0,
        subtitle_langs TEXT DEFAULT '',
        download_cover INTEGER DEFAULT 0,
        throttle_kbps INTEGER DEFAULT 0,
        connections INTEGER DEFAULT 0,
        destination_dir TEXT,
        playlist_title TEXT,
        file_size INTEGER DEFAULT 0,
        downloaded_bytes INTEGER DEFAULT 0,
        speed INTEGER DEFAULT 0,
        output_path TEXT,
        status INTEGER NOT NULL DEFAULT 0,
        error_message TEXT,
        retry_count INTEGER DEFAULT 0,
        source TEXT,
        created_at INTEGER NOT NULL,
        started_at INTEGER,
        completed_at INTEGER
      )
    ''');

    // 设置项索引（按创建时间倒序查历史）
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_downloads_created ON downloads(created_at DESC)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_downloads_status ON downloads(status)',
    );
  }

  /// 幂等加列：数据库被手动改过或版本号未同步时不会因重复列启动失败。
  static Future<void> _addColumnIfMissing(
    Database db,
    String column,
    String definition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info(downloads)');
    final exists = columns.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE downloads ADD COLUMN $column $definition');
    }
  }

  static Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _addColumnIfMissing(db, 'postprocessing', "TEXT DEFAULT 'none'");
    }
    if (oldVersion < 3) {
      await _addColumnIfMissing(db, 'priority', 'INTEGER DEFAULT 1');
      await _addColumnIfMissing(db, 'download_subtitles', 'INTEGER DEFAULT 0');
      await _addColumnIfMissing(db, 'download_cover', 'INTEGER DEFAULT 0');
    }
    if (oldVersion < 4) {
      await _addColumnIfMissing(db, 'duration', 'INTEGER DEFAULT 0');
    }
    if (oldVersion < 5) {
      await _addColumnIfMissing(db, 'throttle_kbps', 'INTEGER DEFAULT 0');
    }
    if (oldVersion < 6) {
      await _addColumnIfMissing(db, 'connections', 'INTEGER DEFAULT 0');
    }
    if (oldVersion < 7) {
      await _addColumnIfMissing(db, 'destination_dir', 'TEXT');
    }
    if (oldVersion < 8) {
      await _addColumnIfMissing(db, 'playlist_title', 'TEXT');
    }
    if (oldVersion < 9) {
      await _addColumnIfMissing(db, 'available_formats', 'TEXT');
    }
    if (oldVersion < 10) {
      await _addColumnIfMissing(db, 'subtitle_langs', "TEXT DEFAULT ''");
    }
  }

  /// 仅用于测试：关闭数据库
  static Future<void> closeForTest() async {
    await _instance?.close();
    _instance = null;
  }
}
