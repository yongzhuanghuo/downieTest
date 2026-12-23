import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../features/history/history_entry.dart';
import '../theme/mac_theme.dart';

/// 独立历史记录子窗口：两列缩略图卡片，支持复制链接、浏览器打开、打开文件位置。
class MacHistoryWindow extends StatefulWidget {
  final List<HistoryEntry> entries;
  final bool loading;
  final String? error;
  final Future<void> Function() onRefresh;
  final Future<void> Function(HistoryEntry entry) onDelete;
  final Future<void> Function() onClearAll;
  final Future<HistoryActionResult> Function(HistoryEntry entry) onOpenLocation;
  final Future<HistoryActionResult> Function(HistoryEntry entry)
  onOpenInBrowser;

  const MacHistoryWindow({
    super.key,
    required this.entries,
    this.loading = false,
    this.error,
    required this.onRefresh,
    required this.onDelete,
    required this.onClearAll,
    required this.onOpenLocation,
    required this.onOpenInBrowser,
  });

  @override
  State<MacHistoryWindow> createState() => _MacHistoryWindowState();
}

class _MacHistoryWindowState extends State<MacHistoryWindow> {
  final _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    final query = _query.trim().toLowerCase();
    final entries = widget.entries;
    final filtered = query.isEmpty
        ? entries
        : entries
              .where(
                (e) =>
                    e.displayTitle.toLowerCase().contains(query) ||
                    e.extractor.toLowerCase().contains(query) ||
                    e.openUrl.toLowerCase().contains(query) ||
                    e.host.toLowerCase().contains(query) ||
                    e.statusLabel.toLowerCase().contains(query) ||
                    e.error.toLowerCase().contains(query),
              )
              .toList(growable: false);

    return ColoredBox(
      color: palette.dark ? const Color(0xFF252527) : const Color(0xFFE9E9EC),
      child: Column(
        children: [
          Expanded(child: _buildBody(context, palette, filtered)),
          _buildBottomBar(context, palette, filtered.length),
        ],
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    MacPalette palette,
    List<HistoryEntry> filtered,
  ) {
    final entries = widget.entries;
    if (widget.loading && entries.isEmpty) {
      return Center(
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: palette.accent,
          ),
        ),
      );
    }
    if (widget.error != null && entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(widget.error!, style: MacText.body(palette.textSecondary)),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => widget.onRefresh(),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.history_rounded,
              size: 42,
              color: palette.textTertiary.withValues(alpha: 0.7),
            ),
            const SizedBox(height: 10),
            Text('暂无历史记录', style: MacText.body(palette.textTertiary)),
          ],
        ),
      );
    }
    if (filtered.isEmpty) {
      return Center(
        child: Text('没有匹配的记录', style: MacText.body(palette.textTertiary)),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 640 ? 2 : 1;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
          itemCount: filtered.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: 10,
            mainAxisSpacing: 10,
            mainAxisExtent: 148,
          ),
          itemBuilder: (context, index) {
            final entry = filtered[index];
            return _HistoryCard(
              entry: entry,
              onDelete: () => _delete(entry),
              onCopyLink: () => _copyLink(entry),
              onOpenInBrowser: () => _openInBrowser(entry),
              onOpenLocation: () => _openLocation(entry),
            );
          },
        );
      },
    );
  }

  Widget _buildBottomBar(
    BuildContext context,
    MacPalette palette,
    int visibleCount,
  ) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 34,
              child: TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _query = v),
                style: MacText.body(palette.textPrimary),
                decoration: InputDecoration(
                  hintText: '搜索历史记录',
                  hintStyle: MacText.body(palette.textTertiary),
                  prefixIcon: Icon(
                    Icons.search,
                    size: 16,
                    color: palette.textTertiary,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 20,
                  ),
                  isDense: true,
                  filled: true,
                  fillColor: palette.dark
                      ? const Color(0x14FFFFFF)
                      : Colors.white.withValues(alpha: 0.65),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text('$visibleCount 条', style: MacText.small(palette.textTertiary)),
          const SizedBox(width: 2),
          Tooltip(
            message: '刷新',
            child: SizedBox(
              width: 30,
              height: 30,
              child: IconButton(
                padding: EdgeInsets.zero,
                iconSize: 17,
                color: palette.textSecondary,
                onPressed: () => widget.onRefresh(),
                icon: const Icon(Icons.refresh_rounded),
              ),
            ),
          ),
          const SizedBox(width: 2),
          TextButton(
            onPressed: widget.entries.isEmpty
                ? null
                : () => _confirmClear(context),
            child: const Text('清空'),
          ),
        ],
      ),
    );
  }

  Future<void> _delete(HistoryEntry entry) async {
    try {
      await widget.onDelete(entry);
    } catch (e) {
      if (mounted) _showMessage('删除记录失败：$e');
    }
  }

  Future<void> _copyLink(HistoryEntry entry) async {
    final url = entry.openUrl;
    if (url.isEmpty) {
      _showMessage('没有可复制的链接地址');
      return;
    }
    try {
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) _showMessage('已复制链接地址');
    } catch (e) {
      if (mounted) _showMessage('复制失败：$e');
    }
  }

  Future<void> _openInBrowser(HistoryEntry entry) async {
    try {
      final result = await widget.onOpenInBrowser(entry);
      if (!mounted || result.ok) return;
      _showMessage(result.message ?? '无法打开浏览器');
    } catch (e) {
      if (mounted) _showMessage('无法打开浏览器：$e');
    }
  }

  Future<void> _openLocation(HistoryEntry entry) async {
    try {
      final result = await widget.onOpenLocation(entry);
      if (!mounted || result.ok) return;
      if (result.notFound) {
        final path = (result.path ?? entry.outputPath ?? '').trim();
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('找不到文件'),
            content: Text(
              path.isEmpty ? '文件可能已被移动或删除。' : '文件可能已被移动或删除：\n$path',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('确定'),
              ),
            ],
          ),
        );
      } else {
        _showMessage(result.message ?? '无法打开文件位置');
      }
    } catch (e) {
      if (mounted) _showMessage('无法打开文件位置：$e');
    }
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空历史记录'),
        content: const Text('确认清空全部历史记录？已下载的文件和主队列任务不会被删除。'),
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
    if (ok != true || !mounted) return;
    try {
      await widget.onClearAll();
    } catch (e) {
      if (mounted) _showMessage('清空历史记录失败：$e');
    }
  }

  void _showMessage(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 54),
        ),
      );
  }
}

class _HistoryCard extends StatelessWidget {
  final HistoryEntry entry;
  final VoidCallback onDelete;
  final VoidCallback onCopyLink;
  final VoidCallback onOpenInBrowser;
  final VoidCallback onOpenLocation;

  const _HistoryCard({
    required this.entry,
    required this.onDelete,
    required this.onCopyLink,
    required this.onOpenInBrowser,
    required this.onOpenLocation,
  });

  @override
  Widget build(BuildContext context) {
    final host = entry.host;
    final meta =
        '${entry.statusLabel} · ${_dateTime(entry.time)}'
        '${host.isEmpty ? '' : ' · $host'}';
    final format = entry.formatLabel.isNotEmpty
        ? entry.formatLabel
        : entry.ext.toUpperCase();
    final statusColor = entry.isFailed
        ? const Color(0xFFFF8A80)
        : (entry.isCancelled
              ? const Color(0xFFFFCC80)
              : const Color(0xFF69DB7C));

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF0A0A0B),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (entry.thumbnail.isNotEmpty)
            Image.network(
              entry.thumbnail,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            )
          else
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF2A2A30), Color(0xFF101013)],
                ),
              ),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xE6000000),
                  Color(0x55000000),
                  Color(0xF2000000),
                ],
                stops: [0, 0.45, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 4),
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
                            entry.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MacText.style(
                              size: 15,
                              weight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            meta,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MacText.style(
                              size: 11.5,
                              color: statusColor,
                            ),
                          ),
                          if (entry.error.trim().isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              entry.error.trim(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MacText.style(
                                size: 10.5,
                                color: Colors.white54,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    _CardIconButton(
                      icon: Icons.close_rounded,
                      tooltip: '删除记录',
                      color: Colors.white70,
                      buttonSize: 28,
                      iconSize: 17,
                      onTap: onDelete,
                    ),
                  ],
                ),
                const Spacer(),
                Row(
                  children: [
                    _CardIconButton(
                      icon: Icons.copy_rounded,
                      tooltip: '复制链接地址',
                      color: Colors.white,
                      onTap: onCopyLink,
                    ),
                    const SizedBox(width: 2),
                    _CardIconButton(
                      icon: Icons.open_in_browser_rounded,
                      tooltip: '在浏览器打开视频',
                      color: Colors.white,
                      onTap: onOpenInBrowser,
                    ),
                    const SizedBox(width: 2),
                    _CardIconButton(
                      icon: Icons.folder_open_rounded,
                      tooltip: '打开',
                      color: Colors.white,
                      onTap: (entry.outputPath ?? '').trim().isEmpty
                          ? null
                          : onOpenLocation,
                    ),
                    const Spacer(),
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(format, style: MacText.small(Colors.white54)),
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

/// 卡片底部动作按钮：图标 + 悬停提示。
class _CardIconButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onTap;
  final double buttonSize;
  final double iconSize;

  const _CardIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.buttonSize = 26,
    this.iconSize = 16,
  });

  @override
  State<_CardIconButton> createState() => _CardIconButtonState();
}

class _CardIconButtonState extends State<_CardIconButton> {
  bool _hover = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null;
    final color = enabled
        ? (_pressed
              ? const Color(0xFFC4B5FD)
              : (_hover ? const Color(0xFFA78BFA) : widget.color))
        : widget.color.withValues(alpha: 0.4);
    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: Semantics(
        button: true,
        label: widget.tooltip,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() {
            _hover = false;
            _pressed = false;
          }),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
            onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
            onTapCancel: enabled
                ? () => setState(() => _pressed = false)
                : null,
            child: SizedBox(
              width: widget.buttonSize,
              height: widget.buttonSize,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _pressed
                      ? const Color(0x33FFFFFF)
                      : (_hover ? const Color(0x24FFFFFF) : Colors.transparent),
                ),
                child: Center(
                  child: Icon(widget.icon, size: widget.iconSize, color: color),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
