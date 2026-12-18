import 'dart:io';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../shared/branding/app_brand.dart';
import '../../shared/widgets/window_caption_buttons.dart';
import '../../shared/widgets/window_menu_button.dart';
import '../theme/mac_theme.dart';

/// Downie 式透明标题栏：左边给系统红黄绿留位，标题紧跟在后面。
class MacTitleBar extends StatefulWidget {
  const MacTitleBar({super.key});

  @override
  State<MacTitleBar> createState() => _MacTitleBarState();
}

class _MacTitleBarState extends State<MacTitleBar> with WindowListener {
  bool _maximized = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    _syncMaximized();
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  Future<void> _syncMaximized() async {
    try {
      final maximized = await windowManager.isMaximized();
      final fullscreen = await windowManager.isFullScreen();
      if (mounted) setState(() => _maximized = maximized || fullscreen);
    } catch (_) {}
  }

  @override
  void onWindowMaximize() {
    if (mounted) setState(() => _maximized = true);
  }

  @override
  void onWindowUnmaximize() {
    if (mounted) setState(() => _maximized = false);
  }

  @override
  void onWindowEnterFullScreen() {
    if (mounted) setState(() => _maximized = true);
  }

  @override
  void onWindowLeaveFullScreen() {
    if (mounted) setState(() => _maximized = false);
  }

  Future<void> _toggleMaximize() async {
    if (_maximized) {
      await windowManager.unmaximize();
    } else {
      await windowManager.maximize();
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    final isWindows = Platform.isWindows;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => windowManager.startDragging(),
      onDoubleTap: _toggleMaximize,
      child: SizedBox(
        height: MacMetrics.titleBarHeight,
        child: Row(
          children: [
            SizedBox(width: isWindows ? 12 : MacMetrics.titleInset),
            Expanded(
              child: Text(
                AppBrand.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MacText.windowTitle(palette.textPrimary),
              ),
            ),
            if (isWindows) ...[
              const WindowMenuButton(),
              const SizedBox(width: 2),
              WindowCaptionButtons(
                color: palette.textSecondary,
                hoverColor: palette.hover,
                closeHoverColor: palette.error,
                height: MacMetrics.titleBarHeight,
              ),
            ] else
              const SizedBox(width: 12),
          ],
        ),
      ),
    );
  }
}
