import 'package:flutter/material.dart';

import '../../macos/pages/mac_support_dialog.dart';

/// 联系支持入口：统一打开双端共用的支持窗口。
class SupportDialog {
  SupportDialog._();

  static Future<void> show(
    BuildContext context, {
    String reportUrl = '',
    String initialMessage = '',
    String account = '',
    String? taskId,
  }) {
    return MacSupportFlow.show(
      context,
      reportUrl: reportUrl,
      initialMessage: initialMessage,
      account: account,
      taskId: taskId,
    );
  }
}
