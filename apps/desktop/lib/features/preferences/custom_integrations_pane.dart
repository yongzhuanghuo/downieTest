import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/sites/custom_integration.dart';
import '../../core/sites/dci_format.dart';
import '../../macos/theme/mac_theme.dart';
import '../help/help_window.dart';

final customIntegrationsProvider =
    AsyncNotifierProvider<CustomIntegrationsNotifier, List<CustomIntegration>>(
      CustomIntegrationsNotifier.new,
    );

class CustomIntegrationsNotifier
    extends AsyncNotifier<List<CustomIntegration>> {
  Future<void> _queue = Future<void>.value();

  @override
  Future<List<CustomIntegration>> build() async {
    final store = CustomIntegrationsStore.instance;
    if (!store.isLoaded) await store.load();
    return store.items;
  }

  Future<void> _enqueue(
    List<CustomIntegration> Function(List<CustomIntegration> current) buildNext,
  ) {
    final task = _queue.then((_) async {
      final current = state.valueOrNull ??
          List<CustomIntegration>.of(CustomIntegrationsStore.instance.items);
      final next = buildNext(current);
      await CustomIntegrationsStore.instance.save(next);
      state = AsyncData(List.unmodifiable(next));
    });
    _queue = task.catchError((_) {});
    return task;
  }

  Future<void> upsert(CustomIntegration item) {
    return _enqueue((current) {
      final next = List<CustomIntegration>.of(current);
      final index = next.indexWhere((existing) => existing.id == item.id);
      if (index >= 0) {
        next[index] = item;
      } else {
        next.add(item);
      }
      return next;
    });
  }

  Future<void> remove(String id) {
    return _enqueue(
      (current) => current.where((item) => item.id != id).toList(),
    );
  }

  Future<void> setEnabled(String id, bool enabled) {
    return _enqueue(
      (current) => [
        for (final item in current)
          if (item.id == id) item.copyWith(enabled: enabled) else item,
      ],
    );
  }

  Future<void> appendImported(List<CustomIntegration> imported) {
    return _enqueue((current) {
      final ids = current.map((item) => item.id).toSet();
      final stamp = DateTime.now().microsecondsSinceEpoch;
      return [
        ...current,
        for (var i = 0; i < imported.length; i++)
          ids.contains(imported[i].id)
              ? imported[i].copyWith(id: '${imported[i].id}-$stamp-$i')
              : imported[i],
      ];
    });
  }
}

/// 设置 → 自定义集成（对齐 Downie 4：左侧列表 + 右侧编辑器）。
class CustomIntegrationsPane extends ConsumerStatefulWidget {
  final Future<void> Function()? onChanged;

  const CustomIntegrationsPane({super.key, this.onChanged});

  @override
  ConsumerState<CustomIntegrationsPane> createState() =>
      _CustomIntegrationsPaneState();
}

class _CustomIntegrationsPaneState
    extends ConsumerState<CustomIntegrationsPane> {
  String? _selectedId;

  void _notifyMain() {
    final cb = widget.onChanged;
    if (cb != null) unawaited(cb());
  }

  Future<void> _addNew() async {
    final now = DateTime.now();
    final item = CustomIntegration(
      id: now.microsecondsSinceEpoch.toString(),
      name: '我的自定扩展',
      urlRegex: r'https?://[^/]*example\.com/',
      js: '',
      updatedAt: now.millisecondsSinceEpoch,
      executionType: IntegrationExecutionType.resourceDetection,
    );
    await ref.read(customIntegrationsProvider.notifier).upsert(item);
    setState(() => _selectedId = item.id);
    _notifyMain();
  }

  Future<void> _importFile() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '导入自定义集成',
      type: FileType.custom,
      allowedExtensions: const ['dci', 'plist', 'json', 'xml'],
    );
    final path = result?.files.firstOrNull?.path;
    if (path == null) return;
    try {
      final imported = parseIntegrationImport(await File(path).readAsString());
      if (imported.isEmpty) {
        _snack('无法导入扩展。请检查文件格式。');
        return;
      }
      await ref
          .read(customIntegrationsProvider.notifier)
          .appendImported(imported);
      setState(() => _selectedId = imported.first.id);
      _notifyMain();
      _snack('已导入 ${imported.length} 条自定义集成');
    } catch (e) {
      _snack('无法导入扩展：$e');
    }
  }

  Future<void> _importClipboard() async {
    final data = await Clipboard.getData('text/plain');
    final imported = parseIntegrationImport(data?.text ?? '');
    if (imported.isEmpty) {
      _snack('剪贴板里没有可用的自定义集成');
      return;
    }
    await ref.read(customIntegrationsProvider.notifier).appendImported(imported);
    setState(() => _selectedId = imported.first.id);
    _notifyMain();
    _snack('已导入 ${imported.length} 条自定义集成');
  }

  Future<void> _remove(CustomIntegration item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('移除自定义集成'),
        content: Text('要移除自定扩展「${item.name}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(customIntegrationsProvider.notifier).remove(item.id);
    if (mounted) setState(() => _selectedId = null);
    _notifyMain();
  }

  Future<void> _exportToFile(CustomIntegration item) async {
    final safeName = item.name
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    try {
      final path = await FilePicker.platform.saveFile(
        dialogTitle: '导出自定义集成',
        fileName: '${safeName.isEmpty ? item.id : safeName}.dci',
        type: FileType.custom,
        allowedExtensions: const ['dci'],
      );
      if (path == null) return;
      await File(path).writeAsString(customIntegrationToDci(item));
      _snack('已导出到 $path');
    } catch (e) {
      _snack('导出失败：$e');
    }
  }

  Future<void> _copyToClipboard(CustomIntegration item) async {
    await Clipboard.setData(ClipboardData(text: customIntegrationToDci(item)));
    _snack('已复制到剪贴板');
  }

  Future<void> _showConsole() async {
    await showDialog<void>(
      context: context,
      builder: (_) => const _CustomIntegrationConsoleDialog(),
    );
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = MacPalette.of(context);
    final async = ref.watch(customIntegrationsProvider);
    return async.when(
      loading: () => const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (error, _) => Center(
        child: Text('自定义集成加载失败：$error', style: theme.textTheme.bodySmall),
      ),
      data: (items) {
        CustomIntegration? selected;
        if (_selectedId != null) {
          for (final item in items) {
            if (item.id == _selectedId) {
              selected = item;
              break;
            }
          }
        }
        selected ??= items.isNotEmpty ? items.first : null;
        if (_selectedId == null && selected != null) {
          _selectedId = selected.id;
        }

        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 212,
              child: Column(
                children: [
                  Expanded(
                    child: items.isEmpty
                        ? Center(
                            child: Text(
                              '暂无自定义集成',
                              style: MacText.small(palette.textTertiary),
                            ),
                          )
                        : ListView.builder(
                            padding: EdgeInsets.zero,
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              final item = items[index];
                              final isSelected = item.id == selected?.id;
                              return InkWell(
                                onTap: () =>
                                    setState(() => _selectedId = item.id),
                                child: Container(
                                  height: 42,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  color: isSelected
                                      ? palette.accent.withValues(alpha: 0.15)
                                      : Colors.transparent,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        item.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MacText.style(
                                          size: 11.5,
                                          weight: FontWeight.w600,
                                          color: palette.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        item.urlRegex,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: MacText.style(
                                          size: 10,
                                          color: palette.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                  Divider(height: 1, color: palette.divider),
                  SizedBox(
                    height: 32,
                    child: Row(
                      children: [
                        const SizedBox(width: 4),
                        PopupMenuButton<String>(
                          tooltip: '添加',
                          padding: EdgeInsets.zero,
                          iconSize: 15,
                          icon: Icon(Icons.add, color: palette.textPrimary),
                          onSelected: (value) {
                            switch (value) {
                              case 'new':
                                _addNew();
                                break;
                              case 'file':
                                _importFile();
                                break;
                              case 'clipboard':
                                _importClipboard();
                                break;
                              case 'market':
                                showDialog<void>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('从自定义集成市场导入...'),
                                    content: const Text(
                                      '当前版本暂未接入在线自定义集成市场，请从文件导入或创建新的自定义集成。',
                                    ),
                                    actions: [
                                      FilledButton(
                                        onPressed: () => Navigator.of(ctx).pop(),
                                        child: const Text('好'),
                                      ),
                                    ],
                                  ),
                                );
                                break;
                            }
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'new',
                              child: Text('创建新的'),
                            ),
                            PopupMenuItem(
                              value: 'file',
                              child: Text('从文件中导入...'),
                            ),
                            PopupMenuItem(
                              value: 'clipboard',
                              child: Text('从剪贴板导入'),
                            ),
                            PopupMenuItem(
                              value: 'market',
                              child: Text('从自定义集成市场导入...'),
                            ),
                          ],
                        ),
                        IconButton(
                          tooltip: '移除',
                          onPressed: selected == null
                              ? null
                              : () => _remove(selected!),
                          padding: EdgeInsets.zero,
                          iconSize: 15,
                          constraints: const BoxConstraints.tightFor(
                            width: 28,
                            height: 28,
                          ),
                          icon: Icon(
                            Icons.remove,
                            color: selected == null
                                ? palette.textTertiary
                                : palette.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        PopupMenuButton<String>(
                          tooltip: '共享',
                          padding: EdgeInsets.zero,
                          iconSize: 15,
                          enabled: selected != null,
                          icon: Icon(
                            Icons.ios_share,
                            size: 14,
                            color: selected == null
                                ? palette.textTertiary
                                : palette.textPrimary,
                          ),
                          onSelected: (value) {
                            if (selected == null) return;
                            if (value == 'file') {
                              _exportToFile(selected);
                            } else if (value == 'copy') {
                              _copyToClipboard(selected);
                            }
                          },
                          itemBuilder: (context) => const [
                            PopupMenuItem(
                              value: 'file',
                              child: Text('导出...'),
                            ),
                            PopupMenuItem(
                              value: 'copy',
                              child: Text('复制到剪贴板'),
                            ),
                          ],
                        ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            VerticalDivider(width: 1, color: palette.divider),
            Expanded(
              child: selected == null
                  ? Center(
                      child: Text(
                        '未选择自定义集成',
                        style: MacText.small(palette.textTertiary),
                      ),
                    )
                  : _CustomIntegrationEditor(
                      key: ValueKey(selected.id),
                      item: selected,
                      onChanged: (item) async {
                        await ref
                            .read(customIntegrationsProvider.notifier)
                            .upsert(item);
                        _notifyMain();
                      },
                      onShowConsole: _showConsole,
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _CustomIntegrationEditor extends StatefulWidget {
  final CustomIntegration item;
  final Future<void> Function(CustomIntegration item) onChanged;
  final VoidCallback onShowConsole;

  const _CustomIntegrationEditor({
    super.key,
    required this.item,
    required this.onChanged,
    required this.onShowConsole,
  });

  @override
  State<_CustomIntegrationEditor> createState() =>
      _CustomIntegrationEditorState();
}

class _CustomIntegrationEditorState extends State<_CustomIntegrationEditor> {
  late final TextEditingController _name;
  late final TextEditingController _regex;
  late final TextEditingController _match;
  late final TextEditingController _delay;
  late final TextEditingController _code;
  late final TextEditingController _connections;
  late CustomIntegration _item;
  bool _limitConnections = false;

  @override
  void initState() {
    super.initState();
    final item = widget.item;
    _item = item;
    _name = TextEditingController(text: item.name);
    _regex = TextEditingController(text: item.urlRegex);
    _match = TextEditingController(text: item.resourceDetectionMatch);
    _delay = TextEditingController(
      text: item.postLoadDelayMs > 0
          ? '${(item.postLoadDelayMs / 1000).round()}'
          : '',
    );
    _code = TextEditingController(text: item.js);
    _connections = TextEditingController(
      text: item.matchedResourceConnectionLimit?.toString() ?? '',
    );
    _limitConnections = item.matchedResourceConnectionLimit != null;
  }

  @override
  void dispose() {
    _name.dispose();
    _regex.dispose();
    _match.dispose();
    _delay.dispose();
    _code.dispose();
    _connections.dispose();
    super.dispose();
  }

  bool get _regexValid {
    final text = _regex.text.trim();
    if (text.isEmpty) return false;
    try {
      RegExp(normalizeIntegrationRegex(text));
      return true;
    } catch (_) {
      return false;
    }
  }

  bool get _matchValid {
    if (_item.executionType !=
        IntegrationExecutionType.resourceDetection) {
      return true;
    }
    final text = _match.text.trim();
    if (text.isEmpty) return false;
    if (_item.resourceDetectionMatching ==
        ResourceDetectionMatching.regex) {
      try {
        RegExp(text);
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  CustomIntegration _buildUpdated() {
    final item = _item;
    final delaySeconds = int.tryParse(_delay.text.trim()) ?? 0;
    final limit = _limitConnections
        ? int.tryParse(_connections.text.trim())
        : null;
    return item.copyWith(
      name: _name.text.trim().isEmpty ? item.name : _name.text.trim(),
      urlRegex: _regex.text,
      postLoadDelayMs: (delaySeconds < 0 ? 0 : delaySeconds) * 1000,
      js: _code.text,
      resourceDetectionMatch: _match.text.trim(),
      matchedResourceConnectionLimit: limit,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _save() {
    widget.onChanged(_buildUpdated());
  }

  void _setExecutionType(IntegrationExecutionType type) {
    _item = _item.copyWith(executionType: type);
    setState(() {});
    _save();
  }

  void _setScope(ResourceDetectionScope scope) {
    _item = _item.copyWith(resourceDetectionScope: scope);
    setState(() {});
    _save();
  }

  void _setMatching(ResourceDetectionMatching matching) {
    _item = _item.copyWith(resourceDetectionMatching: matching);
    setState(() {});
    _save();
  }

  Future<void> _autoCreate() async {
    final urlController = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('自动创建...'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '输入一个该网站的视频页面链接，将自动生成 URL 正则。生成后可以继续调整匹配规则。',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: urlController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'https://example.com/video/123',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(ctx).pop(urlController.text.trim()),
              child: const Text('创建'),
            ),
          ],
        );
      },
    );
    urlController.dispose();
    if (url == null || url.isEmpty) return;
    final uri = Uri.tryParse(url);
    final host = uri?.host ?? '';
    if (host.isEmpty) return;
    final escaped = RegExp.escape(host);
    final name = host.startsWith('www.') ? host.substring(4) : host;
    _name.text = name;
    _regex.text = '^https?://([^/]+\\.)?$escaped/';
    _item = _item.copyWith(
      executionType: IntegrationExecutionType.resourceDetection,
      urlRegex: _regex.text,
      name: name,
    );
    setState(() {});
    _save();
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    final item = _item;
    final regexInvalid = _regex.text.trim().isNotEmpty && !_regexValid;
    final isResourceDetection =
        item.executionType == IntegrationExecutionType.resourceDetection;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 12, 14, 14),
      children: [
        _EditorFieldRow(
          label: '名称:',
          palette: p,
          child: TextField(
            key: const ValueKey('integration-name'),
            controller: _name,
            style: MacText.body(p.textPrimary),
            decoration: const InputDecoration(
              isCollapsed: true,
              border: InputBorder.none,
            ),
            onChanged: (_) => _save(),
          ),
        ),
        const SizedBox(height: 6),
        _EditorFieldRow(
          label: 'URL Regex:',
          palette: p,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const ValueKey('integration-regex'),
                controller: _regex,
                style: MacText.body(
                  regexInvalid ? p.error : p.textPrimary,
                ),
                decoration: const InputDecoration(
                  isCollapsed: true,
                  border: InputBorder.none,
                ),
                onChanged: (_) {
                  setState(() {});
                  _save();
                },
              ),
              if (regexInvalid)
                Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Text(
                    'Regex 无效。',
                    style: MacText.small(p.error),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        _EditorFieldRow(
          label: '执行类型:',
          palette: p,
          child: DropdownButtonHideUnderline(
            child: DropdownButton<IntegrationExecutionType>(
              value: item.executionType,
              isDense: true,
              style: MacText.body(p.textPrimary),
              items: const [
                DropdownMenuItem(
                  value: IntegrationExecutionType.resourceDetection,
                  child: Text('资源检测'),
                ),
                DropdownMenuItem(
                  value: IntegrationExecutionType.javaScript,
                  child: Text('JavaScript'),
                ),
              ],
              onChanged: (value) {
                if (value != null) _setExecutionType(value);
              },
            ),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _autoCreate,
            icon: const Icon(Icons.auto_awesome, size: 14),
            label: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('自动创建...', style: TextStyle(fontSize: 11.5)),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                  decoration: BoxDecoration(
                    color: p.textTertiary.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: Text(
                    'BETA',
                    style: MacText.style(
                      size: 8.5,
                      weight: FontWeight.w700,
                      color: p.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (isResourceDetection) ...[
          const SizedBox(height: 4),
          Text(
            '匹配选项',
            style: MacText.style(
              size: 12.5,
              weight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            decoration: BoxDecoration(
              color: p.panel,
              border: Border.all(color: p.divider),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 7, 10, 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '匹配',
                        style: MacText.style(
                          size: 11.5,
                          weight: FontWeight.w600,
                          color: p.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      TextField(
                        key: const ValueKey('integration-match'),
                        controller: _match,
                        style: MacText.body(p.textPrimary),
                        decoration: InputDecoration(
                          isCollapsed: true,
                          border: InputBorder.none,
                          hintText: item.resourceDetectionMatching ==
                                  ResourceDetectionMatching.literal
                              ? '例如 playlist.m3u8'
                              : r'例如 ^playlist\.m3u8($|\?)',
                        ),
                        onChanged: (_) {
                          setState(() {});
                          _save();
                        },
                      ),
                    ],
                  ),
                ),
                if (!_matchValid)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
                    child: Row(
                      children: [
                        Icon(Icons.warning_amber_rounded,
                            size: 13, color: p.error),
                        const SizedBox(width: 4),
                        Text(
                          item.resourceDetectionMatching ==
                                      ResourceDetectionMatching.regex &&
                                  _match.text.trim().isNotEmpty
                              ? 'Regex 无效。'
                              : '匹配内容不能为空。',
                          style: MacText.small(p.error),
                        ),
                      ],
                    ),
                  ),
                Divider(height: 1, color: p.divider),
                _InlineDropdownRow<ResourceDetectionMatching>(
                  label: '匹配类型',
                  value: item.resourceDetectionMatching,
                  palette: p,
                  items: const [
                    (
                      ResourceDetectionMatching.literal,
                      '字面文本',
                    ),
                    (ResourceDetectionMatching.regex, 'Regex'),
                  ],
                  onChanged: _setMatching,
                ),
                Divider(height: 1, color: p.divider),
                _InlineDropdownRow<ResourceDetectionScope>(
                  label: '匹配范围',
                  value: item.resourceDetectionScope,
                  palette: p,
                  items: const [
                    (ResourceDetectionScope.fullURL, '完整 URL'),
                    (
                      ResourceDetectionScope.lastPathComponent,
                      '最后一个路径部分',
                    ),
                  ],
                  onChanged: _setScope,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            '下载选项',
            style: MacText.style(
              size: 12.5,
              weight: FontWeight.w700,
              color: p.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            decoration: BoxDecoration(
              color: p.panel,
              border: Border.all(color: p.divider),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 22,
                  height: 22,
                  child: Checkbox(
                    value: _limitConnections,
                    onChanged: (v) {
                      setState(() => _limitConnections = v ?? false);
                      _save();
                    },
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  '限制连接数',
                  style: MacText.style(
                    size: 12,
                    color: p.textPrimary,
                  ),
                ),
                const Spacer(),
                if (_limitConnections)
                  SizedBox(
                    width: 70,
                    child: TextField(
                      key: const ValueKey('integration-connections'),
                      controller: _connections,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      textAlign: TextAlign.center,
                      style: MacText.body(p.textPrimary),
                      decoration: const InputDecoration(
                        isCollapsed: true,
                        border: InputBorder.none,
                        hintText: '1',
                      ),
                      onChanged: (_) => _save(),
                    ),
                  ),
              ],
            ),
          ),
        ] else ...[
          const SizedBox(height: 4),
          _EditorFieldRow(
            label: '加载后延迟：',
            palette: p,
            child: TextField(
              key: const ValueKey('integration-delay'),
              controller: _delay,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.right,
              style: MacText.body(p.textPrimary),
              decoration: const InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                suffixText: '秒',
              ),
              onChanged: (_) => _save(),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            height: 240,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: p.panel,
              border: Border.all(color: p.divider),
              borderRadius: BorderRadius.circular(6),
            ),
            child: TextField(
              key: const ValueKey('integration-code'),
              controller: _code,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                fontFamily: 'Menlo',
                color: p.textPrimary,
              ),
              decoration: const InputDecoration(
                isCollapsed: true,
                border: InputBorder.none,
                hintText:
                    'window.downie.reportDownload({url, title});\n'
                    'window.downie.reportDone();',
              ),
              onChanged: (_) => _save(),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                '参见 "帮助" > "自定义集成" 中的文档内容。',
                style: MacText.small(p.textSecondary),
              ),
            ),
            TextButton(
              onPressed: widget.onShowConsole,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 28),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('控制台', style: TextStyle(fontSize: 11.5)),
            ),
            const SizedBox(width: 2),
            Tooltip(
              message: '帮助',
              child: InkWell(
                onTap: () => HelpWindow.show(context),
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.panel,
                    border: Border.all(color: p.divider),
                  ),
                  child: Text(
                    '?',
                    style: MacText.style(
                      size: 11,
                      weight: FontWeight.w700,
                      color: p.textSecondary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _EditorFieldRow extends StatelessWidget {
  final String label;
  final Widget child;
  final MacPalette palette;

  const _EditorFieldRow({
    required this.label,
    required this.child,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 32),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.divider),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 92,
            child: Text(
              label,
              style: MacText.style(
                size: 11.5,
                weight: FontWeight.w500,
                color: palette.textSecondary,
              ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _InlineDropdownRow<T> extends StatelessWidget {
  final String label;
  final T value;
  final List<(T, String)> items;
  final MacPalette palette;
  final ValueChanged<T> onChanged;

  const _InlineDropdownRow({
    required this.label,
    required this.value,
    required this.items,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: MacText.style(
                size: 11.5,
                weight: FontWeight.w500,
                color: palette.textPrimary,
              ),
            ),
          ),
          DropdownButtonHideUnderline(
            child: DropdownButton<T>(
              value: value,
              isDense: true,
              style: MacText.style(
                size: 11.5,
                color: palette.textPrimary,
              ),
              items: [
                for (final (itemValue, label) in items)
                  DropdownMenuItem<T>(
                    value: itemValue,
                    child: Text(label),
                  ),
              ],
              onChanged: (v) {
                if (v != null) onChanged(v);
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CustomIntegrationConsoleDialog extends StatefulWidget {
  const _CustomIntegrationConsoleDialog();

  @override
  State<_CustomIntegrationConsoleDialog> createState() =>
      _CustomIntegrationConsoleDialogState();
}

class _CustomIntegrationConsoleDialogState
    extends State<_CustomIntegrationConsoleDialog> {
  String _text = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final text = await CustomIntegrationLog.readTail();
    if (!mounted) return;
    setState(() {
      _text = text;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('自定义集成控制台'),
      content: SizedBox(
        width: 660,
        height: 360,
        child: _loading
            ? const Center(child: CircularProgressIndicator(strokeWidth: 2))
            : _text.isEmpty
            ? Center(
                child: Text('暂无日志', style: theme.textTheme.bodySmall),
              )
            : SingleChildScrollView(
                child: SelectableText(
                  _text,
                  style: const TextStyle(fontSize: 11, fontFamily: 'Menlo'),
                ),
              ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await CustomIntegrationLog.clear();
            await _load();
          },
          child: const Text('清空'),
        ),
        TextButton(onPressed: _load, child: const Text('刷新')),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
