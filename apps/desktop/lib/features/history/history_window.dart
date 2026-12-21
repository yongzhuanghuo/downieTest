import 'package:flutter/material.dart';

import '../../macos/pages/mac_history_window.dart';
import '../../macos/widgets/mac_window_panel.dart';

/// 历史记录窗口入口。
class HistoryWindow {
  HistoryWindow._();

  static Future<void> show(BuildContext context) async {
    // 主窗口内模态浮层，避免打开历史记录时主窗口被整窗替换/改尺寸。
    final screen = MediaQuery.sizeOf(context);
    final width = (screen.width - 32).clamp(320.0, 756.0).toDouble();
    final height = (screen.height - 32).clamp(280.0, 452.0).toDouble();
    await showMacWindowPanel<void>(
      context: context,
      title: '历史记录',
      width: width,
      height: height,
      child: const MacHistoryWindow(),
    );
  }
}
