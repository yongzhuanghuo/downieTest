import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../../../data/models/format_option.dart';
import '../../../data/models/video_info.dart';
import '../../platform/system_proxy.dart';
import '../../storage/settings_storage.dart';
import '../../storage/site_cookies.dart';
import '../site_plugin.dart';
import 'generic_web_plugin.dart';

/// freedrama.ai 短剧站插件。
///
/// 页面 HTML 里只有 `share/clip.mp4` 预告片（约 5 秒），正片由播放器调
/// `/api/episode/<episodeId>/playback` 拿签名后的 CDN HLS 地址。直接交给
/// GenericHtmlExtractor / yt-dlp 会下到 5 秒预告片，所以这里走站点公开 API：
/// 页面 HTML 取 series UUID → /api/series 找集 → /api/episode/.../playback 取
/// rendition（540×960 / 1080×1920，CDN 清单带 BYTERANGE）。
class FreedramaPlugin extends SitePlugin {
  @override
  String get id => 'Freedrama';

  @override
  String get displayName => 'Freedrama';

  @override
  int get priority => 50;

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  static const String _origin = 'https://freedrama.ai';

  @override
  bool matches(Uri uri, String rawInput) {
    final host = uri.host.toLowerCase();
    if (host != 'freedrama.ai' && host != 'www.freedrama.ai') return false;
    return ordinalFromUri(uri) != null;
  }

  /// `/<locale>/show/<slug>-<seriesPrefix>/<ordinal>` 里的集数。
  static int? ordinalFromUri(Uri uri) {
    final segments =
        uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
    if (segments.length < 3) return null;
    final showIndex = segments.indexOf('show');
    if (showIndex < 0 || showIndex != segments.length - 3) return null;
    final ordinal = int.tryParse(segments.last);
    if (ordinal == null || ordinal <= 0) return null;
    return ordinal;
  }

  /// URL 里的 series UUID 前 8 位（slug 末尾），用于在页面 HTML 里定位完整 UUID。
  static String? seriesPrefixFromUri(Uri uri) {
    final segments =
        uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
    if (segments.length < 2) return null;
    final slug = segments[segments.length - 2];
    final match = RegExp(r'-([0-9a-fA-F]{8})$').firstMatch(slug);
    return match?.group(1)?.toLowerCase();
  }

  /// 从页面 HTML 里找完整 series UUID：优先匹配 slug 里的 8 位前缀。
  static String? seriesUuidFromHtml(String html, String? prefix) {
    final matches = RegExp(
      r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
      r'[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
    ).allMatches(html).map((m) => m.group(0)!.toLowerCase());
    final all = matches.toSet().toList(growable: false);
    if (all.isEmpty) return null;
    if (prefix != null) {
      for (final uuid in all) {
        if (uuid.startsWith(prefix)) return uuid;
      }
    }
    return all.first;
  }

  /// 页面路径里的语言前缀（`/zh-cn/...` → `zh-CN`）。
  static String localeFromUri(Uri uri) {
    final segments =
        uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
    if (segments.isNotEmpty) {
      final first = segments.first.toLowerCase();
      if (RegExp(r'^[a-z]{2}(-[a-z]{2})?$').hasMatch(first)) {
        final parts = first.split('-');
        return parts.length == 2
            ? '${parts[0]}-${parts[1].toUpperCase()}'
            : parts[0];
      }
    }
    return 'zh-CN';
  }

  /// playback 接口的 renditions → 可选的清晰度（按短边降序）。
  static List<FormatOption> formatsFromPlayback(
    Map<String, dynamic> playback, {
    required String pageUrl,
    required String cookie,
    required String lang,
  }) {
    final episodeId = playback['episodeId']?.toString() ?? '';
    final raw = playback['renditions'];
    if (raw is! List) return const [];
    final entries = <_Rendition>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final url = map['url']?.toString() ?? '';
      if (url.isEmpty) continue;
      final width = (map['width'] as num?)?.toInt() ?? 0;
      final height = (map['height'] as num?)?.toInt() ?? 0;
      int shortSide = height;
      if (width > 0 && height > 0) shortSide = math.min(width, height);
      if (shortSide <= 0) shortSide = (map['height'] as num?)?.toInt() ?? 0;
      entries.add(_Rendition(
        url: url,
        width: width,
        height: height,
        shortSide: shortSide,
        bandwidth: (map['bandwidth'] as num?)?.toInt() ?? 0,
        expiresAt: (map['expiresAt'] as num?)?.toInt() ?? 0,
      ));
    }
    entries.sort((a, b) => b.shortSide.compareTo(a.shortSide));

    return [
      for (final r in entries)
        FormatOption(
          formatId: jsonEncode({
            'kind': 'hls',
            'url': r.url,
            'referer': pageUrl,
            'cookie': cookie,
            'userAgent': _ua,
            'episodeId': episodeId,
            'lang': lang,
            'height': r.shortSide,
            'expiresAt': r.expiresAt,
            'width': r.width,
            'pixelHeight': r.height,
          }),
          label: r.shortSide > 0
              ? '${r.shortSide}p · ${r.width}×${r.height}'
              : 'HLS',
          height: r.shortSide,
          ext: 'mp4',
          vbr: r.bandwidth > 0 ? (r.bandwidth / 1000).round() : null,
        ),
    ];
  }

  @override
  Future<VideoInfo> parse(String url) async {
    final uri = Uri.parse(url);
    final ordinal = ordinalFromUri(uri);
    final prefix = seriesPrefixFromUri(uri);
    if (ordinal == null) {
      throw const SitePluginException(
        '不是 freedrama 剧集链接',
        fallbackToYtDlp: true,
      );
    }
    final locale = localeFromUri(uri);
    final cookie = await SiteCookies.loadCookieHeaderForUrl(url);
    final client = await _makeClient();
    try {
      final page = await _get(client, url, cookie);
      final uuid = seriesUuidFromHtml(page, prefix);
      if (uuid == null) {
        throw const SitePluginException(
          '没找到剧集 ID，可能页面结构已变化',
          fallbackToYtDlp: false,
        );
      }

      final seriesResp =
          await _get(client, '$_origin/api/series/$uuid?lang=$locale', cookie);
      final seriesJson = _decode(seriesResp);
      final series = seriesJson['series'];
      final episodes = seriesJson['episodes'];
      if (series is! Map || episodes is! List) {
        throw const SitePluginException(
          'Freedrama 接口返回异常',
          fallbackToYtDlp: false,
        );
      }
      Map<String, dynamic>? episode;
      for (final item in episodes) {
        if (item is Map && (item['ordinal'] as num?)?.toInt() == ordinal) {
          episode = Map<String, dynamic>.from(item);
          break;
        }
      }
      if (episode == null) {
        throw SitePluginException(
          'Freedrama 没有第 $ordinal 集',
          fallbackToYtDlp: false,
        );
      }
      // lock=free 是免费集；lock=none 在站点前端被当作 VIP（需要登录 +
      // 金币/会员解锁），但已购买的账号仍然能拿到 playback，所以不在这里
      // 提前拦截，交给 playback 接口按账号权限判断。
      final episodeId = episode['id']?.toString() ?? '';
      if (episodeId.isEmpty) {
        throw const SitePluginException(
          'Freedrama 剧集 ID 为空',
          fallbackToYtDlp: false,
        );
      }

      final playbackResp = await _get(
        client,
        '$_origin/api/episode/$episodeId/playback'
        '?lang=$locale&subtitles=off',
        cookie,
      );
      final playback = _decode(playbackResp);
      final formats = formatsFromPlayback(
        playback,
        pageUrl: url,
        cookie: cookie,
        lang: locale,
      );
      if (formats.isEmpty) {
        throw const SitePluginException(
          'Freedrama 没有可用清晰度',
          fallbackToYtDlp: false,
        );
      }

      final seriesTitle = series['title']?.toString().trim() ?? '';
      final still = episode['still']?.toString() ??
          series['poster']?.toString() ??
          '';
      final duration =
          (playback['durationS'] as num?)?.toInt() ??
          (episode['durationS'] as num?)?.toInt() ??
          0;
      return VideoInfo(
        url: url,
        title: seriesTitle.isEmpty
            ? 'Freedrama 第 $ordinal 集'
            : '$seriesTitle 第 $ordinal 集',
        duration: duration,
        uploader: 'freedrama.ai',
        thumbnail: still,
        extractor: id,
        videoId: episodeId,
        formats: formats,
      );
    } on SitePluginException {
      rethrow;
    } on SocketException catch (e) {
      throw SitePluginException('Freedrama 网络错误：$e', fallbackToYtDlp: false);
    } on http.ClientException catch (e) {
      throw SitePluginException('Freedrama 网络错误：$e', fallbackToYtDlp: false);
    } catch (e) {
      debugPrint('[Freedrama] 解析失败: $e');
      throw SitePluginException('Freedrama 解析失败', fallbackToYtDlp: false);
    } finally {
      client.close();
    }
  }

  @override
  Future<String> download(PluginDownloadRequest request) async {
    Map<String, dynamic> spec;
    try {
      spec = jsonDecode(request.task.formatId) as Map<String, dynamic>;
    } catch (_) {
      spec = <String, dynamic>{};
    }
    var url = spec['url']?.toString() ?? '';
    if (url.isEmpty) {
      throw const SitePluginException(
        'Freedrama 下载地址为空',
        fallbackToYtDlp: false,
      );
    }

    // 签名 URL 约 8 小时过期；队列里放久了、或重试时先换一个新地址。
    final expiresAt = (spec['expiresAt'] as num?)?.toInt() ?? 0;
    final expiresSoon = expiresAt > 0 &&
        expiresAt * 1000 - DateTime.now().millisecondsSinceEpoch <
            const Duration(minutes: 10).inMilliseconds;
    final episodeId = spec['episodeId']?.toString() ?? '';
    final height = (spec['height'] as num?)?.toInt() ?? 0;
    final lang = spec['lang']?.toString() ?? 'zh-CN';
    final cookie = spec['cookie']?.toString() ?? '';
    if (episodeId.isNotEmpty && expiresSoon) {
      try {
        final fresh = await _refreshRendition(episodeId, lang, height, cookie);
        if (fresh != null) {
          url = fresh.url;
          spec['url'] = fresh.url;
          spec['expiresAt'] = fresh.expiresAt;
        }
      } catch (e) {
        debugPrint('[Freedrama] 刷新签名地址失败: $e');
      }
    }

    final task = request.task.copyWith(formatId: jsonEncode(spec));
    return GenericWebPlugin().download(PluginDownloadRequest(
      task: task,
      outputPath: request.outputPath,
      onProgress: request.onProgress,
      shouldCancel: request.shouldCancel,
    ));
  }

  Future<_Rendition?> _refreshRendition(
    String episodeId,
    String lang,
    int height,
    String cookie,
  ) async {
    final client = await _makeClient();
    try {
      final resp = await _get(
        client,
        '$_origin/api/episode/$episodeId/playback?lang=$lang&subtitles=off',
        cookie,
      );
      final playback = _decode(resp);
      final raw = playback['renditions'];
      if (raw is! List) return null;
      _Rendition? fallback;
      for (final item in raw) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item);
        final url = map['url']?.toString() ?? '';
        if (url.isEmpty) continue;
        final width = (map['width'] as num?)?.toInt() ?? 0;
        final h = (map['height'] as num?)?.toInt() ?? 0;
        final shortSide = width > 0 && h > 0 ? math.min(width, h) : h;
        final rendition = _Rendition(
          url: url,
          width: width,
          height: h,
          shortSide: shortSide,
          bandwidth: (map['bandwidth'] as num?)?.toInt() ?? 0,
          expiresAt: (map['expiresAt'] as num?)?.toInt() ?? 0,
        );
        fallback ??= rendition;
        if (height <= 0 || shortSide == height) return rendition;
      }
      return fallback;
    } finally {
      client.close();
    }
  }

  Future<http.Client> _makeClient() async {
    final configured = SettingsStorage.instance.current.proxy.trim();
    final proxy = configured.isNotEmpty
        ? SystemProxy.normalize(configured)
        : (await SystemProxy.detect() ?? '');
    if (proxy.isEmpty) return http.Client();
    try {
      final uri = Uri.parse(proxy);
      if (uri.scheme != 'http' && uri.scheme != 'https') {
        return http.Client();
      }
      final io = HttpClient();
      io.findProxy = (_) => 'PROXY ${uri.host}:${uri.port}';
      return IOClient(io);
    } catch (_) {
      return http.Client();
    }
  }

  Future<String> _get(http.Client client, String url, String cookie) async {
    final response = await client
        .get(
          Uri.parse(url),
          headers: {
            'User-Agent': _ua,
            'Accept': 'text/html,application/json',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      String? errorCode;
      try {
        final decoded = jsonDecode(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
        if (decoded is Map) errorCode = decoded['error']?.toString();
      } catch (_) {}
      if (response.statusCode == 403 && errorCode == 'not_entitled') {
        throw const SitePluginException(
          '该集需要登录并解锁（VIP/金币/会员）。登录后仍需在站点解锁；'
          '也可以解锁后用「用户自定义视频提取」下载',
          fallbackToYtDlp: false,
        );
      }
      throw SitePluginException(
        'Freedrama 接口 HTTP ${response.statusCode}',
        fallbackToYtDlp: false,
      );
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }

  Map<String, dynamic> _decode(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    throw const SitePluginException(
      'Freedrama 接口返回的不是 JSON',
      fallbackToYtDlp: false,
    );
  }
}

class _Rendition {
  final String url;
  final int width;
  final int height;
  final int shortSide;
  final int bandwidth;
  final int expiresAt;

  const _Rendition({
    required this.url,
    required this.width,
    required this.height,
    required this.shortSide,
    required this.bandwidth,
    required this.expiresAt,
  });
}
