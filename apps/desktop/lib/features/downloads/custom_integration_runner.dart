import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../core/platform/webview2.dart';
import '../../core/sites/custom_integration.dart';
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

  const CustomIntegrationRun({
    required this.reports,
    required this.pageTitle,
    required this.finalUrl,
    required this.userAgent,
  });
}

/// 在 WebView 里执行用户自定义集成，返回可入队的 [VideoInfo]。
///
/// 失败（无结果/超时/取消）返回 null，调用方继续走通用 HTML → yt-dlp。
Future<VideoInfo?> runCustomIntegration({
  required CustomIntegration integration,
  required String url,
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
      ),
    ),
    transitionBuilder: (_, __, ___, child) => child,
  );
  if (run == null || run.reports.isEmpty) return null;

  final cookie = await SiteCookies.loadCookieHeaderForUrl(run.finalUrl);
  return videoInfoFromIntegration(
    pageUrl: run.finalUrl,
    pageTitle: run.pageTitle,
    reports: run.reports,
    userAgent: run.userAgent,
    cookie: cookie,
    extractor: 'GenericWeb',
  );
}

class _CustomIntegrationDialog extends StatefulWidget {
  final CustomIntegration integration;
  final String url;

  const _CustomIntegrationDialog({
    required this.integration,
    required this.url,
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

  static const String _bridgeJs = r'''
(function() {
  window.downie = window.downie || {};
  window.downie.reportDownload = function(download) {
    try {
      window.flutter_inappwebview.callHandler(
        'ciDownload', JSON.stringify(download || {}));
    } catch (e) {}
  };
  window.downie.reportDone = function() {
    try { window.flutter_inappwebview.callHandler('ciDone', ''); } catch (e) {}
  };
})();
''';

  InAppWebViewController? _controller;
  final List<CustomIntegrationReport> _reports = <CustomIntegrationReport>[];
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

  @override
  void initState() {
    super.initState();
    _finalUrl = widget.url;
    _timeout = Timer(const Duration(seconds: 30), () {
      if (!mounted || _finished) return;
      if (_reports.isNotEmpty) {
        _finish();
      } else {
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

  void _addReport(Object? raw) {
    final report = CustomIntegrationReport.fromJson(raw, baseUrl: _finalUrl);
    if (report == null) {
      debugPrint('[自定义集成] 上报内容无法识别: $raw');
      return;
    }
    debugPrint('[自定义集成] 上报 ${report.url}');
    if (_reports.any((r) => r.url == report.url)) return;
    setState(() {
      _reports.add(report);
      _timedOut = false;
    });
    // 很多脚本只报下载不调 reportDone；收到结果后再等 1.5 秒就收尾。
    _grace?.cancel();
    _grace = Timer(const Duration(milliseconds: 1500), _finish);
  }

  void _finish() {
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
      ),
    );
  }

  Future<void> _runIntegration() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      final title = await controller.getTitle();
      if (title != null && title.isNotEmpty) _pageTitle = title;
      final current = await controller.getUrl();
      if (current != null) _finalUrl = current.toString();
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
      debugPrint('[自定义集成] 执行脚本: ${widget.integration.name}');
      await controller.evaluateJavascript(source: code);
    } catch (e) {
      debugPrint('[自定义集成] 执行失败: $e');
      if (mounted) setState(() => _error = '执行失败：$e');
    }
  }

  void _retry() {
    _finished = false;
    _ran = false;
    _timedOut = false;
    _error = null;
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 30), () {
      if (!mounted || _finished) return;
      if (_reports.isNotEmpty) {
        _finish();
      } else {
        setState(() => _timedOut = true);
      }
    });
    _runIntegration();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final panel = dark ? AppTokens.panel : AppTokens.panelLight;
    final divider = dark ? AppTokens.divider : AppTokens.dividerLight;
    final text = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : AppTokens.textSecondaryLight;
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
                    handlerName: 'ciDone',
                    callback: (args) {
                      _finish();
                      return null;
                    },
                  );
                  controller.addJavaScriptHandler(
                    handlerName: 'ciError',
                    callback: (args) {
                      if (args.isNotEmpty && mounted) {
                        setState(() => _error = args.first.toString());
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
                    Duration(milliseconds: delay.clamp(0, 15000)),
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
                          Text(
                            '正在执行集成脚本…',
                            style: TextStyle(fontSize: 11, color: secondary),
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
