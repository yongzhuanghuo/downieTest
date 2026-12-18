import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import 'restore_glyph.dart';

/// Windows 自绘标题栏的最小化/最大化/关闭按钮。
///
/// macOS 使用系统红黄绿交通灯；Windows 在同样风格的标题栏右侧放这套按钮。
class WindowCaptionButtons extends StatefulWidget {
  final VoidCallback? onClose;
  final Color color;
  final Color hoverColor;
  final Color closeHoverColor;
  final double height;
  final double buttonWidth;

  const WindowCaptionButtons({
    super.key,
    this.onClose,
    required this.color,
    required this.hoverColor,
    required this.closeHoverColor,
    this.height = 28,
    this.buttonWidth = 38,
  });

  @override
  State<WindowCaptionButtons> createState() => _WindowCaptionButtonsState();
}

class _WindowCaptionButtonsState extends State<WindowCaptionButtons>
    with WindowListener {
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
    try {
      if (await windowManager.isFullScreen()) {
        await windowManager.setFullScreen(false);
      } else if (await windowManager.isMaximized()) {
        await windowManager.unmaximize();
      } else {
        await windowManager.maximize();
      }
      await _syncMaximized();
    } catch (e) {
      debugPrint('[窗口] 最大化切换失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(
          icon: (color) => Icon(Icons.remove, size: 12, color: color),
          tooltip: '最小化',
          onTap: () => windowManager.minimize(),
        ),
        _button(
          icon: (color) => _maximized
              ? RestoreGlyph(color: color)
              : Icon(Icons.crop_square, size: 12, color: color),
          tooltip: _maximized ? '还原' : '最大化',
          onTap: _toggleMaximize,
        ),
        _button(
          icon: (color) => Icon(Icons.close, size: 12, color: color),
          tooltip: '关闭',
          onTap: widget.onClose ?? () => windowManager.close(),
          hoverColor: widget.closeHoverColor,
          hoverForeground: Colors.white,
        ),
      ],
    );
  }

  Widget _button({
    required Widget Function(Color color) icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? hoverColor,
    Color? hoverForeground,
  }) {
    return _CaptionButton(
      tooltip: tooltip,
      onTap: onTap,
      height: widget.height,
      width: widget.buttonWidth,
      hoverColor: hoverColor ?? widget.hoverColor,
      color: widget.color,
      iconBuilder: icon,
      hoverForeground: hoverForeground,
    );
  }
}

class _CaptionButton extends StatefulWidget {
  final String tooltip;
  final VoidCallback onTap;
  final double height;
  final double width;
  final Color hoverColor;
  final Color color;
  final Widget Function(Color color) iconBuilder;
  final Color? hoverForeground;

  const _CaptionButton({
    required this.tooltip,
    required this.onTap,
    required this.height,
    required this.width,
    required this.hoverColor,
    required this.color,
    required this.iconBuilder,
    this.hoverForeground,
  });

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: widget.width,
            height: widget.height,
            color: _hover ? widget.hoverColor : Colors.transparent,
            alignment: Alignment.center,
            child: widget.iconBuilder(
              _hover && widget.hoverForeground != null
                  ? widget.hoverForeground!
                  : widget.color,
            ),
          ),
        ),
      ),
    );
  }
}
