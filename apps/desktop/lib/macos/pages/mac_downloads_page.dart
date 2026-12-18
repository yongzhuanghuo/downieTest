import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/downloads/download_provider.dart';
import '../../features/downloads/widgets/download_row.dart';
import '../../shared/branding/app_brand.dart';
import '../theme/mac_theme.dart';

/// macOS 主下载列表：透明内容区，空队列时只留居中的灰度标志。
class MacDownloadsPage extends ConsumerWidget {
  const MacDownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final allTasks = ref.watch(sortedDownloadsProvider);
    final query = ref.watch(downloadSearchProvider).trim().toLowerCase();
    final tasks = query.isEmpty
        ? allTasks
        : allTasks
              .where(
                (t) =>
                    t.title.toLowerCase().contains(query) ||
                    t.extractor.toLowerCase().contains(query),
              )
              .toList();

    if (allTasks.isEmpty) return const _EmptyState();
    if (tasks.isEmpty) return const _NoMatches();

    // 卡片内容保留原来的全宽样式；外层按 Downie 4 的列表边距做内缩和圆角。
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      itemCount: tasks.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) => ClipRRect(
        borderRadius: BorderRadius.circular(9),
        child: DownloadRow(task: tasks[index]),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Opacity(
          opacity: palette.dark ? 0.58 : 0.62,
          child: ColorFiltered(
            colorFilter: const ColorFilter.matrix(<double>[
              0.2126, 0.7152, 0.0722, 0, 0,
              0.2126, 0.7152, 0.0722, 0, 0,
              0.2126, 0.7152, 0.0722, 0, 0,
              0, 0, 0, 1, 0,
            ]),
            child: Image.asset(
              AppBrand.logoAsset,
              width: MacMetrics.emptyLogoSize,
              height: MacMetrics.emptyLogoSize,
              filterQuality: FilterQuality.high,
            ),
          ),
        ),
      ),
    );
  }
}

class _NoMatches extends StatelessWidget {
  const _NoMatches();

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    return Center(
      child: Text(
        '没有匹配的下载',
        style: MacText.body(palette.textSecondary),
      ),
    );
  }
}
