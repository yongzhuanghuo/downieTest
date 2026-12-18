import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../shared/branding/app_brand.dart';
import 'mac_window_bridge.dart';
import 'theme/mac_theme.dart';

/// 菜单栏图标弹出的浮层：Downie 式紧凑小窗口。
///
/// 有任务/历史时列出和主窗口同款的卡片（可打开、选清晰度、后处理、
/// 字幕封面、暂停/重试）；空状态只显示居中的灰度标志。
class MacMenuBarApp extends StatelessWidget {
  const MacMenuBarApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: MacThemeData.forBrightness(Brightness.light),
      darkTheme: MacThemeData.forBrightness(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const _PopoverHome(),
    );
  }
}

class _PopoverHome extends StatefulWidget {
  const _PopoverHome();

  @override
  State<_PopoverHome> createState() => _PopoverHomeState();
}

class _PopoverHomeState extends State<_PopoverHome> {
  static const _rawBridge = MethodChannel('downie6/window_bridge');
  Timer? _timer;
  _Snapshot _snapshot = const _Snapshot(queue: [], history: [], count: 0);
  bool _loaded = false;
  double _lastHeight = 210;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => unawaited(_refresh()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    try {
      final raw = await MacChildBridge.callMain('menubar.snapshot');
      if (!mounted) return;
      if (raw is String && raw.isNotEmpty) {
        final parsed = _Snapshot.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map),
        );
        final count = parsed.queue.length + parsed.history.length;
        // 顶部留 34 给“菜单”标题区，每张卡片 96 + 8 间距，底部条 43。
        final wanted = count == 0
            ? 210.0
            : (77.0 + count * 104.0).clamp(210.0, 480.0).toDouble();
        if (wanted != _lastHeight) {
          _lastHeight = wanted;
          try {
            await _rawBridge.invokeMethod('resizePopover', {
              'height': wanted,
            });
          } catch (_) {}
        }
        setState(() {
          _snapshot = parsed;
          _loaded = true;
        });
      }
    } catch (_) {
      // 主窗口暂不可用时保留上一次内容。
    }
  }

  Future<void> _run(String method, {bool close = true}) async {
    try {
      await MacChildBridge.callMain(method);
    } catch (_) {}
    if (close) {
      try {
        await MacChildBridge.closeSelf();
      } catch (_) {}
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    // 不画自己的底色，让 NSPopover 的系统半透明材质透出来。
    return Material(
      color: Colors.transparent,
      child: Stack(
        children: [
          Column(
            children: [
              Expanded(child: _body(p)),
              _bottomBar(p),
            ],
          ),
          Positioned(
            top: 6,
            right: 8,
            child: _OverflowMenu(state: this, palette: p),
          ),
        ],
      ),
    );
  }

  Widget _body(MacPalette p) {
    final queue = _snapshot.queue;
    final history = _snapshot.history;
    if (queue.isEmpty && history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 150),
            opacity: _loaded ? 0.62 : 0.4,
            child: ColorFiltered(
              colorFilter: const ColorFilter.matrix(<double>[
                0.2126, 0.7152, 0.0722, 0, 0,
                0.2126, 0.7152, 0.0722, 0, 0,
                0.2126, 0.7152, 0.0722, 0, 0,
                0, 0, 0, 1, 0,
              ]),
              child: Image.asset(
                AppBrand.logoAsset,
                width: 66,
                height: 66,
                filterQuality: FilterQuality.high,
              ),
            ),
          ),
        ),
      );
    }
    final items = <({_MiniItem item, bool inQueue})>[
      for (final item in queue) (item: item, inQueue: true),
      for (final item in history) (item: item, inQueue: false),
    ];
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(10, 34, 10, 4),
      itemCount: items.length,
      itemBuilder: (context, index) {
        final entry = items[index];
        return _MenuCard(
          item: entry.item,
          inQueue: entry.inQueue,
          palette: p,
        );
      },
    );
  }

  Widget _bottomBar(MacPalette p) {
    final label = _snapshot.count == 0
        ? '没有下载'
        : '${_snapshot.count} 个下载';
    final hasFinished = _snapshot.queue.any((i) => i.done || i.failed);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 9),
      child: Container(
        height: 30,
        decoration: BoxDecoration(
          color: p.dark ? const Color(0xE63A3A3D) : const Color(0xEBFFFFFF),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: p.statusBorder, width: 0.5),
          boxShadow: [
            BoxShadow(
              color: p.shadow,
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            const SizedBox(width: 4),
            _barButton(
              Icons.add,
              '添加链接',
              p.accent,
              () => _run('menubar.add', close: false),
            ),
            _barButton(
              Icons.explore_outlined,
              '用户自定义提取',
              p.accent,
              () => _run('menubar.uge'),
            ),
            const Spacer(),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _run('menubar.show'),
              child: Text(
                label,
                style: MacText.style(
                  size: 12,
                  weight: FontWeight.w600,
                  color: p.textPrimary,
                ),
              ),
            ),
            const Spacer(),
            _barButton(
              Icons.cancel_outlined,
              '清空已结束',
              hasFinished
                  ? p.accent
                  : p.textTertiary.withValues(alpha: 0.45),
              hasFinished
                  ? () => _run('menubar.clear', close: false)
                  : null,
            ),
            _barButton(
              Icons.access_time,
              '下载记录',
              p.accent,
              () => _run('menubar.history'),
            ),
            _barButton(
              Icons.help_outline,
              '帮助',
              p.accent,
              () => _run('menubar.help'),
            ),
            const SizedBox(width: 4),
          ],
        ),
      ),
    );
  }

  Widget _barButton(
    IconData icon,
    String tooltip,
    Color color,
    VoidCallback? onTap,
  ) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 26,
          height: 28,
          child: Icon(icon, size: 16, color: color),
        ),
      ),
    );
  }
}

class _OverflowMenu extends StatelessWidget {
  final _PopoverHomeState state;
  final MacPalette palette;

  const _OverflowMenu({required this.state, required this.palette});

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '菜单',
      padding: EdgeInsets.zero,
      onSelected: (value) => state._run(value),
      child: SizedBox(
        width: 26,
        height: 26,
        child: Icon(Icons.more_horiz, size: 18, color: palette.accent),
      ),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'menubar.settings',
          height: 32,
          child: Text('设置…', style: MacText.body(const Color(0xFFF5F5F7))),
        ),
        PopupMenuItem(
          value: 'menubar.about',
          height: 32,
          child: Text(
            '关于 ${AppBrand.name}…',
            style: MacText.body(const Color(0xFFF5F5F7)),
          ),
        ),
        PopupMenuItem(
          value: 'menubar.help',
          height: 32,
          child: Text('帮助…', style: MacText.body(const Color(0xFFF5F5F7))),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'menubar.quit',
          height: 32,
          child: Text(
            '退出 ${AppBrand.name}',
            style: MacText.body(const Color(0xFFF5F5F7)),
          ),
        ),
      ],
    );
  }
}

/// 和主窗口 DownloadRow 同款的卡片，操作走主窗口的队列接口。
class _MenuCard extends StatelessWidget {
  static const _postLabels = ['无后处理', 'MP4', '仅音频', '自定义脚本'];

  final _MiniItem item;
  final bool inQueue;
  final MacPalette palette;

  const _MenuCard({
    required this.item,
    required this.inQueue,
    required this.palette,
  });

  Future<void> _send(String method, Map<String, dynamic> payload) async {
    try {
      await MacChildBridge.callMain(method, payload);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final showControls = inQueue && item.canConfigure;
    return Container(
      height: 96,
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFF111113),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 占位背景与主窗口卡片一致，缩略图缺失/加载失败时不是纯黑。
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF2E2E2E), Color(0xFF1E1E1E)],
              ),
            ),
          ),
          Center(
            child: Opacity(
              opacity: 0.16,
              child: Image.asset(
                AppBrand.logoAsset,
                width: 54,
                height: 54,
              ),
            ),
          ),
          if (item.thumbnail.isNotEmpty)
            Image.network(
              item.thumbnail,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0xCC000000),
                  Color(0x44000000),
                  Color(0xE6000000),
                ],
                stops: [0, 0.42, 1],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 7, 8, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title.isEmpty ? '未命名视频' : item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: MacText.style(
                          size: 13.5,
                          weight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    _CardCloseButton(
                      onTap: () => _send(
                        inQueue ? 'menubar.remove' : 'menubar.deleteHistory',
                        {'id': item.id},
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 1),
                Text(
                  item.meta,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MacText.style(
                    size: 10.5,
                    color: Colors.white70,
                  ),
                ),
                const Spacer(),
                SizedBox(
                  height: 24,
                  child: Row(
                    children: [
                      _StatusLabel(item: item),
                      const Spacer(),
                      if (inQueue) ...[
                        if (item.running)
                          _IconTap(
                            icon: Icons.pause_rounded,
                            tooltip: '暂停',
                            onTap: () =>
                                _send('menubar.pause', {'id': item.id}),
                          )
                        else if (item.paused)
                          _IconTap(
                            icon: Icons.play_arrow_rounded,
                            tooltip: '继续',
                            onTap: () =>
                                _send('menubar.resume', {'id': item.id}),
                          )
                        else if (item.retryable)
                          _IconTap(
                            icon: Icons.refresh_rounded,
                            tooltip: '重试',
                            onTap: () =>
                                _send('menubar.retry', {'id': item.id}),
                          ),
                      ],
                      if (item.canOpen)
                        _CardButton(
                          label: '打开',
                          onTap: () => _send('menubar.open', {'id': item.id}),
                        ),
                      if (showControls) ...[
                        _MenuPill<int>(
                          label: _postLabels[item.postprocessing.clamp(
                            0,
                            _postLabels.length - 1,
                          )],
                          items: [
                            for (var i = 0; i < _postLabels.length; i++)
                              PopupMenuItem<int>(
                                value: i,
                                height: 30,
                                child: Text(
                                  _postLabels[i],
                                  style: MacText.body(
                                    const Color(0xFFF5F5F7),
                                  ),
                                ),
                              ),
                          ],
                          onSelected: (mode) => _send(
                            'menubar.setPostprocessing',
                            {'id': item.id, 'mode': mode},
                          ),
                        ),
                        if (item.formats.isNotEmpty)
                          _MenuPill<String>(
                            label: item.formatLabel.isNotEmpty
                                ? item.formatLabel
                                : (item.audioOnly
                                      ? 'AUDIO'
                                      : item.ext.toUpperCase()),
                            items: [
                              for (final f in item.formats)
                                PopupMenuItem<String>(
                                  value: f.formatId,
                                  height: 30,
                                  child: Text(
                                    f.label,
                                    style: MacText.body(
                                      const Color(0xFFF5F5F7),
                                    ),
                                  ),
                                ),
                            ],
                            onSelected: (formatId) => _send(
                              'menubar.setFormat',
                              {'id': item.id, 'formatId': formatId},
                            ),
                          ),
                        _ToggleChip(
                          label: '字幕',
                          value: item.subtitles,
                          onTap: () => _send('menubar.subtitles', {
                            'id': item.id,
                            'value': !item.subtitles,
                          }),
                        ),
                        _ToggleChip(
                          label: '封面',
                          value: item.cover,
                          onTap: () => _send('menubar.cover', {
                            'id': item.id,
                            'value': !item.cover,
                          }),
                        ),
                      ],
                      _CardMoreMenu(
                        item: item,
                        inQueue: inQueue,
                        palette: palette,
                        onSelected: (action) => _onMore(action),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _onMore(String action) {
    final id = {'id': item.id};
    switch (action) {
      case 'play':
        _send('menubar.play', id);
      case 'reveal':
        _send('menubar.open', id);
      case 'options':
        _send('menubar.options', id);
      case 'copy':
        _send('menubar.copyUrl', id);
      case 'browser':
        _send('menubar.openUrl', id);
      case 'rename':
        _send('menubar.rename', id);
      case 'remove':
        _send(inQueue ? 'menubar.remove' : 'menubar.deleteHistory', id);
    }
  }
}

class _StatusLabel extends StatelessWidget {
  final _MiniItem item;

  const _StatusLabel({required this.item});

  @override
  Widget build(BuildContext context) {
    final failed = item.failed;
    final done = item.done;
    final color = failed
        ? const Color(0xFFFF8A80)
        : (done ? const Color(0xFF69DB7C) : Colors.white70);
    final text = item.status.isEmpty
        ? (done ? '已完成' : (failed ? '失败' : ''))
        : item.status;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (item.loading)
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: color,
            ),
          )
        else
          Icon(
            failed
                ? Icons.error_outline
                : (done
                      ? Icons.check_circle
                      : (item.paused
                            ? Icons.pause_circle_outline
                            : Icons.arrow_circle_down)),
            size: 13,
            color: color,
          ),
        const SizedBox(width: 4),
        Text(
          text,
          style: MacText.style(
            size: 10.5,
            weight: FontWeight.w500,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _CardMoreMenu extends StatelessWidget {
  final _MiniItem item;
  final bool inQueue;
  final MacPalette palette;
  final ValueChanged<String> onSelected;

  const _CardMoreMenu({
    required this.item,
    required this.inQueue,
    required this.palette,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: '更多',
      padding: EdgeInsets.zero,
      iconSize: 16,
      icon: const Icon(Icons.more_horiz, color: Colors.white70),
      onSelected: onSelected,
      itemBuilder: (_) => [
        if (inQueue && item.canConfigure)
          PopupMenuItem(
            value: 'options',
            height: 30,
            child: Text('下载选项…', style: MacText.body(const Color(0xFFF5F5F7))),
          ),
        if (inQueue)
          PopupMenuItem(
            value: 'rename',
            height: 30,
            child: Text('重命名…', style: MacText.body(const Color(0xFFF5F5F7))),
          ),
        PopupMenuItem(
          value: 'copy',
          height: 30,
          child: Text('复制链接地址', style: MacText.body(const Color(0xFFF5F5F7))),
        ),
        PopupMenuItem(
          value: 'browser',
          height: 30,
          child: Text('在浏览器中打开链接', style: MacText.body(const Color(0xFFF5F5F7))),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'remove',
          height: 30,
          child: Text(
            inQueue ? '移除' : '删除记录',
            style: MacText.body(const Color(0xFFFF6961)),
          ),
        ),
      ],
    );
  }
}

class _CardButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _CardButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        margin: const EdgeInsets.only(right: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          label,
          style: MacText.small(Colors.white).copyWith(fontSize: 11),
        ),
      ),
    );
  }
}

class _MenuPill<T> extends StatelessWidget {
  final String label;
  final List<PopupMenuEntry<T>> items;
  final ValueChanged<T> onSelected;

  const _MenuPill({
    required this.label,
    required this.items,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      tooltip: '',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: onSelected,
      itemBuilder: (_) => items,
      child: Container(
        height: 22,
        padding: const EdgeInsets.only(left: 7, right: 3),
        margin: const EdgeInsets.only(right: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: MacText.small(Colors.white).copyWith(fontSize: 11),
            ),
            const Icon(
              Icons.arrow_drop_down,
              size: 15,
              color: Colors.white70,
            ),
          ],
        ),
      ),
    );
  }
}

class _ToggleChip extends StatelessWidget {
  final String label;
  final bool value;
  final VoidCallback onTap;

  const _ToggleChip({
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        margin: const EdgeInsets.only(right: 5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: value ? 0.24 : 0.10),
          borderRadius: BorderRadius.circular(4),
          border: Border.all(
            color: value ? Colors.white70 : Colors.white24,
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              value ? Icons.check_box : Icons.check_box_outline_blank,
              size: 12,
              color: Colors.white70,
            ),
            const SizedBox(width: 3),
            Text(
              label,
              style: MacText.small(Colors.white70).copyWith(fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconTap extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _IconTap({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      waitDuration: const Duration(milliseconds: 400),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 24,
          height: 22,
          child: Icon(icon, size: 15, color: Colors.white70),
        ),
      ),
    );
  }
}

class _MiniFormat {
  final String formatId;
  final String label;

  const _MiniFormat({required this.formatId, required this.label});
}

class _MiniItem {
  final String id;
  final String title;
  final String meta;
  final String thumbnail;
  final String status;
  final int percent;
  final bool done;
  final bool failed;
  final bool loading;
  final String formatLabel;
  final String ext;
  final bool audioOnly;
  final List<_MiniFormat> formats;
  final int postprocessing;
  final bool subtitles;
  final bool cover;
  final bool canConfigure;
  final bool canOpen;
  final bool running;
  final bool paused;
  final bool retryable;

  const _MiniItem({
    required this.id,
    required this.title,
    required this.meta,
    this.thumbnail = '',
    this.status = '',
    this.percent = 0,
    this.done = false,
    this.failed = false,
    this.loading = false,
    this.formatLabel = '',
    this.ext = '',
    this.audioOnly = false,
    this.formats = const [],
    this.postprocessing = 0,
    this.subtitles = false,
    this.cover = false,
    this.canConfigure = false,
    this.canOpen = false,
    this.running = false,
    this.paused = false,
    this.retryable = false,
  });

  factory _MiniItem.fromJson(Map<String, dynamic> json) {
    final formats = <_MiniFormat>[];
    final rawFormats = json['formats'];
    if (rawFormats is List) {
      for (final f in rawFormats) {
        if (f is Map) {
          formats.add(
            _MiniFormat(
              formatId: (f['formatId'] as String?) ?? '',
              label: (f['label'] as String?) ?? '',
            ),
          );
        }
      }
    }
    return _MiniItem(
      id: (json['id'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      meta: (json['meta'] as String?) ?? '',
      thumbnail: (json['thumbnail'] as String?) ?? '',
      status: (json['status'] as String?) ?? '',
      percent: (json['percent'] as num?)?.toInt() ?? 0,
      done: (json['done'] as bool?) ?? false,
      failed: (json['failed'] as bool?) ?? false,
      loading: (json['loading'] as bool?) ?? false,
      formatLabel: (json['formatLabel'] as String?) ?? '',
      ext: (json['ext'] as String?) ?? '',
      audioOnly: (json['audioOnly'] as bool?) ?? false,
      formats: formats,
      postprocessing: (json['postprocessing'] as num?)?.toInt() ?? 0,
      subtitles: (json['subtitles'] as bool?) ?? false,
      cover: (json['cover'] as bool?) ?? false,
      canConfigure: (json['canConfigure'] as bool?) ?? false,
      canOpen: (json['canOpen'] as bool?) ?? false,
      running: (json['running'] as bool?) ?? false,
      paused: (json['paused'] as bool?) ?? false,
      retryable: (json['retryable'] as bool?) ?? false,
    );
  }
}

class _Snapshot {
  final List<_MiniItem> queue;
  final List<_MiniItem> history;
  final int count;

  const _Snapshot({
    required this.queue,
    required this.history,
    required this.count,
  });

  factory _Snapshot.fromJson(Map<String, dynamic> json) {
    List<_MiniItem> list(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => _MiniItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    }

    return _Snapshot(
      queue: list(json['queue']),
      history: list(json['history']),
      count: (json['count'] as num?)?.toInt() ?? 0,
    );
  }
}

class _CardCloseButton extends StatelessWidget {
  final VoidCallback onTap;

  const _CardCloseButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: 20,
        height: 20,
        decoration: const BoxDecoration(
          color: Color(0x66000000),
          shape: BoxShape.circle,
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.close, size: 12, color: Colors.white),
      ),
    );
  }
}
