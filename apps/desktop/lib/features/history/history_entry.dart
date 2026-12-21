import 'dart:convert';

import '../../data/models/download_task.dart';

/// 历史记录窗口使用的轻量条目（只包含展示和操作需要的字段）。
///
/// 历史窗口运行在独立子引擎里，不直接访问 SQLite；由主引擎查库后
/// 转成该结构，通过 `downie6/window_bridge` 通道传过去。
class HistoryEntry {
  final String id;
  final String url;
  final String browserUrl;
  final String title;
  final String thumbnail;
  final String extractor;
  final String formatLabel;
  final String ext;
  final int height;
  final int fileSize;
  final String? outputPath;
  final DateTime createdAt;
  final DateTime? completedAt;

  const HistoryEntry({
    required this.id,
    required this.url,
    required this.browserUrl,
    required this.title,
    this.thumbnail = '',
    this.extractor = '',
    this.formatLabel = '',
    this.ext = '',
    this.height = 0,
    this.fileSize = 0,
    this.outputPath,
    required this.createdAt,
    this.completedAt,
  });

  String get displayTitle => title.trim().isEmpty ? '未命名视频' : title.trim();

  String get openUrl {
    final page = browserUrl.trim();
    if (page.isNotEmpty) return page;
    return url.trim();
  }

  String get host {
    final raw = openUrl.isNotEmpty ? openUrl : url;
    final parsed = Uri.tryParse(raw);
    if (parsed != null && parsed.host.isNotEmpty) return parsed.host;
    return extractor;
  }

  DateTime get time => completedAt ?? createdAt;

  factory HistoryEntry.fromTask(DownloadTask task) {
    return HistoryEntry(
      id: task.id,
      url: task.url,
      browserUrl: _browserUrlForTask(task),
      title: task.title,
      thumbnail: task.thumbnail,
      extractor: task.extractor,
      formatLabel: task.formatLabel,
      ext: task.ext,
      height: task.height,
      fileSize: task.fileSize,
      outputPath: task.outputPath,
      createdAt: task.createdAt,
      completedAt: task.completedAt,
    );
  }

  factory HistoryEntry.fromMap(Map<String, dynamic> map) {
    return HistoryEntry(
      id: map['id']?.toString() ?? '',
      url: map['url']?.toString() ?? '',
      browserUrl:
          map['browserUrl']?.toString() ??
          map['pageUrl']?.toString() ??
          map['url']?.toString() ??
          '',
      title: map['title']?.toString() ?? '',
      thumbnail: map['thumbnail']?.toString() ?? '',
      extractor: map['extractor']?.toString() ?? '',
      formatLabel: map['formatLabel']?.toString() ?? '',
      ext: map['ext']?.toString() ?? '',
      height: (map['height'] as num?)?.toInt() ?? 0,
      fileSize: (map['fileSize'] as num?)?.toInt() ?? 0,
      outputPath: map['outputPath']?.toString(),
      createdAt: DateTime.fromMillisecondsSinceEpoch(
        (map['createdAt'] as num?)?.toInt() ?? 0,
      ),
      completedAt: map['completedAt'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(
              (map['completedAt'] as num).toInt(),
            ),
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'url': url,
    'browserUrl': browserUrl,
    'title': title,
    'thumbnail': thumbnail,
    'extractor': extractor,
    'formatLabel': formatLabel,
    'ext': ext,
    'height': height,
    'fileSize': fileSize,
    'outputPath': outputPath,
    'createdAt': createdAt.millisecondsSinceEpoch,
    'completedAt': completedAt?.millisecondsSinceEpoch,
  };

  static String _browserUrlForTask(DownloadTask task) {
    final raw = task.formatId.trim();
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final candidate = (decoded['referer'] ?? decoded['pageUrl'] ?? '')
              .toString()
              .trim();
          if (candidate.startsWith('http://') ||
              candidate.startsWith('https://')) {
            return candidate;
          }
        }
      } catch (_) {}
    }
    return task.url;
  }
}

/// 打开文件位置 / 打开浏览器等操作的结果（由主引擎返回）。
class HistoryActionResult {
  final bool ok;
  final bool notFound;
  final String? message;
  final String? path;

  const HistoryActionResult({
    required this.ok,
    this.notFound = false,
    this.message,
    this.path,
  });

  factory HistoryActionResult.fromMap(Map<String, dynamic> map) {
    return HistoryActionResult(
      ok: map['ok'] == true,
      notFound: map['notFound'] == true,
      message: map['message']?.toString(),
      path: map['path']?.toString(),
    );
  }
}
