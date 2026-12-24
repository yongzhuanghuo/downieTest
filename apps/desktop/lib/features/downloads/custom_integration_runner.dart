import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/engine/ytdlp_runner.dart';
import '../../core/platform/webview2.dart';
import '../../core/sites/custom_integration.dart';
import '../../core/sites/plugin_registry.dart';
import '../../core/storage/site_cookies.dart';
import '../../data/models/video_info.dart';
import '../../shared/routes/navigator_key.dart';
import '../../shared/theme/design_tokens.dart';
import 'webview_anti_debug.dart';

/// 一次自定义集成的执行结果。
class CustomIntegrationRun {
  final List<CustomIntegrationReport> reports;
  final String pageTitle;
  final String finalUrl;
  final String userAgent;
  final String? error;

  const CustomIntegrationRun({
    required this.reports,
    required this.pageTitle,
    required this.finalUrl,
    required this.userAgent,
    this.error,
  });
}

/// 在 WebView 里执行用户自定义集成，返回可入队的 [VideoInfo]。
///
/// 失败（无结果/超时/取消）返回 null，调用方继续走通用 HTML → yt-dlp。
Future<VideoInfo?> runCustomIntegration({
  required CustomIntegration integration,
  required String url,
  String referer = '',
  int embedDepth = 0,
}) async {
  final context = rootNavigatorKey.currentContext;
  if (context == null) return null;
  if (Platform.isWindows && !isWebView2Available()) {
    debugPrint('[自定义集成] WebView2 不可用，跳过 ${integration.name}');
    return null;
  }
  // 和站点登录窗口一样用 showGeneralDialog：showDialog 的缩放转场会让
  // macOS WKWebView 的点击坐标偏移。
  final run = await showGeneralDialog<CustomIntegrationRun>(
    context: context,
    barrierDismissible: false,
    barrierLabel: '自定义集成',
    barrierColor: Colors.black26,
    transitionDuration: Duration.zero,
    pageBuilder: (_, __, ___) => Center(
      child: _CustomIntegrationDialog(
        integration: integration,
        url: url,
        referer: referer,
      ),
    ),
    transitionBuilder: (_, __, ___, child) => child,
  );
  if (run == null) return null;
  if (run.error != null && run.error!.trim().isNotEmpty) {
    unawaited(CustomIntegrationLog.add('${integration.name}: ${run.error}'));
  }
  if (run.reports.isEmpty) return null;

  final cookie = await SiteCookies.loadCookieHeaderForUrl(run.finalUrl);
  final direct = videoInfoFromIntegration(
    pageUrl: run.finalUrl,
    pageTitle: run.pageTitle,
    reports: run.reports,
    userAgent: run.userAgent,
    cookie: cookie,
    extractor: 'GenericWeb',
    connectionLimit: integration.matchedResourceConnectionLimit,
  );
  if (direct != null) return direct;

  // reportEmbeddedDownload：把嵌入页面交给内置插件或 yt-dlp 继续解析。
  for (final report in run.reports.where((r) => r.embedded)) {
    if (embedDepth >= 3) break;
    final resolved = await _resolveEmbeddedReport(
      report,
      referer: run.finalUrl,
      depth: embedDepth + 1,
    );
    if (resolved != null) return resolved;
  }
  return null;
}

Future<VideoInfo?> _resolveEmbeddedReport(
  CustomIntegrationReport report, {
  required String referer,
  required int depth,
}) async {
  VideoInfo? info;
  final plugin = PluginRegistry.instance.find(report.url);
  if (plugin != null) {
    try {
      info = await plugin.parse(report.url);
    } catch (e) {
      debugPrint('[自定义集成] 内嵌链接插件解析失败 ${report.url}: $e');
    }
  }
  if (info == null) {
    try {
      info = await YtDlpRunner.parse(report.url);
    } catch (e) {
      unawaited(
        CustomIntegrationLog.add('内嵌链接解析失败 ${report.url}: $e'),
      );
      return null;
    }
  }
  return VideoInfo(
    url: report.url,
    title: report.title.isNotEmpty ? report.title : info.title,
    duration: info.duration,
    uploader: report.authors.isNotEmpty ? report.authors.first : info.uploader,
    thumbnail: report.preview.isNotEmpty ? report.preview : info.thumbnail,
    extractor: info.extractor,
    videoId: info.videoId,
    formats: info.formats,
    subtitleLangs: info.subtitleLangs,
    playlistTitle: report.playlistName.isNotEmpty
        ? report.playlistName
        : info.playlistTitle,
    rawJson: info.rawJson,
    loginRecommended: info.loginRecommended,
  );
}

class _CustomIntegrationDialog extends StatefulWidget {
  final CustomIntegration integration;
  final String url;
  final String referer;

  const _CustomIntegrationDialog({
    required this.integration,
    required this.url,
    this.referer = '',
  });

  @override
  State<_CustomIntegrationDialog> createState() =>
      _CustomIntegrationDialogState();
}

class _CustomIntegrationDialogState extends State<_CustomIntegrationDialog> {
  static const String _uaSafari =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15';
  static const String _uaChrome =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  InAppWebViewController? _controller;
  final List<CustomIntegrationReport> _reports = <CustomIntegrationReport>[];
  final List<String> _logs = <String>[];
  String _pageTitle = '';
  String _finalUrl = '';
  String? _error;
  bool _ran = false;
  bool _finished = false;
  Timer? _timeout;
  Timer? _grace;
  bool _timedOut = false;

  String get _userAgent {
    final custom = widget.integration.userAgent.trim();
    if (custom.isNotEmpty) return custom;
    return Platform.isMacOS ? _uaSafari : _uaChrome;
  }

  String get _bridgeJs {
    final context = <String, String>{
      if (widget.referer.trim().isNotEmpty) 'referer': widget.referer.trim(),
    };
    return '''
(function() {
  window.downie = window.downie || {};
  window.downie.context = ${jsonEncode(context)};
  window.downie.log = function(message) {
    try {
      var msg;
      if (message === undefined) {
        msg = 'undefined';
      } else if (message === null) {
        msg = 'null';
      } else if (typeof message === 'string' || message instanceof String) {
        msg = String(message);
      } else {
        try { msg = JSON.stringify(message); } catch (e) { msg = String(message); }
      }
      window.flutter_inappwebview.callHandler('ciLog', msg);
    } catch (e) {}
  };
  window.downie.reportError = function(error) {
    try {
      var msg = String(error === undefined ? 'Unknown error' : error);
      window.flutter_inappwebview.callHandler('ciError', msg);
    } catch (e) {}
  };
  window.downie.reportDownload = function(download) {
    try {
      window.flutter_inappwebview.callHandler(
        'ciDownload', JSON.stringify(download || {}));
    } catch (e) {}
  };
  window.downie.reportEmbeddedDownload = function(download) {
    try {
      window.flutter_inappwebview.callHandler(
        'ciEmbedded', JSON.stringify(download || {}));
    } catch (e) {}
  };
  window.downie.reportDone = function() {
    try { window.flutter_inappwebview.callHandler('ciDone', ''); } catch (e) {}
  };
})();
''';
  }

  @override
  void initState() {
    super.initState();
    _finalUrl = widget.url;
    _startTimeout();
  }

  void _startTimeout() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 60), () {
      if (!mounted || _finished) return;
      if (_reports.isNotEmpty) {
        _finish();
      } else {
        unawaited(CustomIntegrationLog.add('${widget.integration.name} 执行超时（60 秒）'));
        setState(() => _timedOut = true);
      }
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _grace?.cancel();
    super.dispose();
  }

  void _log(String message) {
    final line = message.trim();
    if (line.isEmpty) return;
    if (mounted) {
      setState(() {
        _logs.add(line);
        if (_logs.length > 30) _logs.removeAt(0);
      });
    }
    unawaited(CustomIntegrationLog.add('${widget.integration.name}: $line'));
  }

  String _resolveUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return value;
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) return value;
    final base = Uri.tryParse(_finalUrl);
    if (base != null && base.hasScheme) {
      return base.resolveUri(uri ?? Uri(path: value)).toString();
    }
    return value;
  }

  void _addReport(Object? raw, {bool embedded = false}) {
    final report = CustomIntegrationReport.fromJson(
      raw,
      baseUrl: _finalUrl,
      embedded: embedded,
    );
    if (report == null) {
      _log('上报内容无法识别: $raw');
      return;
    }
    _log(embedded ? '上报内嵌页面 ${report.url}' : '上报 ${report.url}');
    if (_reports.any((r) => r.url == report.url && r.embedded == embedded)) {
      return;
    }
    setState(() {
      _reports.add(report);
      _timedOut = false;
    });
    // 很多脚本只报下载不调 reportDone；收到结果后再等 1.5 秒就收尾。
    _grace?.cancel();
    _grace = Timer(const Duration(milliseconds: 1500), _finish);
  }

  void _handleError(String error) {
    final msg = error.trim().isEmpty ? '自定义集成执行失败' : error.trim();
    _log('错误: $msg');
    if (!mounted || _finished) return;
    setState(() {
      _error = msg;
      _timedOut = false;
    });
    _finish(error: msg);
  }

  void _addResource(String raw) {
    final url = _resolveUrl(raw);
    if (url.isEmpty) return;
    if (!widget.integration.matchesResource(url)) return;
    if (_finished) return;
    _log('资源检测命中: $url');
    final report = CustomIntegrationReport(
      url: url,
      title: _pageTitle.isNotEmpty ? _pageTitle : widget.integration.name,
    );
    setState(() {
      _reports
        ..clear()
        ..add(report);
      _timedOut = false;
    });
    _finish();
  }

  void _finish({String? error}) {
    if (_finished || !mounted) return;
    _finished = true;
    debugPrint('[自定义集成] 结束，上报 ${_reports.length} 个媒体');
    _timeout?.cancel();
    _grace?.cancel();
    final title = _pageTitle.isNotEmpty
        ? _pageTitle
        : widget.integration.name;
    Navigator.of(context).pop(
      CustomIntegrationRun(
        reports: List.unmodifiable(_reports),
        pageTitle: title,
        finalUrl: _finalUrl,
        userAgent: _userAgent,
        error: error ?? _error,
      ),
    );
  }

  Future<void> _refreshPageInfo() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      final title = await controller.getTitle();
      if (title != null && title.isNotEmpty) _pageTitle = title;
      final current = await controller.getUrl();
      if (current != null) _finalUrl = current.toString();
    } catch (_) {}
  }

  Future<void> _runIntegration() async {
    if (widget.integration.executionType ==
        IntegrationExecutionType.resourceDetection) {
      await _runResourceDetection();
      return;
    }
    final controller = _controller;
    if (controller == null) return;
    await _refreshPageInfo();
    _log('执行脚本: ${widget.integration.name}');
    final code = '''
(function() {
  try {
    ${widget.integration.js}
  } catch (e) {
    try {
      window.flutter_inappwebview.callHandler(
        'ciError', String((e && e.stack) || e));
    } catch (_) {}
  }
})();
''';
    try {
      await controller.evaluateJavascript(source: code);
    } catch (e) {
      _log('执行失败: $e');
      if (mounted) setState(() => _error = '执行失败：$e');
    }
  }

  Future<void> _runResourceDetection() async {
    final controller = _controller;
    if (controller == null) return;
    await _refreshPageInfo();
    _log(
      '资源检测启动: scope=${widget.integration.resourceDetectionScope.id}, '
      'matching=${widget.integration.resourceDetectionMatching.id}, '
      'match=${widget.integration.resourceDetectionMatch}',
    );
    const probe = r'''
(function() {
  if (window.__downieResourceProbe) {
    try { window.__downieResourceProbeScan && window.__downieResourceProbeScan(); } catch (e) {}
    return;
  }
  var seen = {};
  function report(url) {
    try {
      if (!url) return;
      var s = String(url);
      if (seen[s]) return;
      seen[s] = true;
      window.flutter_inappwebview.callHandler('ciResource', s);
    } catch (e) {}
  }
  function scan() {
    try {
      var entries = performance.getEntriesByType('resource') || [];
      for (var i = 0; i < entries.length; i++) {
        var entry = entries[i];
        if (entry && entry.name) report(entry.name);
      }
      var media = document.querySelectorAll('video, audio, source');
      for (var j = 0; j < media.length; j++) {
        var el = media[j];
        var src = el.currentSrc || el.src || el.getAttribute('src');
        if (src) report(src);
      }
    } catch (e) {}
  }
  window.__downieResourceProbe = true;
  window.__downieResourceProbeScan = scan;
  scan();
  setInterval(scan, 500);
})();
''';
    try {
      await controller.evaluateJavascript(source: probe);
    } catch (e) {
      _log('资源检测启动失败: $e');
      if (mounted) setState(() => _error = '资源检测启动失败：$e');
    }
  }

  void _retry() {
    _finished = false;
    _ran = false;
    _timedOut = false;
    _error = null;
    _reports.clear();
    _grace?.cancel();
    _startTimeout();
    unawaited(_runIntegration());
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final panel = dark ? AppTokens.panel : AppTokens.panelLight;
    final divider = dark ? AppTokens.divider : AppTokens.dividerLight;
    final text = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : AppTokens.textSecondaryLight;
    final isResourceDetection = widget.integration.executionType ==
        IntegrationExecutionType.resourceDetection;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: Container(
        width: 560,
        height: 420,
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(AppRadius.window),
          border: Border.all(color: divider),
          boxShadow: const [
            BoxShadow(
              color: Color(0x55000000),
              blurRadius: 28,
              offset: Offset(0, 12),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              color: dark ? AppTokens.titleBar : AppTokens.titleBarLight,
              child: Row(
                children: [
                  Icon(Icons.extension_outlined, size: 16,
                      color: secondary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '自定义集成：${widget.integration.name}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: text,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: divider),
            Expanded(
              child: InAppWebView(
                initialUrlRequest: URLRequest(
                  url: WebUri(widget.url),
                  headers: const {},
                ),
                initialSettings: InAppWebViewSettings(
                  userAgent: _userAgent,
                  javaScriptEnabled: true,
                  javaScriptCanOpenWindowsAutomatically: true,
                  supportMultipleWindows: true,
                  mediaPlaybackRequiresUserGesture: false,
                ),
                initialUserScripts: UnmodifiableListView<UserScript>([
                  UserScript(
                    source: kWebViewAntiDebugJs,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                  UserScript(
                    source: _bridgeJs,
                    injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  ),
                ]),
                onWebViewCreated: (controller) {
                  _controller = controller;
                  debugPrint('[自定义集成] WebView created ${widget.url}');
                  controller.addJavaScriptHandler(
                    handlerName: 'ciDownload',
                    callback: (args) {
                      if (args.isNotEmpty) _addReport(args.first);
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'ciEmbedded',
                    callback: (args) {
                      if (args.isNotEmpty) {
                        _addReport(args.first, embedded: true);
                      }
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'ciResource',
                    callback: (args) {
                      if (args.isNotEmpty) {
                        _addResource(args.first.toString());
                      }
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'ciDone',
                    callback: (args) {
                      _finish();
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'ciLog',
                    callback: (args) {
                      if (args.isNotEmpty) _log(args.first.toString());
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'ciError',
                    callback: (args) {
                      if (args.isNotEmpty) {
                        _handleError(args.first.toString());
                      }
                      return null;
                    },
                  );
                },
                onLoadStart: (controller, url) {
                  debugPrint('[自定义集成] loadStart $url');
                },
                onLoadStop: (controller, url) {
                  debugPrint('[自定义集成] loadStop $url');
                  if (url != null) _finalUrl = url.toString();
                  if (_ran) return;
                  _ran = true;
                  final delay = widget.integration.postLoadDelayMs;
                  Future<void>.delayed(
                    Duration(milliseconds: delay.clamp(0, 60000)),
                    _runIntegration,
                  );
                },
              ),
            ),
            Divider(height: 1, color: divider),
            Container(
              height: 36,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  if (_error != null)
                    Expanded(
                      child: Text(
                        _error!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppTokens.error,
                        ),
                      ),
                    )
                  else if (_reports.isNotEmpty)
                    Expanded(
                      child: Text(
                        '已捕获 ${_reports.length} 个媒体',
                        style: TextStyle(fontSize: 11, color: secondary),
                      ),
                    )
                  else if (_timedOut)
                    Expanded(
                      child: Text(
                        '没有捕获到媒体。站点可能有验证码或需登录，完成后点「重试」',
                        maxLines: 2,
                        style: TextStyle(fontSize: 11, color: secondary),
                      ),
                    )
                  else
                    Expanded(
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 1.6),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _logs.isNotEmpty
                                  ? _logs.last
                                  : (isResourceDetection
                                        ? '正在匹配页面资源…'
                                        : '正在执行集成脚本…'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: secondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  TextButton(
                    onPressed: _retry,
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
