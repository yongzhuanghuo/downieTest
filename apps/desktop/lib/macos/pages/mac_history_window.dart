import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/file_reveal.dart';
import '../../data/models/download_task.dart';
import '../../features/history/history_page.dart';
import '../theme/mac_theme.dart';
import '../widgets/mac_icon_button.dart';

/// macOS 历史记录：756×452 整窗，黑色缩略图卡片列表。
class MacHistoryWindow extends ConsumerStatefulWidget {
  const MacHistoryWindow({super.key});

  @override
  ConsumerState<MacHistoryWindow> createState() => _MacHistoryWindowState();
}

class _MacHistoryWindowState extends ConsumerState<MacHistoryWindow> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    final history = ref.watch(historyProvider);
    final query = _query.trim().toLowerCase();

    return ColoredBox(
      color: palette.dark ? const Color(0xFF252527) : const Color(0xFFE9E9EC),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    style: MacText.body(palette.textPrimary),
                    decoration: InputDecoration(
                      hintText: '搜索',
                      prefixIcon: Icon(
                        Icons.search,
                        size: 15,
                        color: palette.textTertiary,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 30,
                        minHeight: 20,
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                    ),
                    onChanged: (v) => setState(() => _query = v),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: history.asData?.value.isEmpty ?? true
                      ? null
                      : () => _confirmClear(context),
                  child: const Text('清空'),
                ),
              ],
            ),
          ),
          Expanded(
            child: history.when(
              loading: () => Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.accent,
                  ),
                ),
              ),
              error: (_, __) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '历史记录加载失败',
                      style: MacText.body(palette.textSecondary),
                    ),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: () =>
                          ref.read(historyProvider.notifier).refresh(),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              ),
              data: (items) {
                final filtered = query.isEmpty
                    ? items
                    : items
                          .where(
                            (t) =>
                                t.title.toLowerCase().contains(query) ||
                                t.extractor.toLowerCase().contains(query) ||
                                t.url.toLowerCase().contains(query),
                          )
                          .toList();
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      '暂无历史记录',
                      style: MacText.body(palette.textTertiary),
                    ),
                  );
                }
                if (filtered.isEmpty) {
                  return Center(
                    child: Text(
                      '没有匹配的记录',
                      style: MacText.body(palette.textTertiary),
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  itemCount: filtered.length,
                  itemBuilder: (context, index) =>
                      _HistoryCard(task: filtered[index]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空历史记录'),
        content: const Text('确认清空全部历史记录？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await ref.read(historyProvider.notifier).clearAll();
    }
  }
}

class _HistoryCard extends StatelessWidget {
  final DownloadTask task;

  const _HistoryCard({required this.task});

  @override
  Widget build(BuildContext context) {
    final canOpen =
        task.outputPath != null && File(task.outputPath!).existsSync();
    final host = Uri.tryParse(task.url)?.host ?? task.extractor;

    return Container(
      height: 96,
      margin: const EdgeInsets.only(top: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0B),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (task.thumbnail.isNotEmpty)
            Image.network(
              task.thumbnail,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  const Color(0xE6000000),
                  const Color(0x66000000),
                  const Color(0xF2000000),
                ],
                stops: const [0, 0.45, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            task.title.isEmpty ? '未命名视频' : task.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MacText.style(
                              size: 15,
                              weight: FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${_dateTime(task.completedAt ?? task.createdAt)}'
                            '${host.isEmpty ? '' : ' · $host'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MacText.style(
                              size: 12,
                              color: Colors.white60,
                            ),
                          ),
                        ],
                      ),
                    ),
                    MacIconButton(
                      symbol: 'xmark.circle.fill',
                      tooltip: '删除记录',
                      color: Colors.white70,
                      buttonSize: 24,
                      iconSize: 17,
                      onTap: () =>
                          ProviderScope.containerOf(
                            context,
                            listen: false,
                          ).read(historyProvider.notifier).delete(task.id),
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  children: [
                    if (canOpen)
                      MacIconButton(
                        symbol: 'folder',
                        tooltip: '在访达中显示',
                        color: Colors.white,
                        buttonSize: 24,
                        iconSize: 15,
                        onTap: () => revealInFileManager(task.outputPath!),
                      ),
                    MacIconButton(
                      symbol: 'info.circle',
                      tooltip: '复制链接',
                      color: Colors.white,
                      buttonSize: 24,
                      iconSize: 15,
                      onTap: () => Clipboard.setData(
                        ClipboardData(text: task.url),
                      ),
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(
                        task.formatLabel.isEmpty
                            ? task.ext.toUpperCase()
                            : task.formatLabel,
                        style: MacText.small(Colors.white54),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _dateTime(DateTime date) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${date.year}/${two(date.month)}/${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}';
  }
}
