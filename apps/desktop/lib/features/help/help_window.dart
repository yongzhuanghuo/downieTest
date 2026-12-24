import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../macos/mac_window_bridge.dart';
import '../../shared/branding/app_brand.dart';
import 'help_content.dart';

/// 帮助窗口：左侧主题列表 + 右侧内容，整窗铺开，不使用浮层卡片。
class HelpWindow extends StatefulWidget {
  /// 独立子窗口里由原生关窗。
  final VoidCallback onClose;

  /// 「联系支持」回调，由子窗口桥转给主窗口处理。
  final VoidCallback onSupport;

  /// 打开时直接定位到的帮助主题（稳定 id 或标题）。
  final String? initialTopic;

  const HelpWindow({
    super.key,
    required this.onClose,
    required this.onSupport,
    this.initialTopic,
  });

  static Future<void> show(BuildContext context, {String? topic}) {
    // macOS / Windows 都在独立子窗口里打开，与主窗口互不嵌套。
    return MacWindowBridge.instance.openHelp(topic: topic);
  }

  @override
  State<HelpWindow> createState() => _HelpWindowState();
}

class _HelpWindowState extends State<HelpWindow> {
  static const _bridge = MethodChannel('downie4/window_bridge');

  final _searchController = TextEditingController();
  final _contentScrollController = ScrollController();
  final Map<String, GlobalKey> _topicKeys = <String, GlobalKey>{};
  HelpTopic? _selected;
  String _query = '';
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    _selected = findHelpTopic(widget.initialTopic);
    _bridge.setMethodCallHandler(_onBridgeCall);
    // 通知原生层子引擎已完成 UI 初始化，预热窗口可以复用。
    unawaited(_bridge.invokeMethod<void>('helpReady').catchError((_) {}));
    if (_selected != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _revealTopic(_selected!),
      );
    }
  }

  @override
  void dispose() {
    _bridge.setMethodCallHandler(null);
    _searchController.dispose();
    _contentScrollController.dispose();
    super.dispose();
  }

  Future<dynamic> _onBridgeCall(MethodCall call) async {
    if (call.method == 'selectTopic') {
      final arg = call.arguments;
      final topic = findHelpTopic(arg is String ? arg : null);
      if (topic != null && mounted) {
        _selectTopic(topic, scrollSidebar: true);
      }
    } else if (call.method == 'openHelp') {
      // 复用隐藏窗口：重置搜索/滚动/关闭状态，再定位到指定主题（空主题回到首页）。
      final arg = call.arguments;
      final rawTopic = arg is Map
          ? arg['topic']?.toString()
          : (arg is String ? arg : null);
      final topic = findHelpTopic(rawTopic);
      if (!mounted) return null;
      setState(() {
        _closing = false;
        _selected = topic;
        _query = '';
        _searchController.clear();
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_contentScrollController.hasClients) {
          _contentScrollController.jumpTo(0);
        }
        if (topic != null) _revealTopic(topic);
      });
    }
    return null;
  }

  void _selectTopic(HelpTopic topic, {bool scrollSidebar = false}) {
    if (!mounted) return;
    setState(() {
      _selected = topic;
      if (scrollSidebar) {
        _query = '';
        _searchController.clear();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_contentScrollController.hasClients) {
        _contentScrollController.jumpTo(0);
      }
      if (scrollSidebar) _revealTopic(topic);
    });
  }

  void _revealTopic(HelpTopic topic) {
    final ctx = _topicKeys[topic.title]?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.3,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.trim().toLowerCase();
    final topics = q.isEmpty
        ? kHelpTopics
        : kHelpTopics
              .where(
                (t) =>
                    t.title.toLowerCase().contains(q) ||
                    t.summary.toLowerCase().contains(q),
              )
              .toList();

    final isMac = Platform.isMacOS;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): _close,
        SingleActivator(LogicalKeyboardKey.keyW, meta: isMac, control: !isMac):
            _close,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: theme.colorScheme.surface,
          body: Row(
            children: [
              _buildSidebar(theme, topics),
              VerticalDivider(
                width: 1,
                color: theme.dividerColor.withValues(alpha: 0.4),
              ),
              Expanded(child: _buildContent(theme)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSidebar(ThemeData theme, List<HelpTopic> topics) {
    return Container(
      width: 228,
      color: theme.colorScheme.surfaceContainerLow.withValues(alpha: 0.55),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: '搜索帮助',
                prefixIcon: const Icon(Icons.search, size: 18),
                isDense: true,
                filled: true,
                fillColor: theme.colorScheme.surface,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final topic in topics)
                    Padding(
                      key: _topicKeys.putIfAbsent(
                        topic.title,
                        () => GlobalKey(),
                      ),
                      padding: const EdgeInsets.symmetric(vertical: 1),
                      child: Material(
                        color: identical(_selected, topic)
                            ? theme.colorScheme.primary.withValues(alpha: 0.12)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(8),
                          onTap: () => _selectTopic(topic),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            child: Text(
                              topic.title,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: identical(_selected, topic)
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurface,
                                fontWeight: identical(_selected, topic)
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(ThemeData theme) {
    final topic = _selected;
    return Scrollbar(
      controller: _contentScrollController,
      child: SingleChildScrollView(
        controller: _contentScrollController,
        padding: const EdgeInsets.fromLTRB(44, 36, 44, 48),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: topic == null
                ? _buildHome(theme)
                : _buildTopic(theme, topic),
          ),
        ),
      ),
    );
  }

  Widget _buildHome(ThemeData theme) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const SizedBox(height: 40),
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Image.asset(AppBrand.logoAsset, width: 96, height: 96),
        ),
        const SizedBox(height: 24),
        Text(
          '${AppBrand.name} 帮助',
          style: theme.textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 12),
        Text(
          '选择左侧主题查看使用说明，或从「快速开始」开始。',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: () => _selectTopic(kHelpTopics.first),
          icon: const Icon(Icons.play_arrow),
          label: const Text('快速开始'),
        ),
      ],
    );
  }

  Widget _buildTopic(ThemeData theme, HelpTopic topic) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          topic.title,
          style: theme.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          topic.summary,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 24),
        for (final paragraph in topic.paragraphs) ...[
          Text(
            paragraph,
            style: theme.textTheme.bodyLarge?.copyWith(height: 1.65),
          ),
          const SizedBox(height: 16),
        ],
        const SizedBox(height: 8),
        _buildSupportCard(theme),
      ],
    );
  }

  Widget _buildSupportCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.18),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.support_agent, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '需要更多帮助？',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '通过报告窗口提交链接、描述和诊断信息，通常 24 小时内回复。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          TextButton(onPressed: widget.onSupport, child: const Text('联系支持')),
        ],
      ),
    );
  }
}
