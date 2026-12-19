import 'package:flutter/material.dart';

import '../../macos/pages/mac_history_window.dart';
import '../../macos/widgets/mac_window_panel.dart';

/// 历史记录窗口入口。
class HistoryWindow {
  HistoryWindow._();

  static Future<void> show(BuildContext context) async {
    await showMacFullWindow<void>(
      context: context,
      title: '历史记录',
      size: const Size(756, 452),
      child: const MacHistoryWindow(),
    );
  }
}
