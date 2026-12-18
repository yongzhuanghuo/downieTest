import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/platform/window_close_coordinator.dart';
import '../../shared/widgets/window_caption_buttons.dart';
import '../../shared/widgets/window_panel.dart';
import '../theme/mac_theme.dart';

/// macOS 外观的窗口内浮层：圆角面板、左上角三色点和居中标题。
///
/// 仍是单窗口里的浮层，不创建新的 NSWindow；只负责外观和关闭行为。
Future<T?> showMacWindowPanel<T>({
  required BuildContext context,
  required String title,
  required double width,
  required double height,
  required Widget child,
  bool nonModal = false,
  bool showTitleBar = true,
}) {
  Widget buildShell(BuildContext routeContext) {
    return WindowPanelScope(
      close: () => Navigator.of(routeContext).maybePop(),
      child: Focus(
        autofocus: true,
        child: CallbackShortcuts(
          bindings: <ShortcutActivator, VoidCallback>{
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                Navigator.of(routeContext).maybePop(),
          },
          child: Center(
            child: MacWindowPanel(
              title: title,
              width: width,
              height: height,
              showTitleBar: showTitleBar,
              child: child,
            ),
          ),
        ),
      ),
    );
  }

  if (nonModal) {
    return Navigator.of(context, rootNavigator: true).push<T>(
      _MacNonModalPanelRoute<T>(builder: buildShell),
    );
  }
  return showGeneralDialog<T>(
    context: context,
    barrierColor: const Color(0x26000000),
    barrierDismissible: false,
    barrierLabel: title.isEmpty ? '关闭' : title,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (dialogContext, _, __) => buildShell(dialogContext),
    transitionBuilder: (_, animation, __, child) => FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    ),
  );
}

class _MacNonModalPanelRoute<T> extends PopupRoute<T> {
  final WidgetBuilder builder;

  _MacNonModalPanelRoute({required this.builder});

  @override
  Duration get transitionDuration => const Duration(milliseconds: 120);

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Widget buildModalBarrier() => const SizedBox.shrink();

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => builder(context);

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return FadeTransition(
      opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
      child: child,
    );
  }
}

class MacWindowPanel extends StatelessWidget {
  final String title;
  final double width;
  final double height;
  final Widget child;
  final bool showTitleBar;

  const MacWindowPanel({
    super.key,
    required this.title,
    required this.width,
    required this.height,
    required this.child,
    this.showTitleBar = true,
  });

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: palette.panel,
        borderRadius: BorderRadius.circular(11),
        border: Border.all(color: palette.panelBorder),
        boxShadow: [
          BoxShadow(
            color: palette.shadow,
            blurRadius: 36,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: showTitleBar
          ? Column(
              children: [
                _PanelTitleBar(title: title, palette: palette),
                Expanded(child: child),
              ],
            )
          : Stack(
              children: [
                Positioned.fill(child: child),
                Positioned(
                  top: 8,
                  right: 12,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => WindowPanelScope.closePanel(context),
                    child: const _TrafficDot(
                      color: Color(0xFFFF5F57),
                      border: Color(0xFFE0443E),
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _PanelTitleBar extends StatelessWidget {
  final String title;
  final MacPalette palette;

  const _PanelTitleBar({required this.title, required this.palette});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 32,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: MacText.small(palette.textSecondary).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 12),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => WindowPanelScope.closePanel(context),
                    child: const _TrafficDot(
                      color: Color(0xFFFF5F57),
                      border: Color(0xFFE0443E),
                    ),
                  ),
                  const SizedBox(width: 7),
                  const _TrafficDot(
                    color: Color(0xFFFFBD2E),
                    border: Color(0xFFDEA123),
                  ),
                  const SizedBox(width: 7),
                  const _TrafficDot(
                    color: Color(0xFF28C840),
                    border: Color(0xFF1AAB29),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TrafficDot extends StatelessWidget {
  final Color color;
  final Color border;

  const _TrafficDot({required this.color, required this.border});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 12,
      height: 12,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: border, width: 0.5),
      ),
    );
  }
}

/// 把主窗口临时调整到目标页面尺寸，整窗展示一个页面，关闭后还原。
///
/// Downie 的设置窗口比主窗口大（940×630）。单窗口架构下用整窗路由占满
/// 主窗口并改到同样尺寸，红黄绿按钮仍是系统原生的。
Future<T?> showMacFullWindow<T>({
  required BuildContext context,
  required Size size,
  required String title,
  required Widget child,
}) async {
  final previousSize = await windowManager.getSize();
  await windowManager.setSize(size);
  if (!context.mounted) {
    await windowManager.setSize(previousSize);
    return null;
  }
  try {
    return await Navigator.of(context, rootNavigator: true).push<T>(
      PageRouteBuilder<T>(
        opaque: true,
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) =>
            _MacFullWindowPage(title: title, child: child),
      ),
    );
  } finally {
    await windowManager.setSize(previousSize);
  }
}

class _MacFullWindowPage extends StatefulWidget {
  final String title;
  final Widget child;

  const _MacFullWindowPage({required this.title, required this.child});

  @override
  State<_MacFullWindowPage> createState() => _MacFullWindowPageState();
}

class _MacFullWindowPageState extends State<_MacFullWindowPage> {
  @override
  void initState() {
    super.initState();
    WindowCloseCoordinator.instance.push(this, _close);
  }

  @override
  void dispose() {
    WindowCloseCoordinator.instance.pop(this);
    super.dispose();
  }

  void _close() {
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    final isWindows = Platform.isWindows;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        const SingleActivator(LogicalKeyboardKey.keyW, meta: true): _close,
        if (isWindows)
          const SingleActivator(LogicalKeyboardKey.keyW, control: true): _close,
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: p.panel,
          child: Column(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => windowManager.startDragging(),
                onDoubleTap: () async {
                  if (await windowManager.isMaximized()) {
                    await windowManager.unmaximize();
                  } else {
                    await windowManager.maximize();
                  }
                },
                child: SizedBox(
                  height: MacMetrics.titleBarHeight,
                  child: Row(
                    children: [
                      SizedBox(width: isWindows ? 12 : MacMetrics.titleInset),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MacText.windowTitle(p.textPrimary),
                        ),
                      ),
                      if (isWindows) ...[
                        WindowCaptionButtons(
                          onClose: _close,
                          color: p.textSecondary,
                          hoverColor: p.hover,
                          closeHoverColor: p.error,
                          height: MacMetrics.titleBarHeight,
                        ),
                        const SizedBox(width: 2),
                      ] else
                        const SizedBox(width: 12),
                    ],
                  ),
                ),
              ),
              Expanded(child: widget.child),
            ],
          ),
        ),
      ),
    );
  }
}
