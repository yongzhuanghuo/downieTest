import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../platform/system_proxy.dart';
import '../storage/media_sidecars.dart';
import '../storage/settings_storage.dart';

/// 下载封面并保存为与视频同名的图片文件（`视频名.jpg`）。
///
/// 站点插件（B 站、抖音等）不走 yt-dlp，不会自动写封面；下载完成后用解析
/// 阶段拿到的 [coverUrl] 补一张封面。已有同名封面时直接返回，不重复下载。
/// 下载失败返回 null，不影响视频任务本身。
Future<String?> fetchCoverSidecar({
  required String videoPath,
  required String coverUrl,
  String pageUrl = '',
  String? proxyOverride,
}) async {
  final rawUrl = coverUrl.trim();
  if (rawUrl.isEmpty) return null;
  final uri = Uri.tryParse(rawUrl);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
    return null;
  }
  final dir = p.dirname(videoPath);
  final stem = p.basenameWithoutExtension(videoPath);
  if (stem.isEmpty) return null;
  final existing = findCoverSidecars(dir, stem);
  if (existing.isNotEmpty) return existing.first;

  var proxy = '';
  try {
    if (proxyOverride != null) {
      proxy = SystemProxy.normalize(proxyOverride);
    } else {
      final configured = SettingsStorage.instance.current.proxy.trim();
      proxy = configured.isNotEmpty
          ? SystemProxy.normalize(configured)
          : SystemProxy.normalize((await SystemProxy.detect()) ?? '');
    }
  } catch (_) {}

  final headers = <String, String>{
    HttpHeaders.userAgentHeader: _defaultUserAgent,
    HttpHeaders.acceptHeader:
        'image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8,*/*;q=0.5',
  };
  final pageUri = Uri.tryParse(pageUrl);
  if (pageUri != null &&
      (pageUri.scheme == 'http' || pageUri.scheme == 'https') &&
      pageUri.authority.isNotEmpty) {
    headers[HttpHeaders.refererHeader] =
        '${pageUri.scheme}://${pageUri.authority}/';
  }

  ({Uint8List bytes, String? contentType})? response;
  Object? lastError;
  final attempts = <String>[if (proxy.isNotEmpty) proxy, ''];
  for (final attemptProxy in attempts) {
    try {
      response = await _getImage(uri, headers, attemptProxy);
      break;
    } catch (e) {
      lastError = e;
      if (attemptProxy.isNotEmpty) {
        debugPrint('[封面] 代理下载失败，改直连重试: $e');
      }
    }
  }
  if (response == null) {
    debugPrint('[封面] 下载失败 $rawUrl: $lastError');
    return null;
  }

  final ext = _pickExtension(uri, response.contentType);
  final target = p.join(dir, '$stem.$ext');
  final temp = p.join(
    dir,
    '.d6cover_${DateTime.now().microsecondsSinceEpoch}',
  );
  try {
    await Directory(dir).create(recursive: true);
    await File(temp).writeAsBytes(response.bytes, flush: true);
    if (await File(target).exists()) {
      // 目标已存在但 findCoverSidecars 没找到（例如未知扩展名），备份旧文件。
      final backup = p.join(
        dir,
        '$stem (${DateTime.now().millisecondsSinceEpoch}).$ext',
      );
      await File(target).rename(backup);
    }
    await File(temp).rename(target);
    return target;
  } catch (e) {
    debugPrint('[封面] 保存失败 $target: $e');
    try {
      await File(temp).delete();
    } catch (_) {}
    return null;
  }
}

Future<({Uint8List bytes, String? contentType})> _getImage(
  Uri uri,
  Map<String, String> headers,
  String proxy,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 10);
  final directive = _proxyDirective(proxy);
  if (directive != null) client.findProxy = (_) => directive;
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 15));
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(
      const Duration(seconds: 20),
    );
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw HttpException('HTTP ${response.statusCode}');
    }
    final contentType = response.headers.contentType?.mimeType;
    if (contentType != null &&
        contentType.isNotEmpty &&
        !contentType.toLowerCase().startsWith('image/')) {
      await response.drain<void>();
      throw HttpException('返回内容不是图片: $contentType');
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      builder.add(chunk);
      if (builder.length > 25 * 1024 * 1024) {
        throw const HttpException('封面文件超过 25MB');
      }
    }
    final bytes = builder.takeBytes();
    if (bytes.isEmpty) throw const HttpException('封面内容为空');
    return (bytes: bytes, contentType: contentType);
  } finally {
    client.close(force: true);
  }
}

String? _proxyDirective(String proxy) {
  final raw = proxy.trim();
  if (raw.isEmpty) return null;
  final parsed = Uri.tryParse(raw.contains('://') ? raw : 'http://$raw');
  if (parsed == null || parsed.host.isEmpty) return null;
  final scheme = parsed.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') return null;
  final port = parsed.hasPort ? parsed.port : (scheme == 'https' ? 443 : 80);
  return 'PROXY ${parsed.host}:$port';
}

String _pickExtension(Uri uri, String? contentType) {
  final ct = (contentType ?? '').toLowerCase();
  if (ct.contains('jpeg') || ct.contains('jpg')) return 'jpg';
  if (ct.contains('png')) return 'png';
  if (ct.contains('webp')) return 'webp';
  if (ct.contains('avif')) return 'avif';
  final path = uri.path.toLowerCase();
  final dot = path.lastIndexOf('.');
  if (dot > 0 && dot < path.length - 1) {
    final ext = path.substring(dot + 1);
    if (ext == 'jpeg') return 'jpg';
    if (ext == 'jpg' || ext == 'png' || ext == 'webp' || ext == 'avif') {
      return ext;
    }
  }
  return 'jpg';
}

String get _defaultUserAgent {
  if (Platform.isWindows) {
    return 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
        'AppleWebKit/537.36 (KHTML, like Gecko) '
        'Chrome/131.0.0.0 Safari/537.36';
  }
  return 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Safari/537.36';
}
