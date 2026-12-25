import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// macOS 工具栏图标：优先用系统 SF Symbol，渲染失败时退回 Material 图标。
///
/// 原生侧把符号按当前屏幕缩放绘成 PNG，这里按逻辑尺寸显示。
class MacSymbol extends StatefulWidget {
  final String name;
  final double size;
  final Color color;
  final FontWeight weight;

  const MacSymbol(
    this.name, {
    super.key,
    required this.color,
    this.size = 17,
    this.weight = FontWeight.w500,
  });

  @override
  State<MacSymbol> createState() => _MacSymbolState();
}

class _MacSymbolState extends State<MacSymbol> {
  static const _channel = MethodChannel('downie4/symbols');
  static final Map<_SymbolKey, Uint8List> _cache = {};

  Uint8List? _bytes;
  bool _resolved = false;

  _SymbolKey get _key => _SymbolKey(
    widget.name,
    widget.size,
    widget.color.toARGB32(),
    widget.weight.value,
  );

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant MacSymbol oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.name != widget.name ||
        oldWidget.size != widget.size ||
        oldWidget.color != widget.color ||
        oldWidget.weight != widget.weight) {
      _bytes = _cache[_key];
      _resolved = _bytes != null;
      _load();
    }
  }

  Future<void> _load() async {
    final key = _key;
    final cached = _cache[key];
    if (cached != null) {
      if (mounted) {
        setState(() {
          _bytes = cached;
          _resolved = true;
        });
      }
      return;
    }
    Uint8List? bytes;
    if (Platform.isMacOS) {
      try {
        bytes = await _channel.invokeMethod<Uint8List>('render', {
          'name': widget.name,
          'size': widget.size,
          'weight': widget.weight.value,
          'r': (widget.color.r * 255).round(),
          'g': (widget.color.g * 255).round(),
          'b': (widget.color.b * 255).round(),
          'a': (widget.color.a * 255).round(),
        });
        if (bytes != null) _cache[key] = bytes;
      } catch (_) {
        // 测试环境或原生桥接未就绪时用 Material 图标，不影响功能。
      }
    }
    if (!mounted) return;
    setState(() {
      _bytes = bytes;
      _resolved = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes != null) {
      return Image.memory(
        bytes,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
        gaplessPlayback: true,
      );
    }
    Widget? fallback;
    if (_resolved) {
      // Windows/Linux 没有 SF Symbol：圆内三点需要自绘，否则只剩三个点。
      if (widget.name == 'ellipsis.circle') {
        fallback = CustomPaint(
          key: const ValueKey('ellipsis-circle-fallback'),
          size: Size.square(widget.size),
          painter: _EllipsisCirclePainter(widget.color),
        );
      } else {
        fallback = Icon(
          _fallbackIcon(widget.name),
          size: widget.size,
          color: widget.color,
        );
      }
    }
    return SizedBox(width: widget.size, height: widget.size, child: fallback);
  }
}

/// 非 macOS 平台复刻 SF Symbol `ellipsis.circle`：细圆环 + 三个圆点。
class _EllipsisCirclePainter extends CustomPainter {
  final Color color;

  const _EllipsisCirclePainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final strokeWidth = size.width * 0.072;
    final ringRadius = size.width / 2 - strokeWidth * 0.85;
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..isAntiAlias = true;
    canvas.drawCircle(center, ringRadius, ring);

    final dotRadius = size.width * 0.068;
    final dotGap = size.width * 0.255;
    final dots = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    for (final dx in [-dotGap, 0.0, dotGap]) {
      canvas.drawCircle(center + Offset(dx, 0), dotRadius, dots);
    }
  }

  @override
  bool shouldRepaint(covariant _EllipsisCirclePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SymbolKey {
  final String name;
  final double size;
  final int color;
  final int weight;

  const _SymbolKey(this.name, this.size, this.color, this.weight);

  @override
  bool operator ==(Object other) =>
      other is _SymbolKey &&
      other.name == name &&
      other.size == size &&
      other.color == color &&
      other.weight == weight;

  @override
  int get hashCode => Object.hash(name, size, color, weight);
}

IconData _fallbackIcon(String name) {
  switch (name) {
    case 'plus':
      return Icons.add;
    case 'safari':
      return Icons.travel_explore;
    case 'magnifyingglass':
      return Icons.search;
    case 'xmark.circle':
    case 'xmark.circle.fill':
      return Icons.cancel_outlined;
    case 'clock':
    case 'clock.arrow.circlepath':
      return Icons.access_time;
    case 'questionmark.circle':
      return Icons.help_outline;
    case 'folder':
      return Icons.folder_outlined;
    case 'play.fill':
      return Icons.play_arrow_rounded;
    case 'pause.fill':
      return Icons.pause_rounded;
    case 'arrow.clockwise':
      return Icons.refresh;
    case 'arrow.down.circle':
      return Icons.arrow_circle_down_outlined;
    case 'checkmark.circle.fill':
      return Icons.check_circle;
    case 'exclamationmark.triangle':
      return Icons.error_outline;
    case 'ellipsis':
    case 'ellipsis.circle':
      return Icons.more_horiz;
    case 'line.3.horizontal':
    case 'line.3.horizontal.circle':
      return Icons.menu;
    case 'xmark':
      return Icons.close;
    case 'trash':
      return Icons.delete_outline;
    case 'folder.badge.plus':
      return Icons.create_new_folder_outlined;
    case 'arrow.up.forward.app':
      return Icons.open_in_new;
    case 'info.circle':
      return Icons.info_outline;
    default:
      return Icons.circle;
  }
}
