import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/downloads/add_urls_panel.dart';
import '../../features/settings/settings_provider.dart';
import '../../shared/routes/navigator_key.dart';
import '../../shared/widgets/window_content_frame.dart';
import '../../shared/widgets/window_drop_region.dart';
import '../../shared/widgets/window_session.dart';
import 'theme/mac_theme.dart';
import 'widgets/mac_status_bar.dart';
import 'widgets/mac_title_bar.dart';

/// 主窗口外壳：透明标题栏、背景和底部浮动条（macOS / Windows 共用）。
///
/// 行为由 [WindowSession] 提供，这里只决定窗口外观；Windows 额外绘制窗口控制按钮。
class MacWindowShell extends ConsumerStatefulWidget {
  final String location;
  final Widget child;

  const MacWindowShell({
    super.key,
    required this.location,
    required this.child,
  });

  @override
  ConsumerState<MacWindowShell> createState() => _MacWindowShellState();
}

class _MacWindowShellState extends ConsumerState<MacWindowShell>
    with WindowSession<MacWindowShell> {
  late final ValueNotifier<({String location, Widget child})> _content;

  @override
  void initState() {
    super.initState();
    _content = ValueNotifier((location: widget.location, child: widget.child));
    initWindowSession();
  }

  @override
  void didUpdateWidget(covariant MacWindowShell oldWidget) {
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
    final palette = MacPalette.of(context);
    return WindowDropRegion(
      onUrls: (urls) =>
          AddUrlsPanel.show(context, ref: ref, initialText: urls.join('\n')),
      builder: (context, dropHover) => Stack(
        children: [
          Positioned.fill(child: _background(palette)),
          CallbackShortcuts(
            bindings: windowShortcutBindings(isMac: Platform.isMacOS),
            child: Focus(
              autofocus: true,
              child: Scaffold(
                backgroundColor: Colors.transparent,
                resizeToAvoidBottomInset: false,
                body: Column(
                  children: [
                    const MacTitleBar(),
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
                                  statusBar: const MacStatusBar(),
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
            Positioned.fill(
              child: IgnorePointer(child: _dropOverlay(palette)),
            ),
        ],
      ),
    );
  }

  Widget _background(MacPalette palette) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [palette.windowTop, palette.windowBottom],
        ),
      ),
    );
  }

  Widget _dropOverlay(MacPalette palette) {
    return Container(
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.statusBar.withValues(alpha: 0.92),
        border: Border.all(color: palette.accent, width: 2),
        borderRadius: BorderRadius.circular(12),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.arrow_downward_rounded,
            size: 30,
            color: palette.accent,
          ),
          const SizedBox(height: 10),
          Text(
            '松开以添加链接',
            style: MacText.heading(palette.textPrimary).copyWith(fontSize: 15),
          ),
        ],
      ),
    );
  }
}
