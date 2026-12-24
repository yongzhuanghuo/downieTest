import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../features/history/history_entry.dart';
import 'mac_window_bridge.dart';
import 'pages/mac_history_window.dart';
import 'theme/mac_theme.dart';

/// 独立「历史记录」子窗口的 Flutter 入口。
///
/// 子引擎不直接打开 SQLite：由主引擎查库后通过通道传回条目；
/// 删除/清空、打开文件位置、浏览器打开等动作也转发给主引擎执行。
class HistoryChildApp extends StatefulWidget {
  const HistoryChildApp({super.key});

  @override
  State<HistoryChildApp> createState() => _HistoryChildAppState();
}

class _HistoryChildAppState extends State<HistoryChildApp> {
  static const _channel = MethodChannel('downie4/window_bridge');

  List<HistoryEntry> _entries = const [];
  bool _loading = true;
  String? _error;
  bool _ready = false;
  bool _openQueued = false;
  bool _refreshing = false;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onBridgeCall);
    unawaited(_loadInitial());
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<HistoryEntriesResult> _fetchEntries() async {
    try {
      final raw = await MacChildBridge.callMain('history.init');
      final entries = _parseEntries(raw);
      if (entries == null) {
        return const HistoryEntriesResult(error: '历史记录数据无效');
      }
      return HistoryEntriesResult(entries: entries);
    } catch (e) {
      debugPrint('[历史记录] 读取失败: $e');
      return const HistoryEntriesResult(error: '历史记录加载失败');
    }
  }

  List<HistoryEntry>? _parseEntries(dynamic raw) {
    if (raw is! List) return null;
    final entries = <HistoryEntry>[];
    for (final item in raw) {
      if (item is Map) {
        entries.add(HistoryEntry.fromMap(Map<String, dynamic>.from(item)));
      }
    }
    return entries;
  }

  Future<void> _loadInitial() async {
    final result = await _fetchEntries();
    if (!mounted) return;
    setState(() {
      _entries = result.entries ?? const [];
      _loading = false;
      _error = result.error;
      _ready = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_channel.invokeMethod<void>('historyReady').catchError((_) {}));
    });
    if (_openQueued) {
      _openQueued = false;
      unawaited(_reload());
    }
  }

  Future<dynamic> _onBridgeCall(MethodCall call) async {
    if (call.method == 'openHistory') {
      if (!_ready) {
        _openQueued = true;
        return null;
      }
      setState(() => _epoch++);
      unawaited(_reload());
    }
    return null;
  }

  Future<void> _reload() async {
    if (_refreshing) {
      _openQueued = true;
      return;
    }
    _refreshing = true;
    try {
      final result = await _fetchEntries();
      if (!mounted) return;
      setState(() {
        if (result.entries != null) {
          _entries = result.entries!;
          _error = null;
        } else {
          _error = result.error ?? '历史记录加载失败';
        }
        _loading = false;
      });
    } finally {
      _refreshing = false;
      if (_openQueued && mounted) {
        _openQueued = false;
        unawaited(_reload());
      }
    }
  }

  void _applyEntries(dynamic raw) {
    final entries = _parseEntries(raw);
    if (entries == null) throw StateError('主窗口返回了无效的历史记录');
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _loading = false;
      _error = null;
    });
  }

  Future<void> _deleteEntry(HistoryEntry entry) async {
    final raw = await MacChildBridge.callMain('history.delete', {
      'id': entry.id,
    });
    _applyEntries(raw);
  }

  Future<void> _clearAll() async {
    final raw = await MacChildBridge.callMain('history.clear');
    _applyEntries(raw);
  }

  Future<HistoryActionResult> _openLocation(HistoryEntry entry) async {
    try {
      final raw = await MacChildBridge.callMain('history.reveal', {
        'path': entry.outputPath ?? '',
      });
      if (raw is Map) {
        return HistoryActionResult.fromMap(Map<String, dynamic>.from(raw));
      }
    } catch (e) {
      debugPrint('[历史记录] 打开文件位置失败: $e');
    }
    return const HistoryActionResult(ok: false, message: '无法打开文件位置');
  }

  Future<HistoryActionResult> _openInBrowser(HistoryEntry entry) async {
    try {
      final raw = await MacChildBridge.callMain('history.openUrl', {
        'url': entry.openUrl,
      });
      if (raw is Map) {
        return HistoryActionResult.fromMap(Map<String, dynamic>.from(raw));
      }
    } catch (e) {
      debugPrint('[历史记录] 打开浏览器失败: $e');
    }
    return const HistoryActionResult(ok: false, message: '无法打开浏览器');
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MacThemeData.forBrightness(Brightness.light),
      darkTheme: MacThemeData.forBrightness(Brightness.dark),
      themeMode: ThemeMode.system,
      home: Scaffold(
        resizeToAvoidBottomInset: false,
        body: MacHistoryWindow(
          key: ValueKey(_epoch),
          entries: _entries,
          loading: _loading,
          error: _error,
          onRefresh: _reload,
          onDelete: _deleteEntry,
          onClearAll: _clearAll,
          onOpenLocation: _openLocation,
          onOpenInBrowser: _openInBrowser,
        ),
      ),
    );
  }
}

class HistoryEntriesResult {
  final List<HistoryEntry>? entries;
  final String? error;

  const HistoryEntriesResult({this.entries, this.error});
}
