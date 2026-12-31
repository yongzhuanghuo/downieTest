import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../platform/system_proxy.dart';
import '../storage/file_naming.dart';
import '../storage/settings_storage.dart';

/// UGE 媒体探测使用的代理解析。
///
/// WebView 自己会走系统代理，但 Dart `HttpClient` / ffmpeg 不会；用户自定义
/// 提取里的探测、图片/字幕下载必须用同一出口，否则会出现「网页能播、列表
/// 拿不到大小、封面/字幕下载失败」。
class UgeProxy {
  UgeProxy._();

  static Future<String> resolve() async {
    final configured = SettingsStorage.instance.current.proxy.trim();
    if (configured.isNotEmpty) return SystemProxy.normalize(configured);
    return await SystemProxy.detect() ?? '';
  }

  static String? directive(String? proxy) {
    final raw = proxy?.trim() ?? '';
    if (raw.isEmpty) return null;
    final parsed = Uri.tryParse(raw.contains('://') ? raw : 'http://$raw');
    if (parsed == null || parsed.host.isEmpty) return null;
    final scheme = parsed.scheme.toLowerCase();
    if (scheme == 'socks' || scheme == 'socks5' || scheme == 'socks4') {
      return null;
    }
    final port = parsed.hasPort ? parsed.port : 80;
    return 'PROXY ${parsed.host}:$port';
  }

  static HttpClient createClient(
    String? proxy, {
    Duration connectionTimeout = const Duration(seconds: 8),
  }) {
    final client = HttpClient()..connectionTimeout = connectionTimeout;
    final directive = UgeProxy.directive(proxy);
    if (directive != null) {
      client.findProxy = (_) => directive;
    }
    return client;
  }
}

/// 媒体类型判断：URL / Content-Type / 文件头魔数。
///
/// 返回值为 `hls` / `dash` / `direct` / `audio` / `image` / `subtitle`。
class UgeMediaClassifier {
  UgeMediaClassifier._();

  static const Set<String> hlsContentTypes = {
    'application/vnd.apple.mpegurl',
    'application/x-mpegurl',
    'application/mpegurl',
    'audio/mpegurl',
    'audio/x-mpegurl',
  };

  static const Set<String> dashContentTypes = {
    'application/dash+xml',
    'application/vnd.mpeg.dash.mpd',
    'video/vnd.mpeg.dash.mpd',
  };

  static const Set<String> directContentTypes = {
    'video/mp4',
    'video/webm',
    'video/x-flv',
    'video/quicktime',
    'video/x-matroska',
    'video/x-m4v',
    'video/m4v',
    'video/mpeg',
    'video/3gpp',
    'video/3gpp2',
    'video/ogg',
    'application/mp4',
  };

  static const Set<String> subtitleContentTypes = {
    'text/vtt',
    'application/x-subrip',
    'text/srt',
    'application/ttml+xml',
    'application/x-ttml+xml',
    'text/ttml',
    'text/x-ssa',
    'text/x-ass',
    'application/x-ass',
    'application/x-ssa',
  };

  static const Set<String> subtitleExtensions = {
    'vtt',
    'srt',
    'ass',
    'ssa',
    'ttml',
    'smi',
  };

  static const Set<String> imageExtensions = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'avif',
    'heic',
    'heif',
  };

  static const Set<String> audioExtensions = {
    'mp3',
    'm4a',
    'aac',
    'flac',
    'wav',
    'ogg',
    'opus',
    'wma',
  };

  static const Set<String> videoExtensions = {
    'mp4',
    'm4v',
    'flv',
    'webm',
    'mkv',
    'mov',
    'avi',
    '3gp',
  };

  static String normalizeContentType(String? raw) {
    if (raw == null) return '';
    final value = raw.split(';').first.trim().toLowerCase();
    return value;
  }

  static String? kindFromContentType(String? raw) {
    final type = normalizeContentType(raw);
    if (type.isEmpty) return null;
    if (hlsContentTypes.contains(type)) return 'hls';
    if (dashContentTypes.contains(type)) return 'dash';
    if (subtitleContentTypes.contains(type)) return 'subtitle';
    if (directContentTypes.contains(type)) return 'direct';
    if (type.startsWith('audio/')) return 'audio';
    if (type.startsWith('image/')) return 'image';
    if (type.startsWith('video/')) return 'direct';
    return null;
  }

  /// 明确是 HTML 网页的 Content-Type（SPA 回退页、登录页等），不是媒体。
  ///
  /// 不少 SPA 站点对任意未知路径（包括 `/data/x.mp4`）都返回 200 + index.html，
  /// 不能仅凭 URL 后缀把它当成视频直链。
  static bool isHtmlContentType(String? raw) {
    final type = normalizeContentType(raw);
    return type == 'text/html' || type == 'application/xhtml+xml';
  }

  /// 没有 Content-Type 时，用前几 KB 判断响应体是否其实是 HTML 网页。
  static bool looksLikeHtmlBytes(List<int> bytes) {
    if (bytes.isEmpty) return false;
    final n = bytes.length > 512 ? 512 : bytes.length;
    final text =
        String.fromCharCodes(bytes.sublist(0, n)).trimLeft().toLowerCase();
    if (text.startsWith('<!doctype html') || text.startsWith('<html')) {
      return true;
    }
    return text.startsWith('<?xml') && text.contains('<html');
  }

  /// 同源 OSS 预览代理地址：
  /// `https://host/data/a/b.mp4` -> `https://host/cloud/api/oss/<base64(data/a/b.mp4)>/preview`
  ///
  /// 这类课程站把文件放在 OSS，前端拿到的是 `/data/...mp4` 路径，直接请求会被
  /// SPA 路由回退成 index.html；站点自己的图片/视频代理接口可以 302 到带签名的
  /// OSS 地址。探测到 HTML 回退时用它做一次兜底验证。
  static Uri? ossPreviewUriFor(Uri uri) {
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    var key = uri.path;
    while (key.startsWith('/')) {
      key = key.substring(1);
    }
    if (key.isEmpty) return null;
    final token = base64Encode(utf8.encode(key));
    return Uri(
      scheme: uri.scheme,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: '/cloud/api/oss/$token/preview',
    );
  }

  static String? kindFromUrl(String url) {
    if (url.isEmpty) return null;
    final lower = url.toLowerCase();
    if (lower.startsWith('data:') || lower.startsWith('blob:')) return null;
    final uri = Uri.tryParse(url);
    final path = (uri?.path ?? lower.split('?').first).toLowerCase();
    final segmentPath = path.split('/').last;
    final dot = segmentPath.lastIndexOf('.');
    final ext = dot > 0 && dot < segmentPath.length - 1
        ? segmentPath.substring(dot + 1)
        : '';

    if (ext == 'm3u8' ||
        ext == 'm3u' ||
        lower.contains('.m3u8') ||
        lower.contains('format=m3u8') ||
        lower.contains('type=m3u8')) {
      return 'hls';
    }
    if (ext == 'mpd' ||
        lower.contains('.mpd') ||
        lower.contains('format=mpd') ||
        lower.contains('type=dash')) {
      return 'dash';
    }
    if (subtitleExtensions.contains(ext)) return 'subtitle';
    if (imageExtensions.contains(ext)) return 'image';

    // 分片不单独作为下载目标。
    if (ext == 'ts' || ext == 'm4s' || ext == 'm4f' ||
        lower.contains('/segment')) {
      return null;
    }

    // 视频的独立音轨（抖音/TikTok 分轨）不单独展示，合并交给下载器。
    if (lower.contains('/media-audio-') ||
        lower.contains('mime_type=audio') ||
        lower.contains('mimetype=audio')) {
      return null;
    }

    if (audioExtensions.contains(ext)) return 'audio';
    if (videoExtensions.contains(ext)) return 'direct';
    if (lower.contains('mime_type=video') ||
        lower.contains('mimetype=video') ||
        lower.contains('/media-video-') ||
        lower.contains('/video/mp4') ||
        lower.contains('format=mp4')) {
      return 'direct';
    }
    return null;
  }

  /// 用前几 KB 内容识别没有扩展名/Content-Type 的媒体。
  static String? kindFromBytes(List<int> bytes) {
    if (bytes.isEmpty) return null;
    final head = bytes.length > 1024 ? bytes.sublist(0, 1024) : bytes;
    String latin(int start, int end) {
      final s = start < 0 ? 0 : start;
      final e = end > head.length ? head.length : end;
      if (s >= e) return '';
      return String.fromCharCodes(head.sublist(s, e));
    }

    final text = latin(0, head.length).trimLeft();
    final upper = text.toUpperCase();
    if (upper.startsWith('#EXTM3U')) return 'hls';
    if (upper.contains('<MPD') &&
        (upper.contains('XMLNS') ||
            upper.startsWith('<?XML') ||
            upper.startsWith('<MPD'))) {
      return 'dash';
    }
    if (upper.startsWith('WEBVTT')) return 'subtitle';
    if (upper.contains('[SCRIPT INFO]') || upper.contains('[V4+ STYLES]')) {
      return 'subtitle';
    }
    if (RegExp(r'\d{1,2}:\d{2}:\d{2}[,.]\d{3}\s*-->\s*\d{1,2}:\d{2}:\d{2}')
        .hasMatch(text)) {
      return 'subtitle';
    }
    if (upper.startsWith('<SVG') ||
        (upper.startsWith('<?XML') && upper.contains('<SVG'))) {
      return 'image';
    }

    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'image';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image';
    }
    if (bytes.length >= 4 && latin(0, 4) == 'GIF8') return 'image';
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'image';
    }
    if (bytes.length >= 12 &&
        latin(0, 4) == 'RIFF' &&
        latin(8, 12) == 'WEBP') {
      return 'image';
    }
    if (bytes.length >= 4 && latin(0, 4) == 'RIFF' && latin(8, 12) == 'WAVE') {
      return 'audio';
    }
    if (bytes.length >= 3 && latin(0, 3) == 'FLV') return 'direct';
    if (bytes.length >= 4 && latin(0, 4) == 'OggS') return 'audio';
    if (bytes.length >= 4 && latin(0, 4) == 'fLaC') return 'audio';
    if (bytes.length >= 3 && latin(0, 3) == 'ID3') return 'audio';
    if (bytes.length >= 2 &&
        bytes[0] == 0xFF &&
        (bytes[1] & 0xE0) == 0xE0 &&
        (bytes[1] & 0x06) == 0) {
      return 'audio';
    }
    if (bytes.length >= 8 && latin(4, 8) == 'ftyp') {
      final brand = latin(8, 12).toLowerCase();
      if (brand.startsWith('avif') ||
          brand.startsWith('heic') ||
          brand.startsWith('heix') ||
          brand.startsWith('mif1')) {
        return 'image';
      }
      if (brand.startsWith('m4a') || brand.startsWith('m4b')) {
        return 'audio';
      }
      return 'direct';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x1A &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xDF &&
        bytes[3] == 0xA3) {
      return 'direct';
    }
    return null;
  }

  static String? kindFromDisposition(String? raw) {
    final name = parseContentDispositionFilename(raw);
    if (name == null || name.isEmpty) return null;
    return kindFromUrl(name);
  }

  static String extensionFor({
    required String kind,
    String? contentType,
    String? url,
    String? filename,
  }) {
    String extOf(String? value) {
      if (value == null || value.isEmpty) return '';
      final path = value.split('?').first.split('#').first;
      final slash = path.lastIndexOf('/');
      final name = slash >= 0 ? path.substring(slash + 1) : path;
      final dot = name.lastIndexOf('.');
      if (dot <= 0 || dot >= name.length - 1) return '';
      final ext = name.substring(dot + 1).toLowerCase();
      if (ext.length > 5 || !RegExp(r'^[a-z0-9]+$').hasMatch(ext)) return '';
      return ext;
    }

    final fromName = extOf(filename);
    if (fromName.isNotEmpty) return fromName;
    final fromUrl = extOf(url);
    if (fromUrl.isNotEmpty) {
      if (subtitleExtensions.contains(fromUrl) ||
          imageExtensions.contains(fromUrl) ||
          audioExtensions.contains(fromUrl) ||
          videoExtensions.contains(fromUrl) ||
          fromUrl == 'm3u8' ||
          fromUrl == 'mpd') {
        return fromUrl == 'm3u8' || fromUrl == 'mpd' ? 'mp4' : fromUrl;
      }
    }
    final type = normalizeContentType(contentType);
    switch (type) {
      case 'image/jpeg':
      case 'image/jpg':
        return 'jpg';
      case 'image/png':
        return 'png';
      case 'image/gif':
        return 'gif';
      case 'image/webp':
        return 'webp';
      case 'image/bmp':
        return 'bmp';
      case 'image/avif':
        return 'avif';
      case 'image/heic':
      case 'image/heif':
        return 'heic';
      case 'image/svg+xml':
        return 'svg';
      case 'text/vtt':
        return 'vtt';
      case 'application/x-subrip':
      case 'text/srt':
        return 'srt';
      case 'text/x-ass':
      case 'application/x-ass':
      case 'text/x-ssa':
      case 'application/x-ssa':
        return 'ass';
      case 'application/ttml+xml':
      case 'application/x-ttml+xml':
      case 'text/ttml':
        return 'ttml';
      case 'video/webm':
        return 'webm';
      case 'video/x-flv':
        return 'flv';
      case 'video/quicktime':
        return 'mov';
      case 'video/x-matroska':
        return 'mkv';
      case 'audio/mpeg':
      case 'audio/mp3':
        return 'mp3';
      case 'audio/mp4':
      case 'audio/x-m4a':
      case 'audio/m4a':
        return 'm4a';
      case 'audio/aac':
        return 'aac';
      case 'audio/flac':
      case 'audio/x-flac':
        return 'flac';
      case 'audio/wav':
      case 'audio/x-wav':
        return 'wav';
      case 'audio/ogg':
        return 'ogg';
      case 'audio/opus':
        return 'opus';
      case 'audio/x-ms-wma':
      case 'audio/wma':
        return 'wma';
      default:
        break;
    }
    switch (kind) {
      case 'image':
        return 'jpg';
      case 'subtitle':
        return 'vtt';
      case 'audio':
        return 'mp3';
      case 'hls':
      case 'dash':
      case 'direct':
      default:
        return 'mp4';
    }
  }

  static String formatLabel(String kind, {String? contentType, String? url}) {
    if (kind == 'hls') return 'HLS';
    if (kind == 'dash') return 'DASH';
    if (kind == 'audio') return '音频';
    if (kind == 'image') return '图片';
    if (kind == 'subtitle') return '字幕';
    final ext = extensionFor(kind: kind, contentType: contentType, url: url);
    return ext.isEmpty ? '直接下载器' : ext.toUpperCase();
  }

  /// 解析 HLS master / media playlist。
  static UgeHlsManifest parseHlsManifest(String text, Uri baseUri) =>
      _parseHlsManifest(text, baseUri);
}

String? _headerValue(HttpClientResponse response, String name) {
  try {
    return response.headers.value(name);
  } catch (_) {
    return null;
  }
}

Uri _finalUri(Uri requested, List<RedirectInfo> redirects) {
  var result = requested;
  for (final redirect in redirects) {
    try {
      result = result.resolveUri(redirect.location);
    } catch (_) {
      // 解析失败时保留上一跳地址
    }
  }
  return result;
}

String? parseContentDispositionFilename(String? raw) {
  if (raw == null || raw.trim().isEmpty) return null;
  final value = raw.trim();
  // RFC 5987: filename*=UTF-8''%E4%B8%AD...
  final star = RegExp(
    r'''filename\*\s*=\s*([^;]+)''',
    caseSensitive: false,
  ).firstMatch(value);
  if (star != null) {
    var part = star.group(1)!.trim();
    if (part.startsWith('"') && part.endsWith('"') && part.length >= 2) {
      part = part.substring(1, part.length - 1);
    }
    final quote = part.indexOf("''");
    if (quote >= 0) {
      final charset = part.substring(0, quote).toLowerCase();
      final encoded = part.substring(quote + 2);
      try {
        final decoded = Uri.decodeComponent(encoded);
        if (charset.contains('utf-8') || charset.contains('utf8')) {
          return decoded;
        }
        return decoded;
      } catch (_) {
        return encoded;
      }
    }
  }
  final plain = RegExp(
    r'''filename\s*=\s*"((?:\\.|[^"])*)"''',
    caseSensitive: false,
  ).firstMatch(value);
  if (plain != null) {
    return plain
        .group(1)!
        .replaceAll(r'\"', '"')
        .replaceAll(r'\\', '\\')
        .trim();
  }
  final bare = RegExp(
    r'''filename\s*=\s*([^;]+)''',
    caseSensitive: false,
  ).firstMatch(value);
  if (bare != null) {
    return bare.group(1)!.trim().replaceAll('"', '');
  }
  return null;
}

class UgeHlsVariant {
  final Uri uri;
  final int bandwidth;
  final int width;
  final int height;
  final String codecs;

  const UgeHlsVariant({
    required this.uri,
    this.bandwidth = 0,
    this.width = 0,
    this.height = 0,
    this.codecs = '',
  });

  String get resolutionLabel {
    if (height > 0) return '${height}p';
    if (width > 0) return '${width}w';
    if (bandwidth > 0) return '${(bandwidth / 1000).round()} kbps';
    return '';
  }
}

class UgeHlsManifest {
  final bool isMaster;
  final bool isLive;
  final List<UgeHlsVariant> variants;
  final int segmentCount;
  final double duration;

  const UgeHlsManifest({
    required this.isMaster,
    required this.isLive,
    this.variants = const [],
    this.segmentCount = 0,
    this.duration = 0,
  });

  int get maxHeight {
    var best = 0;
    for (final v in variants) {
      if (v.height > best) best = v.height;
    }
    return best;
  }

  String get summary {
    if (isMaster && variants.isNotEmpty) {
      final h = maxHeight;
      if (h > 0) return '${h}p · ${variants.length} 条码流';
      return '${variants.length} 条码流';
    }
    if (isLive) return '直播';
    if (duration > 0) {
      final seconds = duration.round();
      final m = seconds ~/ 60;
      final s = seconds % 60;
      return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    if (segmentCount > 0) return '$segmentCount 个分片';
    return '';
  }
}

class UgeProbeResult {
  final String url;
  final String finalUrl;
  final String? kind;
  final String contentType;
  final int? contentLength;
  final String? filename;
  final UgeHlsManifest? manifest;

  /// 探测到的响应是 HTML 网页（SPA 回退/登录页）而不是媒体。
  final bool htmlResponse;

  const UgeProbeResult({
    required this.url,
    required this.finalUrl,
    required this.kind,
    required this.contentType,
    this.contentLength,
    this.filename,
    this.manifest,
    this.htmlResponse = false,
  });

  UgeProbeResult copyWith({UgeHlsManifest? manifest}) => UgeProbeResult(
        url: url,
        finalUrl: finalUrl,
        kind: kind,
        contentType: contentType,
        contentLength: contentLength,
        filename: filename,
        manifest: manifest ?? this.manifest,
        htmlResponse: htmlResponse,
      );
}

/// 探测 URL 的真实媒体类型、大小、文件名与 HLS 清单信息。
class UgeMediaProbe {
  UgeMediaProbe._();

  static const int _probeBytes = 4096;
  static const int _manifestMaxBytes = 512 * 1024;

  static void _applyHeaders(HttpClientRequest req, Map<String, String> headers) {
    headers.forEach((key, value) {
      if (key.isEmpty || value.isEmpty) return;
      try {
        req.headers.set(key, value);
      } catch (_) {}
    });
    if (!headers.keys.any((k) => k.toLowerCase() == 'accept')) {
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
    }
  }

  static Future<UgeProbeResult?> probe(
    String url, {
    Map<String, String> headers = const {},
    String? proxy,
    bool fetchManifest = false,
  }) async {
    final requested = Uri.tryParse(url);
    if (requested == null ||
        (requested.scheme != 'http' && requested.scheme != 'https')) {
      return null;
    }
    final client = UgeProxy.createClient(proxy);
    try {
      final result = await _probeOnce(
        client,
        requested,
        headers: headers,
        proxy: proxy,
        fetchManifest: fetchManifest,
      );
      if (result == null) return null;

      // 明明带 .mp4 等媒体后缀，却返回了 SPA 的 index.html：尝试同源 OSS
      // 预览代理，验证通过后把下载地址换成代理地址（稳定、不带过期签名）。
      final originalKind = UgeMediaClassifier.kindFromUrl(url);
      final canUseOssFallback =
          originalKind == 'direct' || originalKind == 'audio';
      if (result.kind == null && result.htmlResponse && canUseOssFallback) {
        final proxyUri = UgeMediaClassifier.ossPreviewUriFor(requested);
        if (proxyUri != null && proxyUri.toString() != url) {
          final resolved = await _probeOnce(
            client,
            proxyUri,
            headers: headers,
            proxy: proxy,
            fetchManifest: fetchManifest,
          );
          if (resolved != null &&
              resolved.kind != null &&
              !resolved.htmlResponse) {
            return UgeProbeResult(
              url: proxyUri.toString(),
              finalUrl: resolved.finalUrl,
              kind: resolved.kind,
              contentType: resolved.contentType,
              contentLength: resolved.contentLength,
              filename: _urlFileName(requested) ?? resolved.filename,
              manifest: resolved.manifest,
            );
          }
        }
      }
      return result;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static String? _urlFileName(Uri uri) {
    if (uri.pathSegments.isEmpty) return null;
    final name = uri.pathSegments.last;
    return name.isEmpty ? null : name;
  }

  static Future<UgeProbeResult?> _probeOnce(
    HttpClient client,
    Uri requested, {
    required Map<String, String> headers,
    required String? proxy,
    required bool fetchManifest,
  }) async {
    try {
      _HeadInfo? head;
      try {
        head = await _head(client, requested, headers);
      } catch (_) {
        head = null;
      }

      final headType = UgeMediaClassifier.normalizeContentType(head?.contentType);
      final headKind = UgeMediaClassifier.kindFromContentType(headType);
      final headUseful = head != null &&
          head.statusCode >= 200 &&
          head.statusCode < 300 &&
          (headType.isNotEmpty || head.contentLength != null);
      final needGet = !headUseful ||
          headKind == null ||
          headType.isEmpty ||
          headType == 'application/octet-stream';
      _GetInfo? get;
      if (needGet) {
        try {
          get = await _getRange(client, requested, headers);
        } catch (_) {
          get = null;
        }
      }

      final _ResponseInfo? info = get ?? head;
      if (info == null) return null;
      final contentType = UgeMediaClassifier.normalizeContentType(
        (get != null && get.contentType.isNotEmpty)
            ? get.contentType
            : head?.contentType,
      );
      final bytes = get?.bytes ?? const <int>[];
      final htmlContentType = UgeMediaClassifier.isHtmlContentType(contentType);
      final htmlBytes =
          bytes.isNotEmpty && UgeMediaClassifier.looksLikeHtmlBytes(bytes);
      final ctKind = UgeMediaClassifier.kindFromContentType(contentType);
      final byteKind =
          bytes.isNotEmpty ? UgeMediaClassifier.kindFromBytes(bytes) : null;
      String? kind;
      if (ctKind != null) {
        kind = ctKind;
      } else if (byteKind != null) {
        kind = byteKind;
      } else if (!htmlContentType && !htmlBytes) {
        // 只有响应不是明确的 HTML/文本时，才允许用 URL 后缀兜底。
        kind = UgeMediaClassifier.kindFromUrl(info.finalUrl.toString()) ??
            UgeMediaClassifier.kindFromUrl(requested.toString());
      }
      final filename = parseContentDispositionFilename(
        (get?.disposition.isNotEmpty ?? false)
            ? get!.disposition
            : head?.disposition,
      );
      if (kind == null && !htmlContentType && !htmlBytes) {
        kind = UgeMediaClassifier.kindFromUrl(filename ?? '');
      }
      final htmlResponse = kind == null && (htmlContentType || htmlBytes);

      final finalUrl = info.finalUrl;
      UgeHlsManifest? manifest;
      if (fetchManifest && kind == 'hls') {
        final textResult = await fetchText(
          finalUrl.toString(),
          headers: headers,
          proxy: proxy,
          maxBytes: _manifestMaxBytes,
        );
        if (textResult != null) {
          manifest = UgeMediaClassifier.parseHlsManifest(
            textResult.body,
            Uri.tryParse(textResult.finalUrl) ?? finalUrl,
          );
        }
      }
      return UgeProbeResult(
        url: requested.toString(),
        finalUrl: finalUrl.toString(),
        kind: kind,
        contentType: contentType,
        contentLength: info.contentLength,
        filename: filename,
        manifest: manifest,
        htmlResponse: htmlResponse,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<_HeadInfo?> _head(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
  ) async {
    final req = await client.openUrl('HEAD', uri).timeout(
          const Duration(seconds: 10),
        );
    _applyHeaders(req, headers);
    final resp = await req.close().timeout(const Duration(seconds: 12));
    await resp.drain<void>().timeout(const Duration(seconds: 6));
    if (resp.statusCode < 200 || resp.statusCode >= 400) return null;
    final lengthText = _headerValue(resp, HttpHeaders.contentLengthHeader);
    return _HeadInfo(
      statusCode: resp.statusCode,
      finalUrl: _finalUri(uri, resp.redirects),
      contentType: _headerValue(resp, HttpHeaders.contentTypeHeader) ?? '',
      contentLength: int.tryParse(lengthText?.trim() ?? ''),
      disposition:
          _headerValue(resp, 'content-disposition') ?? '',
    );
  }

  static Future<_GetInfo?> _getRange(
    HttpClient client,
    Uri uri,
    Map<String, String> headers,
  ) async {
    final req = await client.getUrl(uri).timeout(
          const Duration(seconds: 10),
        );
    _applyHeaders(req, headers);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${_probeBytes - 1}');
    final resp = await req.close().timeout(const Duration(seconds: 12));
    if (resp.statusCode != 200 && resp.statusCode != 206) {
      await resp.drain<void>().timeout(const Duration(seconds: 6));
      return null;
    }
    final builder = BytesBuilder(copy: false);
    try {
      await for (final chunk in resp.timeout(const Duration(seconds: 8))) {
        builder.add(chunk);
        if (builder.length >= _probeBytes) break;
      }
    } catch (_) {
      // 已读到的字节仍然可用于类型判断
    }
    final bytes = builder.takeBytes();
    final contentType = _headerValue(resp, HttpHeaders.contentTypeHeader) ?? '';
    final disposition = _headerValue(resp, 'content-disposition') ?? '';
    int? length;
    final contentRange = _headerValue(resp, HttpHeaders.contentRangeHeader);
    if (contentRange != null) {
      final slash = contentRange.lastIndexOf('/');
      if (slash >= 0) length = int.tryParse(contentRange.substring(slash + 1));
    }
    if (length == null) {
      final lenText = _headerValue(resp, HttpHeaders.contentLengthHeader);
      length = int.tryParse(lenText?.trim() ?? '');
    }
    return _GetInfo(
      statusCode: resp.statusCode,
      finalUrl: _finalUri(uri, resp.redirects),
      contentType: contentType,
      contentLength: length,
      disposition: disposition,
      bytes: bytes,
    );
  }

  static Future<({String body, String finalUrl})?> fetchText(
    String url, {
    Map<String, String> headers = const {},
    String? proxy,
    int maxBytes = _manifestMaxBytes,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    final client = UgeProxy.createClient(proxy);
    try {
      final req = await client.getUrl(uri).timeout(
            const Duration(seconds: 10),
          );
      _applyHeaders(req, headers);
      final resp = await req.close().timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.drain<void>().timeout(const Duration(seconds: 6));
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 12))) {
        builder.add(chunk);
        if (builder.length >= maxBytes) break;
      }
      final bytes = builder.takeBytes();
      final body = utf8.decode(
        bytes.length > maxBytes ? bytes.sublist(0, maxBytes) : bytes,
        allowMalformed: true,
      );
      return (body: body, finalUrl: _finalUri(uri, resp.redirects).toString());
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

List<String> _splitHlsAttrs(String text) {
    final parts = <String>[];
    final buffer = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (ch == '"') inQuotes = !inQuotes;
      if (ch == ',' && !inQuotes) {
        parts.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(ch);
      }
    }
    if (buffer.isNotEmpty) parts.add(buffer.toString());
    return parts;
}

Map<String, String> _hlsAttrs(String text) {
    final result = <String, String>{};
    for (final part in _splitHlsAttrs(text)) {
      final eq = part.indexOf('=');
      if (eq < 0) continue;
      var value = part.substring(eq + 1).trim();
      if (value.length >= 2 && value.startsWith('"') && value.endsWith('"')) {
        value = value.substring(1, value.length - 1);
      }
      result[part.substring(0, eq).trim().toUpperCase()] = value;
    }
    return result;
}

UgeHlsManifest _parseHlsManifest(String text, Uri baseUri) {
    final lines = text.split('\n');
    final variants = <UgeHlsVariant>[];
    var isMaster = false;
    var isLive = true;
    var segmentCount = 0;
    var duration = 0.0;
    var hasEndList = false;
    var isVod = false;

    for (var i = 0; i < lines.length; i++) {
      final raw = lines[i].trim();
      if (raw.isEmpty) continue;
      if (raw.startsWith('#EXT-X-STREAM-INF:')) {
        isMaster = true;
        final attrs = _hlsAttrs(raw.substring(18));
        String? uriLine;
        for (var j = i + 1; j < lines.length; j++) {
          final next = lines[j].trim();
          if (next.isEmpty || next.startsWith('#')) continue;
          uriLine = next;
          break;
        }
        if (uriLine != null) {
          final bandwidth =
              int.tryParse(attrs['BANDWIDTH'] ?? '') ?? 0;
          final average =
              int.tryParse(attrs['AVERAGE-BANDWIDTH'] ?? '') ?? 0;
          var width = 0;
          var height = 0;
          final res = attrs['RESOLUTION'];
          if (res != null) {
            final m = RegExp(r'^(\d+)x(\d+)$').firstMatch(res.trim());
            if (m != null) {
              width = int.tryParse(m.group(1)!) ?? 0;
              height = int.tryParse(m.group(2)!) ?? 0;
            }
          }
          try {
            variants.add(UgeHlsVariant(
              uri: baseUri.resolve(uriLine),
              bandwidth: bandwidth > 0 ? bandwidth : average,
              width: width,
              height: height,
              codecs: attrs['CODECS'] ?? '',
            ));
          } catch (_) {}
        }
      } else if (raw.startsWith('#EXTINF:')) {
        segmentCount++;
        final comma = raw.indexOf(',');
        final value = comma < 0 ? raw.substring(8) : raw.substring(8, comma);
        duration += double.tryParse(value.trim()) ?? 0;
      } else if (raw == '#EXT-X-ENDLIST') {
        hasEndList = true;
      } else if (raw.toUpperCase().startsWith('#EXT-X-PLAYLIST-TYPE:VOD')) {
        isVod = true;
      }
    }
    isLive = !isMaster && !hasEndList && !isVod;
    variants.sort((a, b) => b.bandwidth.compareTo(a.bandwidth));
    return UgeHlsManifest(
      isMaster: isMaster,
      isLive: isLive,
      variants: variants,
      segmentCount: segmentCount,
      duration: duration,
    );
}

class _HeadInfo implements _ResponseInfo {
  @override
  final int statusCode;
  @override
  final Uri finalUrl;
  @override
  final String contentType;
  @override
  final int? contentLength;
  @override
  final String disposition;

  const _HeadInfo({
    required this.statusCode,
    required this.finalUrl,
    required this.contentType,
    this.contentLength,
    required this.disposition,
  });
}

abstract class _ResponseInfo {
  int get statusCode;
  Uri get finalUrl;
  String get contentType;
  int? get contentLength;
  String get disposition;
}

class _GetInfo implements _ResponseInfo {
  @override
  final int statusCode;
  @override
  final Uri finalUrl;
  @override
  final String contentType;
  @override
  final int? contentLength;
  @override
  final String disposition;
  final Uint8List bytes;

  const _GetInfo({
    required this.statusCode,
    required this.finalUrl,
    required this.contentType,
    required this.contentLength,
    required this.disposition,
    required this.bytes,
  });
}


/// 图片 / 字幕等独立资源下载（不进下载队列）。
class UgeAssetException implements Exception {
  final String message;
  final bool cancelled;
  const UgeAssetException(this.message, {this.cancelled = false});
  @override
  String toString() => message;
}

class UgeAssetSaveResult {
  final String path;
  final int bytes;
  final String contentType;
  const UgeAssetSaveResult({
    required this.path,
    required this.bytes,
    required this.contentType,
  });
}

class UgeAssetDownloader {
  UgeAssetDownloader._();

  static Future<UgeAssetSaveResult> download({
    required String url,
    required String directory,
    Map<String, String> headers = const {},
    String? proxy,
    String? preferredName,
    String? kind,
    void Function(int received, int? total)? onProgress,
    bool Function()? shouldCancel,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const UgeAssetException('下载地址无效');
    }
    final client = UgeProxy.createClient(proxy, connectionTimeout: const Duration(seconds: 15));
    IOSink? sink;
    File? partFile;
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 15));
      headers.forEach((key, value) {
        if (key.isEmpty || value.isEmpty) return;
        try {
          req.headers.set(key, value);
        } catch (_) {}
      });
      final resp = await req.close().timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.drain<void>().timeout(const Duration(seconds: 6));
        throw UgeAssetException('服务器返回 HTTP ${resp.statusCode}');
      }
      final contentType =
          UgeMediaClassifier.normalizeContentType(
            _headerValue(resp, HttpHeaders.contentTypeHeader),
          );
      final disposition = _headerValue(resp, 'content-disposition');
      final finalUri = _finalUri(uri, resp.redirects);
      final resolvedKind = kind ??
          UgeMediaClassifier.kindFromContentType(contentType) ??
          UgeMediaClassifier.kindFromUrl(finalUri.toString()) ??
          UgeMediaClassifier.kindFromUrl(url) ??
          'image';
      final ext = UgeMediaClassifier.extensionFor(
        kind: resolvedKind,
        contentType: contentType,
        url: finalUri.toString(),
        filename: parseContentDispositionFilename(disposition),
      );
      var name = parseContentDispositionFilename(disposition) ?? '';
      if (name.trim().isEmpty && preferredName != null) {
        name = preferredName.trim();
      }
      if (name.trim().isEmpty) {
        final segs = finalUri.pathSegments.where((s) => s.isNotEmpty).toList();
        name = segs.isEmpty ? '' : segs.last;
        try {
          name = Uri.decodeComponent(name);
        } catch (_) {}
      }
      name = sanitizePathSegment(name);
      if (name.isEmpty) name = resolvedKind;
      // 没有扩展名/扩展名不可识别时补上。
      final nameExt = name.contains('.') ? name.split('.').last.toLowerCase() : '';
      final knownExts = <String>{
        ...UgeMediaClassifier.imageExtensions,
        ...UgeMediaClassifier.subtitleExtensions,
        ...UgeMediaClassifier.audioExtensions,
        ...UgeMediaClassifier.videoExtensions,
        'svg', 'ttml',
      };
      if (nameExt.isEmpty || !knownExts.contains(nameExt)) {
        name = '$name.$ext';
      }
      final dir = Directory(directory);
      if (!await dir.exists()) await dir.create(recursive: true);
      final target = await _uniquePath('${dir.path}/$name');
      partFile = File('$target.part');
      sink = partFile.openWrite();
      final totalText = _headerValue(resp, HttpHeaders.contentLengthHeader);
      final total = int.tryParse(totalText?.trim() ?? '');
      var received = 0;
      await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
        if (shouldCancel?.call() ?? false) {
          throw const UgeAssetException('已取消', cancelled: true);
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      await partFile.rename(target);
      partFile = null;
      return UgeAssetSaveResult(
        path: target,
        bytes: received,
        contentType: contentType,
      );
    } on UgeAssetException {
      rethrow;
    } on TimeoutException {
      throw const UgeAssetException('下载超时');
    } on SocketException catch (e) {
      throw UgeAssetException('网络错误：${e.message}');
    } on HttpException catch (e) {
      throw UgeAssetException('请求失败：${e.message}');
    } catch (e) {
      if (e is UgeAssetException) rethrow;
      throw UgeAssetException('下载失败：$e');
    } finally {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (partFile != null && await partFile.exists()) {
          await partFile.delete();
        }
      } catch (_) {}
      client.close(force: true);
    }
  }

  static Future<String> _uniquePath(String path) async {
    if (!await File(path).exists()) return path;
    final slash = path.lastIndexOf('/');
    final dir = slash >= 0 ? path.substring(0, slash + 1) : '';
    final base = slash >= 0 ? path.substring(slash + 1) : path;
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    final ext = dot > 0 ? base.substring(dot) : '';
    for (var i = 2; i < 1000; i++) {
      final candidate = '$dir$stem ($i)$ext';
      if (!await File(candidate).exists()) return candidate;
    }
    return '$dir$stem ${DateTime.now().microsecondsSinceEpoch}$ext';
  }
}

/// 把文本里的 Content-Disposition 文件名等工具集中暴露给测试/调用方。
String? ugeFilenameFromDisposition(String? raw) =>
    parseContentDispositionFilename(raw);
