import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../features/downloads/web_capture_dialog.dart';
import '../theme/design_tokens.dart';

/// 主内容区：页面 + 底部条；自定义提取打开时在左侧让出面板。
///
/// 外观由调用方传入的 [statusBar] 决定，Windows 和 macOS 外壳共用同一套
/// 分栏和页面保活逻辑。
class WindowContentFrame extends StatefulWidget {
  final Widget child;
  final Widget statusBar;

  const WindowContentFrame({
    super.key,
    required this.child,
    required this.statusBar,
  });

  @override
  State<WindowContentFrame> createState() => _WindowContentFrameState();
}

class _WindowContentFrameState extends State<WindowContentFrame> {
  static const double _splitterWidth = 6;
  static const double _minUge = 440;
  static const double _minDownloads = 340;

  double? _ugeWidth;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: UgePanelController.instance,
      builder: (context, _) {
        final request = UgePanelController.instance.current;
        return Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final total = constraints.maxWidth;
                  final hasUge = request != null;
                  final available = total - (hasUge ? _splitterWidth : 0);
                  final maxUge = math.max(_minUge, available - _minDownloads);
                  final ugeWidth = hasUge
                      ? (_ugeWidth ?? available * 0.6)
                          .clamp(_minUge, maxUge)
                          .toDouble()
                      : 0.0;
                  return Stack(
                    children: [
                      // 下载列表固定在右侧；它始终是 Stack 的第一个 child，
                      // 打开/关闭左侧提取面板不会重建列表状态。
                      Positioned(
                        left: hasUge ? ugeWidth + _splitterWidth : 0,
                        top: 0,
                        right: 0,
                        bottom: 0,
                        child: widget.child,
                      ),
                      if (request != null) ...[
                        Positioned(
                          left: 0,
                          top: 0,
                          width: ugeWidth,
                          bottom: 0,
                          child: WebCaptureDialog(
                            key: ObjectKey(request),
                            url: request.url,
                            environment: request.environment,
                            auto: request.auto,
                            onAdd: request.onAdd,
                            onQueuePage: request.onQueuePage,
                            request: request,
                          ),
                        ),
                        Positioned(
                          left: ugeWidth,
                          top: 0,
                          width: _splitterWidth,
                          bottom: 0,
                          child: _buildSplitter(dark, ugeWidth, maxUge),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            widget.statusBar,
          ],
        );
      },
    );
  }

  Widget _buildSplitter(bool dark, double currentUge, double maxUge) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) {
          final next = (currentUge + details.delta.dx)
              .clamp(_minUge, maxUge)
              .toDouble();
          if (next != currentUge) {
            setState(() => _ugeWidth = next);
          }
        },
        child: Container(
          color: Colors.transparent,
          alignment: Alignment.center,
          child: Container(
            width: 1,
            color: dark ? AppTokens.divider : AppTokens.dividerLight,
          ),
        ),
      ),
    );
  }
}
