import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../../data/models/download_progress.dart';
import '../../../data/models/video_info.dart';
import '../../engine/chunked_http_downloader.dart';
import '../../engine/hls_downloader.dart';
import '../../engine/ytdlp_runner.dart';
import '../../ffmpeg/ffmpeg_runner.dart';
import '../../platform/system_proxy.dart';
import '../../storage/settings_storage.dart';
import '../site_plugin.dart';
import '../uge_media_probe.dart';

/// 判断嗅探到的 URL 属于哪种媒体类型。
/// 返回 `hls` / `dash` / `direct` / `audio`；不是媒体返回 null。
String? detectMediaKind(String url) {
  final lower = url.toLowerCase();
  final path = lower.split('?').first.split('#').first;
  // HLS/DASH 分片不单独作为下载目标，优先让用户选 manifest
  if (path.endsWith('.m4s') || path.endsWith('.ts')) return null;
  // 视频的独立音轨（抖音/TikTok 分轨）不单独下载，合并交给下载器。
  if (lower.contains('/media-audio-') ||
      lower.contains('mime_type=audio') ||
      lower.contains('mimetype=audio')) {
    return null;
  }
  if (path.endsWith('.m3u8') || lower.contains('.m3u8')) return 'hls';
  if (path.endsWith('.mpd') || lower.contains('.mpd')) return 'dash';
  // 纯音频站点/音频文件（Downie 也支持这类页面）。
  const audioExtensions = <String>[
    '.mp3',
    '.m4a',
    '.aac',
    '.flac',
    '.wav',
    '.ogg',
    '.opus',
    '.wma',
  ];
  if (audioExtensions.any(path.endsWith)) return 'audio';
  if (path.endsWith('.mp4') ||
      path.endsWith('.m4v') ||
      path.endsWith('.flv') ||
      lower.contains('mime_type=video') ||
      lower.contains('mimetype=video') ||
      lower.contains('/media-video-') ||
      lower.contains('/video/mp4') ||
      lower.contains('format=mp4')) {
    return 'direct';
  }
  return null;
}

/// 下载输出文件的扩展名：音频保留原始后缀，HLS/DASH 统一 mp4。
String mediaExtensionForUrl(String url, String kind) {
  if (kind == 'hls' || kind == 'dash') return 'mp4';
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  const known = <String>[
    '.mp3',
    '.m4a',
    '.aac',
    '.flac',
    '.wav',
    '.ogg',
    '.opus',
    '.wma',
    '.mp4',
    '.m4v',
    '.flv',
    '.webm',
    '.mov',
    '.mkv',
  ];
  for (final ext in known) {
    if (path.endsWith(ext)) return ext.substring(1);
  }
  return 'mp4';
}

/// 判断捕获到的媒体是否来自 YouTube 页面里的 googlevideo 地址
/// （HLS/DASH 清单或直链）；是则返回应改用普通 YouTube 流程下载的页面地址。
///
/// googlevideo 的清单地址通常绑定捕获时的 IP/会话且很快过期，直接交给
/// HlsDownloader 或 yt-dlp generic 容易 TLS/SSL 中断或拿到分离音轨。
String? youtubePageUrlForCapturedMedia({
  required String mediaUrl,
  String? pageUrl,
  String? referer,
}) {
  final mediaHost = Uri.tryParse(mediaUrl.trim())?.host.toLowerCase() ?? '';
  if (mediaHost != 'googlevideo.com' &&
      !mediaHost.endsWith('.googlevideo.com')) {
    return null;
  }
  bool isYouTubeHost(String host) {
    final h = host.toLowerCase();
    return h == 'youtu.be' || h == 'youtube.com' || h.endsWith('.youtube.com');
  }

  for (final raw in [pageUrl, referer]) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty) continue;
    final uri = Uri.tryParse(value);
    if (uri == null) continue;
    if (uri.scheme != 'http' && uri.scheme != 'https') continue;
    if (isYouTubeHost(uri.host)) return value;
  }
  return null;
}

/// 通用用户自定义视频提取下载插件。
///
/// 它不参与 URL 匹配（[matches] 永远 false），只由「用户自定义视频提取」对话框手动选中后
/// 通过 `extractor == 'GenericWeb'` 找回，使用 FFmpeg 下载 HLS/DASH/直链。
class GenericWebPlugin extends SitePlugin {
  @override
  String get id => 'GenericWeb';

  @override
  String get displayName => '用户自定义视频提取';

  @override
  int get priority => 0;

  @override
  bool matches(Uri uri, String rawInput) => false;

  @override
  Future<VideoInfo> parse(String url) async {
    throw const SitePluginException(
      '请使用「用户自定义视频提取」按钮打开页面后再选择媒体',
      retryable: false,
    );
  }

  @override
  Future<String> download(PluginDownloadRequest request) async {
    Map<String, dynamic> spec;
    try {
      spec = jsonDecode(request.task.formatId) as Map<String, dynamic>;
    } catch (_) {
      throw const SitePluginException('用户自定义视频提取下载参数无效', retryable: false);
    }

    final url = spec['url']?.toString() ?? '';
    if (url.isEmpty) {
      throw const SitePluginException('用户自定义视频提取地址为空', retryable: false);
    }

    final configuredProxy = SettingsStorage.instance.current.proxy;
    final proxy = configuredProxy.trim().isNotEmpty
        ? SystemProxy.normalize(configuredProxy)
        : await SystemProxy.detect();
    final capturedUa = spec['userAgent']?.toString().trim() ?? '';
    final referer = spec['referer']?.toString();
    final cookie = spec['cookie']?.toString();
    final kind = spec['kind']?.toString() ?? '';
    final userAgent = capturedUa.isEmpty ? _ua : capturedUa;

    var downloadUrl = url;
    var effectiveKind = kind;
    final headers = <String, String>{
      if (referer != null && referer.isNotEmpty) 'Referer': referer,
      'User-Agent': userAgent,
      if (cookie != null && cookie.isNotEmpty) 'Cookie': cookie,
    };
    final customHeaders = spec['headers'];
    if (customHeaders is Map) {
      customHeaders.forEach((key, value) {
        final name = key?.toString().trim() ?? '';
        if (name.isNotEmpty && value != null) {
          headers[name] = value.toString();
        }
      });
    }
    final settings = SettingsStorage.instance.current;
    // HLS 分片小，CDN 通常按连接限速；16 连接起步（用户设更高则跟随）。
    final configuredConnections = request.task.connections > 0
        ? request.task.connections
        : settings.connectionsPerDownload;
    final connectionLimit = (spec['connections'] as num?)?.toInt();
    final hlsConnections = connectionLimit != null && connectionLimit > 0
        ? connectionLimit
        : (configuredConnections < 16 ? 16 : configuredConnections);

    // 从 YouTube 页面捕获到的 googlevideo 清单/直链：改走原页面地址和
    // 正常 YouTube 下载管线（重新签名、音视频合并、YouTube 专用参数），
    // 不再直接请求会过期且绑定 IP 的 manifest 地址。
    final youtubePage = youtubePageUrlForCapturedMedia(
      mediaUrl: url,
      pageUrl: spec['pageUrl']?.toString(),
      referer: referer,
    );
    if (youtubePage != null) {
      debugPrint('[GenericWeb] YouTube 捕获媒体改用页面下载: $youtubePage');
      final hasCapturedCookie = cookie != null && cookie.trim().isNotEmpty;
      try {
        return await YtDlpRunner.download(
          url: youtubePage,
          formatId: 'bv*+ba/b',
          outputPath: request.outputPath,
          onProgress: request.onProgress,
          shouldCancel: request.shouldCancel,
          cookieHeader: hasCapturedCookie ? cookie : null,
          passCookies: !hasCapturedCookie,
          connections: request.task.connections,
          throttleKbps: request.task.throttleKbps,
          logPath: await _taskLogPath(request.task.id),
        );
      } on YtDlpException catch (e) {
        throw SitePluginException(e.message, retryable: false);
      }
    }

    // 直链下载前先探测一次：SPA 站点的 `.mp4` 可能返回 index.html；
    // 命中 OSS 预览代理时 probe 会给出可用的真实媒体地址，避免把网页存成 mp4。
    final initialLower = downloadUrl.toLowerCase();
    final initiallyHls =
        effectiveKind == 'hls' || initialLower.contains('.m3u8');
    final initiallyDash =
        effectiveKind == 'dash' || initialLower.contains('.mpd');
    if (!initiallyHls && !initiallyDash) {
      try {
        final probed = await UgeMediaProbe.probe(
          url,
          headers: headers,
          proxy: proxy,
        );
        if (probed != null) {
          if (probed.kind == null && probed.htmlResponse) {
            throw const SitePluginException(
              '该链接返回的是网页而不是视频，请在「用户自定义视频提取」中重新打开页面后再试',
              retryable: false,
            );
          }
          if (probed.kind != null &&
              probed.kind != 'image' &&
              probed.kind != 'subtitle') {
            effectiveKind = probed.kind!;
          }
          if (probed.kind != null && probed.url.isNotEmpty) {
            downloadUrl = probed.url;
          }
        }
      } on SitePluginException {
        rethrow;
      } catch (e) {
        debugPrint('[GenericWeb] 下载前探测失败，按原地址继续: $e');
      }
    }
    final lowerUrl = downloadUrl.toLowerCase();
    final isHls = effectiveKind == 'hls' || lowerUrl.contains('.m3u8');
    final isDash = effectiveKind == 'dash' || lowerUrl.contains('.mpd');
    // 小鹅通 CDN 在国内；系统代理通常是给 YouTube 用的。走代理反而可能
    // 被 TLS 拦截/绕路（Windows 上已出现 HandshakeException），优先直连。
    final hlsProxy = _isDomesticHlsHost(downloadUrl) ? null : proxy;

    // HLS：Dart 多连接拉分片 + 本地 ffmpeg 解密。
    //
    // 绝对不能再回退到「ffmpeg 直接拉网络」：ffmpeg 遇到失败分片会
    // 跳过并返回成功，产出残缺文件（实测跑到第 2048 片后 DNS 失败）。
    // AES 也不能交给 yt-dlp：它的纯 Python AES 实测只有 ~130 KB/s，
    // 16 个 2 秒分片要 22 秒，且 -N 加到 16 也没有提升。
    if (isHls) {
      final hlsHost = Uri.tryParse(downloadUrl)?.host ?? '';
      debugPrint(
        '[GenericWeb] HLS host=$hlsHost '
        'proxy=${hlsProxy == null || hlsProxy.isEmpty ? 'direct' : hlsProxy}',
      );
      try {
        final result = await HlsDownloader.download(
          url: downloadUrl,
          headers: headers,
          connections: hlsConnections,
          proxy: hlsProxy,
          shouldCancel: request.shouldCancel,
          onProgress: (done, total, bytes, speed) {
            request.onProgress(
              DownloadProgress(
                downloadedBytes: bytes,
                speed: speed,
                percent: total > 0 ? done / total : null,
                stage: DownloadStage.downloading,
                detail: 'HLS 分片 $done/$total',
              ),
            );
          },
        );
        request.onProgress(
          const DownloadProgress(
            downloadedBytes: 0,
            speed: 0,
            percent: 1,
            stage: DownloadStage.merging,
            detail: '解密并合并 HLS',
          ),
        );
        try {
          return await FFmpegRunner.remuxHls(
            playlistPath: result.playlistPath,
            outputPath: request.outputPath,
          );
        } on FFmpegException catch (e) {
          throw SitePluginException('HLS 合并失败: ${e.message}', retryable: false);
        } finally {
          await result.cleanup();
        }
      } on HlsCancelledException {
        throw const SitePluginException('已取消', retryable: false);
      } on HlsTlsException catch (e) {
        // 代理/直连都失败：交给 yt-dlp（它的代理/TLS 实现不同）。
        debugPrint('[GenericWeb] HLS TLS 失败，回退 yt-dlp: ${e.message}');
      } on HlsConnectionException catch (e) {
        debugPrint('[GenericWeb] HLS 连接失败，回退 yt-dlp: ${e.message}');
      } on HlsUnsupportedException catch (e) {
        debugPrint('[GenericWeb] HLS 不支持，回退 yt-dlp: ${e.message}');
      } on HlsDownloadException catch (e) {
        throw SitePluginException('HLS 下载失败: ${e.message}', retryable: true);
      } catch (e) {
        // 兜底：任何未归类的网络异常都交给 yt-dlp，别把原始 SocketException
        // 直接甩到下载卡片上。
        debugPrint('[GenericWeb] HLS 异常，回退 yt-dlp: $e');
      }

      // 直播 / BYTERANGE / 独立音轨等少数情况交给 yt-dlp。
      try {
        return await YtDlpRunner.download(
          url: downloadUrl,
          formatId: 'best',
          outputPath: request.outputPath,
          onProgress: request.onProgress,
          shouldCancel: request.shouldCancel,
          referer: referer,
          userAgent: userAgent,
          cookieHeader: cookie,
          passCookies: false,
          forceNativeFragments: true,
          connections: request.task.connections,
          throttleKbps: request.task.throttleKbps,
          logPath: await _taskLogPath(request.task.id),
        );
      } on YtDlpException catch (e) {
        throw SitePluginException(e.message, retryable: false);
      }
    }

    if (isDash) {
      try {
        return await YtDlpRunner.download(
          url: downloadUrl,
          formatId: 'best',
          outputPath: request.outputPath,
          onProgress: request.onProgress,
          shouldCancel: request.shouldCancel,
          referer: referer,
          userAgent: userAgent,
          cookieHeader: cookie,
          passCookies: false,
          forceNativeFragments: true,
          connections: request.task.connections,
          throttleKbps: request.task.throttleKbps,
          logPath: await _taskLogPath(request.task.id),
        );
      } on YtDlpException catch (e) {
        throw SitePluginException(e.message, retryable: false);
      }
    }

    // 直链 MP4/FLV：用多连接 Range 下载。CDN 常按单连接限速，4 连接能
    // 把速度拉回正常水平；服务器不支持 Range 时抛异常并回退 ffmpeg。
    if (!isHls && !isDash) {
      final connectionCount = connectionLimit != null && connectionLimit > 0
          ? connectionLimit
          : (request.task.connections > 0
                ? request.task.connections
                : settings.connectionsPerDownload);
      final chunkMb = settings.chunkSizeMb > 0 ? settings.chunkSizeMb : 2;
      try {
        await ChunkedHttpDownloader.download(
          url: downloadUrl,
          outputPath: request.outputPath,
          headers: headers,
          connections: connectionCount,
          chunkSizeBytes: chunkMb * 1024 * 1024,
          proxy: proxy,
          shouldCancel: request.shouldCancel,
          onProgress: (downloaded, total, speed) {
            request.onProgress(
              DownloadProgress(
                downloadedBytes: downloaded,
                totalBytes: total,
                speed: speed,
                percent: total != null && total > 0
                    ? (downloaded / total).clamp(0.0, 1.0)
                    : null,
                stage: DownloadStage.downloading,
                detail: '分块下载',
              ),
            );
          },
        );
        return request.outputPath;
      } on DownloadCancelledException {
        throw const SitePluginException('已取消', retryable: false);
      } on ChunkedDownloadException catch (e) {
        debugPrint('[GenericWeb] 分块下载失败，回退 ffmpeg: ${e.message}');
      }
    }

    try {
      return await FFmpegRunner.downloadUrl(
        url: downloadUrl,
        outputPath: request.outputPath,
        referer: referer,
        cookie: cookie,
        userAgent: userAgent,
        proxy: proxy,
        onProgress: request.onProgress,
        shouldCancel: request.shouldCancel,
      );
    } on FFmpegException catch (e) {
      throw SitePluginException(e.message, retryable: false);
    }
  }

  bool _isDomesticHlsHost(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    return host == 'xiaoeknow.com' ||
        host.endsWith('.xiaoeknow.com') ||
        host == 'xiaoe-tech.com' ||
        host.endsWith('.xiaoe-tech.com');
  }

  Future<String?> _taskLogPath(String taskId) async {
    try {
      final dir = await SettingsStorage.getStorageDir();
      return '${dir.path}/logs/task_$taskId.log';
    } catch (_) {
      return null;
    }
  }

  static const String _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
}
