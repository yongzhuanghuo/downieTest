import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/downloads/add_urls_panel.dart';
import '../../features/settings/settings_provider.dart';
import '../routes/navigator_key.dart';
import '../theme/design_tokens.dart';
import 'window_content_frame.dart';
import 'window_drop_region.dart';
import 'window_session.dart';
import 'window_status_bar.dart';
import 'window_title_bar.dart';

/// Windows 主窗口壳层：标题栏 + 内容 + 底部状态栏。
///
/// macOS 使用独立的 `MacWindowShell`；这里的外观保持不变。
class WindowShell extends ConsumerStatefulWidget {
  final String location;
  final Widget child;

  const WindowShell({super.key, required this.location, required this.child});

  @override
  ConsumerState<WindowShell> createState() => _WindowShellState();
}

class _WindowShellState extends ConsumerState<WindowShell>
    with WindowSession<WindowShell> {
  late final ValueNotifier<({String location, Widget child})> _content;

  @override
  void initState() {
    super.initState();
    _content = ValueNotifier((location: widget.location, child: widget.child));
    initWindowSession();
  }

  @override
  void didUpdateWidget(covariant WindowShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _content.value = (location: widget.location, child: widget.child);
  }

  @override
  void dispose() {
    disposeWindowSession();
    _content.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, onWindowSettingsChanged);
    final isMac = Platform.isMacOS;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return WindowDropRegion(
      onUrls: (urls) =>
          AddUrlsPanel.show(context, ref: ref, initialText: urls.join('\n')),
      builder: (context, dropHover) => Stack(
        children: [
          CallbackShortcuts(
            bindings: windowShortcutBindings(isMac: isMac),
            child: Focus(
              autofocus: true,
              child: Scaffold(
                resizeToAvoidBottomInset: false,
                body: Column(
                  children: [
                    const WindowTitleBar(),
                    Expanded(
                      child: Navigator(
                        key: contentNavigatorKey,
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) =>
                              ValueListenableBuilder<
                                ({String location, Widget child})
                              >(
                                valueListenable: _content,
                                builder: (_, value, __) => WindowContentFrame(
                                  statusBar: WindowStatusBar(
                                    location: value.location,
                                  ),
                                  child: value.child,
                                ),
                              ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (dropHover)
            Positioned.fill(child: IgnorePointer(child: _dropOverlay(dark))),
        ],
      ),
    );
  }

  Widget _dropOverlay(bool dark) {
    return Container(
      margin: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: (dark ? AppTokens.window : AppTokens.windowLight).withValues(
          alpha: 0.92,
        ),
        border: Border.all(color: AppTokens.accent, width: 2),
        borderRadius: BorderRadius.circular(AppRadius.window),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.download, size: 36, color: AppTokens.accent),
          const SizedBox(height: AppSpacing.md),
          Text(
            '松开以添加链接',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight,
            ),
          ),
        ],
      ),
    );
  }
}
