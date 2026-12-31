import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/webview2.dart';
import '../../macos/mac_window_bridge.dart';
import '../../core/platform/window_close_coordinator.dart';
import '../../core/sites/plugin_registry.dart';
import '../../core/sites/search_engines.dart';
import '../../core/sites/uge_media_probe.dart';
import '../../core/storage/settings_storage.dart';
import '../../core/storage/uge_store.dart';
import '../../features/help/help_content.dart';
import '../../features/help/help_window.dart';
import '../../features/settings/settings_provider.dart';
import '../../shared/theme/design_tokens.dart';
import 'uge_scripts.dart';
import 'webview_anti_debug.dart';

const Color _ugeAccent = Color(0xFF0A84FF);

/// Windows 不提供 macOS Safari UA；返回当前平台可选的 UA 预设顺序。
@visibleForTesting
List<String> ugeUaModesForPlatform({required bool isMacOS}) => isMacOS
    ? const ['macos', 'ios', 'chrome', 'custom']
    : const ['chrome', 'ios', 'custom'];

String _ugeUaModeLabel(String mode) {
  switch (mode) {
    case 'macos':
      return 'macOS';
    case 'ios':
      return 'iOS';
    case 'chrome':
      return 'Chrome';
    case 'custom':
      return '自定义';
    default:
      return mode;
  }
}

/// 用户自定义视频提取抓到的媒体地址
@immutable
class CapturedMedia {
  final String url;
  final String kind; // hls / dash / direct
  final String pageUrl;
  final String title;
  final String referer;
  final String cookie;
  final String userAgent;

  const CapturedMedia({
    required this.url,
    required this.kind,
    required this.pageUrl,
    required this.title,
    required this.referer,
    required this.cookie,
    this.userAgent = '',
  });

  Map<String, dynamic> toJson() => {
    'url': url,
    'kind': kind,
    'pageUrl': pageUrl,
    'title': title,
    'referer': referer,
    'cookie': cookie,
    'userAgent': userAgent,
  };

  factory CapturedMedia.fromJson(Map<String, dynamic> json) {
    return CapturedMedia(
      url: (json['url'] as String?) ?? '',
      kind: (json['kind'] as String?) ?? 'direct',
      pageUrl: (json['pageUrl'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      referer: (json['referer'] as String?) ?? '',
      cookie: (json['cookie'] as String?) ?? '',
      userAgent: (json['userAgent'] as String?) ?? '',
    );
  }
}

/// 点击行内「+」/「添加全部」时的入队回调。
/// 返回 null 表示成功，返回字符串表示错误信息。
typedef UgeEnqueue = Future<String?> Function(CapturedMedia media);

/// 一次自定义提取会话。面板关闭时通过 [completer] 把结果交还调用方。
class UgePanelRequest {
  UgePanelRequest({
    required this.url,
    this.auto = false,
    this.onAdd,
    this.onQueuePage,
    this.environment,
  });

  final String url;
  final bool auto;
  final UgeEnqueue? onAdd;
  final Future<void> Function(String url)? onQueuePage;
  final WebViewEnvironment? environment;
  final Completer<List<CapturedMedia>?> completer = Completer();
  VoidCallback? closeHandler;
  bool isClosed = false;
}

/// 进程级单例：同一时间只保留一个自定义提取面板。
class UgePanelController extends ChangeNotifier {
  UgePanelController._();

  static final UgePanelController instance = UgePanelController._();

  UgePanelRequest? _current;

  UgePanelRequest? get current => _current;
  bool get isOpen => _current != null;

  Future<List<CapturedMedia>?> open(UgePanelRequest request) {
    final previous = _current;
    if (previous != null && !previous.isClosed) {
      previous.closeHandler = null;
      _finish(previous, null);
    }
    _current = request;
    notifyListeners();
    return request.completer.future;
  }

  void close(UgePanelRequest request, List<CapturedMedia>? pending) {
    if (request.isClosed) return;
    _finish(request, pending);
    if (identical(_current, request)) {
      _current = null;
      notifyListeners();
    }
  }

  /// Escape / Cmd+W：优先交给面板自己的关闭逻辑。
  void requestClose() {
    final request = _current;
    if (request == null) return;
    final handler = request.closeHandler;
    if (handler != null) {
      handler();
    } else {
      close(request, null);
    }
  }

  void _finish(UgePanelRequest request, List<CapturedMedia>? pending) {
    if (request.isClosed) return;
    request.isClosed = true;
    if (!request.completer.isCompleted) request.completer.complete(pending);
  }
}

enum _SidebarMode { links, images, subtitles }

class _CapturedItem {
  final String url;
  final String host;
  final String pageUrl;
  String pageTitle;
  final String userAgent;
  final String source;

  /// hls / dash / direct / audio / image / subtitle / unknown
  String kind;

  String contentType;
  String title;
  String? customTitle;
  int width;
  int height;
  int? bytes;
  String? filename;
  UgeHlsManifest? manifest;

  /// 探测阶段解析出的可下载地址（例如 OSS 预览代理）；为空时用 [url]。
  String? downloadUrl;

  /// 用户手动改过媒体类型后，探测结果不再覆盖 kind。
  bool kindOverridden = false;
  bool probeRequested = false;
  bool downloaded = false;

  _CapturedItem({
    required this.url,
    required this.kind,
    required this.host,
    required this.title,
    this.pageUrl = '',
    this.pageTitle = '',
    this.userAgent = '',
    this.source = '',
    this.contentType = '',
    this.width = 0,
    this.height = 0,
    this.bytes,
  });

  String get displayTitle {
    final custom = customTitle?.trim() ?? '';
    return custom.isNotEmpty ? custom : title;
  }

  String get referer => pageUrl;
}

/// Downie 4 User-Guided Extraction 的 1:1 窗口。
///
/// 结构来自 XUGuidedExtractionWindowController.nib：
/// - 顶部 Safari 式地址栏（后退/前进、书签、地址、帮助、右侧工具按钮）
/// - 左侧 WKWebView；右侧 300pt 捕获栏（48pt 行、底部搜索/添加全部/清除）
/// - 独立窗口尺寸 1100×548、最小 1010×500，支持边栏开关
class WebCaptureDialog extends ConsumerStatefulWidget {
  final String url;

  /// 自动模式：页面加载后自动选择最佳媒体。
  final bool auto;

  /// 行内添加时直接入队；为空则关闭窗口后把已选列表返回给调用方。
  final UgeEnqueue? onAdd;

  /// 「直接支持此链接」横幅的「添加到队列」回调。
  final Future<void> Function(String url)? onQueuePage;

  final WebViewEnvironment? environment;

  /// 由 [UgePanelController] 传入；为空表示按旧方式直接压路由（仅兼容旧调用）。
  final UgePanelRequest? request;

  const WebCaptureDialog({
    super.key,
    this.url = '',
    this.environment,
    this.auto = false,
    this.onAdd,
    this.onQueuePage,
    this.request,
  });

  /// 打开完整 UGE 窗口；返回关闭时已选择但未直接入队的媒体。
  static Future<List<CapturedMedia>?> show(
    BuildContext context,
    String url, {
    bool auto = false,
    UgeEnqueue? onAdd,
    Future<void> Function(String url)? onQueuePage,
  }) async {
    if (Platform.isMacOS || Platform.isWindows) {
      final result = await MacWindowBridge.instance.openUge(
        url: url,
        auto: auto,
        onAdd: onAdd,
        onQueuePage: onQueuePage,
      );
      if (result != null) return result;
      debugPrint('[UGE] 独立窗口创建失败，回退到主窗口面板');
    }
    WebViewEnvironment? env;
    if (Platform.isWindows) {
      try {
        final dir = await SettingsStorage.getStorageDir();
        env = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: '${dir.path}\\WebView2',
          ),
        );
      } catch (e) {
        debugPrint('[UGE] WebView2 环境创建失败: $e');
      }
    }
    if (!context.mounted) return null;
    return UgePanelController.instance.open(
      UgePanelRequest(
        url: url,
        environment: env,
        auto: auto,
        onAdd: onAdd,
        onQueuePage: onQueuePage,
      ),
    );
  }

  @override
  ConsumerState<WebCaptureDialog> createState() => _WebCaptureDialogState();
}

class _WebCaptureDialogState extends ConsumerState<WebCaptureDialog> {
  static const String _uaSafari =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15';
  static const String _uaChrome =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/126.0.0.0 Safari/537.36';
  static const String _uaMobile =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 '
      'Mobile/15E148 Safari/604.1';
  static const MethodChannel _windowBridge =
      MethodChannel('downie4/window_bridge');

  final _addressController = TextEditingController();
  final _addressFocus = FocusNode();
  final GlobalKey _addressBarKey = GlobalKey();
  final TextEditingController _customUaController = TextEditingController();
  final _searchController = TextEditingController();

  InAppWebViewController? _webController;
  bool _webView2Missing = false;
  bool _closing = false;
  bool _loading = false;
  double _progress = 0;

  bool _canBack = false;
  bool _canForward = false;
  bool _muted = false;
  bool _sidebarVisible = true;
  bool _popupsEnabled = false;
  bool _compatibility = true;
  bool _mergeHls = true;
  bool _warnOnClose = true;
  int _imageClearingMode = 0;
  int _imageSortingMode = 0;
  String _customUa = '';
  // macOS 的 WKWebView 必须用 Safari UA；伪装 Chrome UA 会让 TikTok
  // 按 Chromium 路径渲染，页面可能只剩骨架、不初始化播放器。
  String _uaMode = Platform.isMacOS ? 'macos' : 'chrome';
  String _pageUrl = '';
  String _title = '';
  int _blockedPopups = 0;
  String _loadError = '';
  bool _suppressCloseWarning = false;
  bool _confirmingClose = false;
  int _webViewGeneration = 0;

  _SidebarMode _mode = _SidebarMode.links;
  final Map<String, _CapturedItem> _links = <String, _CapturedItem>{};
  final Map<String, _CapturedItem> _images = <String, _CapturedItem>{};
  final Map<String, _CapturedItem> _subtitles = <String, _CapturedItem>{};
  final Set<String> _added = <String>{};
  final Set<String> _adding = <String>{};
  final Set<String> _downloadingAssets = <String>{};
  final Set<String> _downloadedAssets = <String>{};
  final Map<String, double> _assetProgress = <String, double>{};
  final Map<String, Future<UgeProbeResult?>> _probeFutures =
      <String, Future<UgeProbeResult?>>{};
  final List<CapturedMedia> _pending = <CapturedMedia>[];
  List<UgeBookmark> _bookmarks = <UgeBookmark>[];
  final Set<String> _dismissedBanners = <String>{};
  OverlayEntry? _popover;
  OverlayEntry? _historyOverlay;
  bool _addingAll = false;
  String? _resolvedProxy;
  DateTime _proxyResolvedAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool _autoMode = false;
  bool _autoActive = false;
  DateTime? _autoStartedAt;
  DateTime? _firstMediaAt;
  Timer? _autoTimer;
  String? _queuedOpenUrl;

  final Map<String, String> _cookieCache = <String, String>{};
  final Map<String, Future<Uint8List?>> _imageByteFutures =
      <String, Future<Uint8List?>>{};
  final Set<String> _manifestRequested = <String>{};
  final ValueNotifier<bool> _mutedNotifier = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    _pageUrl = widget.url;
    _addressController.text = widget.url;
    _webView2Missing = !isWebView2Available();
    _searchController.addListener(_onSearchChanged);
    _addressController.addListener(_onAddressChanged);
    _addressFocus.addListener(_onAddressFocusChanged);
    final store = UgeStore.instance;
    if (store.loaded) {
      _applyPersistedState(store.state);
    } else {
      unawaited(store.ensureLoaded().then((_) {
        if (!mounted) return;
        setState(() => _applyPersistedState(store.state));
      }));
    }
    if (!_webView2Missing && widget.url.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _addressFocus.requestFocus();
      });
    }
    _autoMode = widget.auto;
    if (_autoMode && !_webView2Missing) {
      _startAuto();
    }
    final request = widget.request;
    if (request != null) {
      request.closeHandler = _handleCloseRequest;
      WindowCloseCoordinator.instance.push(this, _handleCloseRequest);
    } else {
      _windowBridge.setMethodCallHandler(_onWindowBridgeCall);
      unawaited(
        _windowBridge.invokeMethod<void>('ugeReady').catchError((_) {}),
      );
    }
  }

  void _startAuto() {
    _autoTimer?.cancel();
    _autoActive = true;
    _autoStartedAt = DateTime.now();
    _firstMediaAt = null;
    _autoTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _tickAuto(),
    );
  }

  void _stopAuto() {
    _autoActive = false;
    _autoTimer?.cancel();
    _autoTimer = null;
  }

  Future<dynamic> _onWindowBridgeCall(MethodCall call) async {
    if (call.method == 'requestClose') {
      _handleCloseRequest();
    } else if (call.method == 'openUge') {
      final args = call.arguments;
      final map = args is Map
          ? Map<String, dynamic>.from(args)
          : const <String, dynamic>{};
      _handleExternalOpen(
        map['url']?.toString() ?? '',
        map['auto'] == true,
      );
    }
    return null;
  }

  /// 预热窗口复用：原生创建窗口后通过通道补发 URL/自动模式。
  void _handleExternalOpen(String rawUrl, bool auto) {
    if (!mounted) return;
    if (auto && !_autoMode) {
      _autoMode = true;
      if (!_webView2Missing) _startAuto();
    } else if (!auto && _autoMode) {
      _autoMode = false;
      _stopAuto();
    }
    final target = rawUrl.trim();
    if (target.isEmpty) {
      if (mounted) setState(() {});
      return;
    }
    if (_webController == null) {
      _queuedOpenUrl = target;
      _addressController.text = target;
      if (mounted) setState(() {});
      return;
    }
    unawaited(_navigate(target));
  }

  void _applyPersistedState(UgePersistedState state) {
    final prefs = state.preferences;
    if (prefs.userAgentMode.isNotEmpty) {
      _uaMode = _normalizeUaMode(prefs.userAgentMode);
    }
    _customUa = prefs.customUserAgent;
    _customUaController.text = _customUa;
    _popupsEnabled = prefs.popupsEnabled;
    _compatibility = prefs.compatibilityLayer;
    _mergeHls = prefs.mergeHlsStreams;
    _muted = prefs.muted;
    _mutedNotifier.value = _muted;
    _sidebarVisible = prefs.sidebarVisible;
    _warnOnClose = prefs.warnOnClose;
    _imageClearingMode = prefs.imageClearingMode;
    _imageSortingMode = prefs.imageSortingMode;
    _bookmarks = List<UgeBookmark>.of(state.bookmarks);
  }

  UgePreferences get _currentPrefs => UgePreferences(
        userAgentMode: _uaMode,
        customUserAgent: _customUa,
        popupsEnabled: _popupsEnabled,
        compatibilityLayer: _compatibility,
        mergeHlsStreams: _mergeHls,
        muted: _muted,
        sidebarVisible: _sidebarVisible,
        warnOnClose: _warnOnClose,
        imageClearingMode: _imageClearingMode,
        imageSortingMode: _imageSortingMode,
      );

  void _persistPrefs() {
    unawaited(UgeStore.instance.setPreferences(_currentPrefs));
  }

  @override
  void dispose() {
    widget.request?.closeHandler = null;
    _autoTimer?.cancel();
    _closePopover();
    _closeHistoryOverlay();
    _searchController.removeListener(_onSearchChanged);
    _addressController.removeListener(_onAddressChanged);
    _addressFocus.removeListener(_onAddressFocusChanged);
    _addressController.dispose();
    _addressFocus.dispose();
    _customUaController.dispose();
    _searchController.dispose();
    _mutedNotifier.dispose();
    if (widget.request == null) {
      _windowBridge.setMethodCallHandler(null);
    }
    WindowCloseCoordinator.instance.pop(this);
    super.dispose();
  }

  void _handleCloseRequest() {
    if (!_closing) {
      _close();
    }
  }

  int _unaddedCount() {
    final owners = _variantOwners();
    var count = 0;
    for (final item in _links.values) {
      if (_mergeHls && owners.containsKey(item.url)) continue;
      if (item.kind == 'unknown') continue;
      if (!_added.contains(item.url)) count++;
    }
    return count;
  }

  void _close() {
    if (_closing || !mounted || _confirmingClose) return;
    if (!_warnOnClose || _suppressCloseWarning || _unaddedCount() == 0) {
      _finishClose();
      return;
    }
    _confirmingClose = true;
    _closePopover();
    _closeHistoryOverlay();
    unawaited(_confirmClose());
  }

  Future<void> _confirmClose() async {
    try {
      final count = _unaddedCount();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('关闭用户自定义提取？'),
          content: Text('还有 $count 个结果尚未加入下载队列，确定要关闭吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('关闭'),
            ),
          ],
        ),
      );
      if (ok == true) _finishClose();
    } finally {
      _confirmingClose = false;
      if (mounted) setState(() {});
    }
  }

  void _finishClose() {
    if (_closing || !mounted) return;
    _closing = true;
    _closePopover();
    _closeHistoryOverlay();
    final pending = List<CapturedMedia>.of(_pending);
    final request = widget.request;
    if (request != null) {
      // 面板从主窗口外壳移除后 dispose 会解除 preventClose。
      UgePanelController.instance.close(request, pending);
    } else {
      Navigator.of(context).pop<List<CapturedMedia>>(pending);
    }
  }

  void _onSearchChanged() {
    if (mounted) setState(() {});
  }

  void _onAddressChanged() {
    if (mounted) setState(() {});
    if (!_addressFocus.hasFocus) return;
    final text = _addressController.text.trim();
    if (text.isEmpty || text == _pageUrl) {
      _closeHistoryOverlay();
    } else if (_historyOverlay != null) {
      _historyOverlay?.markNeedsBuild();
    } else {
      _showHistoryOverlay();
    }
  }

  void _onAddressFocusChanged() {
    if (_addressFocus.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_addressFocus.hasFocus) return;
        final text = _addressController.text;
        if (text.isNotEmpty) {
          _addressController.selection =
              TextSelection(baseOffset: 0, extentOffset: text.length);
        }
      });
    }
  }

  String get _query => _searchController.text.trim().toLowerCase();

  String _normalizeUaMode(String mode) {
    switch (mode) {
      case 'macos':
      case 'safari':
        return Platform.isMacOS ? 'macos' : 'chrome';
      case 'ios':
      case 'mobile':
        return 'ios';
      case 'custom':
        return 'custom';
      case 'chrome':
      case 'default':
        return 'chrome';
      default:
        return Platform.isMacOS ? 'macos' : 'chrome';
    }
  }

  String _currentUa() {
    switch (_uaMode) {
      case 'macos':
      case 'safari':
        return _uaSafari;
      case 'ios':
      case 'mobile':
        return _uaMobile;
      case 'chrome':
      case 'default':
        return _uaChrome;
      case 'custom':
        final custom = _customUa.trim();
        if (custom.isNotEmpty) return custom;
        return Platform.isMacOS ? _uaSafari : _uaChrome;
      default:
        return Platform.isMacOS ? _uaSafari : _uaChrome;
    }
  }

  void _syncPopupFlag() {
    unawaited(_webController?.evaluateJavascript(
      source: 'window.__ugeAllowPopups = ${_popupsEnabled ? 'true' : 'false'};',
    ));
  }

  Future<void> _applyUa({bool reload = true}) async {
    final ua = _currentUa();
    try {
      await _webController?.setSettings(
        settings: InAppWebViewSettings(
          userAgent: ua,
          javaScriptEnabled: true,
          javaScriptCanOpenWindowsAutomatically: _popupsEnabled,
          // 关闭“允许弹出窗口”时让 window.open 返回 null，站点会退化到
          // 当前窗口打开登录页（freedrama 等 OAuth 流程自带这个 fallback）。
          supportMultipleWindows: _popupsEnabled,
          mediaPlaybackRequiresUserGesture: false,
        ),
      );
      if (reload) await _webController?.reload();
    } catch (e) {
      debugPrint('[UGE] 应用浏览器设置失败: $e');
    }
  }

  Future<void> _navigate(String input) async {
    final value = input.trim();
    if (value.isEmpty) return;
    final engine = ref.read(settingsProvider).searchEngine;
    final target = resolveAddressInput(value, engineId: engine);
    if (target.isEmpty) return;
    _closeHistoryOverlay();
    // 地址栏直接输入媒体链接：直接进入捕获列表，不再让浏览器打开播放器。
    final directKind = UgeMediaClassifier.kindFromUrl(target);
    if (directKind != null) {
      _addressFocus.unfocus();
      _addressController.text = target;
      _captureUrl(target, source: 'address', forcedKind: directKind);
      _toast('已识别到${UgeMediaClassifier.formatLabel(directKind, url: target)}链接');
      if (mounted) setState(() {});
      return;
    }
    debugPrint('[UGE] navigate -> $target (controller=${_webController != null})');
    _addressFocus.unfocus();
    _addressController.text = target;
    if (mounted) setState(() {});
    await _webController?.loadUrl(
      urlRequest: URLRequest(url: WebUri(target)),
    );
  }

  void _syncAddress(String url) {
    if (url == 'about:blank') return;
    _pageUrl = url;
    if (!_addressFocus.hasFocus) {
      _addressController.text = url;
      if (mounted) setState(() {});
    }
  }

  Future<void> _updateNavState() async {
    final c = _webController;
    if (c == null) return;
    try {
      final back = await c.canGoBack();
      final forward = await c.canGoForward();
      if (mounted) {
        setState(() {
          _canBack = back;
          _canForward = forward;
        });
      }
    } catch (_) {}
  }

  Future<void> _goBack() async {
    final c = _webController;
    if (c == null) return;
    if (await c.canGoBack()) await c.goBack();
  }

  Future<void> _goForward() async {
    final c = _webController;
    if (c == null) return;
    if (await c.canGoForward()) await c.goForward();
  }

  Future<void> _reload() async {
    await _webController?.reload();
  }

  Future<void> _toggleMute() async {
    _muted = !_muted;
    _mutedNotifier.value = _muted;
    _persistPrefs();
    if (mounted) setState(() {});
    await _applyMuteToPage();
  }

  Future<void> _applyMuteToPage() async {
    final c = _webController;
    if (c == null) return;
    final flag = _muted ? 'true' : 'false';
    try {
      await c.evaluateJavascript(source: '''
(function() {
  window.__ugeMuted = $flag;
  try {
    document.querySelectorAll("video,audio").forEach(function(m) {
      m.muted = $flag;
    });
  } catch (e) {}
  try {
    for (var i = 0; i < window.frames.length; i++) {
      try { window.frames[i].postMessage({__ugeMute: $flag}, "*"); } catch (e) {}
    }
  } catch (e) {}
})();
''');
    } catch (e) {
      debugPrint('[UGE] 应用静音失败: $e');
    }
  }

  void _toggleSidebar() {
    setState(() => _sidebarVisible = !_sidebarVisible);
    _persistPrefs();
  }

  String _fileName(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return '';
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return '';
    var name = segments.last;
    try {
      name = Uri.decodeComponent(name);
    } catch (_) {}
    if (name.length > 64) name = name.substring(0, 64);
    return name;
  }

  String _extOf(String url) {
    final name = _fileName(url);
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  void _onMedia(String raw) {
    if (raw.isEmpty) return;
    Map<String, dynamic> data;
    if (raw.startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return;
        data = Map<String, dynamic>.from(decoded);
      } catch (_) {
        return;
      }
    } else {
      data = <String, dynamic>{'url': raw};
    }
    final url = data['url']?.toString().trim() ?? '';
    if (url.isEmpty) return;
    final contentType = data['contentType']?.toString() ?? '';
    final lengthNum = data['contentLength'];
    final contentLength = lengthNum is num ? lengthNum.toInt() : 0;
    final source = data['source']?.toString() ?? '';
    final kindHint = data['kind']?.toString() ?? '';
    final probe = data['probe'] == true;
    final classified = kindHint.isNotEmpty &&
            kindHint != 'unknown'
        ? kindHint
        : (UgeMediaClassifier.kindFromContentType(contentType) ??
            UgeMediaClassifier.kindFromUrl(url));
    if (classified == 'image' || classified == 'subtitle') {
      _onAsset(jsonEncode({
        'kind': classified,
        'url': url,
        'contentType': contentType,
        'title': data['title'] ?? '',
      }));
      return;
    }
    if (classified == null && !probe) return;
    _captureUrl(
      url,
      source: source,
      forcedKind: classified,
      contentType: contentType,
      contentLength: contentLength,
      pageUrl: data['referer']?.toString(),
      pageTitle: data['pageTitle']?.toString(),
      title: data['title']?.toString(),
      probe: probe,
    );
  }

  void _onAsset(String raw) {
    if (!mounted) return;
    Map<String, dynamic> data;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      data = Map<String, dynamic>.from(decoded);
    } catch (_) {
      return;
    }
    final kind = data['kind']?.toString() ?? '';
    if (kind != 'image' && kind != 'subtitle') return;
    _captureUrl(
      data['url']?.toString() ?? '',
      source: 'asset',
      forcedKind: kind,
      contentType: data['contentType']?.toString() ?? '',
      width: (data['width'] as num?)?.toInt() ?? 0,
      height: (data['height'] as num?)?.toInt() ?? 0,
      title: data['title']?.toString(),
      pageUrl: data['referer']?.toString(),
      pageTitle: data['pageTitle']?.toString(),
    );
  }

  void _captureUrl(
    String rawUrl, {
    String source = '',
    String? forcedKind,
    String contentType = '',
    int contentLength = 0,
    int width = 0,
    int height = 0,
    String? title,
    String? pageTitle,
    String? pageUrl,
    String? userAgent,
    bool probe = false,
  }) {
    final url = rawUrl.trim();
    if (url.isEmpty) return;
    if (url.toLowerCase().contains('/__ladder/')) return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return;
    }
    final normalizedType = UgeMediaClassifier.normalizeContentType(contentType);
    final kind = (forcedKind != null && forcedKind.isNotEmpty && forcedKind != 'unknown')
        ? forcedKind
        : (UgeMediaClassifier.kindFromContentType(normalizedType) ??
            UgeMediaClassifier.kindFromUrl(url) ??
            'unknown');
    if (kind == 'image') {
      if ((width > 0 || height > 0) && (width < 120 || height < 80)) return;
      if (_images.length >= 300 && !_images.containsKey(url)) return;
    } else if (kind == 'subtitle') {
      if (_subtitles.length >= 100 && !_subtitles.containsKey(url)) return;
    } else {
      if (_links.length >= 200 && !_links.containsKey(url)) return;
    }
    final effectivePageUrl = (pageUrl != null && pageUrl.isNotEmpty)
        ? pageUrl
        : (_pageUrl.isNotEmpty ? _pageUrl : widget.url);
    final effectivePageTitle =
        (pageTitle != null && pageTitle.isNotEmpty) ? pageTitle : _title;
    final effectiveUa =
        (userAgent != null && userAgent.isNotEmpty) ? userAgent : _currentUa();
    final map = kind == 'image'
        ? _images
        : (kind == 'subtitle' ? _subtitles : _links);
    final existing = map[url];
    if (existing != null) {
      if (!mounted) return;
      setState(() {
        if (normalizedType.isNotEmpty && existing.contentType.isEmpty) {
          existing.contentType = normalizedType;
        }
        if (contentLength > 0 &&
            (existing.bytes == null || existing.bytes! <= 0)) {
          existing.bytes = contentLength;
        }
        if (width > existing.width) existing.width = width;
        if (height > existing.height) existing.height = height;
        if (title != null &&
            title.trim().isNotEmpty &&
            existing.customTitle == null &&
            existing.filename == null) {
          existing.filename = title.trim();
        }
      });
      if (!existing.probeRequested) {
        unawaited(_probeItem(existing, fetchManifest: existing.kind == 'hls'));
      }
      return;
    }
    final item = _CapturedItem(
      url: url,
      kind: kind,
      host: uri.host,
      title: _defaultTitle(url, kind, effectivePageTitle, filename: title),
      pageUrl: effectivePageUrl,
      pageTitle: effectivePageTitle,
      userAgent: effectiveUa,
      source: source,
      contentType: normalizedType,
      width: width,
      height: height,
      bytes: contentLength > 0 ? contentLength : null,
    );
    _firstMediaAt ??= DateTime.now();
    if (!mounted) return;
    setState(() => map[url] = item);
    final ext = _extOf(url);
    debugPrint(
      '[UGE] 捕获 $kind ${ext.isEmpty ? '' : '.$ext'} $url'
      '${source.isEmpty ? '' : ' ($source)'}',
    );
    unawaited(_probeItem(item, fetchManifest: kind == 'hls'));
  }

  _CapturedItem? _findItem(String url) =>
      _links[url] ?? _images[url] ?? _subtitles[url];

  Map<String, _CapturedItem>? _mapFor(String kind) {
    if (kind == 'image') return _images;
    if (kind == 'subtitle') return _subtitles;
    return _links;
  }

  void _removeItemSilently(_CapturedItem item, {bool toast = false}) {
    if (!mounted) return;
    setState(() {
      _links.remove(item.url);
      _images.remove(item.url);
      _subtitles.remove(item.url);
      _added.remove(item.url);
      _downloadedAssets.remove(item.url);
    });
    _probeFutures.removeWhere((key, _) => key.startsWith('${item.url}|'));
    if (toast) _toast('已移除');
  }

  String _defaultTitle(
    String url,
    String kind,
    String pageTitle, {
    String? filename,
    UgeHlsManifest? manifest,
  }) {
    var raw = filename?.trim() ?? '';
    if (raw.isEmpty) raw = _fileName(url);
    var clean = raw.trim();
    try {
      clean = Uri.decodeComponent(clean);
    } catch (_) {}
    final generic = RegExp(
      r'^(index|master|playlist|manifest|video|stream|prog_index|chunklist|output|media)(\.|$)',
      caseSensitive: false,
    );
    final useName = clean.isNotEmpty && !generic.hasMatch(clean);
    final page = pageTitle.trim();
    switch (kind) {
      case 'image':
        return useName ? clean : '图片';
      case 'subtitle':
        return useName ? clean : '字幕';
      case 'audio':
        return useName ? clean : '音频文件';
      case 'direct':
        return useName ? clean : '视频文件';
      case 'hls':
        if (useName) return clean;
        return page.isNotEmpty ? page : 'HLS Stream';
      case 'dash':
        if (useName) return clean;
        return page.isNotEmpty ? page : 'DASH Stream';
      case 'unknown':
        return page.isNotEmpty ? page : '正在识别…';
      default:
        return useName ? clean : (page.isNotEmpty ? page : '媒体');
    }
  }

  Future<String> _resolveProxy() async {
    final now = DateTime.now();
    if (_resolvedProxy != null &&
        now.difference(_proxyResolvedAt) < const Duration(seconds: 15)) {
      return _resolvedProxy!;
    }
    final value = await UgeProxy.resolve();
    _resolvedProxy = value;
    _proxyResolvedAt = now;
    return value;
  }

  Future<String> _cookieHeaderFor(String page) async {
    if (page.isEmpty || page == 'about:blank') return '';
    final cached = _cookieCache[page];
    if (cached != null) return cached;
    try {
      final cookies = await CookieManager.instance(
        webViewEnvironment: widget.environment,
      ).getCookies(url: WebUri(page));
      final value = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      _cookieCache[page] = value;
      return value;
    } catch (e) {
      debugPrint('[UGE] 获取 Cookie 失败: $e');
      return '';
    }
  }

  String _mergeCookies(String first, String second) {
    if (first.isEmpty) return second;
    if (second.isEmpty) return first;
    final merged = <String, String>{};
    for (final part in '$first; $second'.split(';')) {
      final trimmed = part.trim();
      if (trimmed.isEmpty) continue;
      final eq = trimmed.indexOf('=');
      final name = eq > 0 ? trimmed.substring(0, eq) : trimmed;
      merged[name] = trimmed;
    }
    return merged.values.join('; ');
  }

  Future<Uint8List?> _loadImageBytes(_CapturedItem item) {
    return _imageByteFutures.putIfAbsent(item.url, () async {
      HttpClient? client;
      try {
        final headers = await _headersForItem(item);
        final proxy = await _resolveProxy();
        client = UgeProxy.createClient(
          proxy,
          connectionTimeout: const Duration(seconds: 12),
        );
        final req = await client.getUrl(Uri.parse(item.url)).timeout(
              const Duration(seconds: 12),
            );
        headers.forEach((key, value) {
          if (key.isEmpty || value.isEmpty) return;
          try {
            req.headers.set(key, value);
          } catch (_) {}
        });
        final resp = await req.close().timeout(const Duration(seconds: 15));
        if (resp.statusCode != 200 && resp.statusCode != 206) {
          await resp.drain<void>().timeout(const Duration(seconds: 5));
          return null;
        }
        final builder = BytesBuilder(copy: false);
        var total = 0;
        await for (final chunk in resp.timeout(const Duration(seconds: 20))) {
          builder.add(chunk);
          total += chunk.length;
          if (total > 24 * 1024 * 1024) break;
        }
        return builder.takeBytes();
      } catch (e) {
        debugPrint('[UGE] 图片预览加载失败: $e');
        return null;
      } finally {
        client?.close(force: true);
      }
    });
  }

  Future<Map<String, String>> _headersForItem(_CapturedItem item) async {
    final referer = item.pageUrl.isNotEmpty
        ? item.pageUrl
        : (_pageUrl.isNotEmpty ? _pageUrl : widget.url);
    final mediaHost = Uri.tryParse(item.url)?.host ?? '';
    final pageHost = Uri.tryParse(referer)?.host ?? '';
    // 只发送浏览器实际会发给目标地址的 Cookie：同源时合并页面 Cookie，
    // 跨域 CDN 仅发送 CDN 域名自己的 Cookie，避免把页面登录态泄露给第三方。
    var cookie = await _cookieHeaderFor(item.url);
    if (mediaHost.isEmpty || mediaHost == pageHost) {
      cookie = _mergeCookies(await _cookieHeaderFor(referer), cookie);
    }
    final ua = item.userAgent.isNotEmpty ? item.userAgent : _currentUa();
    return <String, String>{
      if (referer.isNotEmpty && referer != 'about:blank') 'Referer': referer,
      if (ua.isNotEmpty) 'User-Agent': ua,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  Future<void> _probeItem(
    _CapturedItem item, {
    bool fetchManifest = false,
  }) async {
    item.probeRequested = true;
    final key = '${item.url}|$fetchManifest';
    final future = _probeFutures.putIfAbsent(key, () async {
      final proxy = await _resolveProxy();
      final headers = await _headersForItem(item);
      return UgeMediaProbe.probe(
        item.url,
        headers: headers,
        proxy: proxy,
        fetchManifest: fetchManifest,
      );
    });
    UgeProbeResult? result;
    try {
      result = await future;
    } catch (_) {
      result = null;
    }
    if (!mounted) return;
    final current = _findItem(item.url);
    if (current == null) return;
    if (result == null) {
      if (current.kind == 'unknown' && !fetchManifest) {
        _removeItemSilently(current);
      }
      return;
    }
    final probed = result.kind ?? '';
    if (probed.isEmpty &&
        result.htmlResponse &&
        !current.kindOverridden &&
        current.kind != 'image' &&
        current.kind != 'subtitle') {
      // 服务器明确返回 HTML（SPA 回退页/登录页），不是媒体：丢弃该项，
      // 避免把 index.html 当成 mp4 下载。
      _removeItemSilently(current);
      return;
    }
    var skipManifestFetch = false;
    setState(() {
      final ct = result!.contentType;
      if (ct.isNotEmpty) current.contentType = ct;
      if (result.contentLength != null && result.contentLength! > 0) {
        current.bytes = result.contentLength;
      }
      if (probed.isNotEmpty &&
          result.url.isNotEmpty &&
          result.url != current.url) {
        current.downloadUrl = result.url;
      }
      if (result.filename != null &&
          result.filename!.trim().isNotEmpty &&
          current.filename == null) {
        current.filename = result.filename;
      }
      if (result.manifest != null) current.manifest = result.manifest;
      if (!current.kindOverridden && probed.isNotEmpty) {
        final target = probed;
        if (target == 'image' && current.kind != 'image') {
          _mapFor(current.kind)?.remove(current.url);
          current.kind = 'image';
          _images[current.url] = current;
        } else if (target == 'subtitle' && current.kind != 'subtitle') {
          _mapFor(current.kind)?.remove(current.url);
          current.kind = 'subtitle';
          _subtitles[current.url] = current;
        } else if (target != 'image' &&
            target != 'subtitle' &&
            current.kind != target &&
            _links.containsKey(current.url)) {
          current.kind = target;
        }
      }
      if (current.kind == 'unknown' && probed.isEmpty) {
        skipManifestFetch = true;
      }
      if (current.customTitle == null) {
        current.title = _defaultTitle(
          current.url,
          current.kind,
          current.pageTitle,
          filename: current.filename,
          manifest: current.manifest,
        );
      }
    });
    if (current.kind == 'unknown' && probed.isEmpty) {
      _removeItemSilently(current);
      return;
    }
    if (current.kind == 'hls' &&
        current.manifest == null &&
        !fetchManifest &&
        !skipManifestFetch &&
        !_manifestRequested.contains(current.url)) {
      _manifestRequested.add(current.url);
      unawaited(_probeItem(current, fetchManifest: true));
    }
    _maybeAutoSelect();
  }

  Future<CapturedMedia> _mediaFromItem(_CapturedItem item) async {
    final pageUrl = item.pageUrl.isNotEmpty
        ? item.pageUrl
        : (_pageUrl.isNotEmpty ? _pageUrl : widget.url);
    final mediaUrl = item.downloadUrl ?? item.url;
    final mediaHost = Uri.tryParse(mediaUrl)?.host ?? '';
    final pageHost = Uri.tryParse(pageUrl)?.host ?? '';
    var cookie = await _cookieHeaderFor(mediaUrl);
    if (mediaHost.isEmpty || mediaHost == pageHost) {
      cookie = _mergeCookies(await _cookieHeaderFor(pageUrl), cookie);
    }
    final host = pageHost.isNotEmpty ? pageHost : item.host;
    return CapturedMedia(
      url: mediaUrl,
      kind: item.kind == 'unknown' ? 'direct' : item.kind,
      pageUrl: pageUrl,
      title: item.displayTitle.isNotEmpty ? item.displayTitle : host,
      referer: pageUrl,
      cookie: cookie,
      userAgent: item.userAgent.isNotEmpty ? item.userAgent : _currentUa(),
    );
  }

  /// HLS master 清单里的子流 URL -> 根清单 URL，用于「合并相关 HLS 流」折叠。
  Map<String, String> _variantOwners() {
    final owners = <String, String>{};
    for (final root in _links.values) {
      final manifest = root.manifest;
      if (manifest == null || !manifest.isMaster) continue;
      for (final variant in manifest.variants) {
        owners[variant.uri.toString()] = root.url;
      }
    }
    return owners;
  }

  Future<void> _renameItem(_CapturedItem item) async {
    final value = await showDialog<String>(
      context: context,
      builder: (_) => _UgeRenameDialog(initialTitle: item.displayTitle),
    );
    if (value == null || !mounted) return;
    final trimmed = value.trim();
    setState(() {
      if (trimmed.isEmpty) {
        item.customTitle = null;
      } else {
        item.customTitle = trimmed;
      }
    });
  }

  void _showItemDetails(_CapturedItem item, BuildContext anchor) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF8E8E93);

    Widget row(String label, String value) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 56,
              child: Text(label,
                  style: TextStyle(fontSize: 11, color: secondary)),
            ),
            Expanded(
              child: SelectableText(
                value,
                style: TextStyle(fontSize: 11.5, color: fg),
              ),
            ),
          ],
        ),
      );
    }

    final manifest = item.manifest;
    final formatParts = <String>[
      UgeMediaClassifier.formatLabel(
        item.kind,
        contentType: item.contentType,
        url: item.url,
      ),
      if (item.contentType.isNotEmpty) item.contentType,
    ];
    final extraRows = <Widget>[
      row('类型', formatParts.join(' · ')),
      if (item.bytes != null) row('大小', _formatBytes(item.bytes!)),
      if (item.width > 0 && item.height > 0)
        row('分辨率', '${item.width}×${item.height}'),
      if (manifest != null && manifest.summary.isNotEmpty)
        row('清单', manifest.summary),
      row('站点', item.host.isEmpty ? '-' : item.host),
      if (item.pageUrl.isNotEmpty)
        row(
          '提取来源',
          item.pageTitle.isNotEmpty
              ? '${item.pageTitle}\n${item.pageUrl}'
              : item.pageUrl,
        ),
    ];

    _showPopover(
      anchor,
      400,
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.displayTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
            const SizedBox(height: 6),
            ...extraRows,
            const SizedBox(height: 4),
            Text('链接', style: TextStyle(fontSize: 11, color: secondary)),
            const SizedBox(height: 2),
            SelectableText(
              item.url,
              maxLines: 4,
              style: TextStyle(
                fontSize: 10.5,
                height: 1.3,
                color: secondary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 2,
              runSpacing: 2,
              children: [
                TextButton.icon(
                  onPressed: () {
                    Clipboard.setData(
                      ClipboardData(text: item.downloadUrl ?? item.url),
                    );
                    _closePopover();
                    _toast('链接已复制');
                  },
                  icon: const Icon(Icons.copy, size: 13),
                  label: const Text('复制链接',
                      style: TextStyle(fontSize: 11)),
                ),
                TextButton.icon(
                  onPressed: () {
                    _closePopover();
                    unawaited(_renameItem(item));
                  },
                  icon: const Icon(Icons.edit_outlined, size: 13),
                  label: const Text('重命名',
                      style: TextStyle(fontSize: 11)),
                ),
                TextButton.icon(
                  onPressed: () {
                    _closePopover();
                    _removeItemSilently(item, toast: true);
                  },
                  icon: const Icon(Icons.delete_outline, size: 13),
                  label: const Text('移除',
                      style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ],
        ),
      ),
      maxHeight: 440,
    );
  }

  Future<void> _addItem(_CapturedItem item) async {
    if (item.kind == 'image' || item.kind == 'subtitle') {
      await _downloadAsset(item);
      return;
    }
    if (item.kind == 'unknown') {
      _toast('正在识别链接类型，请稍候');
      return;
    }
    if (_added.contains(item.url) || _adding.contains(item.url)) return;
    _adding.add(item.url);
    if (mounted) setState(() {});
    final media = await _mediaFromItem(item);
    String? error;
    if (widget.onAdd != null) {
      try {
        error = await widget.onAdd!(media);
      } catch (e) {
        error = '$e';
      }
    } else {
      _pending.add(media);
    }
    _adding.remove(item.url);
    if (!mounted) return;
    setState(() {
      if (error == null) _added.add(item.url);
    });
    if (error != null) _toast('添加失败：$error');
  }

  String _assetPreferredName(_CapturedItem item) {
    final custom = item.customTitle?.trim() ?? '';
    if (custom.isNotEmpty) return custom;
    if (item.filename != null && item.filename!.trim().isNotEmpty) {
      return item.filename!.trim();
    }
    if (item.kind == 'subtitle') {
      final name = item.title.trim();
      if (name.isNotEmpty && name != '字幕') return name;
      if (item.pageTitle.trim().isNotEmpty) {
        return '${item.pageTitle.trim()} 字幕';
      }
    } else if (item.kind == 'image') {
      final name = item.title.trim();
      if (name.isNotEmpty && name != '图片') return name;
    }
    return '';
  }

  Future<void> _downloadAsset(_CapturedItem item) async {
    if (item.kind != 'image' && item.kind != 'subtitle') return;
    if (_downloadingAssets.contains(item.url) ||
        _downloadedAssets.contains(item.url)) {
      return;
    }
    if (!mounted) return;
    _downloadingAssets.add(item.url);
    _assetProgress[item.url] = 0;
    setState(() {});
    final headers = await _headersForItem(item);
    final proxy = await _resolveProxy();
    final dir = await SettingsStorage.instance.current.resolveDownloadDir();
    var lastProgressUpdate = DateTime.fromMillisecondsSinceEpoch(0);
    try {
      final result = await UgeAssetDownloader.download(
        url: item.url,
        directory: dir,
        headers: headers,
        proxy: proxy,
        preferredName: _assetPreferredName(item),
        kind: item.kind,
        onProgress: (received, total) {
          if (!mounted) return;
          final now = DateTime.now();
          if (now.difference(lastProgressUpdate) <
                  const Duration(milliseconds: 120) &&
              total != null &&
              received < total) {
            return;
          }
          lastProgressUpdate = now;
          setState(() {
            _assetProgress[item.url] =
                (total != null && total > 0) ? received / total : 0;
          });
        },
        shouldCancel: () => !mounted,
      );
      _downloadingAssets.remove(item.url);
      _assetProgress.remove(item.url);
      _downloadedAssets.add(item.url);
      item.downloaded = true;
      if (mounted) setState(() {});
      final name = result.path.split(Platform.pathSeparator).last;
      _toast('已保存 $name');
    } on UgeAssetException catch (e) {
      _downloadingAssets.remove(item.url);
      _assetProgress.remove(item.url);
      if (mounted) setState(() {});
      if (!e.cancelled) _toast('下载失败：${e.message}');
    } catch (e) {
      _downloadingAssets.remove(item.url);
      _assetProgress.remove(item.url);
      if (mounted) setState(() {});
      _toast('下载失败：$e');
    }
  }

  Future<void> _downloadAllAssets(
    List<_CapturedItem> items, {
    required String label,
  }) async {
    if (_addingAll) return;
    final pending = items
        .where((item) =>
            !_downloadedAssets.contains(item.url) &&
            !_downloadingAssets.contains(item.url))
        .toList();
    if (pending.isEmpty) return;
    _addingAll = true;
    if (mounted) setState(() {});
    var failed = 0;
    for (final item in pending) {
      await _downloadAsset(item);
      if (!_downloadedAssets.contains(item.url)) failed++;
      if (!mounted) return;
    }
    _addingAll = false;
    if (mounted) {
      setState(() {});
      if (failed == 0) {
        _toast('已下载 ${pending.length} 个$label');
      } else {
        _toast('已下载 ${pending.length - failed} 个$label，失败 $failed 个');
      }
    }
  }

  Future<void> _addAll() async {
    if (_addingAll) return;
    if (_mode == _SidebarMode.images) {
      await _downloadAllAssets(_filteredImages, label: '图片');
      return;
    }
    if (_mode == _SidebarMode.subtitles) {
      await _downloadAllAssets(_filteredSubtitles, label: '字幕');
      return;
    }
    final items = _filteredLinks
        .where((e) =>
            e.kind != 'unknown' &&
            !_added.contains(e.url) &&
            !_adding.contains(e.url))
        .toList();
    if (items.isEmpty) return;
    _addingAll = true;
    if (mounted) setState(() {});
    var failed = 0;
    for (final item in items) {
      await _addItem(item);
      if (!_added.contains(item.url)) failed++;
      if (!mounted) return;
    }
    _addingAll = false;
    if (mounted) {
      setState(() {});
      if (failed == 0) {
        _toast('已添加 ${items.length} 项到下载队列');
      } else {
        _toast('已添加 ${items.length - failed} 项，失败 $failed 项');
      }
    }
  }

  void _clearMode() {
    _searchController.clear();
    setState(() {
      switch (_mode) {
        case _SidebarMode.links:
          final removed = _links.keys.toSet();
          _added.removeAll(removed);
          _links.clear();
          _manifestRequested.clear();
          break;
        case _SidebarMode.images:
          _downloadedAssets.removeAll(_images.keys);
          _downloadingAssets.removeAll(_images.keys);
          _assetProgress.removeWhere((key, _) => _images.containsKey(key));
          _imageByteFutures.removeWhere((key, _) => _images.containsKey(key));
          _images.clear();
          break;
        case _SidebarMode.subtitles:
          _downloadedAssets.removeAll(_subtitles.keys);
          _downloadingAssets.removeAll(_subtitles.keys);
          _assetProgress.removeWhere((key, _) => _subtitles.containsKey(key));
          _subtitles.clear();
          break;
      }
    });
  }

  void _toast(String text) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(text, style: const TextStyle(fontSize: 12)),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  List<_CapturedItem> _visibleLinkItems() {
    final owners = _variantOwners();
    return _links.values.where((item) {
      if (_mergeHls && owners.containsKey(item.url)) return false;
      return true;
    }).toList();
  }

  List<_CapturedItem> get _filteredLinks => _filter(_visibleLinkItems());
  List<_CapturedItem> get _filteredImages {
    final list = _filter(_images.values);
    if (_imageSortingMode == 1) {
      list.sort((a, b) {
        final areaA = a.width * a.height;
        final areaB = b.width * b.height;
        return areaB.compareTo(areaA);
      });
    }
    return list;
  }

  List<_CapturedItem> get _filteredSubtitles => _filter(_subtitles.values);

  List<_CapturedItem> _filter(Iterable<_CapturedItem> items) {
    final q = _query;
    final list = items.where((item) {
      if (q.isEmpty) return true;
      return item.displayTitle.toLowerCase().contains(q) ||
          item.host.toLowerCase().contains(q) ||
          item.url.toLowerCase().contains(q) ||
          item.contentType.toLowerCase().contains(q);
    }).toList();
    return list;
  }

  List<_CapturedItem> get _currentItems {
    switch (_mode) {
      case _SidebarMode.images:
        return _filteredImages;
      case _SidebarMode.subtitles:
        return _filteredSubtitles;
      case _SidebarMode.links:
        return _filteredLinks;
    }
  }

  void _setMode(_SidebarMode mode) {
    _closePopover();
    _closeHistoryOverlay();
    _searchController.clear();
    setState(() {
      _mode = mode;
      _sidebarVisible = true;
    });
    _persistPrefs();
  }

  void _maybeAutoSelect() {
    if (!mounted || !_autoActive || _closing) return;
    final first = _firstMediaAt;
    if (first == null) return;
    if (DateTime.now().difference(first) < const Duration(seconds: 4)) return;
    final best = _bestCandidate();
    if (best == null) return;
    _autoActive = false;
    _autoTimer?.cancel();
    unawaited(() async {
      await _addItem(best);
      if (!mounted) return;
      final ok = _added.contains(best.url) ||
          (widget.onAdd == null &&
              _pending.any(
                (media) => media.url == (best.downloadUrl ?? best.url),
              ));
      if (ok) {
        _suppressCloseWarning = true;
        _finishClose();
      } else {
        _autoActive = false;
        setState(() {});
      }
    }());
  }

  void _tickAuto() {
    if (!mounted || !_autoActive || _closing) return;
    final now = DateTime.now();
    final first = _firstMediaAt;
    if (first != null) {
      if (now.difference(first) >= const Duration(seconds: 4)) {
        _maybeAutoSelect();
      }
    } else if (_autoStartedAt != null &&
        now.difference(_autoStartedAt!) >= const Duration(seconds: 18)) {
      _autoActive = false;
      _autoTimer?.cancel();
      if (mounted) setState(() {});
    }
  }

  _CapturedItem? _bestCandidate() {
    final owners = _variantOwners();
    final candidates = _links.values
        .where((item) =>
            item.kind != 'unknown' &&
            !(_mergeHls && owners.containsKey(item.url)))
        .toList();
    if (candidates.isEmpty) return null;
    int score(_CapturedItem item) {
      var value = 0;
      if (item.manifest?.isMaster == true) value += 10000000;
      switch (item.kind) {
        case 'hls':
          value += 500000;
          break;
        case 'dash':
          value += 400000;
          break;
        case 'direct':
          value += 300000;
          break;
        case 'audio':
          value += 100000;
          break;
        default:
          break;
      }
      final size = item.bytes ?? 0;
      value += (size > 0 ? (size > 500000000 ? 500000000 : size) : 0) ~/ 2000;
      return value;
    }

    candidates.sort((a, b) => score(b).compareTo(score(a)));
    return candidates.first;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final chrome = dark ? AppTokens.titleBar : const Color(0xFFF3F3F3);
    final web = dark ? const Color(0xFF1E1E1E) : Colors.white;
    final mac = Platform.isMacOS;
    final isMac = mac;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        SingleActivator(
          LogicalKeyboardKey.keyW,
          meta: isMac,
          control: !isMac,
        ): _close,
        SingleActivator(
          LogicalKeyboardKey.keyR,
          meta: isMac,
          control: !isMac,
        ): () => unawaited(_reload()),
        SingleActivator(
          LogicalKeyboardKey.keyL,
          meta: isMac,
          control: !isMac,
        ): () => _addressFocus.requestFocus(),
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: web,
          body: Column(
            children: [
              _buildToolbar(context, chrome),
              Expanded(
                child: Row(
                  children: [
                    // 预览（网页）:解析区（捕获列表）= 6:4。
                    Expanded(
                      flex: 6,
                      child: Column(
                        children: [
                          if (_showSupportBanner)
                            _buildSupportBanner(context),
                          if (_blockedPopups > 0)
                            _buildBlockedPopupBanner(dark),
                          if (_loadError.isNotEmpty)
                            _buildLoadErrorBanner(dark),
                          Expanded(child: _buildWebView(web)),
                        ],
                      ),
                    ),
                    if (_sidebarVisible) ...[
                      Container(
                        width: 1,
                        color: dark
                            ? AppTokens.divider
                            : const Color(0xFFD9D9D9),
                      ),
                      Expanded(
                        flex: 4,
                        child: _buildSidebar(context),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 36px 工具栏：导航 + 地址 + 右侧按钮（对应 nib 的三个 titlebar accessory）。
  Widget _buildToolbar(BuildContext context, Color chrome) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final divider = dark ? AppTokens.divider : const Color(0xFFD6D6D6);
    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: chrome,
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: Row(
        children: [
          SizedBox(width: Platform.isMacOS && widget.request == null ? 92 : 12),
          _buildNavCluster(dark),
          const SizedBox(width: 10),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: KeyedSubtree(
                  key: _addressBarKey,
                  child: _buildAddressBar(dark),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          _buildActions(dark),
          const SizedBox(width: 10),
        ],
      ),
    );
  }

  Widget _buildNavCluster(bool dark) {
    final bg = dark ? AppTokens.panelRaised : const Color(0xFFE9E9E9);
    final fg = dark ? AppTokens.textSecondary : const Color(0xFF3A3A3C);
    final disabled =
        dark ? AppTokens.textTertiary : const Color(0xFFB0B0B5);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 63,
          height: 24,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            children: [
              Expanded(
                child: _NavButton(
                  icon: Icons.chevron_left,
                  color: _canBack ? fg : disabled,
                  onTap: _canBack ? _goBack : null,
                ),
              ),
              Container(
                width: 1,
                height: 14,
                color: dark ? AppTokens.divider : const Color(0xFFCFCFCF),
              ),
              Expanded(
                child: _NavButton(
                  icon: Icons.chevron_right,
                  color: _canForward ? fg : disabled,
                  onTap: _canForward ? _goForward : null,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 6),
        Builder(
          builder: (ctx) => _ChromeIcon(
            icon: Icons.book_outlined,
            tooltip: '书签',
            size: 16,
            color: fg,
            onTap: () => _showBookmarks(ctx),
          ),
        ),
      ],
    );
  }

  Widget _buildAddressBar(bool dark) {
    final fill = dark ? const Color(0xFF3A3A3A) : const Color(0xFFE9E9E9);
    final text = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF8E8E93);
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 26,
            child: Stack(
              children: [
                Container(
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
                Row(
                  children: [
                    const SizedBox(width: 8),
                    if (_addressController.text.isEmpty) ...[
                      Icon(Icons.search, size: 13, color: secondary),
                      const SizedBox(width: 5),
                    ],
                    Expanded(
                      child: TextField(
                        controller: _addressController,
                        focusNode: _addressFocus,
                        style: TextStyle(fontSize: 12.5, color: text),
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          disabledBorder: InputBorder.none,
                          contentPadding:
                              const EdgeInsets.symmetric(vertical: 7),
                          hintText: '键入地址于此以开始',
                          hintStyle: TextStyle(
                            fontSize: 12.5,
                            color: secondary,
                          ),
                        ),
                        onSubmitted: _navigate,
                      ),
                    ),
                    if (_loading)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => _webController?.stopLoading(),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          child: Icon(Icons.close, size: 13, color: secondary),
                        ),
                      ),
                  ],
                ),
                if (_loading && _progress > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(6),
                      ),
                      child: LinearProgressIndicator(
                        value: _progress,
                        minHeight: 2,
                        backgroundColor: Colors.transparent,
                        color: _ugeAccent,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        _ChromeIcon(
          icon: Icons.help_outline,
          tooltip: '帮助',
          size: 16,
          color: secondary,
          onTap: () => _showHelp(),
        ),
      ],
    );
  }

  Widget _buildActions(bool dark) {
    final fg = dark ? AppTokens.textSecondary : const Color(0xFF3A3A3C);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _ActionButton(
          icon: _muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
          tooltip: _muted ? '取消静音' : '静音',
          color: fg,
          active: _muted,
          onTap: _toggleMute,
        ),
        const SizedBox(width: 2),
        Builder(
          builder: (ctx) => _ActionButton(
            icon: Icons.settings_outlined,
            tooltip: '选项',
            color: fg,
            onTap: () => _showOptions(ctx),
          ),
        ),
        const SizedBox(width: 2),
        _ActionButton(
          icon: Icons.photo_library_outlined,
          tooltip: '图片',
          color: fg,
          badge: _images.isNotEmpty ? _images.length : null,
          onTap: () => _setMode(_SidebarMode.images),
        ),
        const SizedBox(width: 2),
        _ActionButton(
          icon: Icons.subtitles_outlined,
          tooltip: '字幕',
          color: fg,
          badge: _subtitles.isNotEmpty ? _subtitles.length : null,
          onTap: () => _setMode(_SidebarMode.subtitles),
        ),
        if (_mode != _SidebarMode.links) ...[
          const SizedBox(width: 2),
          _ActionButton(
            icon: Icons.download_outlined,
            tooltip: '下载',
            color: fg,
            badge: _links.isNotEmpty ? _links.length : null,
            onTap: () => _setMode(_SidebarMode.links),
          ),
        ],
        const SizedBox(width: 2),
        _ActionButton(
          icon: Icons.view_sidebar,
          tooltip: _sidebarVisible ? '隐藏边栏' : '显示边栏',
          color: fg,
          onTap: _toggleSidebar,
        ),
        // 独立窗口由系统标题栏/交通灯关闭，不再重复放右上角 X；
        // 仅主窗口内的嵌入面板保留关闭按钮。
        if (widget.request != null) ...[
          const SizedBox(width: 6),
          _ActionButton(
            icon: Icons.close,
            tooltip: '关闭',
            color: fg,
            onTap: _close,
          ),
        ],
      ],
    );
  }

  bool get _showSupportBanner =>
      _pageUrl.isNotEmpty &&
      _pageUrl != 'about:blank' &&
      !_dismissedBanners.contains(_pageUrl) &&
      _isSupportedPage(_pageUrl);

  bool _isSupportedPage(String url) {
    if (PluginRegistry.instance.find(url) != null) return true;
    final host = Uri.tryParse(url)?.host ?? '';
    const domains = <String>[
      'youtube.com',
      'youtu.be',
      'vimeo.com',
      'twitch.tv',
      'instagram.com',
      'facebook.com',
      'twitter.com',
      'x.com',
      'tiktok.com',
      'bilibili.com',
      'bilibili.tv',
      'douyin.com',
      'kuaishou.com',
      'weibo.com',
      'weibo.cn',
      'xiaohongshu.com',
      'dailymotion.com',
      'soundcloud.com',
    ];
    return domains.any((d) => host == d || host.endsWith('.$d'));
  }

  Widget _buildSupportBanner(BuildContext context) {
    return Container(
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF7C5CFF), Color(0xFF6A4BF0)],
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.warning_amber_rounded,
              size: 18, color: Colors.white),
          const SizedBox(width: 8),
          const Expanded(
            child: Text(
              'Downie 直接支持此链接。您应该将此链接直接添加到队列中，'
              '让 Downie 自行处理，而不是使用「用户自定义提取」。',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.25,
                color: Colors.white,
              ),
            ),
          ),
          if (widget.onQueuePage != null) ...[
            const SizedBox(width: 10),
            GestureDetector(
              onTap: _queueCurrentPage,
              child: Container(
                height: 24,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: const Text('添加到队列',
                    style: TextStyle(fontSize: 11.5, color: Colors.white)),
              ),
            ),
          ],
          const SizedBox(width: 6),
          Builder(
            builder: (ctx) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _showOptions(ctx),
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.settings, size: 14, color: Colors.white),
              ),
            ),
          ),
          const SizedBox(width: 2),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final url = _pageUrl;
              setState(() => _dismissedBanners.add(url));
            },
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.close, size: 15, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _queueCurrentPage() async {
    final cb = widget.onQueuePage;
    final url = _pageUrl;
    if (cb == null || url.isEmpty || url == 'about:blank') return;
    _suppressCloseWarning = true;
    _finishClose();
    await cb(url);
  }

  void _recordHistoryVisit(String url) {
    if (url.isEmpty || url == 'about:blank') return;
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return;
    }
    final host = uri.host;
    final title = _title.trim();
    unawaited(UgeStore.instance.recordHistory(
      url: url,
      title: title,
      host: host,
    ));
  }

  void _onMainFrameLoadStart(String? rawUrl) {
    final url = rawUrl ?? '';
    if (url.isEmpty) return;
    final previousHost = Uri.tryParse(_pageUrl)?.host.toLowerCase() ?? '';
    final nextHost = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    // 图片清理（对应 Downie 的 XUImageResultClearingPreference）：
    // 0=任意导航时清理（默认），1=仅跨站导航时清理，2=从不清理。
    final clearImages = _imageClearingMode == 0 ||
        (_imageClearingMode == 1 &&
            (previousHost.isEmpty || previousHost != nextHost));
    _syncAddress(url);
    _loadError = '';
    _blockedPopups = 0;
    _cookieCache.clear();
    _title = '';
    // 新页面重新捕获结果；图片是否保留遵循「图片清理」选项。
    final removedMedia = <String>{
      ..._links.keys,
      ..._subtitles.keys,
    };
    _links.clear();
    _subtitles.clear();
    _manifestRequested.clear();
    _added.clear();
    _adding.clear();
    _downloadedAssets.removeAll(removedMedia);
    if (clearImages) {
      final removedImages = _images.keys.toSet();
      _imageByteFutures.removeWhere((key, _) => removedImages.contains(key));
      _images.clear();
      _downloadedAssets.removeAll(removedImages);
    }
  }

  void _onTitleChanged(String? title) {
    if (title == null || title.isEmpty || !mounted) return;
    setState(() {
      _title = title;
      final pageUrl = _pageUrl;
      if (pageUrl.isNotEmpty) {
        for (final item in _links.values) {
          if (item.pageUrl == pageUrl && item.pageTitle.isEmpty) {
            item.pageTitle = title;
            if (item.customTitle == null) {
              item.title = _defaultTitle(
                item.url,
                item.kind,
                title,
                filename: item.filename,
                manifest: item.manifest,
              );
            }
          }
        }
      }
    });
    final uri = Uri.tryParse(_pageUrl);
    if (uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https')) {
      unawaited(UgeStore.instance.updateHistoryTitle(
        url: _pageUrl,
        title: title,
      ));
      unawaited(UgeStore.instance.recordHistory(
        url: _pageUrl,
        title: title,
        host: uri.host,
      ));
    }
  }

  void _onDownloadStart(DownloadStartRequest request) {
    final url = request.url.toString();
    if (url.isEmpty || url == 'about:blank') return;
    final mime = request.mimeType?.trim() ?? '';
    final kind = UgeMediaClassifier.kindFromContentType(mime) ??
        UgeMediaClassifier.kindFromUrl(url) ??
        UgeMediaClassifier.kindFromDisposition(request.contentDisposition);
    final lowerMime = UgeMediaClassifier.normalizeContentType(mime);
    if (kind == null &&
        lowerMime.isNotEmpty &&
        lowerMime != 'application/octet-stream' &&
        lowerMime != 'binary/octet-stream') {
      // PDF / 压缩包等非媒体下载不加入提取结果。
      return;
    }
    if (kind == 'image' || kind == 'subtitle') {
      _captureUrl(
        url,
        source: 'download',
        forcedKind: kind,
        contentType: mime,
        contentLength: request.contentLength > 0 ? request.contentLength : 0,
        title: request.suggestedFilename,
        pageUrl: _pageUrl,
        pageTitle: _title,
      );
      return;
    }
    _captureUrl(
      url,
      source: 'download',
      forcedKind: kind,
      contentType: mime,
      contentLength: request.contentLength > 0 ? request.contentLength : 0,
      title: request.suggestedFilename,
      pageUrl: _pageUrl,
      pageTitle: _title,
      probe: kind == null,
    );
  }

  void _onInterceptedRequest(WebResourceRequest request) {
    final url = request.url.toString();
    if (url.isEmpty) return;
    if (url.toLowerCase().contains('/__ladder/')) return;
    final kind = UgeMediaClassifier.kindFromUrl(url);
    if (kind == null || kind == 'image' || kind == 'subtitle') return;
    _captureUrl(url, source: 'intercept', forcedKind: kind);
  }

  Future<void> _openPopup(CreateWindowAction action) async {
    if (!mounted) return;
    _closePopover();
    _closeHistoryOverlay();
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => Dialog(
          insetPadding: const EdgeInsets.all(20),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: 880,
            height: 580,
            child: _UgePopupWindow(
              windowId: action.windowId,
              request: action.request,
              environment: widget.environment,
              userAgent: _currentUa(),
              muted: _mutedNotifier,
            ),
          ),
        ),
      );
    } catch (e) {
      debugPrint('[UGE] 打开弹窗失败: $e');
    }
  }

  Widget _buildBlockedPopupBanner(bool dark) {
    final bg = dark ? const Color(0xFF3A2E1A) : const Color(0xFFFFF4D6);
    final fg = dark ? const Color(0xFFFFD479) : const Color(0xFF8A5A00);
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: bg,
      child: Row(
        children: [
          Icon(Icons.block, size: 14, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '已拦截 $_blockedPopups 个弹出窗口',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: fg),
            ),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _popupsEnabled = true;
                _blockedPopups = 0;
              });
              _persistPrefs();
              _syncPopupFlag();
              unawaited(_applyUa(reload: false));
            },
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 22),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text('允许弹窗', style: TextStyle(fontSize: 11, color: fg)),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _blockedPopups = 0),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 14, color: fg),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebView(Color background) {
    if (_webView2Missing) return _buildWebView2Missing(background);
    final flags = 'window.__ugeAllowPopups = ${_popupsEnabled ? 'true' : 'false'};\n'
        'window.__ugeMuted = ${_muted ? 'true' : 'false'};\n'
        'window.__ugeAutoPlay = ${_autoMode ? 'true' : 'false'};';
    final scripts = <UserScript>[
      UserScript(
        source: flags,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
      ),
      UserScript(
        source: kUgeMuteJs,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
      ),
      UserScript(
        source: kWebViewAntiDebugJs,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
      ),
      if (_compatibility)
        UserScript(
          source: kUgeCompatibilityJs,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      UserScript(
        source: kUgeCaptureJs,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
      ),
    ];
    final initialUrl = _pageUrl.isNotEmpty ? _pageUrl : widget.url;
    return InAppWebView(
      key: ValueKey('uge-webview-$_webViewGeneration'),
      webViewEnvironment: widget.environment,
      initialUrlRequest: URLRequest(
        url: WebUri(initialUrl.isEmpty ? 'about:blank' : initialUrl),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        userAgent: _currentUa(),
        // 关闭弹窗时交给 WebKit 原生拦截并让站点走当前页 fallback；
        // 开启时由 onCreateWindow 用应用内辅助 WebView 接管。
        javaScriptCanOpenWindowsAutomatically: _popupsEnabled,
        supportMultipleWindows: _popupsEnabled,
        mediaPlaybackRequiresUserGesture: false,
        allowsBackForwardNavigationGestures: true,
        useOnDownloadStart: Platform.isMacOS,
        useShouldInterceptRequest: Platform.isWindows,
      ),
      initialUserScripts: UnmodifiableListView<UserScript>(scripts),
      onWebViewCreated: (controller) {
        debugPrint('[UGE] WebView created');
        _webController = controller;
        controller.addJavaScriptHandler(
          handlerName: 'ugeMedia',
          callback: (args) {
            if (args.isNotEmpty) _onMedia(args.first.toString());
            return true;
          },
        );
        controller.addJavaScriptHandler(
          handlerName: 'ugeAsset',
          callback: (args) {
            if (args.isNotEmpty) _onAsset(args.first.toString());
            return true;
          },
        );
        controller.addJavaScriptHandler(
          handlerName: 'ugePopupAttempt',
          callback: (args) {
            if (!_popupsEnabled && mounted) {
              setState(() => _blockedPopups++);
              debugPrint('[UGE] 已拦截弹出窗口: ${args.isNotEmpty ? args.first : ''}');
            }
            return true;
          },
        );
        final queued = _queuedOpenUrl;
        if (queued != null && queued.isNotEmpty) {
          _queuedOpenUrl = null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(_navigate(queued));
          });
        }
      },
      onCreateWindow: (controller, action) async {
        final value = action.request.url?.toString() ?? '';
        if (!_popupsEnabled) {
          if (mounted) setState(() => _blockedPopups++);
          debugPrint('[UGE] 已拦截弹出窗口: $value');
          // 返回 true 表示已处理，阻止 flutter_inappwebview 默认把弹窗
          // URL 载入当前 WebView（返回 false 会触发插件的 defaultBehaviour）。
          return true;
        }
        unawaited(_openPopup(action));
        return true;
      },
      onDownloadStartRequest: (controller, request) {
        _onDownloadStart(request);
      },
      shouldInterceptRequest: Platform.isWindows
          ? (controller, request) async {
              _onInterceptedRequest(request);
              return null;
            }
          : null,
      onLoadStart: (controller, url) {
        final value = url?.toString() ?? '';
        debugPrint('[UGE] loadStart $value');
        _onMainFrameLoadStart(value);
        if (mounted) {
          setState(() {
            _loading = true;
            _progress = 0;
          });
        }
      },
      onLoadStop: (controller, url) {
        final value = url?.toString() ?? '';
        debugPrint('[UGE] loadStop $value');
        if (value.isNotEmpty && value != 'about:blank') {
          _syncAddress(value);
          _cookieCache.clear();
          _recordHistoryVisit(value);
        }
        if (mounted) {
          setState(() {
            _loading = false;
            _progress = 1;
          });
        }
        unawaited(_updateNavState());
        if (_muted) unawaited(_applyMuteToPage());
        _maybeAutoSelect();
      },
      onProgressChanged: (controller, progress) {
        if (!mounted) return;
        setState(() {
          _progress = (progress / 100).clamp(0.0, 1.0);
          _loading = progress < 100;
        });
      },
      onUpdateVisitedHistory: (controller, url, isReload) {
        if (url != null) {
          final value = url.toString();
          _syncAddress(value);
          if (value != 'about:blank') _recordHistoryVisit(value);
        }
        unawaited(_updateNavState());
      },
      onTitleChanged: (controller, title) {
        _onTitleChanged(title);
      },
      onReceivedError: (controller, request, error) {
        debugPrint(
          '[UGE] 加载错误 ${request.url}: ${error.type} ${error.description}',
        );
        if (mounted && request.isForMainFrame == true) {
          setState(() {
            _loading = false;
            _loadError = error.description.isNotEmpty
                ? '页面加载失败：${error.description}'
                : '页面加载失败';
          });
        }
      },
    );
  }

  Widget _buildLoadErrorBanner(bool dark) {
    final bg = dark ? const Color(0xFF3A1F1F) : const Color(0xFFFFEAEA);
    final fg = dark ? const Color(0xFFFF9F9F) : const Color(0xFFB3261E);
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      color: bg,
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 14, color: fg),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _loadError,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: fg),
            ),
          ),
          TextButton(
            onPressed: () => unawaited(_reload()),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 22),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text('重试', style: TextStyle(fontSize: 11, color: fg)),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _loadError = ''),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 14, color: fg),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWebView2Missing(Color background) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final secondary =
        dark ? AppTokens.textSecondary : AppTokens.textSecondaryLight;
    return Container(
      color: background,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 40, color: AppTokens.error),
          const SizedBox(height: 12),
          const Text('未检测到 WebView2 运行时',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(
            '用户自定义视频提取需要微软 WebView2 内核',
            style: TextStyle(fontSize: 12, color: secondary),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: openWebView2DownloadPage,
            icon: const Icon(Icons.download, size: 16),
            label: const Text('去下载 WebView2'),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF1F1F1F) : const Color(0xFFF5F5F7);
    return Container(
      color: bg,
      child: Column(
        children: [
          Expanded(child: _buildSidebarBody(dark)),
          _buildSidebarFooter(dark),
        ],
      ),
    );
  }

  Widget _buildSidebarBody(bool dark) {
    if (_mode == _SidebarMode.images) {
      return _buildImagesGrid(dark);
    }
    final items = _currentItems;
    if (items.isEmpty) return _buildSidebarEmpty(dark);
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final isLink = _mode == _SidebarMode.links;
        return _UgeRow(
          key: ValueKey('${_mode.name}:${item.url}'),
          item: item,
          dark: dark,
          added: _added.contains(item.url),
          adding: _adding.contains(item.url),
          showAdd: isLink,
          showDownload: !isLink,
          downloading: _downloadingAssets.contains(item.url),
          downloadProgress: _assetProgress[item.url],
          downloaded: _downloadedAssets.contains(item.url),
          onAdd: () => _addItem(item),
          onDownload: () => _downloadAsset(item),
          onInfo: (ctx) => _showItemDetails(item, ctx),
          onRename: () => unawaited(_renameItem(item)),
          onRemove: () => _removeItemSilently(item, toast: true),
          subtitle: _rowSubtitle(item),
        );
      },
    );
  }

  Widget _buildSidebarEmpty(bool dark) {
    final secondary =
        dark ? AppTokens.textTertiary : const Color(0xFF8E8E93);
    final text = switch (_mode) {
      _SidebarMode.images => '暂未发现图片',
      _SidebarMode.subtitles => '暂未发现字幕',
      _SidebarMode.links => '打开页面并播放视频\n捕获到的媒体会显示在这里',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              _mode == _SidebarMode.images
                  ? Icons.photo_library_outlined
                  : (_mode == _SidebarMode.subtitles
                      ? Icons.subtitles_outlined
                      : Icons.download_outlined),
              size: 28,
              color: secondary,
            ),
            const SizedBox(height: 8),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: secondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildImagesGrid(bool dark) {
    final items = _filteredImages;
    if (items.isEmpty) return _buildSidebarEmpty(dark);
    return GridView.builder(
      padding: const EdgeInsets.all(8),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 6,
        crossAxisSpacing: 6,
        childAspectRatio: 0.82,
      ),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return _ImageTile(
          key: ValueKey('image:${item.url}'),
          item: item,
          dark: dark,
          downloading: _downloadingAssets.contains(item.url),
          progress: _assetProgress[item.url],
          downloaded: _downloadedAssets.contains(item.url),
          imageLoader: _loadImageBytes,
          onDownload: () => _downloadAsset(item),
          onInfo: (ctx) => _showItemDetails(item, ctx),
        );
      },
    );
  }

  String _rowSubtitle(_CapturedItem item) {
    final parts = <String>[];
    final ext = _extOf(item.url);
    if (item.kind == 'image') {
      if (item.width > 0 && item.height > 0) {
        parts.add('${item.width}×${item.height}');
      }
      if (item.bytes != null) parts.add(_formatBytes(item.bytes!));
      final format = UgeMediaClassifier.formatLabel(
        item.kind,
        contentType: item.contentType,
        url: item.url,
      );
      if (format.isNotEmpty) parts.add(format);
      if (ext.isNotEmpty && format.toLowerCase() != ext) {
        parts.add(ext.toUpperCase());
      }
    } else if (item.kind == 'subtitle') {
      parts.add('字幕');
      final format = UgeMediaClassifier.formatLabel(
        item.kind,
        contentType: item.contentType,
        url: item.url,
      );
      if (format.isNotEmpty && format != '字幕') parts.add(format);
      if (ext.isNotEmpty) parts.add(ext.toUpperCase());
      if (item.bytes != null) parts.add(_formatBytes(item.bytes!));
    } else if (item.kind == 'unknown') {
      parts.add('正在识别');
      if (item.host.isNotEmpty) parts.add(item.host);
    } else {
      switch (item.kind) {
        case 'hls':
          parts.add('HLS');
          break;
        case 'dash':
          parts.add('DASH');
          break;
        case 'audio':
          parts.add('音频');
          break;
        default:
          parts.add('直接下载器');
      }
      final manifest = item.manifest;
      if (manifest != null && manifest.summary.isNotEmpty) {
        parts.add(manifest.summary);
      }
      if (item.bytes != null) parts.add(_formatBytes(item.bytes!));
      if (ext.isNotEmpty) parts.add(ext.toUpperCase());
    }
    return parts.join(' • ');
  }

  Widget _buildSidebarFooter(bool dark) {
    final border = dark ? AppTokens.divider : const Color(0xFFD9D9D9);
    final bg = dark ? const Color(0xFF252525) : const Color(0xFFECECEC);
    final items = _currentItems;
    final bool enabled;
    final String actionLabel;
    switch (_mode) {
      case _SidebarMode.images:
        enabled = items.any((item) =>
            !_downloadedAssets.contains(item.url) &&
            !_downloadingAssets.contains(item.url));
        actionLabel = '全部下载';
        break;
      case _SidebarMode.subtitles:
        enabled = items.any((item) =>
            !_downloadedAssets.contains(item.url) &&
            !_downloadingAssets.contains(item.url));
        actionLabel = '全部下载';
        break;
      case _SidebarMode.links:
        enabled = items.any((item) =>
            item.kind != 'unknown' &&
            !_added.contains(item.url) &&
            !_adding.contains(item.url));
        actionLabel = '添加全部';
        break;
    }
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF8E8E93);
    final hasContent = switch (_mode) {
      _SidebarMode.links => _links.isNotEmpty,
      _SidebarMode.images => _images.isNotEmpty,
      _SidebarMode.subtitles => _subtitles.isNotEmpty,
    };
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        border: Border(top: BorderSide(color: border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 22,
              decoration: BoxDecoration(
                color: dark ? const Color(0xFF2E2E2E) : Colors.white,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: dark ? const Color(0xFF454545) : const Color(0xFFD1D1D6),
                ),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 5),
                  Icon(Icons.search, size: 11, color: secondary),
                  const SizedBox(width: 3),
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      style: TextStyle(
                        fontSize: 11,
                        color: dark
                            ? AppTokens.textPrimary
                            : AppTokens.textPrimaryLight,
                      ),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        disabledBorder: InputBorder.none,
                        contentPadding:
                            const EdgeInsets.symmetric(vertical: 4),
                        hintText: '搜索',
                        hintStyle:
                            TextStyle(fontSize: 11, color: secondary),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
          _SidebarButton(
            label: actionLabel,
            dark: dark,
            enabled: enabled && !_addingAll,
            onTap: _addAll,
          ),
          const SizedBox(width: 6),
          _SidebarButton(
            label: '清除',
            dark: dark,
            enabled: hasContent,
            onTap: _clearMode,
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------
  // Popovers
  // ------------------------------------------------------------------

  void _closePopover() {
    _popover?.remove();
    _popover = null;
  }

  void _showPopover(
    BuildContext anchor,
    double width,
    Widget child, {
    double maxHeight = 360,
  }) {
    _closePopover();
    _closeHistoryOverlay();
    final box = anchor.findRenderObject() as RenderBox?;
    if (box == null) return;
    final offset = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.sizeOf(context);
    final left = (offset.dx + box.size.width - width)
        .clamp(8.0, (screen.width - width - 8).clamp(8.0, screen.width))
        .toDouble();
    final top = (offset.dy + box.size.height + 6)
        .clamp(8.0, (screen.height - maxHeight - 8).clamp(8.0, screen.height))
        .toDouble();
    final entry = OverlayEntry(
      builder: (_) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _closePopover,
            ),
          ),
          Positioned(
            left: left,
            top: top,
            width: width,
            child: Material(
              color: Theme.of(context).brightness == Brightness.dark
                  ? const Color(0xFF2C2C2C)
                  : Colors.white,
              elevation: 12,
              shadowColor: Colors.black45,
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
    _popover = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  void _closeHistoryOverlay() {
    _historyOverlay?.remove();
    _historyOverlay = null;
  }

  void _showHistoryOverlay() {
    if (!mounted) return;
    final anchorContext = _addressBarKey.currentContext;
    if (anchorContext == null) return;
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box == null) return;
    if (_historyOverlay != null) {
      _historyOverlay?.markNeedsBuild();
      return;
    }
    _closePopover();
    final offset = box.localToGlobal(Offset.zero);
    final screen = MediaQuery.sizeOf(context);
    final width = box.size.width.clamp(320.0, 620.0);
    final left = offset.dx
        .clamp(8.0, (screen.width - width - 8).clamp(8.0, screen.width))
        .toDouble();
    final maxHeight = 320.0;
    final top = (offset.dy + box.size.height + 4)
        .clamp(8.0, (screen.height - maxHeight - 8).clamp(8.0, screen.height))
        .toDouble();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final entry = OverlayEntry(
      builder: (overlayCtx) {
        final rawQuery = _addressController.text.trim();
        final query = rawQuery == _pageUrl ? '' : rawQuery;
        final entries = UgeStore.instance.searchHistory(query, limit: 8);
        final fg = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
        final secondary =
            dark ? AppTokens.textSecondary : const Color(0xFF8E8E93);
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _closeHistoryOverlay,
              ),
            ),
            Positioned(
              left: left,
              top: top,
              width: width,
              child: Material(
                color: dark ? const Color(0xFF2C2C2C) : Colors.white,
                elevation: 12,
                shadowColor: Colors.black45,
                borderRadius: BorderRadius.circular(8),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxHeight),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (entries.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Text(
                            '暂无历史记录',
                            style: TextStyle(fontSize: 11, color: secondary),
                          ),
                        )
                      else
                        Flexible(
                          child: ListView.builder(
                            shrinkWrap: true,
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            itemCount: entries.length,
                            itemBuilder: (ctx, index) {
                              final entry = entries[index];
                              return InkWell(
                                onTap: () {
                                  _closeHistoryOverlay();
                                  _addressController.text = entry.url;
                                  unawaited(_navigate(entry.url));
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(Icons.history,
                                          size: 13, color: secondary),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              entry.title.isEmpty
                                                  ? entry.host
                                                  : entry.title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11.5,
                                                color: fg,
                                              ),
                                            ),
                                            Text(
                                              entry.url,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: secondary,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      if (UgeStore.instance.state.history.isNotEmpty) ...[
                        Divider(
                          height: 1,
                          color: dark
                              ? AppTokens.divider
                              : const Color(0xFFE5E5E5),
                        ),
                        InkWell(
                          onTap: () {
                            unawaited(UgeStore.instance.clearHistory());
                            _closeHistoryOverlay();
                            _toast('已清除历史记录');
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.delete_sweep_outlined,
                                    size: 13, color: secondary),
                                const SizedBox(width: 6),
                                Text(
                                  '清除历史记录',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: secondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    _historyOverlay = entry;
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  Future<UgeBookmark?> _showBookmarkDialog({UgeBookmark? existing}) {
    final defaultName = existing?.name ??
        (_title.isNotEmpty ? _title : (_pageUrl.isNotEmpty ? _pageUrl : ''));
    return showDialog<UgeBookmark>(
      context: context,
      builder: (_) => _UgeBookmarkDialog(
        isEdit: existing != null,
        initialName: defaultName,
        initialUrl: existing?.url ?? _pageUrl,
        pageTitle: existing?.pageTitle ?? _title,
      ),
    );
  }

  Future<void> _saveBookmarks() async {
    await UgeStore.instance.saveBookmarks(_bookmarks);
  }

  Future<void> _bookmarkCurrent() async {
    final url = _pageUrl;
    if (url.isEmpty || url == 'about:blank') {
      _toast('当前没有可添加的页面');
      return;
    }
    final bookmark = await _showBookmarkDialog();
    if (bookmark == null || !mounted) return;
    setState(() {
      _bookmarks.removeWhere((b) => b.url == bookmark.url);
      _bookmarks.insert(0, bookmark);
    });
    await _saveBookmarks();
    _closePopover();
    _toast('已添加书签：${bookmark.name}');
  }

  Future<void> _editBookmark(UgeBookmark bookmark) async {
    final result = await _showBookmarkDialog(existing: bookmark);
    if (result == null || !mounted) return;
    final index = _bookmarks.indexOf(bookmark);
    if (index < 0) return;
    setState(() {
      _bookmarks.removeAt(index);
      _bookmarks.removeWhere((b) => b.url == result.url);
      _bookmarks.insert(index.clamp(0, _bookmarks.length), result);
    });
    await _saveBookmarks();
  }

  Future<void> _removeBookmark(UgeBookmark bookmark) async {
    setState(() => _bookmarks.remove(bookmark));
    await _saveBookmarks();
    if (mounted) _toast('已删除书签');
  }

  void _showBookmarks(BuildContext anchor) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF8E8E93);
    _showPopover(
      anchor,
      310,
      Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
            child: Row(
              children: [
                Text('书签',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: fg)),
                const Spacer(),
                TextButton(
                  onPressed: () => unawaited(_bookmarkCurrent()),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 24),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('添加此页', style: TextStyle(fontSize: 11)),
                ),
              ],
            ),
          ),
          Divider(height: 1,
              color: dark ? AppTokens.divider : const Color(0xFFE5E5E5)),
          if (_bookmarks.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('暂无书签',
                      style: TextStyle(fontSize: 11.5, color: fg)),
                  const SizedBox(height: 4),
                  Text(
                    '打开页面后点击「添加此页」保存到这里',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 10, color: secondary),
                  ),
                ],
              ),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _bookmarks.length,
                itemBuilder: (context, index) {
                  final b = _bookmarks[index];
                  return InkWell(
                    onTap: () {
                      _closePopover();
                      unawaited(_navigate(b.url));
                    },
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 7, 4, 7),
                      child: Row(
                        children: [
                          Icon(Icons.book_outlined,
                              size: 13, color: secondary),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(b.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 11.5, color: fg)),
                                Text(b.url,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        fontSize: 10, color: secondary)),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: '编辑',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            icon: Icon(Icons.edit_outlined,
                                size: 13, color: secondary),
                            onPressed: () {
                              _closePopover();
                              unawaited(_editBookmark(b));
                            },
                          ),
                          IconButton(
                            tooltip: '删除',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(
                              minWidth: 26,
                              minHeight: 26,
                            ),
                            icon: Icon(Icons.delete_outline,
                                size: 13, color: secondary),
                            onPressed: () {
                              _closePopover();
                              unawaited(_removeBookmark(b));
                            },
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
      maxHeight: 340,
    );
  }

  void _showOptions(BuildContext anchor) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final fg = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF8E8E93);
    _showPopover(
      anchor,
      330,
      StatefulBuilder(
        builder: (context, setLocal) {
          void updatePrefs(VoidCallback mutate) {
            setLocal(mutate);
            if (mounted) setState(() {});
            _persistPrefs();
          }

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('选项',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: fg)),
                const SizedBox(height: 12),
                Text('User-Agent',
                    style: TextStyle(fontSize: 11, color: secondary)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final mode in ugeUaModesForPlatform(
                      isMacOS: Platform.isMacOS,
                    ))
                      _uaChip(mode, _ugeUaModeLabel(mode), dark, setLocal),
                  ],
                ),
                if (_uaMode == 'custom') ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: _customUaController,
                    style: TextStyle(fontSize: 11.5, color: fg),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: '输入自定义 User-Agent',
                      hintStyle: TextStyle(fontSize: 11, color: secondary),
                      border: const OutlineInputBorder(),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 7,
                      ),
                    ),
                    onChanged: (value) {
                      _customUa = value.trim();
                      _persistPrefs();
                    },
                    onSubmitted: (_) => unawaited(_applyUa()),
                  ),
                ],
                const SizedBox(height: 10),
                _toggleRow(
                  '允许弹出窗口',
                  _popupsEnabled,
                  dark,
                  (value) {
                    updatePrefs(() {
                      _popupsEnabled = value;
                      if (value) _blockedPopups = 0;
                    });
                    _syncPopupFlag();
                    unawaited(_applyUa(reload: false));
                  },
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 0, bottom: 4),
                  child: Text(
                    '默认拦截弹窗；开启后弹窗会在应用内辅助窗口打开。',
                    style: TextStyle(fontSize: 10, color: secondary),
                  ),
                ),
                _toggleRow(
                  '浏览器兼容层',
                  _compatibility,
                  dark,
                  (value) {
                    _closePopover();
                    setState(() {
                      _compatibility = value;
                      _webViewGeneration++;
                    });
                    _persistPrefs();
                  },
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 0, bottom: 4),
                  child: Text(
                    '为内置浏览器补齐 Safari 常见 API（部分站点需要）。',
                    style: TextStyle(fontSize: 10, color: secondary),
                  ),
                ),
                _toggleRow(
                  '合并相关 HLS 流',
                  _mergeHls,
                  dark,
                  (value) {
                    updatePrefs(() => _mergeHls = value);
                    _closePopover();
                  },
                ),
                _toggleRow(
                  '关闭前提醒未添加结果',
                  _warnOnClose,
                  dark,
                  (value) => updatePrefs(() => _warnOnClose = value),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('图片清理',
                        style: TextStyle(fontSize: 11, color: secondary)),
                    const Spacer(),
                    DropdownButton<int>(
                      value: _imageClearingMode.clamp(0, 2),
                      isDense: true,
                      style: TextStyle(fontSize: 11.5, color: fg),
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('任意导航时清理')),
                        DropdownMenuItem(value: 1, child: Text('仅跨站导航时清理')),
                        DropdownMenuItem(value: 2, child: Text('从不清理')),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        updatePrefs(() => _imageClearingMode = value);
                      },
                    ),
                  ],
                ),
                Row(
                  children: [
                    Text('图片排序',
                        style: TextStyle(fontSize: 11, color: secondary)),
                    const Spacer(),
                    DropdownButton<int>(
                      value: _imageSortingMode.clamp(0, 1),
                      isDense: true,
                      style: TextStyle(fontSize: 11.5, color: fg),
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('发现顺序')),
                        DropdownMenuItem(value: 1, child: Text('按分辨率')),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        updatePrefs(() => _imageSortingMode = value);
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 26,
                  child: FilledButton(
                    onPressed: () {
                      _customUa = _customUaController.text.trim();
                      _persistPrefs();
                      _closePopover();
                      unawaited(_applyUa());
                    },
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      textStyle: const TextStyle(fontSize: 11),
                    ),
                    child: const Text('应用并刷新'),
                  ),
                ),
              ],
            ),
          );
        },
      ),
      maxHeight: 440,
    );
  }

  Widget _uaChip(
    String value,
    String label,
    bool dark,
    StateSetter setLocal,
  ) {
    final selected = _uaMode == value;
    return GestureDetector(
      onTap: () {
        setLocal(() => _uaMode = _normalizeUaMode(value));
        _persistPrefs();
        if (_uaMode != 'custom') unawaited(_applyUa());
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected
              ? _ugeAccent.withValues(alpha: dark ? 0.28 : 0.12)
              : (dark ? const Color(0xFF3A3A3A) : const Color(0xFFF0F0F0)),
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: selected ? _ugeAccent : Colors.transparent,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11,
            color: selected
                ? _ugeAccent
                : (dark ? AppTokens.textSecondary : const Color(0xFF3A3A3C)),
          ),
        ),
      ),
    );
  }

  Widget _toggleRow(
    String label,
    bool value,
    bool dark,
    ValueChanged<bool> onChanged,
  ) {
    return SizedBox(
      height: 28,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight,
              ),
            ),
          ),
          Transform.scale(
            scale: 0.7,
            child: Switch(
              value: value,
              onChanged: onChanged,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );
  }

  void _showHelp() {
    _closePopover();
    _closeHistoryOverlay();
    if (widget.request == null) {
      // 子窗口交给主引擎打开/聚焦帮助窗口；主引擎会定位到自定义提取主题。
      unawaited(MacChildBridge.callMain('uge.help'));
    } else {
      unawaited(HelpWindow.show(context, topic: kUgeHelpTopicId));
    }
  }
}

// ----------------------------------------------------------------------
// Small chrome widgets
// ----------------------------------------------------------------------

class _NavButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Future<void> Function()? onTap;

  const _NavButton({
    required this.icon,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap == null ? null : () => onTap!(),
      child: Center(child: Icon(icon, size: 17, color: color)),
    );
  }
}

class _ChromeIcon extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final double size;
  final Color color;
  final VoidCallback? onTap;

  const _ChromeIcon({
    required this.icon,
    required this.tooltip,
    required this.size,
    required this.color,
    this.onTap,
  });

  @override
  State<_ChromeIcon> createState() => _ChromeIconState();
}

class _ChromeIconState extends State<_ChromeIcon> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: _hover
                  ? (Theme.of(context).brightness == Brightness.dark
                      ? AppTokens.hover
                      : const Color(0x0D000000))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(widget.icon, size: widget.size, color: widget.color),
          ),
        ),
      ),
    );
  }
}

class _ActionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final bool active;
  final int? badge;
  final VoidCallback onTap;

  const _ActionButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.active = false,
    this.badge,
  });

  @override
  State<_ActionButton> createState() => _ActionButtonState();
}

class _ActionButtonState extends State<_ActionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 36,
            height: 28,
            decoration: BoxDecoration(
              color: widget.active
                  ? _ugeAccent.withValues(alpha: dark ? 0.22 : 0.10)
                  : (_hover
                      ? (dark
                          ? AppTokens.hover
                          : const Color(0x0D000000))
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(5),
            ),
            child: Stack(
              children: [
                Center(
                  child: Icon(widget.icon, size: 16, color: widget.color),
                ),
                if (widget.badge != null && widget.badge! > 0)
                  Positioned(
                    right: 2,
                    top: 2,
                    child: Container(
                      constraints:
                          const BoxConstraints(minWidth: 12, minHeight: 12),
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFF3B30),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        widget.badge! > 99 ? '99+' : '${widget.badge}',
                        style: const TextStyle(
                          fontSize: 8,
                          height: 1.1,
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarButton extends StatefulWidget {
  final String label;
  final bool dark;
  final bool enabled;
  final VoidCallback onTap;

  const _SidebarButton({
    required this.label,
    required this.dark,
    required this.enabled,
    required this.onTap,
  });

  @override
  State<_SidebarButton> createState() => _SidebarButtonState();
}

class _SidebarButtonState extends State<_SidebarButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final fg = widget.enabled
        ? (dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight)
        : (dark ? AppTokens.textTertiary : const Color(0xFFB0B0B5));
    final bg = dark
        ? (widget.enabled ? const Color(0xFF3A3A3A) : const Color(0xFF2A2A2A))
        : (widget.enabled
            ? (_hover ? Colors.white : const Color(0xFFF7F7F7))
            : const Color(0xFFE4E4E4));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.enabled ? widget.onTap : null,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          height: 22,
          constraints: const BoxConstraints(minWidth: 52),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(5),
            border: Border.all(
              color: dark ? const Color(0xFF474747) : const Color(0xFFD1D1D6),
            ),
          ),
          child: Text(widget.label,
              style: TextStyle(fontSize: 11, color: fg)),
        ),
      ),
    );
  }
}

class _UgeRow extends StatefulWidget {
  final _CapturedItem item;
  final bool dark;
  final bool added;
  final bool adding;
  final bool showAdd;
  final bool showDownload;
  final bool downloading;
  final double? downloadProgress;
  final bool downloaded;
  final String subtitle;
  final VoidCallback onAdd;
  final VoidCallback onDownload;
  final void Function(BuildContext context) onInfo;
  final VoidCallback onRename;
  final VoidCallback onRemove;

  const _UgeRow({
    super.key,
    required this.item,
    required this.dark,
    required this.added,
    required this.adding,
    required this.showAdd,
    required this.subtitle,
    required this.onAdd,
    required this.onInfo,
    required this.onRename,
    required this.onRemove,
    this.showDownload = false,
    this.downloading = false,
    this.downloadProgress,
    this.downloaded = false,
    required this.onDownload,
  });

  @override
  State<_UgeRow> createState() => _UgeRowState();
}

class _UgeRowState extends State<_UgeRow> {
  bool _hover = false;

  Future<void> _showContextMenu(BuildContext context, Offset position) async {
    final selected = await showMenu<String>(
      context: context,
      position: RelativeRect.fromLTRB(
        position.dx,
        position.dy,
        position.dx,
        position.dy,
      ),
      items: <PopupMenuEntry<String>>[
        if (widget.showAdd)
          PopupMenuItem<String>(
            value: 'add',
            enabled: !widget.added && !widget.adding,
            child: Text(widget.added ? '已加入下载队列' : '加入下载队列'),
          ),
        if (widget.showDownload)
          PopupMenuItem<String>(
            value: 'download',
            enabled: !widget.downloaded && !widget.downloading,
            child: Text(widget.downloaded ? '已下载' : '下载'),
          ),
        const PopupMenuItem<String>(value: 'rename', child: Text('重命名…')),
        const PopupMenuItem<String>(value: 'info', child: Text('查看信息')),
        const PopupMenuItem<String>(value: 'copy', child: Text('复制链接')),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(value: 'remove', child: Text('移除')),
      ],
    );
    switch (selected) {
      case 'add':
        widget.onAdd();
        break;
      case 'download':
        widget.onDownload();
        break;
      case 'rename':
        widget.onRename();
        break;
      case 'info':
        widget.onInfo(context);
        break;
      case 'copy':
        await Clipboard.setData(
          ClipboardData(text: widget.item.downloadUrl ?? widget.item.url),
        );
        break;
      case 'remove':
        widget.onRemove();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final fg = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF6E6E73);
    final tertiary =
        dark ? AppTokens.textTertiary : const Color(0xFF8E8E93);
    final divider = dark ? AppTokens.divider : const Color(0xFFE5E5E5);
    final done = widget.added || widget.downloaded;
    Widget trailingAction() {
      if (widget.showAdd) {
        if (widget.adding) {
          return const SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 1.5,
              color: _ugeAccent,
            ),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.added ? null : widget.onAdd,
          child: Icon(
            widget.added ? Icons.check_circle : Icons.add_circle_outline,
            size: 15,
            color: widget.added ? tertiary : _ugeAccent,
          ),
        );
      }
      if (widget.showDownload) {
        if (widget.downloading) {
          return SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              value: (widget.downloadProgress ?? 0) > 0
                  ? widget.downloadProgress
                  : null,
              color: _ugeAccent,
            ),
          );
        }
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.downloaded ? null : widget.onDownload,
          child: Icon(
            widget.downloaded
                ? Icons.check_circle
                : Icons.download_outlined,
            size: 15,
            color: widget.downloaded ? tertiary : _ugeAccent,
          ),
        );
      }
      return const SizedBox.shrink();
    }

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (details) =>
          unawaited(_showContextMenu(context, details.globalPosition)),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Container(
          height: 48,
          decoration: BoxDecoration(
            color: _hover
                ? (dark ? const Color(0x14FFFFFF) : const Color(0x0A000000))
                : Colors.transparent,
            border: Border(bottom: BorderSide(color: divider)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(11, 4, 4, 4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        widget.item.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.1,
                          fontWeight: FontWeight.w500,
                          color: done ? tertiary : fg,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10.5,
                          height: 1.1,
                          color: secondary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        widget.item.host,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          height: 1.1,
                          color: tertiary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              SizedBox(
                width: 32,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => widget.onInfo(context),
                      child: Icon(Icons.info_outline, size: 14, color: tertiary),
                    ),
                    if (widget.showAdd || widget.showDownload) ...[
                      const SizedBox(height: 3),
                      trailingAction(),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImageTile extends StatefulWidget {
  final _CapturedItem item;
  final bool dark;
  final bool downloading;
  final double? progress;
  final bool downloaded;
  final Future<Uint8List?> Function(_CapturedItem) imageLoader;
  final VoidCallback onDownload;
  final void Function(BuildContext context) onInfo;

  const _ImageTile({
    super.key,
    required this.item,
    required this.dark,
    required this.downloading,
    required this.progress,
    required this.downloaded,
    required this.imageLoader,
    required this.onDownload,
    required this.onInfo,
  });

  @override
  State<_ImageTile> createState() => _ImageTileState();
}

class _ImageTileState extends State<_ImageTile> {
  bool _hover = false;
  Future<Uint8List?>? _future;

  @override
  void initState() {
    super.initState();
    _future = widget.imageLoader(widget.item);
  }

  @override
  void didUpdateWidget(covariant _ImageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.url != widget.item.url) {
      _future = widget.imageLoader(widget.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = widget.dark;
    final secondary =
        dark ? AppTokens.textSecondary : const Color(0xFF6E6E73);
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Container(
        decoration: BoxDecoration(
          color: dark ? const Color(0xFF2A2A2A) : Colors.white,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(
            color: _hover
                ? _ugeAccent.withValues(alpha: 0.5)
                : (dark ? AppTokens.divider : const Color(0xFFE0E0E0)),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FutureBuilder<Uint8List?>(
                    future: _future,
                    builder: (context, snapshot) {
                      final bytes = snapshot.data;
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return Center(
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.5,
                              color: secondary,
                            ),
                          ),
                        );
                      }
                      if (bytes != null && bytes.isNotEmpty) {
                        return Image.memory(
                          bytes,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Center(
                            child: Icon(
                              Icons.image_not_supported_outlined,
                              size: 22,
                              color: secondary,
                            ),
                          ),
                        );
                      }
                      return Center(
                        child: Icon(
                          Icons.image_not_supported_outlined,
                          size: 22,
                          color: secondary,
                        ),
                      );
                    },
                  ),
                  if (widget.downloading)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: LinearProgressIndicator(
                        value: (widget.progress ?? 0) > 0
                            ? widget.progress
                            : null,
                        minHeight: 2.5,
                        backgroundColor: Colors.black26,
                        color: _ugeAccent,
                      ),
                    ),
                  Positioned(
                    right: 5,
                    bottom: 5,
                    child: Tooltip(
                      message: widget.downloaded
                          ? '已下载'
                          : widget.downloading
                              ? '下载中…'
                              : '下载图片',
                      child: GestureDetector(
                        onTap: widget.downloaded || widget.downloading
                            ? null
                            : widget.onDownload,
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.58),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: Icon(
                            widget.downloaded
                                ? Icons.check
                                : Icons.download,
                            size: 14,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 4,
                    top: 4,
                    child: GestureDetector(
                      onTap: () => widget.onInfo(context),
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.48),
                          shape: BoxShape.circle,
                        ),
                        alignment: Alignment.center,
                        child: const Icon(
                          Icons.info_outline,
                          size: 12,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.item.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 10.5,
                      color: dark
                          ? AppTokens.textPrimary
                          : AppTokens.textPrimaryLight,
                    ),
                  ),
                  Text(
                    [
                      if (widget.item.width > 0)
                        '${widget.item.width}×${widget.item.height}',
                      if (widget.item.bytes != null)
                        _formatBytesStatic(widget.item.bytes!),
                    ].join(' • '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 9.5, color: secondary),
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


/// 重命名对话框自己持有输入控制器，避免退场动画期间提前 dispose。
class _UgeRenameDialog extends StatefulWidget {
  final String initialTitle;

  const _UgeRenameDialog({required this.initialTitle});

  @override
  State<_UgeRenameDialog> createState() => _UgeRenameDialogState();
}

class _UgeRenameDialogState extends State<_UgeRenameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        style: const TextStyle(fontSize: 13),
        decoration: const InputDecoration(isDense: true),
        onSubmitted: (text) => Navigator.of(context).pop(text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}

/// 添加/编辑书签对话框。
class _UgeBookmarkDialog extends StatefulWidget {
  final bool isEdit;
  final String initialName;
  final String initialUrl;
  final String pageTitle;

  const _UgeBookmarkDialog({
    required this.isEdit,
    required this.initialName,
    required this.initialUrl,
    required this.pageTitle,
  });

  @override
  State<_UgeBookmarkDialog> createState() => _UgeBookmarkDialogState();
}

class _UgeBookmarkDialogState extends State<_UgeBookmarkDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _urlController;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
    _urlController = TextEditingController(text: widget.initialUrl);
  }

  @override
  void dispose() {
    _nameController.dispose();
    _urlController.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameController.text.trim();
    final url = _urlController.text.trim();
    if (url.isEmpty) return;
    Navigator.of(context).pop(UgeBookmark(
      name: name.isEmpty ? url : name,
      url: url,
      pageTitle: widget.pageTitle,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.isEdit ? '编辑书签' : '添加书签'),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _nameController,
              autofocus: true,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                labelText: '名称',
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _urlController,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                labelText: '网址',
                isDense: true,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}

class _UgePopupWindow extends StatefulWidget {
  final int windowId;
  final URLRequest request;
  final WebViewEnvironment? environment;
  final String userAgent;
  final ValueListenable<bool> muted;

  const _UgePopupWindow({
    required this.windowId,
    required this.request,
    required this.environment,
    required this.userAgent,
    required this.muted,
  });

  @override
  State<_UgePopupWindow> createState() => _UgePopupWindowState();
}

class _UgePopupWindowState extends State<_UgePopupWindow> {
  InAppWebViewController? _controller;
  bool _loading = true;
  String _title = '弹出窗口';
  String _url = '';

  @override
  void initState() {
    super.initState();
    widget.muted.addListener(_onMutedChanged);
  }

  @override
  void dispose() {
    widget.muted.removeListener(_onMutedChanged);
    super.dispose();
  }

  void _onMutedChanged() {
    unawaited(_applyMute());
  }

  Future<void> _applyMute() async {
    final c = _controller;
    if (c == null) return;
    final flag = widget.muted.value ? 'true' : 'false';
    try {
      await c.evaluateJavascript(source: '''
(function() {
  window.__ugeMuted = $flag;
  try {
    document.querySelectorAll("video,audio").forEach(function(m) { m.muted = $flag; });
  } catch (e) {}
  try {
    for (var i = 0; i < window.frames.length; i++) {
      try { window.frames[i].postMessage({__ugeMute: $flag}, "*"); } catch (e) {}
    }
  } catch (e) {}
})();
''');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final chrome = dark ? const Color(0xFF2A2A2A) : const Color(0xFFF3F3F3);
    final fg = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF1E1E1E) : Colors.white,
      body: Column(
        children: [
          Container(
            height: 34,
            color: chrome,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              children: [
                IconButton(
                  tooltip: '关闭',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  icon: Icon(Icons.close, size: 15, color: fg),
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    _title.isNotEmpty ? _title : _url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: fg),
                  ),
                ),
                IconButton(
                  tooltip: '刷新',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  icon: Icon(Icons.refresh, size: 15, color: fg),
                  onPressed: () => _controller?.reload(),
                ),
              ],
            ),
          ),
          if (_loading)
            const LinearProgressIndicator(minHeight: 2, color: _ugeAccent),
          Expanded(
            child: InAppWebView(
              key: ValueKey('uge-popup-${widget.windowId}'),
              windowId: widget.windowId,
              webViewEnvironment: widget.environment,
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                userAgent: widget.userAgent,
                javaScriptCanOpenWindowsAutomatically: true,
                supportMultipleWindows: true,
                mediaPlaybackRequiresUserGesture: false,
                allowsBackForwardNavigationGestures: true,
              ),
              initialUserScripts: UnmodifiableListView<UserScript>([
                UserScript(
                  source: 'window.__ugeMuted = ${widget.muted.value};\n$kUgeMuteJs',
                  injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
                  forMainFrameOnly: false,
                ),
              ]),
              onWebViewCreated: (controller) {
                _controller = controller;
                unawaited(_applyMute());
              },
              onLoadStart: (controller, url) {
                if (!mounted) return;
                setState(() {
                  _loading = true;
                  if (url != null) _url = url.toString();
                });
              },
              onLoadStop: (controller, url) {
                if (!mounted) return;
                setState(() {
                  _loading = false;
                  if (url != null) _url = url.toString();
                });
              },
              onTitleChanged: (controller, title) {
                if (!mounted || title == null || title.isEmpty) return;
                setState(() => _title = title);
              },
              onUpdateVisitedHistory: (controller, url, isReload) {
                if (!mounted || url == null) return;
                setState(() => _url = url.toString());
              },
              onCloseWindow: (controller) {
                if (mounted) Navigator.of(context).maybePop();
              },
              onReceivedError: (controller, request, error) {
                debugPrint('[UGE] 弹窗加载错误: ${error.description}');
              },
            ),
          ),
        ],
      ),
    );
  }
}

String _formatBytesStatic(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  return '$bytes B';
}
