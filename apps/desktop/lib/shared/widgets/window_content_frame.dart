import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../features/downloads/web_capture_dialog.dart';
import '../theme/design_tokens.dart';

/// 主内容区：页面 + 底部条；自定义提取打开时以浮层对话框覆盖在页面之上。
///
/// Windows 没有像 macOS 那样为自定义提取单独开一个原生窗口，
/// 用窗口内浮层模拟 Downie 的独立提取窗口；外观由调用方传入的
/// [statusBar] 决定，Windows 和 macOS 外壳共用。
class WindowContentFrame extends StatelessWidget {
  final Widget child;
  final Widget statusBar;

  const WindowContentFrame({
    super.key,
    required this.child,
    required this.statusBar,
  });

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final divider = dark ? AppTokens.divider : AppTokens.dividerLight;
    return AnimatedBuilder(
      animation: UgePanelController.instance,
      builder: (context, _) {
        final request = UgePanelController.instance.current;
        return Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = math
                      .max(
                        320.0,
                        math.min(1010.0, constraints.maxWidth - 32.0),
                      )
                      .toDouble();
                  final height = math
                      .max(
                        260.0,
                        math.min(584.0, constraints.maxHeight - 32.0),
                      )
                      .toDouble();
                  return Stack(
                    children: [
                      Positioned.fill(child: child),
                      if (request != null) ...[
                        const Positioned.fill(
                          child: ModalBarrier(
                            dismissible: false,
                            color: Color(0x66000000),
                          ),
                        ),
                        Positioned.fill(
                          child: Center(
                            child: Container(
                              width: width,
                              height: height,
                              decoration: BoxDecoration(
                                color: dark
                                    ? AppTokens.panel
                                    : AppTokens.panelLight,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.window,
                                ),
                                border: Border.all(color: divider),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Color(0x66000000),
                                    blurRadius: 34,
                                    offset: Offset(0, 14),
                                  ),
                                ],
                              ),
                              clipBehavior: Clip.antiAlias,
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
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            statusBar,
          ],
        );
      },
    );
  }
}
