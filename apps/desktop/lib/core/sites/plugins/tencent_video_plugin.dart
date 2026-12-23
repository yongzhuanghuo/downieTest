import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../data/models/video_info.dart';
import '../../engine/ytdlp_runner.dart';
import '../site_plugin.dart';

/// 腾讯视频插件。
///
/// yt-dlp 的 VQQ 提取器能拿到 HLS 播放列表和清晰度（最高 720P/会员档按
/// 账号权限），但有两个问题：
/// 1. 解析要依次请求多个页面/清单，实测 20~30 秒，超过通用 15 秒解析超时；
/// 2. 新版桌面页不再提供标题等元数据，yt-dlp 标题会退化成 vqq-video video #id。
///
/// 这里用 yt-dlp 负责取流，移动播放页补全标题/时长/封面。
class TencentVideoPlugin extends SitePlugin {
  @override
  String get id => 'TencentVideo';

  @override
  String get displayName => '腾讯视频';

  @override
  int get priority => 85;

  static const String _mobileUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 '
      'Mobile/15E148 Safari/604.1';

  @override
  bool matches(Uri uri, String rawInput) {
    final host = uri.host.toLowerCase();
    if (host != 'v.qq.com' && !host.endsWith('.v.qq.com')) return false;
    return parseIdentifiers(uri) != null;
  }

  /// 从腾讯视频 URL 提取 cid / vid。
  ///
  /// 支持：
  /// - `/x/cover/<cid>/<vid>.html`
  /// - `/x/page/<vid>.html`
  /// - 带 `vid` 查询参数的播放页（如 `m.v.qq.com/x/m/play?vid=...`）
  @visibleForTesting
  static ({String? cid, String vid})? parseIdentifiers(Uri uri) {
    final segments = uri.pathSegments
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    String? cid;
    String? vid;
    if (segments.length >= 4 &&
        segments[0] == 'x' &&
        (segments[1] == 'cover' || segments[1] == 'cover_seo')) {
      cid = segments[2];
      vid = segments[3];
    } else if (segments.length >= 3 &&
        segments[0] == 'x' &&
        segments[1] == 'page') {
      vid = segments[2];
    }
    vid ??= uri.queryParameters['vid'];
    cid ??= uri.queryParameters['cid'];
    if (vid != null && vid.toLowerCase().endsWith('.html')) {
      vid = vid.substring(0, vid.length - 5);
    }
    if (vid == null || vid.trim().isEmpty) return null;
    // 去掉空的 cid，避免拼出无意义的查询参数。
    final cleanCid = (cid == null || cid.trim().isEmpty) ? null : cid.trim();
    return (cid: cleanCid, vid: vid.trim());
  }

  /// yt-dlp 的 VQQ 提取器支持 `/x/cover/...` 和 `/x/page/<vid>.html`；
  /// 移动播放页不在支持范围，统一转成 `/x/page/<vid>.html`。
  static String ytDlpUrlFor(Uri uri, String vid) {
    final host = uri.host.toLowerCase();
    if (host == 'v.qq.com' &&
        (uri.path.startsWith('/x/cover/') || uri.path.startsWith('/x/page/'))) {
      return uri.toString();
    }
    return 'https://v.qq.com/x/page/$vid.html';
  }

  /// 从移动播放页 HTML 解析标题/时长/封面。
  ///
  /// 页面里的 `window.__PINIA__` 是带 `undefined` 的 JS 字面量，不能直接
  /// jsonDecode；这里只截取 `videoInfo` 附近窗口做字段提取。
  @visibleForTesting
  static ({String? title, int? duration, String? cover}) parseMobilePageHtml(
    String html,
  ) {
    var scope = html;
    final start = html.indexOf('"videoInfo":{');
    if (start >= 0) {
      final end = (start + 8000).clamp(0, html.length);
      scope = html.substring(start, end);
    }
    String? title;
    final titleMatch = RegExp(r'"title":"((?:\\.|[^"\\])*)"').firstMatch(scope);
    if (titleMatch != null) {
      final raw = titleMatch.group(1)!;
      try {
        final decoded = jsonDecode('"$raw"');
        if (decoded is String && decoded.trim().isNotEmpty) {
          title = decoded.trim();
        }
      } catch (_) {
        if (raw.trim().isNotEmpty) title = raw.trim();
      }
    }
    int? duration;
    final durMatch = RegExp(r'"duration":"?(\d+)').firstMatch(scope);
    if (durMatch != null) {
      final value = int.tryParse(durMatch.group(1)!);
      if (value != null && value > 0) duration = value;
    }
    String? cover;
    final coverMatch = RegExp(
      r'<meta[^>]+(?:itemprop="image"|property="og:image")[^>]+content="([^"]+)"',
      caseSensitive: false,
    ).firstMatch(html);
    if (coverMatch != null) {
      var raw = coverMatch.group(1)!.trim();
      if (raw.startsWith('//')) {
        raw = 'https:$raw';
      } else if (raw.startsWith('http://')) {
        raw = 'https://${raw.substring(7)}';
      }
      if (raw.startsWith('https://')) cover = raw;
    }
    if (title == null) {
      final pageTitle = RegExp(
        r'<title[^>]*>(.*?)</title>',
        caseSensitive: false,
        dotAll: true,
      ).firstMatch(html)?.group(1)?.trim();
      if (pageTitle != null && pageTitle.isNotEmpty) {
        final cleaned = pageTitle
            .replaceFirst(RegExp(r'^【腾讯视频】\s*'), '')
            .trim();
        if (cleaned.isNotEmpty && cleaned != '腾讯视频') title = cleaned;
      }
    }
    return (title: title, duration: duration, cover: cover);
  }

  Future<({String? title, int? duration, String? cover})?> _fetchMetadata({
    String? cid,
    required String vid,
  }) async {
    try {
      final query = <String, String>{
        if (cid != null && cid.isNotEmpty) 'cid': cid,
        'vid': vid,
        'mobile': '1',
      };
      final uri = Uri.https('m.v.qq.com', '/x/m/play', query);
      final resp = await http
          .get(
            uri,
            headers: const {
              'User-Agent': _mobileUa,
              'Referer': 'https://v.qq.com/',
              'Accept-Language': 'zh-CN,zh;q=0.9',
            },
          )
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return null;
      return parseMobilePageHtml(utf8.decode(resp.bodyBytes));
    } catch (e) {
      debugPrint('[腾讯视频] 获取移动页元数据失败: $e');
      return null;
    }
  }

  @override
  Future<VideoInfo> parse(String url) async {
    final uri = Uri.parse(url);
    final ids = parseIdentifiers(uri);
    if (ids == null) {
      throw const SitePluginException('无法识别腾讯视频链接', fallbackToYtDlp: true);
    }
    final target = ytDlpUrlFor(uri, ids.vid);
    final info = await YtDlpRunner.parse(target);
    if (info.formats.isEmpty) {
      throw const SitePluginException('腾讯视频没有可用格式', retryable: false);
    }
    final meta = await _fetchMetadata(cid: ids.cid, vid: ids.vid);
    return VideoInfo(
      url: url,
      title: (meta?.title?.trim().isNotEmpty ?? false)
          ? meta!.title!.trim()
          : info.title,
      duration: (meta?.duration ?? 0) > 0 ? meta!.duration! : info.duration,
      uploader: info.uploader,
      thumbnail: (meta?.cover?.isNotEmpty ?? false)
          ? meta!.cover!
          : info.thumbnail,
      extractor: id,
      videoId: ids.vid,
      formats: info.formats,
      subtitleLangs: info.subtitleLangs,
      playlistTitle: info.playlistTitle,
      rawJson: info.rawJson,
      loginRecommended: info.loginRecommended,
    );
  }

  @override
  Future<String> download(PluginDownloadRequest request) {
    return YtDlpRunner.download(
      url: request.task.url,
      formatId: request.task.formatId,
      outputPath: request.outputPath,
      onProgress: request.onProgress,
      shouldCancel: request.shouldCancel,
      audioOnly: request.task.audioOnly,
      downloadSubtitles: request.task.downloadSubtitles,
      subtitleLangs: request.task.subtitleLangs,
      downloadCover: request.task.downloadCover,
      throttleKbps: request.task.throttleKbps,
      connections: request.task.connections,
    );
  }
}
