import 'package:flutter/material.dart';

import '../../macos/mac_window_bridge.dart';

/// 联系支持入口：统一打开独立的「联系支持」子窗口。
class SupportDialog {
  SupportDialog._();

  static Future<void> show(
    BuildContext context, {
    String reportUrl = '',
    String initialMessage = '',
    String account = '',
    String? taskId,
  }) {
    return MacWindowBridge.instance.openSupport(
      reportUrl: reportUrl,
      initialMessage: initialMessage,
      account: account,
      taskId: taskId,
    );
  }
}
