import 'package:downie_test/core/storage/app_database.dart';
import 'package:downie_test/core/storage/downloads_dao.dart';
import 'package:downie_test/data/models/download_task.dart';
import 'package:flutter_test/flutter_test.dart';

DownloadTask _task(
  String id,
  DownloadStatus status, {
  String title = '视频',
  String? error,
  String? outputPath,
  DateTime? createdAt,
  DateTime? completedAt,
}) {
  final at = DateTime(2026, 12, 23, 10);
  return DownloadTask(
    id: id,
    url: 'https://example.com/$id',
    title: title,
    thumbnail: '',
    extractor: 'Example',
    formatId: 'hd',
    formatLabel: '720P MP4',
    height: 720,
    ext: 'mp4',
    audioOnly: false,
    status: status,
    error: error,
    outputPath: outputPath,
    fileSize: status == DownloadStatus.completed ? 1024 : 0,
    createdAt: createdAt ?? at,
    completedAt: completedAt ?? (status == DownloadStatus.pending ? null : at),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await AppDatabase.openForTest();
  });

  tearDown(() async {
    await AppDatabase.closeForTest();
  });

  test('history is isolated from queue deletion and keeps all terminal states',
      () async {
    final dao = DownloadsDao.instance;
    final done = _task(
      'done',
      DownloadStatus.completed,
      title: '完成视频',
      outputPath: '/tmp/done.mp4',
    );
    final failed = _task(
      'failed',
      DownloadStatus.failed,
      title: '失败视频',
      error: 'HTTP Error 403',
    );
    final cancelled = _task(
      'cancelled',
      DownloadStatus.cancelled,
      title: '取消视频',
      error: '已从队列移除',
    );
    final pending = _task('pending', DownloadStatus.pending, title: '等待中');

    for (final task in [done, failed, cancelled, pending]) {
      await dao.upsert(task);
    }
    for (final task in [done, failed, cancelled]) {
      await dao.recordHistory(task);
    }

    // 主窗口移除/清空队列记录不影响历史。
    await dao.deleteById(done.id);
    await dao.deleteFinished();

    final history = await dao.findHistory();
    expect(history.map((t) => t.id).toSet(), {'done', 'failed', 'cancelled'});
    final restoredFailed = history.firstWhere((t) => t.id == 'failed');
    expect(restoredFailed.status, DownloadStatus.failed);
    expect(restoredFailed.error, 'HTTP Error 403');
    final restoredCancelled = history.firstWhere((t) => t.id == 'cancelled');
    expect(restoredCancelled.status, DownloadStatus.cancelled);
    expect(restoredCancelled.error, '已从队列移除');
  });

  test('deleting/clearing history does not touch the active queue', () async {
    final dao = DownloadsDao.instance;
    final done = _task(
      'done',
      DownloadStatus.completed,
      outputPath: '/tmp/done.mp4',
    );
    final failed = _task('failed', DownloadStatus.failed, error: 'boom');
    await dao.upsert(done);
    await dao.upsert(failed);
    await dao.recordHistory(done);
    await dao.recordHistory(failed);

    await dao.deleteHistoryById(done.id);
    expect((await dao.findHistory()).map((t) => t.id), ['failed']);
    expect(await dao.findById(done.id), isNotNull);

    await dao.clearHistory();
    expect(await dao.findHistory(), isEmpty);
    expect(await dao.findById(done.id), isNotNull);
    expect(await dao.findById(failed.id), isNotNull);
  });

  test('updateHistoryIfExists does not resurrect a cleared history entry',
      () async {
    final dao = DownloadsDao.instance;
    final done = _task('done', DownloadStatus.completed);
    await dao.upsert(done);
    await dao.recordHistory(done);
    await dao.clearHistory();

    await dao.updateHistoryIfExists(done.copyWith(title: '改名后'));
    expect(await dao.findHistory(), isEmpty);

    await dao.recordHistory(done.copyWith(title: '重新完成'));
    expect((await dao.findHistory()).single.title, '重新完成');
  });

  test('history retention cleanup only removes old history rows', () async {
    final dao = DownloadsDao.instance;
    final old = _task(
      'old',
      DownloadStatus.completed,
      createdAt: DateTime(2020, 1, 1),
      completedAt: DateTime(2020, 1, 1),
    );
    final recent = _task('recent', DownloadStatus.failed);
    await dao.upsert(old);
    await dao.upsert(recent);
    await dao.recordHistory(old);
    await dao.recordHistory(recent);

    final removed = await dao.deleteHistoryBefore(DateTime(2021, 1, 1));
    expect(removed, 1);
    expect((await dao.findHistory()).map((t) => t.id), ['recent']);
    expect(await dao.findById(old.id), isNotNull);
  });
}
