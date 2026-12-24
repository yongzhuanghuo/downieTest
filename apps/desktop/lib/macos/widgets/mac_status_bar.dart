import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/downloads/add_urls_panel.dart';
import '../../features/downloads/download_provider.dart';
import '../../features/downloads/queue_search_panel.dart';
import '../../features/downloads/quick_add.dart';
import '../../features/downloads/web_capture_dialog.dart';
import '../../features/help/support_dialog.dart';
import '../../features/history/history_window.dart';
import '../../features/license/license_actions.dart';
import '../../features/license/license_provider.dart';
import '../theme/mac_theme.dart';
import 'mac_icon_button.dart';

/// Downie 4 风格底部浮动条：左侧添加/引导提取，中间计数，右侧四个图标。
class MacStatusBar extends ConsumerWidget {
  const MacStatusBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final palette = MacPalette.of(context);
    final tasks = ref.watch(downloadListProvider);
    final hasFinished = tasks.any((t) => t.isFinished);
    final countLabel = tasks.isEmpty
        ? '没有下载'
        : tasks.length == 1
        ? '1 个下载'
        : '${tasks.length} 个下载';

    final isPro = ref.watch(isProProvider);
    final trial = ref.watch(trialProvider).asData?.value;
    final showTrial = !isPro && trial != null;
    final trialExpired = trial != null && !trial.isActive;
    final trialDays = trial != null ? trialDaysRemaining(trial) : 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        MacMetrics.statusBarMargin,
        0,
        MacMetrics.statusBarMargin,
        MacMetrics.statusBarBottom,
      ),
      child: SizedBox(
        height: MacMetrics.statusBarHeight,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.statusBar,
            borderRadius: BorderRadius.circular(MacMetrics.statusBarHeight / 2),
            border: Border.all(color: palette.statusBorder, width: 0.5),
            boxShadow: [
              BoxShadow(
                color: palette.shadow,
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 112),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      countLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MacText.statusBar(palette.textPrimary),
                    ),
                    if (showTrial) ...[
                      const SizedBox(width: 6),
                      _TrialChip(
                        expired: trialExpired,
                        days: trialDays,
                        palette: palette,
                        onTap: () => unawaited(showLicenseFlow(context)),
                      ),
                    ],
                  ],
                ),
              ),
              Row(
                children: [
                  const SizedBox(width: 4),
                  MacIconButton(
                    symbol: 'plus',
                    tooltip: '添加链接',
                    color: palette.accent,
                    onTap: () => quickAddFromClipboard(context, ref),
                  ),
                  MacIconButton(
                    symbol: 'safari',
                    tooltip: '用户自定义视频提取',
                    color: palette.accent,
                    onTap: () => WebCaptureDialog.show(
                      context,
                      '',
                      onAdd: (media) =>
                          enqueueCapturedMediaFromUge(context, ref, media),
                      onQueuePage: (url) async {
                        await AddUrlsPanel.show(
                          context,
                          ref: ref,
                          initialText: url,
                        );
                      },
                    ),
                  ),
                  const Spacer(),
                  MacIconButton(
                    symbol: 'magnifyingglass',
                    tooltip: '搜索下载',
                    color: palette.accent,
                    onTap: () => QueueSearchPanel.show(context),
                  ),
                  MacIconButton(
                    symbol: 'xmark.circle',
                    tooltip: '清空已结束',
                    color: hasFinished
                        ? palette.accent
                        : palette.textTertiary.withValues(alpha: 0.5),
                    onTap: hasFinished
                        ? () => ref
                              .read(downloadListProvider.notifier)
                              .clearFinished()
                        : null,
                  ),
                  MacIconButton(
                    symbol: 'clock',
                    tooltip: '历史记录',
                    color: palette.accent,
                    onTap: () => HistoryWindow.show(context),
                  ),
                  MacIconButton(
                    symbol: 'questionmark.circle',
                    tooltip: '联系支持',
                    color: palette.accent,
                    onTap: () => SupportDialog.show(context),
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TrialChip extends StatelessWidget {
  final bool expired;
  final int days;
  final MacPalette palette;
  final VoidCallback onTap;

  const _TrialChip({
    required this.expired,
    required this.days,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = expired ? palette.error : palette.accent;
    return Tooltip(
      message: '查看试用/授权',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.13),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            expired ? '试用已结束' : '试用 $days 天',
            style: MacText.small(color).copyWith(fontWeight: FontWeight.w500),
          ),
        ),
      ),
    );
  }
}
