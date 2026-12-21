import 'package:flutter/material.dart';

import '../../macos/mac_window_bridge.dart';

/// 历史记录窗口入口：与自定义提取、帮助、偏好设置一样是独立原生子窗口。
class HistoryWindow {
  HistoryWindow._();

  static Future<void> show(BuildContext context) {
    return MacWindowBridge.instance.openHistory();
  }
}
