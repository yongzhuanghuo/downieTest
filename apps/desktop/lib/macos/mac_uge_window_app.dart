import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/sites/custom_integration.dart';
import '../core/storage/settings_storage.dart';
import '../core/storage/uge_store.dart';
import '../features/downloads/web_capture_dialog.dart';
import 'mac_help_window_app.dart';
import 'mac_history_window_app.dart';
import 'mac_menu_bar_app.dart';
import 'mac_preferences_window_app.dart';
import 'mac_support_window_app.dart';
import 'theme/mac_theme.dart';

/// 子窗口引擎的启动入口（由 main 的 multi_window 参数分流）。
Future<void> runMacChildWindow(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final payload = args.length > 2 ? args[2] : '{}';
  Map<String, dynamic> data;
  try {
    data = Map<String, dynamic>.from(jsonDecode(payload) as Map);
  } catch (_) {
    data = const {};
  }
  final type = data['type'] as String?;
  if (type == 'menubar') {
    runApp(const MacMenuBarApp());
    return;
  }
  if (type == 'help') {
    runApp(MacHelpWindowApp(initialTopic: data['topic'] as String?));
    return;
  }
  if (type == 'preferences') {
    runApp(const PreferencesChildApp());
    return;
  }
  if (type == 'history') {
    runApp(const HistoryChildApp());
    return;
  }
  if (type == 'support') {
    runApp(
      MacSupportWindowApp(
        reportUrl: (data['reportUrl'] as String?) ?? '',
        initialMessage: (data['initialMessage'] as String?) ?? '',
        account: (data['account'] as String?) ?? '',
        taskId: data['taskId'] as String?,
      ),
    );
    return;
  }
  if (type != 'uge') {
    runApp(const SizedBox.shrink());
    return;
  }

  // 先启动 Flutter 并渲染首帧，让原生窗口尽快显示；设置、状态和
  // WebView2 环境在首帧之后异步初始化，避免打开窗口时先卡顿再出现。
  runApp(
    ProviderScope(
      child: MacUgeWindowApp(
        url: (data['url'] as String?) ?? '',
        auto: (data['auto'] as bool?) ?? false,
      ),
    ),
  );
}

class MacUgeWindowApp extends StatefulWidget {
  final String url;
  final bool auto;

  const MacUgeWindowApp({super.key, required this.url, required this.auto});

  @override
  State<MacUgeWindowApp> createState() => _MacUgeWindowAppState();
}

class _MacUgeWindowAppState extends State<MacUgeWindowApp> {
  static const _bridge = MethodChannel('downie4/window_bridge');
  final _navigatorKey = GlobalKey<NavigatorState>();
  WebViewEnvironment? _environment;
  bool _ready = false;
  bool _opening = false;
  String _pendingUrl = '';
  bool _pendingAuto = false;

  @override
  void initState() {
    super.initState();
    _pendingUrl = widget.url;
    _pendingAuto = widget.auto;
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      await SettingsStorage.instance.init();
    } catch (e) {
      debugPrint('[子窗口] 设置初始化失败: $e');
    }
    try {
      await UgeStore.instance.ensureLoaded();
    } catch (e) {
      debugPrint('[子窗口] 读取自定义提取状态失败: $e');
    }
    try {
      await CustomIntegrationsStore.instance.load();
    } catch (e) {
      debugPrint('[子窗口] 自定义集成加载失败: $e');
    }

    WebViewEnvironment? environment;
    if (Platform.isWindows) {
      try {
        final dir = await SettingsStorage.getStorageDir();
        environment = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(
            userDataFolder: '${dir.path}\\WebView2',
          ),
        );
      } catch (e) {
        debugPrint('[子窗口] WebView2 环境创建失败: $e');
      }
    }
    if (!mounted) return;
    setState(() {
      _environment = environment;
      _ready = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
  }

  Future<void> _open() async {
    if (_opening || !_ready) return;
    _opening = true;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) {
      _opening = false;
      return;
    }
    final pending = await navigator.push<List<CapturedMedia>>(
      PageRouteBuilder<List<CapturedMedia>>(
        opaque: true,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => WebCaptureDialog(
          url: _pendingUrl,
          auto: _pendingAuto,
          environment: _environment,
          onAdd: _addToMain,
          onQueuePage: _queuePageInMain,
        ),
      ),
    );
    await _notifyClosed(pending);
  }

  Future<String?> _addToMain(CapturedMedia media) async {
    try {
      return await _bridge.invokeMethod<String>('callMain', {
        'method': 'uge.add',
        'payload': {'media': media.toJson()},
      });
    } catch (e) {
      return '主窗口不可用：$e';
    }
  }

  Future<void> _queuePageInMain(String url) async {
    try {
      await _bridge.invokeMethod('callMain', {
        'method': 'uge.queuePage',
        'payload': {'url': url},
      });
    } catch (e) {
      debugPrint('[子窗口] 通知主窗口失败: $e');
    }
  }

  void _installIdleHandler() {
    if (!mounted || _opening) return;
    _bridge.setMethodCallHandler(_onIdleBridgeCall);
  }

  Future<dynamic> _onIdleBridgeCall(MethodCall call) async {
    if (call.method == 'openUge') {
      final args = call.arguments;
      final map = args is Map
          ? Map<String, dynamic>.from(args)
          : const <String, dynamic>{};
      _pendingUrl = map['url']?.toString() ?? '';
      _pendingAuto = map['auto'] == true;
      if (!mounted || !_ready) return null;
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_open());
      });
    }
    return null;
  }

  Future<void> _notifyClosed(List<CapturedMedia>? pending) async {
    _opening = false;
    try {
      await _bridge.invokeMethod('callMain', {
        'method': 'uge.closed',
        'payload': {
          'pending': pending?.map((m) => m.toJson()).toList() ?? const [],
        },
      });
    } catch (e) {
      debugPrint('[子窗口] 关闭通知失败: $e');
    }
    // 原生层会隐藏并复用当前窗口而不是销毁引擎；先接管通道，等待下一次 openUge。
    _installIdleHandler();
    try {
      await _bridge.invokeMethod('closeSelf');
    } catch (e) {
      debugPrint('[子窗口] 关闭失败: $e');
    }
    _installIdleHandler();
    WidgetsBinding.instance.addPostFrameCallback((_) => _installIdleHandler());
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      navigatorKey: _navigatorKey,
      theme: MacThemeData.forBrightness(Brightness.light),
      darkTheme: MacThemeData.forBrightness(Brightness.dark),
      home: _ready
          ? const Scaffold(
              backgroundColor: Colors.white,
              body: SizedBox.expand(),
            )
          : const _UgeLoadingShell(),
    );
  }
}

class _UgeLoadingShell extends StatelessWidget {
  const _UgeLoadingShell();

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: dark ? const Color(0xFF1E1E1E) : const Color(0xFFF5F5F7),
      body: Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: dark ? Colors.white70 : const Color(0xFF0A84FF),
          ),
        ),
      ),
    );
  }
}
