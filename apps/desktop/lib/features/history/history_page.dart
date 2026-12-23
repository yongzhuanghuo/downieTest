import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/downloads_dao.dart';
import '../../data/models/download_task.dart';

/// 历史记录 Provider
///
/// 从独立的 `download_history` 表读取完成/失败/取消/移除的任务快照。
final historyProvider =
    AsyncNotifierProvider<HistoryNotifier, List<DownloadTask>>(
        HistoryNotifier.new);

class HistoryNotifier extends AsyncNotifier<List<DownloadTask>> {
  final DownloadsDao _dao = DownloadsDao.instance;

  @override
  Future<List<DownloadTask>> build() async {
    return _dao.findHistory(limit: 500);
  }

  Future<void> refresh() async {
    state = const AsyncValue.loading();
    state = await AsyncValue.guard(() => _dao.findHistory(limit: 500));
  }

  /// 从历史中删除（不影响主队列里的任务）
  Future<void> delete(String id) async {
    await _dao.deleteHistoryById(id);
    await refresh();
  }

  /// 清空全部历史（不影响主队列和已下载文件）
  Future<void> clearAll() async {
    await _dao.clearHistory();
    await refresh();
  }
}
