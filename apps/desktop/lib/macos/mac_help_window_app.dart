import 'dart:async';

import 'package:flutter/material.dart';

import '../features/help/help_window.dart';
import 'mac_window_bridge.dart';
import 'theme/mac_theme.dart';

/// 独立帮助窗口里的 Flutter 界面。
class MacHelpWindowApp extends StatelessWidget {
  final String? initialTopic;

  const MacHelpWindowApp({super.key, this.initialTopic});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MacThemeData.forBrightness(Brightness.light),
      darkTheme: MacThemeData.forBrightness(Brightness.dark),
      themeMode: ThemeMode.system,
      home: HelpWindow(
        initialTopic: initialTopic,
        onClose: () => unawaited(MacChildBridge.closeSelf()),
        onSupport: () => unawaited(MacChildBridge.callMain('help.support')),
      ),
    );
  }
}
