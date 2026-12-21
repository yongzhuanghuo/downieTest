import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/sites/custom_integration.dart';
import '../core/storage/settings_storage.dart';
import '../features/preferences/preferences_window.dart';
import '../features/settings/settings_provider.dart';
import 'mac_window_bridge.dart';
import 'theme/mac_theme.dart';

/// 独立「偏好设置」子窗口的 Flutter 入口。
///
/// 子引擎不直接读写设置 Hive：启动/每次打开时从主引擎取设置快照，
/// 修改通过 `prefs.save` 交给主引擎统一保存并广播，避免两个引擎冲突。
class PreferencesChildApp extends StatefulWidget {
  const PreferencesChildApp({super.key});

  @override
  State<PreferencesChildApp> createState() => _PreferencesChildAppState();
}

class _PreferencesChildAppState extends State<PreferencesChildApp> {
  static const _channel = MethodChannel('downie6/window_bridge');

  bool _ready = false;
  bool _refreshing = false;
  bool _openingQueued = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    SettingsStorage.instance.configureRemote(
      onSave: (settings) async {
        await MacChildBridge.callMain('prefs.save', settings.toMap());
      },
    );
    _channel.setMethodCallHandler(_onBridgeCall);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<Map<String, dynamic>?> _fetchSettings() async {
    try {
      final raw = await MacChildBridge.callMain('prefs.init');
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (e) {
      debugPrint('[偏好设置] 读取主窗口设置失败: $e');
    }
    return null;
  }

  Future<void> _loadInitial() async {
    final raw = await _fetchSettings();
    if (!mounted) return;
    SettingsStorage.instance.primeRemote(
      raw == null ? AppSettings.defaults : AppSettings.fromMap(raw),
    );
    CustomIntegrationsStore.instance.markStale();
    if (!mounted) return;
    setState(() {
      _ready = true;
      _epoch++;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_channel.invokeMethod<void>('prefsReady').catchError((_) {}));
    });
    if (_openingQueued) {
      _openingQueued = false;
      unawaited(_refreshForOpen());
    }
  }

  Future<dynamic> _onBridgeCall(MethodCall call) async {
    if (call.method == 'openPrefs') {
      if (!_ready) {
        _openingQueued = true;
        return null;
      }
      unawaited(_refreshForOpen());
    }
    return null;
  }

  Future<void> _refreshForOpen() async {
    if (_refreshing) {
      _openingQueued = true;
      return;
    }
    _refreshing = true;
    try {
      final raw = await _fetchSettings();
      if (!mounted) return;
      if (raw != null) {
        SettingsStorage.instance.primeRemote(AppSettings.fromMap(raw));
      }
      CustomIntegrationsStore.instance.markStale();
      if (!mounted) return;
      setState(() => _epoch++);
    } finally {
      _refreshing = false;
      if (_openingQueued && mounted) {
        _openingQueued = false;
        unawaited(_refreshForOpen());
      }
    }
  }

  void _showLicense() {
    unawaited(MacChildBridge.callMain('prefs.license').catchError((_) {}));
  }

  Future<void> _clearFinished() async {
    try {
      await MacChildBridge.callMain('prefs.clearFinished');
    } catch (e) {
      debugPrint('[偏好设置] 清空任务失败: $e');
    }
  }

  Future<void> _customIntegrationsChanged() async {
    try {
      await MacChildBridge.callMain('prefs.customChanged');
    } catch (e) {
      debugPrint('[偏好设置] 同步自定义集成失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: MacThemeData.forBrightness(Brightness.light),
        darkTheme: MacThemeData.forBrightness(Brightness.dark),
        themeMode: ThemeMode.system,
        home: const _PrefsLoadingShell(),
      );
    }
    return ProviderScope(
      key: ValueKey(_epoch),
      child: Consumer(
        builder: (context, ref, _) {
          final mode = ref.watch(themeModeProvider);
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: MacThemeData.forBrightness(Brightness.light),
            darkTheme: MacThemeData.forBrightness(Brightness.dark),
            themeMode: mode,
            home: Scaffold(
              resizeToAvoidBottomInset: false,
              body: PreferencesWindow(
                onShowLicense: _showLicense,
                onClearFinished: _clearFinished,
                onCustomIntegrationsChanged: _customIntegrationsChanged,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PrefsLoadingShell extends StatelessWidget {
  const _PrefsLoadingShell();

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
