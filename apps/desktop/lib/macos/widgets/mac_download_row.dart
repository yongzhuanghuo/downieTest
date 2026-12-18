import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/file_reveal.dart';
import '../../data/models/download_task.dart';
import '../../features/downloads/download_provider.dart';
import '../../features/settings/settings_provider.dart';
import '../theme/mac_theme.dart';
import 'mac_icon_button.dart';
import 'mac_task_options_dialog.dart';

/// Downie 式任务行：缩略图在左，标题和进度居中，操作在右。
class MacDownloadRow extends ConsumerStatefulWidget {
  final DownloadTask task;

  const MacDownloadRow({super.key, required this.task});

  @override
  ConsumerState<MacDownloadRow> createState() => _MacDownloadRowState();
}

class _MacDownloadRowState extends ConsumerState<MacDownloadRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final palette = MacPalette.of(context);
    final notifier = ref.read(downloadListProvider.notifier);
    final showThumbnails = ref.watch(
      settingsProvider.select((s) => s.showThumbnails),
    );
    final active =
        task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.merging ||
        task.status == DownloadStatus.paused ||
        task.status == DownloadStatus.loading ||
        task.status == DownloadStatus.preparing;

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onSecondaryTapDown: (details) =>
            _showMenu(context, details.globalPosition, task),
        onDoubleTap: task.outputPath == null
            ? null
            : () => revealInFileManager(task.outputPath!),
        child: Container(
          height: MacMetrics.rowHeight,
          margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _hover ? palette.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              _Thumbnail(task: task, show: showThumbnails),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title.isEmpty ? '未命名视频' : task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: MacText.rowTitle(palette.textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _metaLine(task),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MacText.rowMeta(
                              task.isFailed
                                  ? palette.error
                                  : palette.textSecondary,
                            ),
                          ),
                        ),
                        if (active && task.percentValue > 0) ...[
                          const SizedBox(width: 8),
                          Text(
                            '${task.percentValue}%',
                            style: MacText.rowMeta(
                              palette.textSecondary,
                            ).copyWith(
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (active) ...[
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(1.5),
                        child: SizedBox(
                          height: 3,
                          child: LinearProgressIndicator(
                            value: task.status == DownloadStatus.merging ||
                                    task.status == DownloadStatus.loading ||
                                    task.status == DownloadStatus.preparing
                                ? null
                                : task.percentValue / 100,
                            backgroundColor: palette.textTertiary.withValues(
                              alpha: 0.2,
                            ),
                            valueColor: AlwaysStoppedAnimation(palette.accent),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _actions(context, task, palette, notifier),
            ],
          ),
        ),
      ),
    );
  }

  Widget _actions(
    BuildContext context,
    DownloadTask task,
    MacPalette palette,
    DownloadListNotifier notifier,
  ) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (task.isDownloading || task.isPending)
          MacIconButton(
            symbol: 'pause.fill',
            tooltip: '暂停',
            color: palette.textSecondary,
            buttonSize: 24,
            iconSize: 13,
            onTap: () => notifier.pause(task.id),
          )
        else if (task.isPaused)
          MacIconButton(
            symbol: 'play.fill',
            tooltip: '继续',
            color: palette.textSecondary,
            buttonSize: 24,
            iconSize: 13,
            onTap: () => notifier.resume(task.id),
          )
        else if (task.isFailed || task.status == DownloadStatus.cancelled)
          MacIconButton(
            symbol: 'arrow.clockwise',
            tooltip: '重试',
            color: palette.textSecondary,
            buttonSize: 24,
            iconSize: 14,
            onTap: () => notifier.retry(task.id),
          )
        else if (task.isCompleted && task.outputPath != null)
          MacIconButton(
            symbol: 'folder',
            tooltip: '在访达中显示',
            color: palette.textSecondary,
            buttonSize: 24,
            iconSize: 14,
            onTap: () => revealInFileManager(task.outputPath!),
          ),
        MacIconButton(
          symbol: 'ellipsis',
          tooltip: '更多',
          color: palette.textSecondary,
          buttonSize: 24,
          iconSize: 15,
          onTap: () => _showMenuAtButton(context, task),
        ),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 120),
          opacity: _hover ? 1 : 0.45,
          child: MacIconButton(
            symbol: 'xmark',
            tooltip: (task.isRunning || task.isPaused) ? '取消下载' : '移除',
            color: palette.textSecondary,
            buttonSize: 24,
            iconSize: 11,
            onTap: () => (task.isRunning || task.isPaused)
                ? notifier.cancel(task.id)
                : notifier.remove(task.id),
          ),
        ),
      ],
    );
  }

  void _showMenuAtButton(BuildContext context, DownloadTask task) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final topLeft = box.localToGlobal(
      Offset(box.size.width - 32, box.size.height / 2),
      ancestor: overlay,
    );
    _openMenu(context, RelativeRect.fromLTRB(
      topLeft.dx,
      topLeft.dy,
      overlay.size.width - topLeft.dx,
      overlay.size.height - topLeft.dy,
    ), task);
  }

  void _showMenu(BuildContext context, Offset globalPosition, DownloadTask task) {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final local = overlay.globalToLocal(globalPosition);
    _openMenu(context, RelativeRect.fromLTRB(
      local.dx,
      local.dy,
      overlay.size.width - local.dx,
      overlay.size.height - local.dy,
    ), task);
  }

  void _openMenu(
    BuildContext context,
    RelativeRect position,
    DownloadTask task,
  ) {
    final palette = MacPalette.of(context);
    final notifier = ref.read(downloadListProvider.notifier);
    final canOpen = task.outputPath != null;
    final items = <PopupMenuEntry<_TaskAction>>[
      if (task.isDownloading || task.isPending)
        _menuItem(_TaskAction.pause, '暂停', 'pause.fill', palette),
      if (task.isPaused)
        _menuItem(_TaskAction.resume, '继续下载', 'play.fill', palette),
      if (task.isFailed || task.status == DownloadStatus.cancelled)
        _menuItem(_TaskAction.retry, '重试', 'arrow.clockwise', palette),
      _menuItem(_TaskAction.options, '下载选项…', 'info.circle', palette),
      if (canOpen) ...[
        const PopupMenuDivider(),
        _menuItem(_TaskAction.reveal, '在访达中显示', 'folder', palette),
      ],
      const PopupMenuDivider(),
      _menuItem(_TaskAction.rename, '重命名…', 'info.circle', palette),
      _menuItem(
        task.isRunning || task.isPaused
            ? _TaskAction.cancel
            : _TaskAction.remove,
        task.isRunning || task.isPaused ? '取消下载' : '移除',
        'trash',
        palette,
      ),
    ];

    showMenu<_TaskAction>(
      context: context,
      position: position,
      color: palette.panel,
      elevation: 12,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: palette.panelBorder),
      ),
      items: items,
    ).then((action) async {
      if (action == null || !mounted) return;
      switch (action) {
        case _TaskAction.pause:
          await notifier.pause(task.id);
        case _TaskAction.resume:
          await notifier.resume(task.id);
        case _TaskAction.retry:
          await notifier.retry(task.id);
        case _TaskAction.options:
          if (!mounted) return;
          await MacTaskOptionsDialog.show(context, task.id);
        case _TaskAction.reveal:
          if (task.outputPath != null) {
            await revealInFileManager(task.outputPath!);
          }
        case _TaskAction.rename:
          if (!mounted) return;
          await _rename(context, task);
        case _TaskAction.cancel:
          notifier.cancel(task.id);
        case _TaskAction.remove:
          await notifier.remove(task.id);
      }
    });
  }

  PopupMenuItem<_TaskAction> _menuItem(
    _TaskAction action,
    String label,
    String symbol,
    MacPalette palette,
  ) {
    return PopupMenuItem<_TaskAction>(
      value: action,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          SizedBox(
            width: 18,
            child: MacIconButton(
              symbol: symbol,
              tooltip: '',
              color: palette.textSecondary,
              buttonSize: 16,
              iconSize: 12,
              onTap: null,
            ),
          ),
          const SizedBox(width: 4),
          Text(label, style: MacText.body(palette.textPrimary)),
        ],
      ),
    );
  }

  Future<void> _rename(BuildContext context, DownloadTask task) async {
    final controller = TextEditingController(
      text: task.title.isEmpty ? '未命名视频' : task.title,
    );
    final palette = MacPalette.of(context);
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: palette.panel,
        child: SizedBox(
          width: 340,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('重命名', style: MacText.heading(palette.textPrimary)),
                const SizedBox(height: 10),
                TextField(
                  controller: controller,
                  autofocus: true,
                  style: MacText.body(palette.textPrimary),
                  decoration: const InputDecoration(isDense: true),
                  onSubmitted: (text) => Navigator.of(ctx).pop(text),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      child: const Text('取消'),
                    ),
                    TextButton(
                      onPressed: () =>
                          Navigator.of(ctx).pop(controller.text.trim()),
                      child: const Text('好'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    controller.dispose();
    if (value == null || value.isEmpty) return;
    await ref.read(downloadListProvider.notifier).rename(task.id, value);
  }
}

class _Thumbnail extends StatelessWidget {
  final DownloadTask task;
  final bool show;

  const _Thumbnail({required this.task, required this.show});

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SizedBox(
        width: 72,
        height: 42,
        child: show && task.thumbnail.isNotEmpty
            ? Image.network(
                task.thumbnail,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => _placeholder(palette),
              )
            : _placeholder(palette),
      ),
    );
  }

  Widget _placeholder(MacPalette palette) {
    final label = task.extractor.trim();
    final initial = label.isEmpty ? '↓' : label.characters.first.toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            palette.accent.withValues(alpha: 0.30),
            palette.accent.withValues(alpha: 0.10),
          ],
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: MacText.heading(palette.textPrimary).copyWith(
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}

enum _TaskAction { pause, resume, retry, options, reveal, rename, cancel, remove }

String _metaLine(DownloadTask task) {
  final parts = <String>[];
  if (task.extractor.isNotEmpty) parts.add(task.extractor);
  if (task.formatLabel.isNotEmpty) {
    parts.add(task.formatLabel);
  } else if (task.ext.isNotEmpty) {
    parts.add(task.ext.toUpperCase());
  }
  switch (task.status) {
    case DownloadStatus.downloading:
      final speed = _formatSpeed(task.speed);
      if (speed.isNotEmpty) parts.add(speed);
    case DownloadStatus.merging:
    case DownloadStatus.loading:
    case DownloadStatus.preparing:
    case DownloadStatus.pending:
      parts.add(task.statusText);
    case DownloadStatus.completed:
      parts.add('已完成');
    case DownloadStatus.failed:
      parts.add(task.error == null || task.error!.isEmpty ? '失败' : '失败');
    case DownloadStatus.cancelled:
      parts.add('已取消');
    case DownloadStatus.paused:
      parts.add('已暂停');
  }
  return parts.join('  ·  ');
}

String _formatSpeed(int bytesPerSecond) {
  if (bytesPerSecond <= 0) return '';
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / 1024 / 1024).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(0)} KB/s';
  }
  return '$bytesPerSecond B/s';
}
