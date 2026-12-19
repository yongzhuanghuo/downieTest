import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/downloads_dao.dart';
import '../../data/models/download_task.dart';

/// 历史记录 Provider
///
/// 从 SQLite 读取已完成的下载任务，带刷新方法。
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

  /// 从历史中删除
  Future<void> delete(String id) async {
    await _dao.deleteById(id);
    await refresh();
  }

  /// 清空全部历史
  Future<void> clearAll() async {
    final list = await _dao.findHistory();
    for (final t in list) {
      await _dao.deleteById(t.id);
    }
    await refresh();
  }
}
