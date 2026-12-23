import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../data/models/download_task.dart';
import 'settings_storage.dart';

/// SQLite 数据库封装
///
/// 桌面端 (macOS/Windows/Linux) 使用 sqflite_common_ffi，
/// 移动端可自动切换至原生 sqflite 实现。
class AppDatabase {
  AppDatabase._();

  static const _dbName = 'downlo_pro.db';
  static const _dbVersion = 11;

  /// downloads 与 download_history 共用同一套列，历史表保存任务终态快照，
  /// 从主队列移除/清空任务时不会丢失历史。
  static const _downloadsColumns = [
    'id',
    'url',
    'title',
    'duration',
    'thumb_url',
    'format_id',
    'format_label',
    'available_formats',
    'postprocessing',
    'priority',
    'height',
    'ext',
    'download_subtitles',
    'subtitle_langs',
    'download_cover',
    'throttle_kbps',
    'connections',
    'destination_dir',
    'playlist_title',
    'file_size',
    'downloaded_bytes',
    'speed',
    'output_path',
    'status',
    'error_message',
    'retry_count',
    'source',
    'created_at',
    'started_at',
    'completed_at',
  ];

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

  static Future<void> _createDownloadsTable(Database db, String table) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $table (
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
  }

  static Future<void> _createHistoryTable(Database db) async {
    await _createDownloadsTable(db, 'download_history');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_history_time '
      'ON download_history(completed_at DESC, created_at DESC)',
    );
  }

  /// 数据库结构
  static Future<void> _onCreate(Database db, int version) async {
    // downloads 是当前队列/未完成任务；download_history 是终态历史快照。
    await _createDownloadsTable(db, 'downloads');
    await _createHistoryTable(db);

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
    if (oldVersion < 11) {
      await _createHistoryTable(db);
      final columns = _downloadsColumns.join(', ');
      await db.execute(
        'INSERT OR REPLACE INTO download_history ($columns) '
        'SELECT $columns FROM downloads WHERE status IN (?, ?, ?)',
        [
          DownloadStatus.completed.index,
          DownloadStatus.failed.index,
          DownloadStatus.cancelled.index,
        ],
      );
    }
  }

  /// 仅用于测试：在内存库中打开完整 schema，供 DAO 回归测试。
  @visibleForTesting
  static Future<Database> openForTest() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    _instance = await openDatabase(
      inMemoryDatabasePath,
      version: _dbVersion,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return _instance!;
  }

  /// 仅用于测试：关闭数据库
  static Future<void> closeForTest() async {
    await _instance?.close();
    _instance = null;
  }
}
