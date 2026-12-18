import 'package:flutter/material.dart';

import '../theme/mac_theme.dart';
import 'mac_symbol.dart';

/// 无底色的 macOS 工具栏图标按钮，悬停时出现轻圆形高亮。
class MacIconButton extends StatefulWidget {
  final String symbol;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;
  final double buttonSize;
  final double iconSize;
  final FontWeight iconWeight;

  const MacIconButton({
    super.key,
    required this.symbol,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.buttonSize = 26,
    this.iconSize = MacMetrics.statusIconSize,
    this.iconWeight = FontWeight.w500,
  });

  @override
  State<MacIconButton> createState() => _MacIconButtonState();
}

class _MacIconButtonState extends State<MacIconButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    final enabled = widget.onTap != null;
    final hovered = enabled && _hover;
    final color = enabled
        ? (_pressed ? palette.accentPressed : widget.color)
        : palette.textTertiary.withValues(alpha: 0.5);

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() {
          _hover = false;
          _pressed = false;
        }),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
          child: SizedBox(
            width: widget.buttonSize,
            height: widget.buttonSize,
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _pressed
                    ? palette.pressed
                    : (hovered ? palette.hover : Colors.transparent),
              ),
              child: Center(
                child: MacSymbol(
                  widget.symbol,
                  size: widget.iconSize,
                  weight: widget.iconWeight,
                  color: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
