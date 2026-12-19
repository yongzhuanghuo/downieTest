import 'dart:convert';
import 'dart:io';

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

/// 可可影视（kkys20.com）解析插件。
///
/// detail 页只有选集/线路链接，play 页把播放地址内联在
/// `const playSource = { src: "...m3u8..." }` 里。yt-dlp 的通用提取器会
/// 直接按 Unsupported URL/超时结束，所以这里抓页面拿到 m3u8 和 referer，
/// 下载仍交给 [GenericWebPlugin] 的原生 HLS 下载器。
class KkysPlugin extends SitePlugin {
  @override
  String get id => 'Kkys';

  @override
  String get displayName => '可可影视';

  @override
  int get priority => 50;

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  @override
  bool matches(Uri uri, String rawInput) {
    final host = uri.host.toLowerCase();
    if (host != 'kkys20.com' && !host.endsWith('.kkys20.com')) return false;
    return isKkysPagePath(uri.path);
  }

  static bool isKkysPagePath(String path) =>
      RegExp(r'^/(?:detail|play)/\d+(?:-\d+-\d+)?\.html$').hasMatch(path);

  static bool isPlayPath(String path) =>
      RegExp(r'^/play/\d+-\d+-\d+\.html$').hasMatch(path);

  /// detail 页里第一个播放链接（“立即播放”/第一集）。
  static String? firstPlayPath(String html) {
    final match = RegExp(
      r'''href\s*=\s*["'](/play/\d+-\d+-\d+\.html)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    return match?.group(1);
  }

  /// play 页内联的 m3u8 地址。
  static String? extractHlsUrl(String html) {
    final src = RegExp(
      r'''src\s*:\s*["']([^"']+?\.m3u8(?:\?[^"']*)?)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (src != null) return _cleanUrl(src.group(1)!);
    final raw = RegExp(
      r'''https?:\\?/\\?/[^\s"'<>]+?\.m3u8(?:\?[^\s"'<>]*)?''',
      caseSensitive: false,
    ).firstMatch(html);
    if (raw != null) return _cleanUrl(raw.group(0)!);
    return null;
  }

  static String _cleanUrl(String raw) => raw
      .replaceAll(r'\/', '/')
      .replaceAll('&amp;', '&')
      .trim();

  /// `<title>` 里去掉站点后缀，只留片名。
  static String extractTitle(String html) {
    final match = RegExp(
      r'<title[^>]*>([^<]+)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    var title = match?.group(1)?.trim() ?? '';
    title = title
        .replaceAll(
          RegExp(r'[-_|]\s*(?:可可影视|kekys\.com)\s*$', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[-_|]\s*高清免费在线观看\s*$'), '')
        .trim();
    return title;
  }

  /// 当前 play 链接在选集列表里的“第N集”标签。
  static String extractEpisodeLabel(String html, String playPath) {
    final escaped = RegExp.escape(playPath);
    final match = RegExp(
      'href=["\']$escaped["\'][^>]*>\\s*<span>([^<]+)</span>',
      caseSensitive: false,
    ).firstMatch(html);
    return match?.group(1)?.trim() ?? '';
  }

  @override
  Future<VideoInfo> parse(String url) async {
    final uri = Uri.parse(url);
    final cookie = await SiteCookies.loadCookieHeaderForUrl(url);
    final client = await _makeClient();
    try {
      var pageUrl = url;
      var html = await _get(client, pageUrl, cookie);
      var title = extractTitle(html);
      var episode = isPlayPath(uri.path)
          ? extractEpisodeLabel(html, uri.path)
          : '';

      if (!isPlayPath(uri.path)) {
        final playPath = firstPlayPath(html);
        if (playPath == null) {
          throw const SitePluginException(
            '可可影视页面里没找到播放地址',
            fallbackToYtDlp: false,
          );
        }
        pageUrl = uri.resolve(playPath).toString();
        html = await _get(client, pageUrl, cookie);
        final playTitle = extractTitle(html);
        if (playTitle.isNotEmpty) title = playTitle;
        episode = extractEpisodeLabel(html, playPath);
      }

      final mediaUrl = extractHlsUrl(html);
      if (mediaUrl == null) {
        throw const SitePluginException(
          '可可影视页面里没找到视频流，可能该线路已失效',
          fallbackToYtDlp: false,
        );
      }
      final kind = detectMediaKind(mediaUrl) ?? 'hls';
      final displayTitle = [
        title.isEmpty ? '可可影视' : title,
        if (episode.isNotEmpty) episode,
      ].join(' ');
      return VideoInfo(
        url: url,
        title: displayTitle,
        duration: 0,
        uploader: 'kkys20.com',
        thumbnail: '',
        extractor: id,
        videoId: uri.pathSegments.isEmpty
            ? url.hashCode.abs().toString()
            : uri.pathSegments.last.replaceAll('.html', ''),
        formats: [
          FormatOption(
            formatId: jsonEncode({
              'url': mediaUrl,
              'kind': kind,
              'referer': pageUrl,
              'cookie': cookie,
              'userAgent': _ua,
            }),
            label: kind == 'hls' ? 'HLS' : kind.toUpperCase(),
            height: 0,
            ext: mediaExtensionForUrl(mediaUrl, kind),
          ),
        ],
      );
    } on SitePluginException {
      rethrow;
    } on SocketException catch (e) {
      throw SitePluginException('可可影视网络错误：$e', fallbackToYtDlp: false);
    } on http.ClientException catch (e) {
      throw SitePluginException('可可影视网络错误：$e', fallbackToYtDlp: false);
    } catch (e) {
      debugPrint('[Kkys] 解析失败: $e');
      throw const SitePluginException('可可影视解析失败', fallbackToYtDlp: false);
    } finally {
      client.close();
    }
  }

  @override
  Future<String> download(PluginDownloadRequest request) =>
      GenericWebPlugin().download(request);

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
            'Accept': 'text/html,application/xhtml+xml',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw SitePluginException(
        '可可影视页面 HTTP ${response.statusCode}',
        fallbackToYtDlp: false,
      );
    }
    return utf8.decode(response.bodyBytes, allowMalformed: true);
  }
}
