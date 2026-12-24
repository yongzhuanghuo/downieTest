import 'dart:async';

import 'package:flutter/material.dart';

import '../features/help/support_report.dart';
import 'mac_window_bridge.dart';
import 'pages/mac_support_dialog.dart';
import 'theme/mac_theme.dart';

/// 独立「联系支持」子窗口的 Flutter 入口。
///
/// 邮箱与诊断信息由主引擎读取（设置、许可证、SQLite 任务记录和日志都在
/// 主引擎），子窗口只负责表单与提交；关闭/打开帮助通过子窗口桥转发。
class MacSupportWindowApp extends StatelessWidget {
  final String reportUrl;
  final String initialMessage;
  final String account;
  final String? taskId;

  const MacSupportWindowApp({
    super.key,
    this.reportUrl = '',
    this.initialMessage = '',
    this.account = '',
    this.taskId,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MacThemeData.forBrightness(Brightness.light),
      darkTheme: MacThemeData.forBrightness(Brightness.dark),
      themeMode: ThemeMode.system,
      home: _SupportChildHost(
        reportUrl: reportUrl,
        initialMessage: initialMessage,
        account: account,
        taskId: taskId,
      ),
    );
  }
}

class _SupportChildHost extends StatefulWidget {
  final String reportUrl;
  final String initialMessage;
  final String account;
  final String? taskId;

  const _SupportChildHost({
    required this.reportUrl,
    required this.initialMessage,
    required this.account,
    this.taskId,
  });

  @override
  State<_SupportChildHost> createState() => _SupportChildHostState();
}

class _SupportChildHostState extends State<_SupportChildHost> {
  String _email = '';
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    unawaited(_init());
  }

  Future<void> _init() async {
    var email = '';
    try {
      final raw = await MacChildBridge.callMain('support.init');
      if (raw is Map) email = raw['email']?.toString() ?? '';
    } catch (e) {
      debugPrint('[联系支持] 读取账户信息失败: $e');
    }
    if (!mounted) return;
    setState(() {
      _email = email;
      _ready = true;
    });
  }

  Future<String> _loadDiagnostics() async {
    try {
      final raw = await MacChildBridge.callMain('support.diagnostics', {
        'taskId': widget.taskId ?? '',
      });
      if (raw is String && raw.trim().isNotEmpty) return raw;
    } catch (e) {
      debugPrint('[联系支持] 读取诊断信息失败: $e');
    }
    return collectSupportDiagnostics(taskId: widget.taskId);
  }

  void _close() {
    unawaited(MacChildBridge.closeSelf().catchError((_) {}));
  }

  void _openHelp() {
    unawaited(MacChildBridge.callMain('support.help').catchError((_) {}));
    _close();
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    if (!_ready) {
      return ColoredBox(color: p.panel, child: const SizedBox.expand());
    }
    return MacSupportFlow(
      reportUrl: widget.reportUrl,
      initialMessage: widget.initialMessage,
      account: widget.account,
      taskId: widget.taskId,
      initialEmail: _email,
      onClose: _close,
      onOpenHelp: _openHelp,
      loadDiagnostics: _loadDiagnostics,
    );
  }
}
