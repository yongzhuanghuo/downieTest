import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../storage/settings_storage.dart';

/// 本机浏览器接收端口（书签脚本/旧版扩展使用）。
///
/// 书签或旧版扩展把当前页面 URL 发到 `127.0.0.1:8765/add`，应用复用正常
/// 解析流程并加入队列。只监听回环地址，并用随机 token 防止网页随意调用。
/// 新版浏览器扩展通过 downie4://XUOpenLink 协议直接发送，不依赖本端口。
class BrowserBridge {
  BrowserBridge._();
  static final instance = BrowserBridge._();

  static const int defaultPort = 8765;

  HttpServer? _server;
  String _token = '';
  int _port = defaultPort;
  Future<bool> Function(String url)? _onUrl;

  bool get isRunning => _server != null;
  int get port => _port;

  static String generateToken() {
    final random = Random.secure();
    final bytes = List<int>.generate(24, (_) => random.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// 启动或复用服务；token/端口变化时重启。
  Future<bool> start({
    required String token,
    required Future<bool> Function(String url) onUrl,
    int port = defaultPort,
  }) async {
    if (_server != null && _token == token && _port == port) {
      _onUrl = onUrl;
      return true;
    }
    await stop();
    _token = token;
    _port = port;
    _onUrl = onUrl;
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      _port = _server!.port;
      _server!.listen(_handle);
      debugPrint('[浏览器接收] 已监听 127.0.0.1:$_port');
      return true;
    } catch (e) {
      debugPrint('[浏览器接收] 启动失败: $e');
      _server = null;
      return false;
    }
  }

  Future<void> stop() async {
    final server = _server;
    _server = null;
    if (server != null) {
      await server.close(force: true);
      debugPrint('[浏览器接收] 已停止');
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers.set('Access-Control-Allow-Origin', '*');
    response.headers.set('Access-Control-Allow-Methods', 'GET, OPTIONS');
    response.headers.set('Cache-Control', 'no-store');

    try {
      if (request.method == 'OPTIONS') {
        response.statusCode = HttpStatus.noContent;
        await response.close();
        return;
      }
      if (request.method != 'GET') {
        await _text(response, HttpStatus.methodNotAllowed, '只接受 GET');
        return;
      }

      final uri = request.uri;
      if (uri.path == '/ping') {
        await _text(response, HttpStatus.ok, 'Downie');
        return;
      }
      if (uri.path != '/add') {
        await _text(response, HttpStatus.notFound, 'Not Found');
        return;
      }

      final token = uri.queryParameters['token'] ?? '';
      if (_token.isEmpty || token != _token) {
        await _text(response, HttpStatus.forbidden, 'token 无效');
        return;
      }
      final url = uri.queryParameters['url']?.trim() ?? '';
      if (!_isHttpUrl(url)) {
        await _text(response, HttpStatus.badRequest, '缺少有效的 http(s) 链接');
        return;
      }

      final handler = _onUrl;
      if (handler == null) {
        await _text(response, HttpStatus.serviceUnavailable, '应用尚未就绪');
        return;
      }
      final ok = await handler(url);
      final message = ok ? '已加入下载队列：$url' : '解析失败或试用已结束';
      if (uri.queryParameters['response'] == 'html') {
        await _html(
          response,
          ok ? HttpStatus.ok : HttpStatus.unprocessableEntity,
          message,
          autoClose: ok,
        );
      } else {
        await _text(
          response,
          ok ? HttpStatus.ok : HttpStatus.unprocessableEntity,
          message,
        );
      }
    } catch (e) {
      debugPrint('[浏览器接收] 处理失败: $e');
      try {
        await _text(response, HttpStatus.internalServerError, '处理失败');
      } catch (_) {}
    }
  }

  static bool _isHttpUrl(String url) {
    if (url.length > 4096) return false;
    final uri = Uri.tryParse(url);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  static Future<void> _text(
    HttpResponse response,
    int status,
    String message,
  ) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.text;
    response.write(message);
    await response.close();
  }

  static Future<void> _html(
    HttpResponse response,
    int status,
    String message, {
    required bool autoClose,
  }) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.html;
    final safe = const HtmlEscape().convert(message);
    response.write('''<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>Downie</title>
<style>
body{margin:0;padding:18px;font:14px/1.5 -apple-system,"Segoe UI","PingFang SC",sans-serif;
background:#1e1e1e;color:#f5f5f5}
p{word-break:break-all}
</style></head><body>
<p>$safe</p>
${autoClose ? '<script>setTimeout(function(){window.close()},1200)</script>' : ''}
</body></html>''');
    await response.close();
  }

  /// 浏览器扩展包在 OSS 上的固定地址。
  static const String extensionOssBase =
      'https://4kdownlebucket.oss-cn-shanghai.aliyuncs.com/extensions';
  static const String chromeExtensionPackage = 'Downie4-Chrome.zip';
  static const String edgeExtensionPackage = 'Downie4-Edge.zip';
  static const String firefoxExtensionPackage = 'Downie4-Firefox.zip';

  static String extensionDownloadUrl(String packageName) =>
      '$extensionOssBase/$packageName';

  /// 从 OSS 下载指定扩展包到应用数据目录，返回 zip 本地路径。
  static Future<String> downloadExtensionPackage(
    String packageName, {
    http.Client? client,
  }) async {
    final base = await SettingsStorage.getStorageDir();
    final dir = Directory('${base.path}/extensions-cache');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$packageName');
    final uri = Uri.parse(extensionDownloadUrl(packageName));
    final sender = client ?? http.Client();
    try {
      final response = await sender
          .get(uri)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        throw HttpException(
          '下载扩展失败（HTTP ${response.statusCode}）',
          uri: uri,
        );
      }
      await file.writeAsBytes(response.bodyBytes, flush: true);
      return file.path;
    } on TimeoutException {
      throw const HttpException('下载扩展超时，请检查网络后重试');
    } finally {
      if (client == null) sender.close();
    }
  }

  /// 把扩展 zip 解压到指定父目录或应用数据目录。
  ///
  /// 默认目录：父目录为 `Downie Extension` 子目录；未指定父目录时为
  /// 应用数据目录的 `targetSubdir`（默认 browser-extension）。
  static Future<String> extractExtensionZip(
    String zipPath, {
    String? parentDir,
    String folderName = 'Downie Extension',
    String targetSubdir = 'browser-extension',
  }) async {
    final Directory dir;
    final parent = parentDir?.trim() ?? '';
    if (parent.isNotEmpty) {
      dir = Directory('$parent${Platform.pathSeparator}$folderName');
    } else {
      final base = await SettingsStorage.getStorageDir();
      dir = Directory('${base.path}$Platform.pathSeparator$targetSubdir');
    }
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
    await dir.create(recursive: true);
    ProcessResult result;
    if (Platform.isMacOS) {
      result = await Process.run('/usr/bin/ditto', ['-x', '-k', zipPath, dir.path]);
    } else if (Platform.isWindows) {
      final ps =
          "Expand-Archive -LiteralPath '${zipPath.replaceAll("'", "''")}' "
          "-DestinationPath '${dir.path.replaceAll("'", "''")}' -Force";
      result = await Process.run(
        'powershell',
        ['-NoProfile', '-NonInteractive', '-Command', ps],
      );
    } else {
      result = await Process.run('unzip', ['-q', '-o', zipPath, '-d', dir.path]);
    }
    if (result.exitCode != 0) {
      throw Exception('解压扩展失败：${(result.stderr as String).trim()}');
    }
    if (!await File('${dir.path}/manifest.json').exists()) {
      throw Exception('扩展包无效：缺少 manifest.json');
    }
    return dir.path;
  }

  /// 内置浏览器扩展包含的文件（相对 browser-extension/）。
  static const List<String> extensionFiles = [
    'manifest.json',
    'background.js',
    'options.html',
    'options.js',
    'icons/icon16.png',
    'icons/icon32.png',
    'icons/icon48.png',
    'icons/icon128.png',
  ];

  /// 把内置浏览器扩展写到应用数据目录（或指定父目录下的 Downie Extension），
  /// 返回最终目录路径。
  ///
  /// 打包后资源在 assets 里，不能直接让浏览器加载；复制出来再
  /// 在 Chrome/Edge 里「加载已解压的扩展程序」。旧版本导出的
  /// popup.html/popup.js 会被清理，避免浏览器仍尝试加载旧弹窗。
  static Future<String> exportExtension({String? parentDir}) async {
    final Directory dir;
    if (parentDir != null && parentDir.trim().isNotEmpty) {
      dir = Directory(
        '$parentDir${Platform.pathSeparator}Downie Extension',
      );
    } else {
      final base = await SettingsStorage.getStorageDir();
      dir = Directory('${base.path}/browser-extension');
    }
    await dir.create(recursive: true);
    for (final legacy in const ['popup.html', 'popup.js']) {
      final file = File('${dir.path}/$legacy');
      if (await file.exists()) {
        await file.delete();
      }
    }
    for (final name in extensionFiles) {
      final bytes = await rootBundle.load('browser-extension/$name');
      final file = File('${dir.path}/$name');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      ));
    }
    return dir.path;
  }

  /// 给设置页展示的书签脚本：把当前页 URL 发给应用。
  static String bookmarklet({required String token, int port = defaultPort}) {
    final base = 'http://127.0.0.1:$port/add';
    // 用新窗口而不是 location.href，避免把原视频页面替换成结果页
    return "javascript:(function(){window.open('$base?url='"
        "+encodeURIComponent(location.href)"
        "+'&token=${Uri.encodeQueryComponent(token)}&response=html',"
        "'downie4','width=420,height=180')})()";
  }
}
