import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../macos/theme/mac_theme.dart';
import '../settings/settings_provider.dart';

/// 设置 → 字幕、音频与封面。
///
/// 与下载卡片上的「字幕 / 封面」开关和「后处理 → 仅音频」保持一致：
/// 这里配置新任务默认值、字幕自动选择规则、音轨偏好和音频格式。
class SubtitlesAudioPane extends ConsumerWidget {
  const SubtitlesAudioPane({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final palette = MacPalette.of(context);
    final subtitleLabels = _splitLabels(settings.subtitleLangs);
    final audioLabels = _splitLabels(settings.preferredAudioTrack);

    return ListView(
      key: const ValueKey('subtitles-audio-scroll'),
      padding: const EdgeInsets.fromLTRB(34, 22, 24, 28),
      children: [
        _SectionTitle('字幕', palette: palette),
        const SizedBox(height: 8),
        _CheckRow(
          label: '下载字幕',
          value: settings.defaultDownloadSubtitles,
          onChanged: notifier.setDefaultDownloadSubtitles,
          palette: palette,
        ),
        Padding(
          padding: const EdgeInsets.only(left: 24),
          child: Column(
            children: [
              _CheckRow(
                label: '保持原格式',
                value: settings.keepSubtitleFormat,
                onChanged: notifier.setKeepSubtitleFormat,
                palette: palette,
                dense: true,
              ),
              _CheckRow(
                label: '包括自动生成的字幕',
                value: settings.includeAutoSubtitles,
                onChanged: notifier.setIncludeAutoSubtitles,
                palette: palette,
                dense: true,
              ),
              _CheckRow(
                label: '不再询问字幕语言（直接跳过）',
                value: settings.skipSubtitlePrompt,
                onChanged: notifier.setSkipSubtitlePrompt,
                palette: palette,
                dense: true,
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 24, top: 2, bottom: 4),
          child: Text(
            '关闭时统一转换为 SRT；新任务默认值也可在下载卡片上的「字幕」开关临时修改。',
            style: MacText.small(palette.textSecondary).copyWith(height: 1.35),
          ),
        ),
        const SizedBox(height: 16),
        _TwoColumnRow(
          palette: palette,
          title: '字幕下载模式',
          description: '单个模式将下载单个对应字幕文件；多个模式将下载所有对应字幕文件。',
          trailing: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _RadioRow(
                label: '单个模式',
                selected: settings.subtitleMode == 1,
                onTap: () => notifier.setSubtitleMode(1),
                palette: palette,
              ),
              _RadioRow(
                label: '多个模式',
                selected: settings.subtitleMode == 0,
                onTap: () => notifier.setSubtitleMode(0),
                palette: palette,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        _TwoColumnRow(
          palette: palette,
          title: '自动选择字幕标记为:',
          description: '将自动选择与列表中的第一个标签匹配的字幕。该匹配不区分大小写。',
          trailing: SizedBox(
            width: 240,
            child: _LabelListEditor(
              key: const ValueKey('subtitle-label-list'),
              values: subtitleLabels,
              palette: palette,
              hintText: '例如 zh-Hans、中文',
              onChanged: (values) =>
                  notifier.setSubtitleLangs(values.join(',')),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _SectionTitle('音频', palette: palette),
        const SizedBox(height: 8),
        _TwoColumnRow(
          palette: palette,
          title: '自动选择音频标记为：',
          description: '将自动选择与列表中的第一个标签匹配的音轨。该匹配不区分大小写。',
          trailing: SizedBox(
            width: 240,
            child: _LabelListEditor(
              key: const ValueKey('audio-label-list'),
              values: audioLabels,
              palette: palette,
              hintText: '例如 zh、en 或 English',
              onChanged: (values) =>
                  notifier.setPreferredAudioTrack(values.join(',')),
            ),
          ),
        ),
        const SizedBox(height: 12),
        _TwoColumnRow(
          palette: palette,
          title: '纯音频下载格式',
          description: '使用「仅音频」后处理时转换的目标格式；下载卡片上的后处理选项可随时切换。',
          trailing: SizedBox(
            width: 170,
            child: _MacDropdown<String>(
              value: settings.preferredAudioFormat,
              palette: palette,
              items: const [('mp3', 'MP3'), ('m4a', 'M4A'), ('opus', 'Opus')],
              onChanged: (value) =>
                  notifier.setPreferredAudioFormat(value ?? 'mp3'),
            ),
          ),
        ),
        const SizedBox(height: 22),
        _SectionTitle('封面', palette: palette),
        const SizedBox(height: 8),
        _CheckRow(
          label: '下载封面',
          value: settings.defaultDownloadCover,
          onChanged: notifier.setDefaultDownloadCover,
          palette: palette,
        ),
        Padding(
          padding: const EdgeInsets.only(left: 24, top: 2),
          child: Text(
            '新任务默认保存最高清的一张封面（JPEG）；可在下载卡片上的「封面」开关单独调整。',
            style: MacText.small(palette.textSecondary).copyWith(height: 1.35),
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '以上都是新任务的默认值；下载卡片上的「字幕」「封面」开关和「后处理」菜单始终优先。',
          style: MacText.small(palette.textSecondary),
        ),
      ],
    );
  }

  static List<String> _splitLabels(String raw) => raw
      .split(',')
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList(growable: false);
}

class _SectionTitle extends StatelessWidget {
  final String text;
  final MacPalette palette;

  const _SectionTitle(this.text, {required this.palette});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: MacText.style(
        size: 13.5,
        weight: FontWeight.w700,
        color: palette.textPrimary,
      ),
    );
  }
}

class _CheckRow extends StatelessWidget {
  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;
  final MacPalette palette;
  final bool dense;

  const _CheckRow({
    required this.label,
    required this.value,
    required this.onChanged,
    required this.palette,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: dense ? 4 : 5),
        child: Row(
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                style: MacText.style(
                  size: dense ? 12.5 : 13,
                  weight: dense ? FontWeight.w500 : FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TwoColumnRow extends StatelessWidget {
  final MacPalette palette;
  final String title;
  final String description;
  final Widget trailing;

  const _TwoColumnRow({
    required this.palette,
    required this.title,
    required this.description,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: MacText.style(
                  size: 13,
                  weight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                description,
                style: MacText.small(palette.textSecondary)
                    .copyWith(height: 1.35),
              ),
            ],
          ),
        ),
        const SizedBox(width: 18),
        trailing,
      ],
    );
  }
}

class _RadioRow extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final MacPalette palette;

  const _RadioRow({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? palette.accent : palette.textTertiary,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: MacText.style(
                size: 12.5,
                weight: selected ? FontWeight.w600 : FontWeight.w400,
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MacDropdown<T> extends StatelessWidget {
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T?> onChanged;
  final MacPalette palette;

  const _MacDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: items.any((e) => e.$1 == value) ? value : items.first.$1,
        isExpanded: true,
        isDense: true,
        style: MacText.body(palette.textPrimary),
        items: [
          for (final item in items)
            DropdownMenuItem<T>(value: item.$1, child: Text(item.$2)),
        ],
        onChanged: onChanged,
      ),
    );
  }
}

/// Downie 风格的标签列表：表格行 + 下方 +/− 按钮。
class _LabelListEditor extends StatefulWidget {
  final List<String> values;
  final MacPalette palette;
  final String hintText;
  final ValueChanged<List<String>> onChanged;

  const _LabelListEditor({
    super.key,
    required this.values,
    required this.palette,
    required this.hintText,
    required this.onChanged,
  });

  @override
  State<_LabelListEditor> createState() => _LabelListEditorState();
}

class _LabelListEditorState extends State<_LabelListEditor> {
  final List<TextEditingController> _controllers = [];
  final List<FocusNode> _focusNodes = [];
  int? _selected;

  @override
  void initState() {
    super.initState();
    _syncFromValues(widget.values);
  }

  @override
  void didUpdateWidget(covariant _LabelListEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = _normalized();
    final next = _normalize(widget.values);
    if (!_sameList(current, next)) {
      _syncFromValues(next);
    }
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  void _syncFromValues(List<String> values) {
    for (final c in _controllers) {
      c.dispose();
    }
    for (final f in _focusNodes) {
      f.dispose();
    }
    _controllers.clear();
    _focusNodes.clear();
    for (final value in values) {
      _controllers.add(TextEditingController(text: value));
      _focusNodes.add(FocusNode());
    }
    if (_selected != null && _selected! >= _controllers.length) {
      _selected = _controllers.isEmpty ? null : _controllers.length - 1;
    }
  }

  List<String> _normalized() => _normalize(_controllers.map((c) => c.text));

  static List<String> _normalize(Iterable<String> raw) {
    final out = <String>[];
    final seen = <String>{};
    for (final value in raw) {
      final text = value.trim();
      if (text.isEmpty) continue;
      final key = text.toLowerCase();
      if (!seen.add(key)) continue;
      out.add(text);
    }
    return out;
  }

  bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _emit() {
    widget.onChanged(_normalized());
    setState(() {});
  }

  void _add() {
    setState(() {
      _controllers.add(TextEditingController());
      _focusNodes.add(FocusNode());
      _selected = _controllers.length - 1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _selected != null && _selected! < _focusNodes.length) {
        _focusNodes[_selected!].requestFocus();
      }
    });
  }

  void _remove() {
    if (_controllers.isEmpty) return;
    final index = _selected ?? _controllers.length - 1;
    setState(() {
      final controller = _controllers.removeAt(index);
      final node = _focusNodes.removeAt(index);
      controller.dispose();
      node.dispose();
      _selected = _controllers.isEmpty
          ? null
          : index.clamp(0, _controllers.length - 1);
    });
    widget.onChanged(_normalized());
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 76, maxHeight: 118),
          decoration: BoxDecoration(
            color: p.panel,
            border: Border.all(color: p.divider),
            borderRadius: BorderRadius.circular(4),
          ),
          child: _controllers.isEmpty
              ? SizedBox(
                  height: 76,
                  child: Center(
                    child: Text('暂无标签', style: MacText.small(p.textTertiary)),
                  ),
                )
              : ListView.separated(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  itemCount: _controllers.length,
                  separatorBuilder: (_, __) =>
                      Divider(height: 1, color: p.divider),
                  itemBuilder: (context, index) {
                    final selected = _selected == index;
                    return InkWell(
                      onTap: () => setState(() => _selected = index),
                      child: Container(
                        height: 28,
                        color: selected
                            ? p.accent.withValues(alpha: 0.14)
                            : Colors.transparent,
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        alignment: Alignment.centerLeft,
                        child: TextField(
                          controller: _controllers[index],
                          focusNode: _focusNodes[index],
                          style: MacText.style(size: 12, color: p.textPrimary),
                          decoration: InputDecoration(
                            isCollapsed: true,
                            border: InputBorder.none,
                            hintText: widget.hintText,
                          ),
                          onTap: () => setState(() => _selected = index),
                          onChanged: (_) {
                            _selected = index;
                            _emit();
                          },
                        ),
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            _SmallSquareButton(
              icon: Icons.add,
              tooltip: '添加',
              onTap: _add,
              palette: p,
            ),
            const SizedBox(width: 2),
            _SmallSquareButton(
              icon: Icons.remove,
              tooltip: '移除',
              onTap: _controllers.isEmpty ? null : _remove,
              palette: p,
            ),
          ],
        ),
      ],
    );
  }
}

class _SmallSquareButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final MacPalette palette;

  const _SmallSquareButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(3),
        child: Container(
          width: 22,
          height: 20,
          decoration: BoxDecoration(
            border: Border.all(color: palette.divider),
            borderRadius: BorderRadius.circular(3),
          ),
          child: Icon(
            icon,
            size: 13,
            color: onTap == null
                ? palette.textTertiary.withValues(alpha: 0.5)
                : palette.textPrimary,
          ),
        ),
      ),
    );
  }
}
