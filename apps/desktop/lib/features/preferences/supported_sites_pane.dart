import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/sites/site_catalog.dart';
import '../../macos/theme/mac_theme.dart';
import '../help/help_window.dart';
import '../help/support_dialog.dart';
import '../settings/settings_provider.dart';

/// 设置 → 支持网站（对齐 Downie 4 的左右两栏站点列表 + 站点下载选项）。
class SupportedSitesPane extends ConsumerStatefulWidget {
  const SupportedSitesPane({super.key});

  @override
  ConsumerState<SupportedSitesPane> createState() => _SupportedSitesPaneState();
}

class _SupportedSitesPaneState extends ConsumerState<SupportedSitesPane> {
  final TextEditingController _search = TextEditingController();
  bool _showAllSites = false;
  String? _selectedKey;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = MacPalette.of(context);
    final async = ref.watch(siteCatalogProvider);
    return async.when(
      loading: () => const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (e, _) => Center(
        child: Text('站点列表加载失败：$e', style: theme.textTheme.bodySmall),
      ),
      data: (data) {
        SiteCatalogCache.data = data;
        final rows = data.filter(_search.text, showAdult: _showAllSites);
        SiteCatalogEntry? selected;
        if (_selectedKey != null) {
          for (final site in data.sites) {
            if (site.key == _selectedKey) {
              selected = site;
              break;
            }
          }
        }
        selected ??= rows.isNotEmpty ? rows.first : null;
        if (_selectedKey == null && selected != null) {
          _selectedKey = selected.key;
        }

        return Column(
          children: [
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 205,
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 8, 4, 6),
                          child: TextField(
                            controller: _search,
                            onChanged: (_) => setState(() {}),
                            style: const TextStyle(fontSize: 12),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '搜索',
                              prefixIcon: const Icon(Icons.search, size: 15),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 28,
                                minHeight: 20,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                        ),
                        Divider(height: 1, color: palette.divider),
                        Expanded(
                          child: rows.isEmpty
                              ? Center(
                                  child: Text(
                                    '未搜索到结果',
                                    style: MacText.small(palette.textTertiary),
                                  ),
                                )
                              : ListView.builder(
                                  padding: EdgeInsets.zero,
                                  itemCount: rows.length,
                                  itemBuilder: (context, index) {
                                    final site = rows[index];
                                    final isSelected = site.key == selected?.key;
                                    return InkWell(
                                      onTap: () => setState(
                                        () => _selectedKey = site.key,
                                      ),
                                      child: Container(
                                        height: 38,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 3,
                                        ),
                                        color: isSelected
                                            ? palette.accent.withValues(
                                                alpha: 0.15,
                                              )
                                            : Colors.transparent,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              site.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: MacText.style(
                                                size: 11.5,
                                                weight: FontWeight.w600,
                                                color: palette.textPrimary,
                                              ),
                                            ),
                                            Text(
                                              site.host,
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
                      ],
                    ),
                  ),
                  VerticalDivider(width: 1, color: palette.divider),
                  Expanded(
                    child: selected == null
                        ? Center(
                            child: Text(
                              '未选择站点',
                              style: MacText.small(palette.textTertiary),
                            ),
                          )
                        : _SiteOptionsView(
                            key: ValueKey(selected.key),
                            site: selected,
                          ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: palette.divider),
            SizedBox(
              height: 38,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 20,
                      height: 20,
                      child: Checkbox(
                        value: _showAllSites,
                        onChanged: (v) =>
                            setState(() => _showAllSites = v ?? false),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '所有网站',
                      style: MacText.style(
                        size: 11.5,
                        color: palette.textPrimary,
                      ),
                    ),
                    Expanded(
                      child: Center(
                        child: Text(
                          '共支持 ${data.total} 个网站',
                          style: MacText.style(
                            size: 11,
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => SupportDialog.show(context),
                      style: TextButton.styleFrom(
                        foregroundColor: palette.textSecondary,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        minimumSize: const Size(0, 28),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text(
                        '请求添加网站支持',
                        style: TextStyle(fontSize: 11),
                      ),
                    ),
                    const SizedBox(width: 2),
                    _RoundHelpButton(
                      palette: palette,
                      onTap: () =>
                          HelpWindow.show(context, topic: '站点覆盖'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _SiteOptionsView extends ConsumerWidget {
  final SiteCatalogEntry site;

  const _SiteOptionsView({super.key, required this.site});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    final palette = MacPalette.of(context);
    final override = settings.siteOptions[site.key];

    void update(SiteDownloadOptions Function(SiteDownloadOptions) fn) {
      notifier.updateSiteOptions(site.key, fn);
    }

    final downloadSubtitles =
        override?.downloadSubtitles ?? settings.defaultDownloadSubtitles;
    final includeGenerated =
        override?.includeGeneratedSubtitles ?? settings.includeAutoSubtitles;
    final forceReencode =
        override?.forceHlsReencode ?? settings.forceReencode;
    final useNativeHls = override?.useNativeHls ?? settings.nativeHlsEngine;
    final chunked = override?.chunkedDownloads ?? settings.chunkedDownloads;
    final maxConcurrent =
        override?.maxConcurrent ?? settings.maxConcurrent;
    final quality =
        override?.qualityPreference ?? settings.qualityPreference;

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
      children: [
        _SiteCheckRow(
          label: '下载字幕',
          value: downloadSubtitles,
          palette: palette,
          onChanged: (v) => update((o) => o.copyWith(downloadSubtitles: v)),
        ),
        _SiteCheckRow(
          label: '包括自动生成的字幕',
          value: includeGenerated,
          palette: palette,
          onChanged: (v) =>
              update((o) => o.copyWith(includeGeneratedSubtitles: v)),
        ),
        _SiteCheckRow(
          label: '强制重新编码HLS和DASH流',
          value: forceReencode,
          palette: palette,
          onChanged: (v) => update((o) => o.copyWith(forceHlsReencode: v)),
        ),
        _SiteCheckRow(
          label: '使用本地 M3U8 (HLS) 下载引擎',
          value: useNativeHls,
          palette: palette,
          onChanged: (v) => update((o) => o.copyWith(useNativeHls: v)),
        ),
        _SiteCheckRow(
          label: '启用分块下载',
          value: chunked,
          palette: palette,
          onChanged: (v) => update((o) => o.copyWith(chunkedDownloads: v)),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              child: Text(
                '最大同时下载任务数',
                style: MacText.style(
                  size: 12.5,
                  weight: FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 72,
              child: _SiteNumberField(
                key: ValueKey('site-max-concurrent-${site.key}'),
                value: maxConcurrent,
                palette: palette,
                onChanged: (v) =>
                    update((o) => o.copyWith(maxConcurrent: v)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Text(
                '画质选择',
                style: MacText.style(
                  size: 12.5,
                  weight: FontWeight.w500,
                  color: palette.textPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 176,
              child: DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  value: quality.clamp(0, 6),
                  isExpanded: true,
                  isDense: true,
                  style: MacText.body(palette.textPrimary),
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('自动选择最佳画质')),
                    DropdownMenuItem(value: 1, child: Text('每次询问我')),
                    DropdownMenuItem(value: 2, child: Text('限制到 360p')),
                    DropdownMenuItem(value: 3, child: Text('限制到 480p')),
                    DropdownMenuItem(value: 4, child: Text('限制到 720p')),
                    DropdownMenuItem(value: 5, child: Text('限制到 1080p')),
                    DropdownMenuItem(value: 6, child: Text('限制到 4K')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      update((o) => o.copyWith(qualityPreference: v));
                    }
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SiteCheckRow extends StatelessWidget {
  final String label;
  final bool value;
  final MacPalette palette;
  final ValueChanged<bool> onChanged;

  const _SiteCheckRow({
    required this.label,
    required this.value,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(5),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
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
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: MacText.style(
                  size: 12.5,
                  weight: FontWeight.w500,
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

class _SiteNumberField extends StatelessWidget {
  final int value;
  final MacPalette palette;
  final ValueChanged<int> onChanged;

  const _SiteNumberField({
    super.key,
    required this.value,
    required this.palette,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 28,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: palette.panel,
        border: Border.all(color: palette.divider),
        borderRadius: BorderRadius.circular(4),
      ),
      child: TextFormField(
        initialValue: '$value',
        textAlign: TextAlign.center,
        keyboardType: TextInputType.number,
        style: MacText.style(size: 12, color: palette.textPrimary),
        decoration: const InputDecoration(
          isCollapsed: true,
          border: InputBorder.none,
        ),
        onChanged: (text) {
          final parsed = int.tryParse(text.trim());
          if (parsed == null) return;
          onChanged(parsed.clamp(1, 10));
        },
      ),
    );
  }
}

class _RoundHelpButton extends StatelessWidget {
  final MacPalette palette;
  final VoidCallback onTap;

  const _RoundHelpButton({required this.palette, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '帮助',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: palette.panel,
            border: Border.all(color: palette.divider),
          ),
          child: Text(
            '?',
            style: MacText.style(
              size: 11,
              weight: FontWeight.w700,
              color: palette.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}
