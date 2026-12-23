import 'package:sqflite/sqflite.dart';

import '../storage/app_database.dart';
import '../../data/models/download_task.dart';

/// 下载任务 DAO
///
/// 负责 CRUD：增删改查下载任务。数据库持久化后，应用重启
/// 可以恢复未完成的任务（断点续传）和展示历史记录。
class DownloadsDao {
  DownloadsDao._();
  static final instance = DownloadsDao._();

  Future<Database> get _db => AppDatabase.instance;

  // ==================== C / U ====================

  /// 插入或替换（主键冲突=覆盖）
  Future<void> upsert(DownloadTask task) async {
    final db = await _db;
    await db.insert(
      'downloads',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 批量 upsert
  Future<void> upsertAll(List<DownloadTask> tasks) async {
    final db = await _db;
    final batch = db.batch();
    for (final t in tasks) {
      batch.insert(
        'downloads',
        t.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// 仅更新状态/进度/错误等运行时字段（非空覆盖）
  Future<void> updateProgress(DownloadTask task) async {
    final db = await _db;
    await db.update(
      'downloads',
      {
        'status': task.status.index,
        'title': task.title,
        'duration': task.duration,
        'postprocessing': task.postprocessing.name,
        'priority': task.priority.index,
        'download_subtitles': task.downloadSubtitles ? 1 : 0,
        'subtitle_langs': task.subtitleLangs,
        'download_cover': task.downloadCover ? 1 : 0,
        'throttle_kbps': task.throttleKbps,
        'connections': task.connections,
        'format_id': task.formatId,
        'format_label': task.formatLabel,
        'height': task.height,
        'ext': task.ext,
        'file_size': task.fileSize,
        'downloaded_bytes': task.downloadedBytes,
        'speed': task.speed,
        'output_path': task.outputPath,
        'error_message': task.error,
        'retry_count': task.retryCount,
        'started_at': task.startedAt?.millisecondsSinceEpoch,
        'completed_at': task.completedAt?.millisecondsSinceEpoch,
      },
      where: 'id = ?',
      whereArgs: [task.id],
    );
  }

  /// 只更新可切换格式列表（避免每次进度回调都重新序列化）
  Future<void> updateFormats(DownloadTask task) async {
    final db = await _db;
    await db.update(
      'downloads',
      {'available_formats': task.availableFormatsJson},
      where: 'id = ?',
      whereArgs: [task.id],
    );
  }

  // ==================== R ====================

  /// 查询单个任务
  Future<DownloadTask?> findById(String id) async {
    final db = await _db;
    final rows = await db.query('downloads', where: 'id = ?', whereArgs: [id]);
    if (rows.isEmpty) return null;
    return DownloadTask.fromMap(rows.first);
  }

  /// 所有任务（按创建时间倒序，新→旧）
  Future<List<DownloadTask>> findAll({int? limit}) async {
    final db = await _db;
    final rows = await db.query(
      'downloads',
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(DownloadTask.fromMap).toList();
  }

  /// 未完成任务（pending/downloading/merging）——应用重启后可恢复
  Future<List<DownloadTask>> findRunning() async {
    final db = await _db;
    final rows = await db.query(
      'downloads',
      where: 'status IN (?, ?, ?)',
      whereArgs: [
        DownloadStatus.pending.index,
        DownloadStatus.downloading.index,
        DownloadStatus.merging.index,
      ],
      orderBy: 'created_at ASC',
    );
    return rows.map(DownloadTask.fromMap).toList();
  }

  /// 已完成任务（下载页"已结束"）
  Future<List<DownloadTask>> findFinished({int limit = 200}) async {
    final db = await _db;
    final rows = await db.query(
      'downloads',
      where: 'status IN (?, ?, ?)',
      whereArgs: [
        DownloadStatus.completed.index,
        DownloadStatus.failed.index,
        DownloadStatus.cancelled.index,
      ],
      orderBy: 'completed_at DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(DownloadTask.fromMap).toList();
  }

  /// 历史记录（完成 / 失败 / 取消 / 从队列移除的任务快照）。
  ///
  /// 读取独立的 `download_history` 表，主队列删除或清空任务不会影响历史。
  Future<List<DownloadTask>> findHistory({int limit = 500}) async {
    final db = await _db;
    final rows = await db.query(
      'download_history',
      orderBy: 'COALESCE(completed_at, created_at) DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(DownloadTask.fromMap).toList();
  }

  /// 记录/更新一条历史快照（同一任务 id 覆盖为最新终态）。
  Future<void> recordHistory(DownloadTask task) async {
    final db = await _db;
    await db.insert(
      'download_history',
      task.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 只更新已存在的历史记录；用户清空历史后，不再把仍留在队列里的
  /// 任务重新写回历史。
  Future<void> updateHistoryIfExists(DownloadTask task) async {
    final db = await _db;
    final values = Map<String, dynamic>.of(task.toMap())..remove('id');
    await db.update(
      'download_history',
      values,
      where: 'id = ?',
      whereArgs: [task.id],
    );
  }

  /// 删除一条历史记录（不影响主队列）。
  Future<void> deleteHistoryById(String id) async {
    final db = await _db;
    await db.delete(
      'download_history',
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 批量删除历史记录（不影响主队列）。
  Future<void> deleteHistoryByIds(Iterable<String> ids) async {
    final list = ids.where((id) => id.isNotEmpty).toList(growable: false);
    if (list.isEmpty) return;
    final db = await _db;
    final placeholders = List.filled(list.length, '?').join(',');
    await db.delete(
      'download_history',
      where: 'id IN ($placeholders)',
      whereArgs: list,
    );
  }

  /// 清空全部历史记录（不影响主队列和已下载文件）。
  Future<int> clearHistory() async {
    final db = await _db;
    return db.delete('download_history');
  }

  /// 指定状态计数
  Future<int> countByStatus(DownloadStatus status) async {
    final db = await _db;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM downloads WHERE status = ?',
      [status.index],
    );
    return (rows.first['c'] as int?) ?? 0;
  }

  // ==================== D ====================

  /// 删除单个任务
  Future<void> deleteById(String id) async {
    final db = await _db;
    await db.delete('downloads', where: 'id = ?', whereArgs: [id]);
  }

  /// 删除超过保留期的历史记录（不动文件，也不动主队列）。
  Future<int> deleteHistoryBefore(DateTime cutoff) async {
    final db = await _db;
    return db.delete(
      'download_history',
      where: 'COALESCE(completed_at, created_at) < ?',
      whereArgs: [cutoff.millisecondsSinceEpoch],
    );
  }

  /// 清空已结束任务（downloads 页工具栏按钮）
  Future<int> deleteFinished() async {
    final db = await _db;
    return db.delete(
      'downloads',
      where: 'status IN (?, ?, ?)',
      whereArgs: [
        DownloadStatus.completed.index,
        DownloadStatus.failed.index,
        DownloadStatus.cancelled.index,
      ],
    );
  }
}
