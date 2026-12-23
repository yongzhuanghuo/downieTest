import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../help/support_dialog.dart';

import '../../../core/platform/file_reveal.dart';
import '../../../data/models/download_task.dart';
import '../../../shared/branding/app_brand.dart';
import '../../../shared/theme/design_tokens.dart';
import '../../settings/settings_provider.dart';
import '../download_provider.dart';
import '../task_debug_dialog.dart';
import 'download_format_controls.dart';

/// 全宽下载行：缩略图 banner + 标题/状态/操作覆盖层。
///
/// 对应 Downie 主窗口的单条下载；没有独立详情面板。
class DownloadRow extends ConsumerWidget {
  final DownloadTask task;

  const DownloadRow({super.key, required this.task});

  /// 卡片高度只有 96，图标按钮默认 48px 的点击区会把两行撑爆。
  static final ButtonStyle _compactIconStyle = IconButton.styleFrom(
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  );

  static Widget _menuText(String text) => Text(
    text,
    style: const TextStyle(color: Color(0xFFF5F5F7), fontSize: 13),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(downloadListProvider.notifier);
    final showThumbnails =
        ref.watch(settingsProvider.select((s) => s.showThumbnails));
    final running = task.status == DownloadStatus.downloading ||
        task.status == DownloadStatus.merging;

    return SizedBox(
      height: 96,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _background(context, showThumbnails),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xCC000000),
                  Color(0x22000000),
                  Color(0xE6000000),
                ],
                stops: [0, 0.42, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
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
                            style: AppTextStyles.rowTitle(Colors.white),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _metaText(task),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.rowMeta(Colors.white70),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: (task.isRunning || task.isPaused)
                          ? () => notifier.cancel(task.id)
                          : () => notifier.remove(task.id),
                      tooltip:
                          (task.isRunning || task.isPaused) ? '取消下载' : '移除',
                      style: _compactIconStyle,
                      icon: const Icon(Icons.close, size: 14),
                      color: Colors.white70,
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints.tightFor(width: 24, height: 24),
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  children: [
                    if (task.status == DownloadStatus.loading ||
                        task.status == DownloadStatus.preparing)
                      const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.6,
                          color: Colors.white70,
                        ),
                      )
                    else if (task.isFailed)
                      _reportIcon(context, task)
                    else
                      Icon(
                        _statusIcon(task),
                        size: 14,
                        color: _statusColor(task),
                      ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: task.isFailed
                          ? Tooltip(
                              message: '点击提交报错日志',
                              child: GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _reportLink(context, task),
                                child: Text(
                                  _statusLine(task),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFFFF8A80),
                                  ),
                                ),
                              ),
                            )
                          : Text(
                              _statusLine(task),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Colors.white70,
                              ),
                            ),
                    ),
                    if (task.isPaused)
                      IconButton(
                        onPressed: () => notifier.resume(task.id),
                        tooltip: '继续下载',
                        style: _compactIconStyle,
                        icon: const Icon(Icons.play_arrow, size: 16),
                        color: Colors.white70,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                      )
                    else if (task.isRunning)
                      IconButton(
                        onPressed: () => notifier.pause(task.id),
                        tooltip: '暂停下载',
                        style: _compactIconStyle,
                        icon: const Icon(Icons.pause, size: 14),
                        color: Colors.white70,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                      ),
                    if (task.status == DownloadStatus.completed &&
                        task.outputPath != null)
                      TextButton(
                        onPressed: () => _openContainingFolder(task.outputPath!),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          minimumSize: const Size(0, 24),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('打开', style: TextStyle(fontSize: 11)),
                      ),
                    if (task.isFailed ||
                        task.status == DownloadStatus.cancelled)
                      IconButton(
                        onPressed: () => notifier.retry(task.id),
                        tooltip: '重试',
                        style: _compactIconStyle,
                        icon: const Icon(Icons.refresh, size: 14),
                        color: Colors.white70,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(
                          width: 24,
                          height: 24,
                        ),
                      ),
                    const SizedBox(width: 4),
                    _postprocessingMenu(notifier, task),
                    const SizedBox(width: 4),
                    DownloadFormatControls(
                      task: task,
                      onFormatSelected: (format) =>
                          notifier.setFormat(task.id, format),
                      onSubtitlesChanged: (value) =>
                          notifier.setDownloadSubtitles(task.id, value),
                      onCoverChanged: (value) =>
                          notifier.setDownloadCover(task.id, value),
                      onRefreshFormats: () async {
                        final messenger = ScaffoldMessenger.maybeOf(context);
                        messenger?.showSnackBar(
                          const SnackBar(content: Text('正在获取可用分辨率…')),
                        );
                        final error = await notifier.refreshFormats(task.id);
                        if (!context.mounted) return;
                        messenger?.hideCurrentSnackBar();
                        messenger?.showSnackBar(
                          SnackBar(
                            content: Text(error ?? '已获取可用分辨率，请重新选择'),
                          ),
                        );
                      },
                    ),
                    const SizedBox(width: 4),
                    _taskMenu(context, notifier, task),
                  ],
                ),
              ],
            ),
          ),
          if (running)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: LinearProgressIndicator(
                value: task.status == DownloadStatus.merging
                    ? null
                    : task.percentValue / 100,
                minHeight: 2,
                backgroundColor: Colors.white12,
                color: AppTokens.accent,
              ),
            ),
        ],
      ),
    );
  }

  Widget _background(BuildContext context, bool showThumbnails) {
    if (showThumbnails && task.thumbnail.isNotEmpty) {
      return Image.network(
        task.thumbnail,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => _placeholder(),
        loadingBuilder: (context, child, progress) {
          if (progress == null) return child;
          return _placeholder();
        },
      );
    }
    return _placeholder();
  }

  Widget _placeholder() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [AppTokens.panelRaised, AppTokens.window],
        ),
      ),
      alignment: Alignment.center,
      child: Opacity(
        opacity: 0.16,
        child: Image.asset(AppBrand.logoAsset, width: 62, height: 62),
      ),
    );
  }

  Widget _postprocessingMenu(
    DownloadListNotifier notifier,
    DownloadTask task,
  ) {
    final enabled = task.status != DownloadStatus.completed;
    return PopupMenuButton<PostprocessingMode>(
      enabled: enabled,
      tooltip: '后处理',
      onSelected: (mode) => notifier.setPostprocessing(task.id, mode),
      itemBuilder: (context) => [
        for (final mode in PostprocessingMode.values)
          PopupMenuItem(value: mode, child: _menuText(mode.label)),
      ],
      child: DownloadPill(task.postprocessing.label, chevron: enabled),
    );
  }

  Widget _taskMenu(
    BuildContext context,
    DownloadListNotifier notifier,
    DownloadTask task,
  ) {
    return SizedBox(
      width: 24,
      height: 24,
      child: PopupMenuButton<String>(
        tooltip: '操作',
        padding: EdgeInsets.zero,
        iconSize: 14,
        icon: const Icon(Icons.more_horiz, color: Colors.white70),
        onSelected: (value) async {
          switch (value) {
            case 'copy':
              await Clipboard.setData(ClipboardData(text: task.pageUrl));
              break;
            case 'copy-download':
              await Clipboard.setData(
                ClipboardData(text: _downloadUrl(task)),
              );
              break;
            case 'open-browser':
              try {
                await launchUrl(
                  Uri.parse(task.pageUrl),
                  mode: LaunchMode.externalApplication,
                );
              } catch (e) {
                debugPrint('[下载行] 打开浏览器失败: $e');
              }
              break;
            case 'preview':
              if (task.outputPath != null) {
                await _quickLook(task.outputPath!);
              }
              break;
            case 'report':
              await _reportLink(context, task);
              break;
            case 'debug':
              await TaskDebugDialog.show(context, task);
              break;
            case 'open':
              if (task.outputPath != null) {
                await _openContainingFolder(task.outputPath!);
              }
              break;
            case 'rename':
              await _rename(context, notifier, task);
              break;
            case 'priority:low':
              await notifier.setPriority(task.id, DownloadPriority.low);
              break;
            case 'priority:normal':
              await notifier.setPriority(task.id, DownloadPriority.normal);
              break;
            case 'priority:high':
              await notifier.setPriority(task.id, DownloadPriority.high);
              break;
            case 'throttle':
              await _pickThrottle(context, notifier, task);
              break;
            case 'connections':
              await _pickConnections(context, notifier, task);
              break;
            case 'subtitles':
              await notifier.setDownloadSubtitles(
                task.id,
                !task.downloadSubtitles,
              );
              break;
            case 'cover':
              await notifier.setDownloadCover(task.id, !task.downloadCover);
              break;
            case 'pause':
              await notifier.pause(task.id);
              break;
            case 'resume':
              await notifier.resume(task.id);
              break;
            case 'retry':
              await notifier.retry(task.id);
              break;
            case 'cancel':
              notifier.cancel(task.id);
              break;
            case 'remove':
              await notifier.remove(task.id);
              break;
          }
        },
        itemBuilder: (context) => [
          PopupMenuItem(value: 'copy', child: _menuText('复制页面链接')),
          PopupMenuItem(
            value: 'copy-download',
            child: _menuText('复制下载链接'),
          ),
          PopupMenuItem(
            value: 'open-browser',
            child: _menuText('在浏览器中打开'),
          ),
          PopupMenuItem(value: 'rename', child: _menuText('重命名')),
          if (task.status == DownloadStatus.pending) ...[
            for (final priority in DownloadPriority.values)
              CheckedPopupMenuItem(
                value: 'priority:${priority.name}',
                checked: task.priority == priority,
                child: _menuText(priority.label),
              ),
          ],
          if (task.status == DownloadStatus.pending) ...[
            CheckedPopupMenuItem(
              value: 'subtitles',
              checked: task.downloadSubtitles,
              child: _menuText('下载字幕'),
            ),
            CheckedPopupMenuItem(
              value: 'cover',
              checked: task.downloadCover,
              child: _menuText('保存缩略图'),
            ),
            PopupMenuItem(value: 'throttle', child: _menuText('限速…')),
            PopupMenuItem(value: 'connections', child: _menuText('连接数…')),
          ],
          if (task.isPaused)
            PopupMenuItem(value: 'resume', child: _menuText('继续下载'))
          else if (task.isRunning)
            PopupMenuItem(value: 'pause', child: _menuText('暂停下载')),
          if (task.status == DownloadStatus.completed &&
              task.outputPath != null) ...[
            if (Platform.isMacOS)
              PopupMenuItem(
                value: 'preview',
                child: _menuText('快速预览'),
              ),
            // macOS 的“打开”按钮已经统一为打开所在目录，菜单不再重复；
            // Windows 保留原来的菜单项。
            if (!Platform.isMacOS)
              PopupMenuItem(value: 'open', child: _menuText('打开所在目录')),
          ],
          if (task.isFailed || task.status == DownloadStatus.cancelled) ...[
            if (task.formatId.isNotEmpty)
              PopupMenuItem(value: 'retry', child: _menuText('重试')),
            PopupMenuItem(value: 'report', child: _menuText('报告链接…')),
          ],
          if (task.isRunning)
            PopupMenuItem(value: 'cancel', child: _menuText('取消下载')),
          const PopupMenuDivider(),
          PopupMenuItem(value: 'debug', child: _menuText('调试信息…')),
          if (task.isFinished)
            PopupMenuItem(value: 'remove', child: _menuText('移除')),
        ],
      ),
    );
  }

  Future<void> _pickThrottle(
    BuildContext context,
    DownloadListNotifier notifier,
    DownloadTask task,
  ) async {
    const options = <int, String>{
      0: '不限速（使用全局设置）',
      500: '500 KB/s',
      1000: '1 MB/s',
      2000: '2 MB/s',
      5000: '5 MB/s',
    };
    final value = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('本任务限速'),
        children: [
          for (final entry in options.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(entry.key),
              child: Row(
                children: [
                  Icon(
                    task.throttleKbps == entry.key
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Text(entry.value),
                ],
              ),
            ),
        ],
      ),
    );
    if (value != null) {
      await notifier.setThrottle(task.id, value);
    }
  }

  Future<void> _pickConnections(
    BuildContext context,
    DownloadListNotifier notifier,
    DownloadTask task,
  ) async {
    const options = <int, String>{
      0: '使用全局设置',
      1: '1（不分片）',
      2: '2',
      4: '4',
      8: '8',
      16: '16',
    };
    final value = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('本任务连接数'),
        children: [
          for (final entry in options.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(entry.key),
              child: Row(
                children: [
                  Icon(
                    task.connections == entry.key
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked,
                    size: 16,
                  ),
                  const SizedBox(width: 8),
                  Text(entry.value),
                ],
              ),
            ),
        ],
      ),
    );
    if (value != null) {
      await notifier.setConnections(task.id, value);
    }
  }

  String _downloadUrl(DownloadTask task) {
    final id = task.formatId.trim();
    if (id.contains('\n')) return id.split('\n').first;
    if (id.startsWith('{')) {
      try {
        final map = jsonDecode(id);
        if (map is Map && map['url'] is String) {
          return map['url'] as String;
        }
      } catch (_) {}
    }
    if (id.startsWith('http://') || id.startsWith('https://')) return id;
    return task.url;
  }

  Future<void> _quickLook(String path) async {
    if (!Platform.isMacOS) return;
    try {
      await Process.start(
        'qlmanage',
        ['-p', path],
        mode: ProcessStartMode.detached,
      );
    } catch (e) {
      debugPrint('[下载行] Quick Look 失败: $e');
    }
  }

  /// 复用失败状态原有的感叹号图标，只增加点击跳转支持表单。
  Widget _reportIcon(BuildContext context, DownloadTask task) {
    return Tooltip(
      message: '提交报错日志 / 联系支持',
      child: Semantics(
        button: true,
        label: '提交报错日志',
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            key: ValueKey('support-error-${task.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => _reportLink(context, task),
            child: Icon(
              _statusIcon(task),
              size: 14,
              color: _statusColor(task),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _reportLink(BuildContext context, DownloadTask task) async {
    final rawError = (task.error ?? '').trim();
    final error = rawError.isEmpty
        ? '无'
        : (rawError.length > 4000
              ? '${rawError.substring(0, 4000)}…'
              : rawError);
    final message = <String>[
      '错误：$error',
      '站点：${task.extractor.isEmpty ? '未知' : task.extractor}',
      '格式：${task.formatLabel.isEmpty ? '未知' : task.formatLabel}',
      '标题：${task.title.isEmpty ? '未命名视频' : task.title}',
      '重试次数：${task.retryCount}',
      if (task.duration > 0) '时长：${task.duration} 秒',
      if (!task.isFailed) '状态：${task.status.name}',
      '时间：${DateTime.now().toIso8601String()}',
    ].join('\n');
    await SupportDialog.show(
      context,
      reportUrl: task.url,
      account: task.extractor,
      taskId: task.id,
      initialMessage: '$message\n',
    );
  }

  Future<void> _rename(
    BuildContext context,
    DownloadListNotifier notifier,
    DownloadTask task,
  ) async {
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => _RenameDialog(initialTitle: task.title),
    );
    if (value != null && value.trim().isNotEmpty) {
      await notifier.rename(task.id, value);
    }
  }

  String _metaText(DownloadTask task) {
    final host = Uri.tryParse(task.url)?.host ?? '';
    final site = host.isNotEmpty ? host : task.extractor;
    final parts = <String>[
      if (task.priority != DownloadPriority.normal) task.priority.label,
      if (task.throttleKbps > 0)
        '限速 ${task.throttleKbps >= 1000 ? '${(task.throttleKbps / 1000).toStringAsFixed(1)} MB/s' : '${task.throttleKbps} KB/s'}',
      if (task.connections > 0) '${task.connections} 连接',
      if (site.isNotEmpty) site,
      if (task.formatLabel.isNotEmpty) task.formatLabel,
      if (task.duration > 0) _formatDuration(task.duration),
    ];
    return parts.join(' - ');
  }

  String _formatDuration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:'
          '${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  String _statusLine(DownloadTask task) {
    final p = task.progress;
    switch (task.status) {
      case DownloadStatus.loading:
        return '加载中';
      case DownloadStatus.preparing:
        return '准备中...';
      case DownloadStatus.pending:
        return '等待中';
      case DownloadStatus.downloading:
        final parts = <String>[
          '${task.percentValue}%',
          if (task.speed > 0) _formatSpeed(task.speed),
          if (p?.eta != null) '剩余 ${p!.etaText}',
        ];
        return parts.join(' · ');
      case DownloadStatus.merging:
        return '合并中 · ${task.percentValue}%';
      case DownloadStatus.completed:
        return '已完成';
      case DownloadStatus.failed:
        return task.error == null || task.error!.isEmpty
            ? '下载失败'
            : '失败：${task.error}';
      case DownloadStatus.cancelled:
        return '已取消';
      case DownloadStatus.paused:
        final percent = task.percentValue;
        return percent > 0 ? '已暂停 · $percent%' : '已暂停';
    }
  }

  IconData _statusIcon(DownloadTask task) {
    switch (task.status) {
      case DownloadStatus.loading:
      case DownloadStatus.preparing:
        return Icons.hourglass_top;
      case DownloadStatus.pending:
        return Icons.schedule;
      case DownloadStatus.downloading:
      case DownloadStatus.merging:
        return Icons.downloading;
      case DownloadStatus.completed:
        return Icons.check_circle;
      case DownloadStatus.failed:
        return Icons.error_outline;
      case DownloadStatus.cancelled:
        return Icons.cancel_outlined;
      case DownloadStatus.paused:
        return Icons.pause_circle_outline;
    }
  }

  Color _statusColor(DownloadTask task) {
    if (task.isFailed) return const Color(0xFFFF8A80);
    if (task.status == DownloadStatus.completed) return AppTokens.success;
    return Colors.white70;
  }

  Future<void> _openContainingFolder(String path) async {
    try {
      await revealInFileManager(path);
    } catch (e) {
      debugPrint('[下载行] 打开目录失败: $e');
    }
  }

  String _formatSpeed(int bps) {
    if (bps <= 0) return '';
    const units = ['B/s', 'KB/s', 'MB/s', 'GB/s'];
    double value = bps.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)}${units[unit]}';
  }
}

/// 重命名对话框自己持有输入控制器，避免在退场动画结束前 dispose。
class _RenameDialog extends StatefulWidget {
  final String initialTitle;

  const _RenameDialog({required this.initialTitle});

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialTitle);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('重命名'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        style: const TextStyle(fontSize: 13),
        onSubmitted: (text) => Navigator.of(context).pop(text),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
