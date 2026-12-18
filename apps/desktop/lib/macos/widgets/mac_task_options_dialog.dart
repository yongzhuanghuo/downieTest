import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/downloads/download_provider.dart';
import '../../features/downloads/widgets/download_format_controls.dart';
import '../theme/mac_theme.dart';
import 'mac_icon_button.dart';

/// 单条任务的下载选项：画质、字幕、封面。写入仍走现有下载队列 notifier。
class MacTaskOptionsDialog extends ConsumerStatefulWidget {
  final String taskId;

  const MacTaskOptionsDialog({super.key, required this.taskId});

  static Future<void> show(BuildContext context, String taskId) {
    return showDialog<void>(
      context: context,
      barrierColor: const Color(0x33000000),
      builder: (_) => MacTaskOptionsDialog(taskId: taskId),
    );
  }

  @override
  ConsumerState<MacTaskOptionsDialog> createState() =>
      _MacTaskOptionsDialogState();
}

class _MacTaskOptionsDialogState extends ConsumerState<MacTaskOptionsDialog> {
  String? _message;
  bool _refreshing = false;

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    final task = ref
        .watch(downloadListProvider)
        .where((t) => t.id == widget.taskId)
        .firstOrNull;
    if (task == null) return const SizedBox.shrink();

    final formats = downloadFormatOptions(task);
    final currentLabel = task.formatLabel.isNotEmpty
        ? task.formatLabel
        : (task.audioOnly ? '仅音频' : task.ext.toUpperCase());

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.all(24),
      child: Container(
        width: 360,
        constraints: const BoxConstraints(maxHeight: 520),
        decoration: BoxDecoration(
          color: palette.panel,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: palette.panelBorder),
          boxShadow: [
            BoxShadow(
              color: palette.shadow,
              blurRadius: 30,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '下载选项',
                      style: MacText.heading(palette.textPrimary).copyWith(
                        fontSize: 14,
                      ),
                    ),
                  ),
                  MacIconButton(
                    symbol: 'xmark',
                    tooltip: '关闭',
                    color: palette.textSecondary,
                    buttonSize: 24,
                    iconSize: 12,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.divider),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '画质',
                      style: MacText.small(
                        palette.textSecondary,
                      ).copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    if (formats.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          _refreshing ? '正在获取可用画质…' : currentLabel,
                          style: MacText.body(palette.textPrimary),
                        ),
                      )
                    else
                      ...formats.map((format) {
                        final label = format.label.isNotEmpty
                            ? format.label
                            : (format.height > 0
                                  ? '${format.height}p'
                                  : format.ext.toUpperCase());
                        final selected =
                            label == currentLabel ||
                            (format.height == task.height &&
                                format.ext.toLowerCase() ==
                                    task.ext.toLowerCase());
                        return _OptionRow(
                          label: label,
                          selected: selected,
                          enabled: task.canConfigure,
                          palette: palette,
                          onTap: () =>
                              ref
                                  .read(downloadListProvider.notifier)
                                  .setFormat(task.id, format),
                        );
                      }),
                    const SizedBox(height: 10),
                    Divider(height: 1, color: palette.divider),
                    const SizedBox(height: 8),
                    _CheckRow(
                      label: '下载字幕',
                      value: task.downloadSubtitles,
                      enabled: task.canConfigure,
                      palette: palette,
                      onTap: () {
                        ref
                            .read(downloadListProvider.notifier)
                            .setDownloadSubtitles(
                              task.id,
                              !task.downloadSubtitles,
                            );
                      },
                    ),
                    _CheckRow(
                      label: '保存封面',
                      value: task.downloadCover,
                      enabled: task.canConfigure,
                      palette: palette,
                      onTap: () {
                        ref
                            .read(downloadListProvider.notifier)
                            .setDownloadCover(task.id, !task.downloadCover);
                      },
                    ),
                    if (_message != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        _message!,
                        style: MacText.small(palette.textSecondary),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: palette.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: Row(
                children: [
                  _PlainButton(
                    label: _refreshing ? '获取中…' : '重新获取画质',
                    palette: palette,
                    enabled: !_refreshing,
                    onTap: _refresh,
                  ),
                  const Spacer(),
                  _PrimaryButton(
                    label: '完成',
                    palette: palette,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _refresh() async {
    setState(() {
      _refreshing = true;
      _message = null;
    });
    final error = await ref
        .read(downloadListProvider.notifier)
        .refreshFormats(widget.taskId);
    if (!mounted) return;
    setState(() {
      _refreshing = false;
      _message = error ?? '已获取可用画质';
    });
  }
}

class _OptionRow extends StatefulWidget {
  final String label;
  final bool selected;
  final bool enabled;
  final MacPalette palette;
  final VoidCallback onTap;

  const _OptionRow({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.palette,
    required this.onTap,
  });

  @override
  State<_OptionRow> createState() => _OptionRowState();
}

class _OptionRowState extends State<_OptionRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return MouseRegion(
      cursor: widget.enabled
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: Container(
          height: 30,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: _hover && widget.enabled ? p.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 16,
                child: widget.selected
                    ? Icon(Icons.check, size: 13, color: p.accent)
                    : null,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  widget.label,
                  style: MacText.body(
                    widget.enabled
                        ? p.textPrimary
                        : p.textTertiary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  final String label;
  final bool value;
  final bool enabled;
  final MacPalette palette;
  final VoidCallback onTap;

  const _CheckRow({
    required this.label,
    required this.value,
    required this.enabled,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: SizedBox(
        height: 30,
        child: Row(
          children: [
            Icon(
              value ? Icons.check_box_rounded : Icons.check_box_outline_blank,
              size: 16,
              color: enabled
                  ? (value ? palette.accent : palette.textSecondary)
                  : palette.textTertiary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: MacText.body(
                enabled ? palette.textPrimary : palette.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlainButton extends StatelessWidget {
  final String label;
  final MacPalette palette;
  final bool enabled;
  final VoidCallback onTap;

  const _PlainButton({
    required this.label,
    required this.palette,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? onTap : null,
      child: Text(
        label,
        style: MacText.body(
          enabled ? palette.accent : palette.textTertiary,
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final MacPalette palette;
  final VoidCallback onTap;

  const _PrimaryButton({
    required this.label,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: palette.accent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: MacText.body(Colors.white).copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
