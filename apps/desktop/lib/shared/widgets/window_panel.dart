import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/design_tokens.dart';

/// 单 OS 窗口内的「窗样式」浮层。
///
/// Downie 的设置/历史/帮助是独立窗口；Flutter 第一版用无遮罩浮层模拟，
/// 保留标题栏、关闭按钮和窗口阴影。
///
/// [nonModal] 为 true 时插入根 Overlay 而不是走 [showGeneralDialog]：
/// 没有全屏 ModalBarrier，下面的下载列表仍然可见、可点击。
Future<T?> showWindowPanel<T>({
  required BuildContext context,
  required String title,
  required double width,
  required double height,
  required Widget child,
  Color barrierColor = Colors.transparent,
  bool barrierDismissible = false,
  bool showTitleBar = true,
  bool nonModal = false,
}) {
  if (nonModal) {
    final overlay = Overlay.of(context, rootOverlay: true);
    final completer = Completer<T?>();
    late final OverlayEntry entry;
    var closed = false;
    void close() {
      if (closed) return;
      closed = true;
      entry.remove();
      if (!completer.isCompleted) completer.complete(null);
    }

    entry = OverlayEntry(
      builder: (_) => WindowPanelScope(
        close: close,
        child: Focus(
          autofocus: true,
          child: CallbackShortcuts(
            bindings: <ShortcutActivator, VoidCallback>{
              const SingleActivator(LogicalKeyboardKey.escape): close,
            },
            child: Center(
              child: WindowPanel(
                title: title,
                width: width,
                height: height,
                showTitleBar: showTitleBar,
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
    overlay.insert(entry);
    return completer.future;
  }

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: title.isEmpty ? '关闭' : title,
    barrierColor: barrierColor,
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (dialogContext, animation, secondaryAnimation) {
      return WindowPanelScope(
        close: () => Navigator.of(dialogContext).maybePop(),
        child: Center(
          child: WindowPanel(
            title: title,
            width: width,
            height: height,
            showTitleBar: showTitleBar,
            child: child,
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      );
    },
  );
}

/// 让浮层内容能关闭自己：模态模式走 Navigator，非模态模式移除 OverlayEntry。
class WindowPanelScope extends InheritedWidget {
  final VoidCallback close;

  const WindowPanelScope({
    super.key,
    required this.close,
    required super.child,
  });

  static WindowPanelScope? maybeOf(BuildContext context) {
    return context.getInheritedWidgetOfExactType<WindowPanelScope>();
  }

  static void closePanel(BuildContext context) {
    final scope = maybeOf(context);
    if (scope != null) {
      scope.close();
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  bool updateShouldNotify(WindowPanelScope oldWidget) =>
      oldWidget.close != close;
}

class WindowPanel extends StatelessWidget {
  final String title;
  final double width;
  final double height;
  final Widget child;
  final bool showTitleBar;

  const WindowPanel({
    super.key,
    required this.title,
    required this.width,
    required this.height,
    required this.child,
    this.showTitleBar = true,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final panel = dark ? AppTokens.panel : AppTokens.panelLight;
    final titleBar = dark ? AppTokens.titleBar : AppTokens.titleBarLight;
    final divider = dark ? AppTokens.divider : AppTokens.dividerLight;
    final text = dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight;
    final secondary =
        dark ? AppTokens.textSecondary : AppTokens.textSecondaryLight;

    return Material(
      color: Colors.transparent,
      child: Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: panel,
          borderRadius: BorderRadius.circular(AppRadius.window),
          border: Border.all(color: divider),
          boxShadow: const [
            BoxShadow(
              color: Color(0x66000000),
              blurRadius: 28,
              offset: Offset(0, 12),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: showTitleBar
            ? Column(
                children: [
                  Container(
                    height: 36,
                    color: titleBar,
                    padding: const EdgeInsets.only(left: 14, right: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.windowTitle(text),
                          ),
                        ),
                        IconButton(
                          onPressed: () =>
                              WindowPanelScope.closePanel(context),
                          tooltip: '关闭',
                          icon: Icon(Icons.close, size: 14, color: secondary),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 30,
                            height: 30,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: divider),
                  Expanded(child: child),
                ],
              )
            : Stack(
                children: [
                  Positioned.fill(child: child),
                  Positioned(
                    top: 6,
                    right: 6,
                    child: IconButton(
                      onPressed: () =>
                          WindowPanelScope.closePanel(context),
                      tooltip: '关闭',
                      icon: Icon(Icons.close, size: 15, color: secondary),
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints.tightFor(width: 28, height: 28),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
