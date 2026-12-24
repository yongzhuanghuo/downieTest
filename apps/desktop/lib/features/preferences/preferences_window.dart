import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/engine/ytdlp_runner.dart';
import '../../core/ffmpeg/ffmpeg_runner.dart';
import '../../core/sites/custom_integration.dart';
import '../../core/sites/dci_format.dart';
import '../../core/platform/binary_locator.dart';
import '../../core/server/browser_bridge.dart';
import '../../core/server/browser_extension_installer.dart';
import '../../core/storage/settings_storage.dart';
import '../../core/storage/site_cookies.dart';
import '../../core/sites/search_engines.dart';
import '../../core/sites/site_coverage.dart';
import '../../macos/mac_window_bridge.dart';
import '../../macos/theme/mac_theme.dart';
import '../../shared/theme/design_tokens.dart';
import '../downloads/download_provider.dart';
import '../help/help_window.dart';
import '../history/history_page.dart';
import 'browser_extension_wizard.dart';
import '../license/license_actions.dart';
import '../settings/settings_provider.dart';

/// 「偏好设置」窗口：侧栏分类 + 右侧面板。
///
/// 与自定义提取、帮助一样是独立子窗口（单独 Flutter 引擎），
/// 不嵌套主窗口、也不改变主窗口尺寸。
class PreferencesWindow extends ConsumerStatefulWidget {
  /// 独立子窗口里把「授权…」交给主引擎处理，保证授权状态两边一致。
  final VoidCallback? onShowLicense;

  /// 独立子窗口里把清空任务/历史交给主引擎处理。
  final Future<void> Function()? onClearFinished;

  /// 自定义集成增删改后通知主引擎重新加载。
  final Future<void> Function()? onCustomIntegrationsChanged;

  const PreferencesWindow({
    super.key,
    this.onShowLicense,
    this.onClearFinished,
    this.onCustomIntegrationsChanged,
  });

  static Future<void> show(BuildContext context) {
    return MacWindowBridge.instance.openPreferences();
  }

  @override
  ConsumerState<PreferencesWindow> createState() => _PreferencesWindowState();
}

class _PreferencesWindowState extends ConsumerState<PreferencesWindow> {
  int _selected = 0;
  String _macSearch = '';

  static const _items = <_PrefItem>[
    _PrefItem('通用', Icons.settings_outlined, 0, Colors.blue),
    _PrefItem('外观', Icons.palette_outlined, 1, Colors.purple),
    _PrefItem('下载位置', Icons.folder_outlined, 2, Colors.orange),
    _PrefItem('历史记录', Icons.history, 3, Colors.teal),
    _PrefItem('浏览器插件', Icons.extension_outlined, 4, Colors.indigo),
    _PrefItem('后处理', Icons.tune, 5, Colors.grey),
    _PrefItem('字幕与音频', Icons.subtitles_outlined, 6, Colors.deepOrange),
    _PrefItem('代理服务器', Icons.vpn_lock_outlined, 7, Colors.green),
    _PrefItem('支持站点', Icons.public, 8, Colors.lightBlue),
    _PrefItem('搜索引擎', Icons.search, 9, Colors.blueAccent),
    _PrefItem('家长控制与隐私', Icons.lock_outline, 10, Colors.amber),
    _PrefItem('高级', Icons.build_outlined, 11, Colors.blueGrey),
    _PrefItem('自定义集成', Icons.code, 12, Colors.deepPurple),
  ];

  static const _titles = {
    0: '通用',
    1: '外观',
    2: '下载位置',
    3: '历史记录',
    4: '浏览器插件',
    5: '后处理',
    6: '字幕与音频',
    7: '代理服务器',
    8: '支持站点',
    9: '搜索引擎',
    10: '家长控制与隐私',
    11: '高级',
    12: '自定义集成',
  };

  @override
  Widget build(BuildContext context) {
    return _buildMacLayout(context);
  }

  Widget _buildMacLayout(BuildContext context) {
    final palette = MacPalette.of(context);
    final selected = _selected;
    final title = _titles[selected] ?? '设置';
    final query = _macSearch.trim().toLowerCase();
    final items = query.isEmpty
        ? _items
        : _items.where((i) => i.title.toLowerCase().contains(query)).toList();

    return Material(
      color: palette.windowBottom,
      child: Row(
        children: [
          SizedBox(
            width: 220,
            child: Column(
              children: [
                SizedBox(
                  height: 58,
                  child: Row(
                    children: [
                      const SizedBox(width: 16),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '设置',
                              style: MacText.style(
                                size: 15,
                                weight: FontWeight.w700,
                                color: palette.textPrimary,
                              ),
                            ),
                            Text(
                              title,
                              style: MacText.small(palette.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return _MacSidebarItem(
                        item: item,
                        selected: item.index == selected,
                        palette: palette,
                        onTap: () => setState(() => _selected = item.index),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed:
                          widget.onShowLicense ??
                          () => showLicenseFlow(context),
                      icon: const Icon(Icons.key_outlined, size: 14),
                      label: const Text('授权…'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Material(
              color: palette.panel,
              child: Column(
                children: [
                  SizedBox(
                    height: 50,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 14, 8),
                      child: Row(
                        children: [
                          const Spacer(),
                          SizedBox(
                            width: 190,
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
                              onChanged: (v) => setState(() => _macSearch = v),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: _buildPaneContent(context, selected),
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

  Widget _buildPaneContent(BuildContext context, int index) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);

    switch (index) {
      case 0:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('下载完成后打开文件夹'),
              value: settings.autoOpenFolder,
              onChanged: notifier.setAutoOpenFolder,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('开机自启动'),
              value: settings.autoStart,
              onChanged: notifier.setAutoStart,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('下载完成后发送系统通知'),
              value: settings.notifyOnComplete,
              onChanged: notifier.setNotifyOnComplete,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('下载完成后播放提示音'),
              subtitle: const Text('下载完成播放提示音，失败时播放错误提示音'),
              value: settings.playSounds,
              onChanged: notifier.setPlaySounds,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '并行下载数：${settings.maxConcurrent}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            Slider(
              min: 1,
              max: 10,
              divisions: 9,
              value: settings.maxConcurrent.toDouble(),
              label: '${settings.maxConcurrent}',
              onChanged: (v) => notifier.setMaxConcurrent(v.round()),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('有多种画质时', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<int>(
              initialValue: settings.qualityPreference,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('自动选择最佳画质')),
                DropdownMenuItem(value: 1, child: Text('每次询问我')),
                DropdownMenuItem(value: 2, child: Text('限制到 360p')),
                DropdownMenuItem(value: 3, child: Text('限制到 480p')),
                DropdownMenuItem(value: 4, child: Text('限制到 720p')),
                DropdownMenuItem(value: 5, child: Text('限制到 1080p')),
                DropdownMenuItem(value: 6, child: Text('限制到 4K')),
              ],
              onChanged: (value) => notifier.setQualityPreference(value ?? 0),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('同分辨率优先 MP4'),
              subtitle: const Text('即使其他格式帧率/码率略高，也优先兼容性更好的 MP4'),
              value: settings.preferMp4,
              onChanged: notifier.setPreferMp4,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('强制 MP4'),
              subtitle: const Text('宁可降低分辨率也只选 MP4；需要最高画质时请关闭'),
              value: settings.forceMp4,
              onChanged: notifier.setForceMp4,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('重复链接时询问'),
              subtitle: const Text('链接已在队列或下载过时，先确认再添加'),
              value: settings.duplicatePrompt,
              onChanged: notifier.setDuplicatePrompt,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('添加后自动开始下载'),
              subtitle: const Text('关闭后新任务停在等待中，可从菜单「队列 → 开始全部」启动'),
              value: settings.autoStartDownloads,
              onChanged: notifier.setAutoStartDownloads,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('在菜单栏 / 系统托盘显示'),
              subtitle: const Text('可从菜单栏快速显示窗口、开始/暂停全部下载'),
              value: settings.showInMenuBar,
              onChanged: notifier.setShowInMenuBar,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('全部下载完成后退出应用'),
              value: settings.quitWhenDone,
              onChanged: notifier.setQuitWhenDone,
            ),
          ],
        );
      case 1:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text('主题模式', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.lg),
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('跟随系统')),
                ButtonSegment(value: 1, label: Text('浅色')),
                ButtonSegment(value: 2, label: Text('深色')),
              ],
              selected: {settings.themeMode},
              onSelectionChanged: (values) =>
                  notifier.setThemeMode(values.first),
            ),
            const SizedBox(height: AppSpacing.xl),
            Text('队列排序', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<int>(
              initialValue: settings.queueSort,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('添加时间')),
                DropdownMenuItem(value: 1, child: Text('名称')),
                DropdownMenuItem(value: 2, child: Text('站点')),
                DropdownMenuItem(value: 3, child: Text('优先级')),
              ],
              onChanged: (value) => notifier.setQueueSort(value ?? 0),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('降序排列'),
              value: settings.queueSortDesc,
              onChanged: notifier.setQueueSortDesc,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('显示下载缩略图'),
              subtitle: const Text('关闭后用深色渐变代替封面'),
              value: settings.showThumbnails,
              onChanged: notifier.setShowThumbnails,
            ),
          ],
        );
      case 2:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.folder_outlined),
              title: const Text('下载目录'),
              subtitle: Text(settings.downloadDirLabel),
              trailing: const Icon(Icons.chevron_right, size: 16),
              onTap: () => _pickDirectory(notifier),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('按站点分文件夹'),
              subtitle: const Text('例如 YouTube/视频标题.mp4'),
              value: settings.subfolderBySite,
              onChanged: notifier.setSubfolderBySite,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('按播放列表 / 番剧分文件夹'),
              subtitle: const Text('例如 B站番剧名/第 1 集.mp4；可与按站点分文件夹叠加'),
              value: settings.subfolderByPlaylist,
              onChanged: notifier.setSubfolderByPlaylist,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('每次询问保存位置'),
              subtitle: const Text('添加下载时先选择目录；取消则不加入队列'),
              value: settings.askForDestination,
              onChanged: notifier.setAskForDestination,
            ),
            const SizedBox(height: AppSpacing.md),
            Text('文件名模板', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              initialValue: settings.filenameTemplate,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                hintText: '{title}',
                helperText: '可用占位符：{title} {extractor} {id} {date} {original}',
              ),
              onChanged: notifier.setFilenameTemplate,
            ),
          ],
        );
      case 3:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text('历史记录保留时间', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<int>(
              initialValue: settings.historyDays,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('永久保留')),
                DropdownMenuItem(value: 7, child: Text('7 天')),
                DropdownMenuItem(value: 30, child: Text('30 天')),
                DropdownMenuItem(value: 90, child: Text('90 天')),
                DropdownMenuItem(value: 365, child: Text('1 年')),
              ],
              onChanged: (value) => notifier.setHistoryDays(value ?? 0),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              '过期记录会在下次启动时自动清理，已下载的文件不会被删除。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('自动清理已删除的文件'),
              subtitle: const Text('启动时移除文件已不存在的完成记录'),
              value: settings.clearMissingHistory,
              onChanged: notifier.setClearMissingHistory,
            ),
            const SizedBox(height: AppSpacing.xxl),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('清空已结束任务'),
              subtitle: const Text('移除已完成、失败和已取消的队列记录'),
              trailing: TextButton(
                onPressed: () => _clearFinished(context),
                child: const Text('清空'),
              ),
            ),
          ],
        );
      case 4:
        return const _BrowserExtensionsPane();
      case 5:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text('新任务默认后处理', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.md),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('无')),
                  ButtonSegment(value: 1, label: Text('转换为 MP4')),
                  ButtonSegment(value: 2, label: Text('仅音频 MP3')),
                  ButtonSegment(value: 3, label: Text('自定义脚本')),
                ],
                selected: {settings.defaultPostprocessing},
                onSelectionChanged: (values) =>
                    notifier.setDefaultPostprocessing(values.first),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '下载完成后用 ffmpeg 转换。可以在下载行里随时改成其他方式；'
              '已经是目标格式时不会重复转换。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (settings.defaultPostprocessing == 3) ...[
              const SizedBox(height: AppSpacing.lg),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      settings.postprocessingScript.isEmpty
                          ? '未选择自定义后处理脚本'
                          : settings.postprocessingScript,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  TextButton.icon(
                    onPressed: () async {
                      final result = await FilePicker.platform.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const [
                          'sh',
                          'command',
                          'bat',
                          'cmd',
                          'ps1',
                        ],
                      );
                      final path = result?.files.single.path;
                      if (path != null) {
                        await notifier.setPostprocessingScript(path);
                      }
                    },
                    icon: const Icon(Icons.terminal, size: 14),
                    label: const Text('选择脚本…'),
                  ),
                ],
              ),
              Text(
                '脚本的第一个参数是下载完成的文件路径；退出码非 0 视为后处理失败。',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('转换后删除原始文件'),
              subtitle: const Text('默认保留原始下载文件，便于手动重转'),
              value: settings.deleteOriginalAfterConversion,
              onChanged: notifier.setDeleteOriginalAfterConversion,
            ),
            if (Platform.isMacOS) ...[
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('下载完成后添加到 Music / TV'),
                subtitle: const Text('使用 AppleScript 导入；首次使用需要在系统弹窗中允许'),
                value: settings.addToAppleMedia,
                onChanged: notifier.setAddToAppleMedia,
              ),
              if (settings.addToAppleMedia)
                DropdownButtonFormField<int>(
                  initialValue: settings.appleMediaKind,
                  decoration: const InputDecoration(
                    labelText: '媒体类型',
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: AppSpacing.lg,
                      vertical: AppSpacing.sm,
                    ),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 0,
                      child: Text('自动（音频→Music，视频→TV）'),
                    ),
                    DropdownMenuItem(value: 1, child: Text('Music')),
                    DropdownMenuItem(value: 2, child: Text('TV')),
                  ],
                  onChanged: (value) => notifier.setAppleMediaKind(value ?? 0),
                ),
            ],
          ],
        );
      case 6:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('下载字幕（如果可用）'),
              subtitle: const Text('新任务默认下载站点提供的字幕文件'),
              value: settings.defaultDownloadSubtitles,
              onChanged: notifier.setDefaultDownloadSubtitles,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('包含自动生成的字幕'),
              subtitle: const Text('站点用语音识别生成的字幕（yt-dlp 任务）'),
              value: settings.includeAutoSubtitles,
              onChanged: notifier.setIncludeAutoSubtitles,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('不再询问字幕语言（直接跳过）'),
              subtitle: const Text(
                '开启后遇到有字幕的视频不再弹出语言选择；'
                '在弹框里勾选「记住这个选择」会自动更新这里',
              ),
              value: settings.skipSubtitlePrompt,
              onChanged: notifier.setSkipSubtitlePrompt,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('保存缩略图为 JPEG'),
              subtitle: const Text('新任务默认保存最高清的一张缩略图'),
              value: settings.defaultDownloadCover,
              onChanged: notifier.setDefaultDownloadCover,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('保留字幕原始格式'),
              subtitle: const Text('关闭时统一转换为 .srt（Downie 默认）'),
              value: settings.keepSubtitleFormat,
              onChanged: notifier.setKeepSubtitleFormat,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '字幕语言（逗号分隔，留空表示全部）',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              initialValue: settings.subtitleLangs,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(hintText: 'zh,en'),
              onChanged: notifier.setSubtitleLangs,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text('字幕下载模式', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<int>(
              initialValue: settings.subtitleMode,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('全部匹配的语言')),
                DropdownMenuItem(value: 1, child: Text('只取第一个匹配的语言')),
              ],
              onChanged: (value) => notifier.setSubtitleMode(value ?? 0),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '纯音频下载格式（yt-dlp 任务）',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            DropdownButtonFormField<String>(
              initialValue: settings.preferredAudioFormat,
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm,
                ),
              ),
              items: const [
                DropdownMenuItem(value: 'mp3', child: Text('MP3')),
                DropdownMenuItem(value: 'm4a', child: Text('M4A')),
                DropdownMenuItem(value: 'opus', child: Text('Opus')),
              ],
              onChanged: (value) =>
                  notifier.setPreferredAudioFormat(value ?? 'mp3'),
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '首选音轨（语言/名称，逗号分隔，留空自动）',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            TextFormField(
              initialValue: settings.preferredAudioTrack,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(hintText: 'zh,en 或 English'),
              onChanged: notifier.setPreferredAudioTrack,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '这些选项只是新任务的默认值，添加链接时仍可临时勾选/取消。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      case 7:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text('代理服务器', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: AppSpacing.md),
            TextFormField(
              initialValue: settings.proxy,
              style: const TextStyle(fontSize: 13),
              decoration: const InputDecoration(
                hintText: 'http://127.0.0.1:7890 或 socks5://127.0.0.1:7891',
              ),
              onChanged: notifier.setProxy,
            ),
            const SizedBox(height: AppSpacing.lg),
            Text(
              '代理会传给 yt-dlp，用于解析和下载。留空时自动使用系统代理'
              '（与浏览器一致）；修改后对之后新发起的任务生效。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        );
      case 8:
        return const _SupportedSitesPane();
      case 9:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text('用户自定义视频提取地址栏', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '在提取窗口输入关键词而不是网址时，用这个搜索引擎打开。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            for (final engine in kSearchEngines)
              RadioListTile<int>(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(engine.name),
                value: engine.id,
                groupValue: settings.searchEngine,
                onChanged: (value) {
                  if (value != null) notifier.setSearchEngine(value);
                },
              ),
          ],
        );
      case 10:
        return ListView(
          padding: const EdgeInsets.all(AppSpacing.xl),
          children: [
            Text('本地数据', style: Theme.of(context).textTheme.bodyMedium),
            const SizedBox(height: AppSpacing.sm),
            Text(
              '解析、下载和站点 cookie 都在本机处理；应用只会在授权校验、'
              '版本检查和主动反馈时联网。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.lg),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('禁止下载成人站点'),
              subtitle: const Text('按域名列表拦截；只能识别常见站点，不是完整过滤'),
              value: settings.blockAdultSites,
              onChanged: notifier.setBlockAdultSites,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('隐藏授权码'),
              subtitle: const Text('授权窗口不显示授权码；授权码仍保存在本机'),
              value: settings.hideLicenseCode,
              onChanged: notifier.setHideLicenseCode,
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('禁用登录对话框'),
              subtitle: const Text('需要登录的链接直接失败，不弹内置浏览器；仍可从菜单手动登录'),
              value: settings.disableLoginDialogs,
              onChanged: notifier.setDisableLoginDialogs,
            ),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('清除站点登录数据'),
              subtitle: const Text('删除内置浏览器保存的所有站点 cookie'),
              trailing: TextButton(
                onPressed: () => _clearCookies(context),
                child: const Text('清除'),
              ),
            ),
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('清空下载历史'),
              subtitle: const Text('移除已完成/失败/取消的记录，不删除文件'),
              trailing: TextButton(
                onPressed: () => _clearFinished(context),
                child: const Text('清空'),
              ),
            ),
          ],
        );
      case 11:
        return const _AdvancedPane();
      case 12:
        return _CustomIntegrationsPane(
          onChanged: widget.onCustomIntegrationsChanged,
        );
      default:
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.construction_outlined,
                size: 32,
                color: Theme.of(context).colorScheme.onSurfaceVariant
                    .withValues(alpha: 0.5),
              ),
              const SizedBox(height: AppSpacing.md),
              Text('开发中', style: Theme.of(context).textTheme.bodyMedium),
            ],
          ),
        );
    }
  }

  Future<void> _clearCookies(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清除站点登录数据'),
        content: const Text('清除后需要重新登录各站点，下载历史不受影响。确定继续吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final removed = await SiteCookies.clearAllSites();
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('已清除 $removed 个站点的登录数据')));
    }
  }

  Future<void> _clearFinished(BuildContext context) async {
    final handler = widget.onClearFinished;
    if (handler != null) {
      await handler();
    } else {
      await ref.read(downloadListProvider.notifier).clearFinished();
      ref.invalidate(historyProvider);
    }
    if (mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('已清空结束的任务')));
    }
  }

  Future<void> _pickDirectory(SettingsNotifier notifier) async {
    final result = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '选择下载目录',
    );
    if (result != null) {
      await notifier.setDownloadDir(result);
      if (mounted) setState(() {});
    }
  }
}

/// 支持站点：Downie 786 个下载器/变体的状态表。
///
/// 数据由 `tools/generate_site_coverage.py` 生成，随安装包内置；
/// 这里只做搜索/筛选，不发起网络请求。
class _SupportedSitesPane extends ConsumerStatefulWidget {
  const _SupportedSitesPane();

  @override
  ConsumerState<_SupportedSitesPane> createState() =>
      _SupportedSitesPaneState();
}

class _SupportedSitesPaneState extends ConsumerState<_SupportedSitesPane> {
  final TextEditingController _search = TextEditingController();
  SiteCoverageStatus? _filter;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final async = ref.watch(siteCoverageProvider);
    return async.when(
      loading: () => const Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
      error: (e, _) =>
          Center(child: Text('站点列表加载失败：$e', style: theme.textTheme.bodySmall)),
      data: (data) {
        final query = _search.text.trim();
        final rows = data.sites
            .where((row) {
              if (_filter != null && row.status != _filter) return false;
              return row.matches(query);
            })
            .toList(growable: false);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '共 ${data.total} 个 Downie 下载器 · '
                      '原生 ${data.counts[SiteCoverageStatus.native] ?? 0}'
                      '（部分 ${data.counts[SiteCoverageStatus.nativePartial] ?? 0}）· '
                      'yt-dlp ${data.counts[SiteCoverageStatus.ytdlp] ?? 0} · '
                      '未复刻 ${data.counts[SiteCoverageStatus.generic] ?? 0}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  Text('显示 ${rows.length}', style: theme.textTheme.labelSmall),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(fontSize: 12),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: '搜索站点、域名或 yt-dlp 提取器',
                  prefixIcon: const Icon(Icons.search, size: 16),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(AppRadius.button),
                  ),
                ),
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                children: [
                  _filterChip(null, '全部', data.sites.length),
                  for (final status in SiteCoverageStatus.values)
                    _filterChip(status, status.label, data.counts[status] ?? 0),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: rows.isEmpty
                  ? Center(
                      child: Text('没有匹配的站点', style: theme.textTheme.bodySmall),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: rows.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, indent: 16, endIndent: 16),
                      itemBuilder: (context, index) =>
                          _siteRow(context, rows[index]),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: Text(
                'yt-dlp 覆盖不等于原生复刻；通用资源检测是兜底，需逐站验证。'
                '完整表格见仓库 docs/site-coverage.md。',
                style: theme.textTheme.labelSmall,
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _filterChip(SiteCoverageStatus? status, String label, int count) {
    final selected = _filter == status;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
      child: FilterChip(
        selected: selected,
        label: Text('$label $count', style: const TextStyle(fontSize: 11)),
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _filter = status),
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 2),
      ),
    );
  }

  Widget _siteRow(BuildContext context, SiteCoverageEntry row) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final color = switch (row.status) {
      SiteCoverageStatus.native => AppTokens.success,
      SiteCoverageStatus.nativePartial => AppTokens.warning,
      SiteCoverageStatus.ytdlp => AppTokens.accent,
      SiteCoverageStatus.generic =>
        dark ? AppTokens.textSecondary : AppTokens.textSecondaryLight,
      SiteCoverageStatus.drm => AppTokens.error,
    };
    final domain = row.domains.isEmpty ? row.className : row.domains.first;
    final extractorHint = row.ytdlpExtractors.isEmpty
        ? ''
        : ' · yt-dlp: ${row.ytdlpExtractors.take(2).join(', ')}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 7, 16, 7),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        row.site,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      row.priority,
                      style: TextStyle(
                        fontSize: 10,
                        color: dark
                            ? AppTokens.textTertiary
                            : AppTokens.textTertiaryLight,
                      ),
                    ),
                    if (row.verified) ...[
                      const SizedBox(width: 4),
                      const Icon(
                        Icons.verified,
                        size: 12,
                        color: AppTokens.success,
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  '$domain$extractorHint',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10,
                    color: dark
                        ? AppTokens.textTertiary
                        : AppTokens.textTertiaryLight,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              row.status.label,
              style: TextStyle(fontSize: 10, color: color),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdvancedPane extends ConsumerStatefulWidget {
  const _AdvancedPane();

  @override
  ConsumerState<_AdvancedPane> createState() => _AdvancedPaneState();
}

class _AdvancedPaneState extends ConsumerState<_AdvancedPane> {
  String? _version;
  bool _updating = false;
  bool _selfTesting = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _loadVersion();
  }

  Future<void> _loadVersion() async {
    try {
      final version = await YtDlpRunner.getVersion();
      if (mounted) setState(() => _version = version);
    } catch (e) {
      if (mounted) setState(() => _message = '读取版本失败：$e');
    }
  }

  Future<void> _update() async {
    if (_updating) return;
    setState(() {
      _updating = true;
      _message = null;
    });
    try {
      final result = await YtDlpRunner.update().timeout(
        const Duration(seconds: 60),
      );
      if (!mounted) return;
      setState(() {
        _updating = false;
        _version = result.version;
        _message = result.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _updating = false;
        _message = '检查更新失败：$e';
      });
    }
  }

  Future<void> _selfTest() async {
    if (_selfTesting) return;
    setState(() => _selfTesting = true);
    final lines = <String>[];
    Future<void> check(String name, Future<String> Function() fn) async {
      try {
        final value = await fn().timeout(const Duration(seconds: 20));
        lines.add('✅ $name：$value');
      } catch (e) {
        lines.add('❌ $name：$e');
      }
    }

    await check('yt-dlp', () async {
      final path = await BinaryLocator.getYtDlpPath();
      final v = await YtDlpRunner.getVersion();
      return '$v  ($path)';
    });
    await check('ffmpeg', () async {
      final path = await BinaryLocator.getFFmpegPath();
      final v = await FFmpegRunner.getVersion();
      return '$v  ($path)';
    });
    await check('node（抖音签名）', () async {
      final path = await BinaryLocator.getNodePath();
      final r = await Process.run(path, ['--version']);
      if (r.exitCode != 0) throw Exception('exit ${r.exitCode}');
      return '${(r.stdout as String).trim()}  ($path)';
    });
    await check('应用数据目录', () async {
      final dir = await SettingsStorage.getStorageDir();
      return dir.path;
    });
    try {
      final dir = await SettingsStorage.getStorageDir();
      final logDir = Directory('${dir.path}/logs');
      lines.add(
        logDir.existsSync()
            ? '✅ 日志目录：${logDir.path}'
            : '⚠️ 日志目录尚未创建：${logDir.path}',
      );
    } catch (e) {
      lines.add('❌ 日志目录：$e');
    }
    if (!mounted) return;
    setState(() => _selfTesting = false);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('环境自检'),
        content: SizedBox(
          width: 520,
          child: SelectableText(
            lines.join('\n'),
            style: const TextStyle(fontSize: 11, height: 1.5),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: lines.join('\n')));
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('复制并关闭'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final notifier = ref.read(settingsProvider.notifier);
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.xl),
      children: [
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.terminal, size: 18),
          title: const Text('yt-dlp 版本'),
          subtitle: Text(_version ?? '读取中…'),
          trailing: _updating
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton(onPressed: _update, child: const Text('检查更新')),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          '每个下载的连接数：${settings.connectionsPerDownload}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        Slider(
          min: 1,
          max: 16,
          divisions: 15,
          value: settings.connectionsPerDownload.toDouble(),
          label: '${settings.connectionsPerDownload}',
          onChanged: (v) => notifier.setConnectionsPerDownload(v.round()),
        ),
        Text(
          'HTTP 分块大小（仅 yt-dlp 任务）',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.sm),
        DropdownButtonFormField<int>(
          initialValue: settings.chunkSizeMb,
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.sm,
            ),
          ),
          items: const [
            DropdownMenuItem(value: 0, child: Text('不分块（默认）')),
            DropdownMenuItem(value: 1, child: Text('1 MB')),
            DropdownMenuItem(value: 5, child: Text('5 MB')),
            DropdownMenuItem(value: 10, child: Text('10 MB')),
          ],
          onChanged: (value) => notifier.setChunkSizeMb(value ?? 0),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '全局限速（kB/s，0 表示不限）',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.sm),
        TextFormField(
          initialValue: settings.throttleKbps == 0
              ? ''
              : '${settings.throttleKbps}',
          keyboardType: TextInputType.number,
          style: const TextStyle(fontSize: 13),
          decoration: const InputDecoration(
            hintText: '0',
            helperText: '传给 yt-dlp；对内置插件下载器暂不生效',
          ),
          onFieldSubmitted: (value) =>
              notifier.setThrottleKbps(int.tryParse(value.trim()) ?? 0),
          onChanged: (value) {
            final text = value.trim();
            if (text.isEmpty) {
              notifier.setThrottleKbps(0);
            } else {
              final parsed = int.tryParse(text);
              if (parsed != null) notifier.setThrottleKbps(parsed);
            }
          },
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('保存元数据 JSON'),
          subtitle: const Text('yt-dlp 任务写入 info.json；内置插件任务写入基础字段'),
          value: settings.saveMetadataJson,
          onChanged: notifier.setSaveMetadataJson,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('自动化模式'),
          subtitle: const Text('不弹登录、画质、重复确认等阻塞对话框；需要登录的下载会直接失败'),
          value: settings.automatedMode,
          onChanged: notifier.setAutomatedMode,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('失败后保留未完成文件'),
          subtitle: const Text('关闭后清理 .part/.ytdl 临时文件；已下载的完整文件不受影响'),
          value: settings.keepFailedFiles,
          onChanged: notifier.setKeepFailedFiles,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('强制重新编码 HLS/DASH'),
          subtitle: const Text('传递 --recode-video mp4；会增加处理时间'),
          value: settings.forceReencode,
          onChanged: notifier.setForceReencode,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('使用原生 HLS 下载器'),
          subtitle: const Text('传递 --hls-prefer-native；部分站点更快，但兼容性可能不同'),
          value: settings.nativeHlsEngine,
          onChanged: notifier.setNativeHlsEngine,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('启动时自动检查更新'),
          value: settings.autoCheckUpdates,
          onChanged: notifier.setAutoCheckUpdates,
        ),
        const Divider(height: 24),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.health_and_safety_outlined, size: 18),
          title: const Text('运行环境自检'),
          subtitle: const Text('检查 yt-dlp / ffmpeg / node / 数据目录 / 日志目录'),
          trailing: _selfTesting
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : TextButton(onPressed: _selfTest, child: const Text('开始')),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          '内嵌 yt-dlp 和 ffmpeg 会在首次运行时复制到应用数据目录；'
          '日志按天保存在 logs/ 下。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_message != null) ...[
          const SizedBox(height: AppSpacing.md),
          Text(_message!, style: Theme.of(context).textTheme.bodySmall),
        ],
        const Divider(height: 32),
        Text('读取浏览器登录状态', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '让 yt-dlp 直接复用本机浏览器里已登录的 cookie，适合 YouTube、'
          'Instagram、X 等站点。默认关闭。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<String>(
          initialValue: settings.cookiesFromBrowser,
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.sm,
            ),
          ),
          items: const [
            DropdownMenuItem(value: '', child: Text('不使用浏览器 cookie')),
            DropdownMenuItem(value: 'chrome', child: Text('Google Chrome')),
            DropdownMenuItem(value: 'safari', child: Text('Safari')),
            DropdownMenuItem(value: 'edge', child: Text('Microsoft Edge')),
            DropdownMenuItem(value: 'firefox', child: Text('Firefox')),
            DropdownMenuItem(value: 'brave', child: Text('Brave')),
          ],
          onChanged: (value) => notifier.setCookiesFromBrowser(value ?? ''),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '读取 Chrome/Edge 时可能需要关闭浏览器，macOS 可能弹出钥匙串授权。'
          '读取失败不会影响普通下载；也可以继续用应用内登录。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const Divider(height: 32),
        Text('浏览器书签（备用）', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '新版扩展通过 downie4:// 协议发送链接，不需要端口和 token。'
          '下面的本机接收端口用于书签脚本或旧版扩展。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.sm),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('接收本机浏览器发来的页面'),
          subtitle: Text(
            '监听 127.0.0.1:${BrowserBridge.defaultPort}，在浏览器里点书签即可加入下载',
          ),
          value: settings.browserBridgeEnabled,
          onChanged: notifier.setBrowserBridgeEnabled,
        ),
        if (settings.browserBridgeEnabled)
          if (settings.browserBridgeToken.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.md),
            Text(
              '书签 / 旧版扩展 token',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpacing.xs),
            Row(
              children: [
                Expanded(
                  child: SelectableText(
                    settings.browserBridgeToken,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
                IconButton(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(text: settings.browserBridgeToken),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(content: Text('token 已复制')),
                      );
                    }
                  },
                  tooltip: '复制 token',
                  icon: const Icon(Icons.copy, size: 14),
                  constraints: const BoxConstraints.tightFor(
                    width: 30,
                    height: 30,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest
                    .withValues(alpha: 0.4),
                borderRadius: BorderRadius.circular(AppRadius.button),
              ),
              child: SelectableText(
                BrowserBridge.bookmarklet(
                  token: settings.browserBridgeToken,
                ),
                maxLines: 4,
                style: const TextStyle(fontSize: 10),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(
                      ClipboardData(
                        text: BrowserBridge.bookmarklet(
                          token: settings.browserBridgeToken,
                        ),
                      ),
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                        const SnackBar(content: Text('书签脚本已复制')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy, size: 14),
                  label: const Text('复制书签脚本'),
                ),
                TextButton(
                  onPressed: notifier.regenerateBrowserBridgeToken,
                  child: const Text('重置 token'),
                ),
              ],
            ),
            Text(
              'token 只保存在本机，重置后旧书签/旧版扩展需要重新填写。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
      ],
    );
  }
}

final customIntegrationsProvider =
    AsyncNotifierProvider<CustomIntegrationsNotifier, List<CustomIntegration>>(
      CustomIntegrationsNotifier.new,
    );

class CustomIntegrationsNotifier
    extends AsyncNotifier<List<CustomIntegration>> {
  @override
  Future<List<CustomIntegration>> build() async {
    final store = CustomIntegrationsStore.instance;
    if (!store.isLoaded) await store.load();
    return store.items;
  }

  Future<void> _save(List<CustomIntegration> next) async {
    await CustomIntegrationsStore.instance.save(next);
    state = AsyncData(next);
  }

  Future<void> upsert(CustomIntegration item) async {
    final current = state.valueOrNull ?? const <CustomIntegration>[];
    final next = List<CustomIntegration>.of(current);
    final index = next.indexWhere((existing) => existing.id == item.id);
    if (index >= 0) {
      next[index] = item;
    } else {
      next.add(item);
    }
    await _save(next);
  }

  Future<void> remove(String id) async {
    final current = state.valueOrNull ?? const <CustomIntegration>[];
    await _save(current.where((item) => item.id != id).toList());
  }

  Future<void> setEnabled(String id, bool enabled) async {
    final current = state.valueOrNull ?? const <CustomIntegration>[];
    await _save([
      for (final item in current)
        if (item.id == id) item.copyWith(enabled: enabled) else item,
    ]);
  }

  Future<void> appendImported(List<CustomIntegration> imported) async {
    final current = state.valueOrNull ?? const <CustomIntegration>[];
    final ids = current.map((item) => item.id).toSet();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    await _save([
      ...current,
      for (var i = 0; i < imported.length; i++)
        ids.contains(imported[i].id)
            ? imported[i].copyWith(id: '${imported[i].id}-$stamp-$i')
            : imported[i],
    ]);
  }
}

/// 用户自定义集成：URL 正则 + 页面脚本，运行时在 WebView 里上报媒体地址。
class _CustomIntegrationsPane extends ConsumerWidget {
  final Future<void> Function()? onChanged;

  const _CustomIntegrationsPane({this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final secondary = dark
        ? AppTokens.textSecondary
        : AppTokens.textSecondaryLight;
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
        final notifier = ref.read(customIntegrationsProvider.notifier);
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '给未内置支持的站点写一条插件：支持页面 JavaScript 或资源检测。'
                    'JS 通过 window.downie 上报，兼容 Downie .dci 导入：',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 4),
                  SelectableText(
                    "window.downie.reportDownload({qualities:[{url}], title});\n"
                    "window.downie.reportEmbeddedDownload({url});\n"
                    "window.downie.reportDone();",
                    style: TextStyle(
                      fontSize: 10.5,
                      fontFamily: 'Menlo',
                      color: secondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilledButton(
                        onPressed: () => _edit(context, ref, null),
                        child: const Text('新建'),
                      ),
                      TextButton(
                        onPressed: () => _import(context, ref),
                        child: const Text('从剪贴板导入'),
                      ),
                      TextButton(
                        onPressed: () => _importFile(context, ref),
                        child: const Text('导入文件…'),
                      ),
                      TextButton(
                        onPressed: () => _export(context, items),
                        child: const Text('导出 JSON'),
                      ),
                      TextButton(
                        onPressed: () => _showConsole(context),
                        child: const Text('控制台'),
                      ),
                      Text(
                        '${items.length} 条',
                        style: theme.textTheme.labelSmall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Text('还没有自定义集成', style: theme.textTheme.bodySmall),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      itemCount: items.length,
                      separatorBuilder: (_, __) =>
                          const Divider(height: 1, indent: 16, endIndent: 16),
                      itemBuilder: (context, index) {
                        final item = items[index];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.only(
                            left: 16,
                            right: 6,
                          ),
                          onTap: () => _edit(context, ref, item),
                          title: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: item.enabled ? null : secondary,
                            ),
                          ),
                          subtitle: Text(
                            '${item.executionType.label} · ${item.urlRegex}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: secondary,
                              fontFamily: 'Menlo',
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Switch(
                                value: item.enabled,
                                onChanged: (value) async {
                                  await notifier.setEnabled(item.id, value);
                                  await onChanged?.call();
                                },
                              ),
                              IconButton(
                                tooltip: '删除',
                                onPressed: () =>
                                    _delete(context, notifier, item),
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 16,
                                ),
                                constraints: const BoxConstraints.tightFor(
                                  width: 28,
                                  height: 28,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
              child: Text(
                '插件只在内置浏览器里运行，用于上报媒体地址或匹配资源；导入他人插件前请确认来源。',
                style: theme.textTheme.labelSmall,
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _edit(
    BuildContext context,
    WidgetRef ref,
    CustomIntegration? initial,
  ) async {
    final result = await showDialog<CustomIntegration>(
      context: context,
      builder: (_) => _CustomIntegrationEditor(initial: initial),
    );
    if (result == null) return;
    await ref.read(customIntegrationsProvider.notifier).upsert(result);
    await onChanged?.call();
  }

  Future<void> _delete(
    BuildContext context,
    CustomIntegrationsNotifier notifier,
    CustomIntegration item,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除自定义集成'),
        content: Text('确定删除「${item.name}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await notifier.remove(item.id);
      await onChanged?.call();
    }
  }

  Future<void> _export(
    BuildContext context,
    List<CustomIntegration> items,
  ) async {
    if (items.isEmpty) return;
    final json = CustomIntegrationsStore.encodeItems(items);
    await Clipboard.setData(ClipboardData(text: json));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(SnackBar(content: Text('已复制 ${items.length} 条集成到剪贴板')));
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final data = await Clipboard.getData('text/plain');
    final raw = data?.text?.trim() ?? '';
    final imported = parseIntegrationImport(raw);
    if (imported.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('剪贴板里没有可用的插件 JSON 或 .dci')));
      }
      return;
    }
    await ref
        .read(customIntegrationsProvider.notifier)
        .appendImported(imported);
    await onChanged?.call();
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('已导入 ${imported.length} 条插件')));
    }
  }

  Future<void> _importFile(BuildContext context, WidgetRef ref) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '导入插件（.dci / .json）',
      type: FileType.custom,
      allowedExtensions: const ['dci', 'plist', 'json', 'xml'],
    );
    final path = result?.files.firstOrNull?.path;
    if (path == null) return;
    try {
      final raw = await File(path).readAsString();
      final imported = parseIntegrationImport(raw);
      if (imported.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(const SnackBar(content: Text('无法识别该插件文件')));
        }
        return;
      }
      await ref
          .read(customIntegrationsProvider.notifier)
          .appendImported(imported);
      await onChanged?.call();
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('已导入 ${imported.length} 条插件')));
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(SnackBar(content: Text('导入失败：$e')));
      }
    }
  }

  Future<void> _showConsole(BuildContext context) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => _CustomIntegrationConsoleDialog(),
    );
  }
}

class _CustomIntegrationConsoleDialog extends StatefulWidget {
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
      title: const Text('插件控制台'),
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

class _CustomIntegrationEditor extends StatefulWidget {
  final CustomIntegration? initial;

  const _CustomIntegrationEditor({this.initial});

  @override
  State<_CustomIntegrationEditor> createState() =>
      _CustomIntegrationEditorState();
}

class _CustomIntegrationEditorState extends State<_CustomIntegrationEditor> {
  static const String _jsonLdExample = r'''
const nodes = [];
document.querySelectorAll('script[type="application/ld+json"]').forEach((s) => {
  try {
    const value = JSON.parse(s.textContent || 'null');
    if (Array.isArray(value)) nodes.push(...value);
    else if (value) nodes.push(value);
  } catch (e) {}
});
const media = nodes.map((n) => n && n.contentUrl).find(Boolean);
if (media) {
  window.downie.reportDownload({url: media, title: document.title});
  window.downie.reportDone();
}
''';

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _regex;
  late final TextEditingController _ua;
  late final TextEditingController _delay;
  late final TextEditingController _js;
  late final TextEditingController _match;
  late final TextEditingController _connectionLimit;
  late bool _enabled;
  late IntegrationExecutionType _executionType;
  late ResourceDetectionScope _scope;
  late ResourceDetectionMatching _matching;

  @override
  void initState() {
    super.initState();
    final item = widget.initial;
    _name = TextEditingController(text: item?.name ?? '');
    _regex = TextEditingController(text: item?.urlRegex ?? '');
    _ua = TextEditingController(text: item?.userAgent ?? '');
    _delay = TextEditingController(
      text: (item?.postLoadDelayMs ?? 0) > 0 ? '${item!.postLoadDelayMs}' : '',
    );
    _js = TextEditingController(text: item?.js ?? '');
    _match = TextEditingController(text: item?.resourceDetectionMatch ?? '');
    _connectionLimit = TextEditingController(
      text: item?.matchedResourceConnectionLimit?.toString() ?? '',
    );
    _enabled = item?.enabled ?? true;
    _executionType = item?.executionType ?? IntegrationExecutionType.javaScript;
    _scope = item?.resourceDetectionScope ?? ResourceDetectionScope.fullURL;
    _matching =
        item?.resourceDetectionMatching ?? ResourceDetectionMatching.literal;
  }

  @override
  void dispose() {
    _name.dispose();
    _regex.dispose();
    _ua.dispose();
    _delay.dispose();
    _js.dispose();
    _match.dispose();
    _connectionLimit.dispose();
    super.dispose();
  }

  String? _validateRegex(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return '请填写 URL 正则';
    try {
      RegExp(normalizeIntegrationRegex(text));
    } catch (e) {
      return '正则无效：$e';
    }
    return null;
  }

  String? _validateMatch(String? value) {
    if (_executionType != IntegrationExecutionType.resourceDetection) {
      return null;
    }
    final text = value?.trim() ?? '';
    if (text.isEmpty) return '请填写匹配内容';
    if (_matching == ResourceDetectionMatching.regex) {
      try {
        RegExp(text);
      } catch (e) {
        return '正则无效：$e';
      }
    }
    return null;
  }

  void _save() {
    if (_formKey.currentState?.validate() != true) return;
    final js = _js.text.trim();
    final now = DateTime.now();
    final item = CustomIntegration(
      id: widget.initial?.id ?? now.microsecondsSinceEpoch.toString(),
      name: _name.text.trim(),
      urlRegex: _regex.text.trim(),
      userAgent: _ua.text.trim(),
      postLoadDelayMs: int.tryParse(_delay.text.trim()) ?? 0,
      js: js,
      enabled: _enabled,
      updatedAt: now.millisecondsSinceEpoch,
      executionType: _executionType,
      resourceDetectionScope: _scope,
      resourceDetectionMatching: _matching,
      resourceDetectionMatch: _match.text.trim(),
      matchedResourceConnectionLimit: int.tryParse(
        _connectionLimit.text.trim(),
      ),
      version: widget.initial?.version ?? '1.0.0',
      isFromOnlineRegistry: widget.initial?.isFromOnlineRegistry ?? false,
    );
    Navigator.of(context).pop(item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.initial == null ? '新建自定义集成' : '编辑自定义集成'),
      content: SizedBox(
        width: 620,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextFormField(
                  controller: _name,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: '名称',
                    hintText: '例如：vjbgm 音乐',
                  ),
                  validator: (value) =>
                      (value?.trim().isEmpty ?? true) ? '请填写名称' : null,
                ),
                const SizedBox(height: 10),
                TextFormField(
                  controller: _regex,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    labelText: 'URL 正则',
                    hintText: r'例如：^https?://(www\.)?vjbgm\.com/detail/',
                  ),
                  validator: _validateRegex,
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<IntegrationExecutionType>(
                  initialValue: _executionType,
                  decoration: const InputDecoration(labelText: '执行类型'),
                  items: [
                    for (final type in IntegrationExecutionType.values)
                      DropdownMenuItem(value: type, child: Text(type.label)),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setState(() => _executionType = value);
                    }
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _ua,
                        style: const TextStyle(fontSize: 13),
                        decoration: const InputDecoration(
                          labelText: 'User-Agent（可选）',
                          hintText: '留空使用默认 Safari/Chrome UA',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 150,
                      child: TextFormField(
                        controller: _delay,
                        style: const TextStyle(fontSize: 13),
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: '页面加载后延迟',
                          suffixText: 'ms',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_executionType == IntegrationExecutionType.javaScript) ...[
                  TextFormField(
                    controller: _js,
                    minLines: 9,
                    maxLines: 14,
                    style: const TextStyle(fontSize: 12, fontFamily: 'Menlo'),
                    validator: (value) =>
                        (value?.trim().isEmpty ?? true) ? '请填写页面脚本' : null,
                    decoration: const InputDecoration(
                      labelText: '页面脚本（JavaScript）',
                      hintText:
                          "const u = document.querySelector('meta[property=\"og:video\"]')?.content;\n"
                          "if (u) window.downie.reportDownload({url: u, title: document.title});\n"
                          "window.downie.reportDone();",
                    ),
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '可用接口：reportDownload({url|qualities, title, preview, headers, subtitles})、'
                          'reportEmbeddedDownload、reportError、log、reportDone、context。',
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          _js.text = _jsonLdExample;
                        },
                        child: const Text('插入 JSON-LD 示例'),
                      ),
                    ],
                  ),
                ] else ...[
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<ResourceDetectionScope>(
                          initialValue: _scope,
                          decoration: const InputDecoration(labelText: '匹配范围'),
                          items: [
                            for (final scope
                                in ResourceDetectionScope.values)
                              DropdownMenuItem(
                                value: scope,
                                child: Text(scope.label),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) setState(() => _scope = value);
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: DropdownButtonFormField<
                          ResourceDetectionMatching
                        >(
                          initialValue: _matching,
                          decoration: const InputDecoration(labelText: '匹配类型'),
                          items: [
                            for (final matching
                                in ResourceDetectionMatching.values)
                              DropdownMenuItem(
                                value: matching,
                                child: Text(matching.label),
                              ),
                          ],
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => _matching = value);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _match,
                          style: const TextStyle(fontSize: 13),
                          validator: _validateMatch,
                          decoration: InputDecoration(
                            labelText: '匹配内容',
                            hintText:
                                _matching == ResourceDetectionMatching.literal
                                ? '例如：playlist.m3u8'
                                : r'例如：^playlist\.m3u8($|\?)',
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 150,
                        child: TextFormField(
                          controller: _connectionLimit,
                          style: const TextStyle(fontSize: 13),
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: '连接数限制',
                            hintText: '可选',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '资源检测会加载页面并匹配页面加载到的资源（HLS / DASH / 直链视频），'
                    '命中第一个资源后交给下载队列。',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
                const SizedBox(height: 4),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用'),
                  value: _enabled,
                  onChanged: (value) => setState(() => _enabled = value),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}

class _BrowserExtensionsPane extends StatelessWidget {
  const _BrowserExtensionsPane();

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(38, 26, 18, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  '点击浏览器的图标安装扩展：',
                  style: MacText.style(
                    size: 13,
                    weight: FontWeight.w600,
                    color: p.textPrimary,
                  ),
                ),
              ),
              IconButton(
                tooltip: '浏览器插件帮助',
                onPressed: () =>
                    HelpWindow.show(context, topic: '浏览器插件'),
                icon: Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: p.dark
                        ? const Color(0xFF3A3A3D)
                        : const Color(0xFFD8D8DC),
                  ),
                  child: Icon(
                    Icons.question_mark_rounded,
                    size: 13,
                    color: p.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 26),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _BrowserInstallColumn(
                        icon: const _ChromeLogo(),
                        title: 'Chrome',
                        subtitle: 'Chromium / Opera\n其他 Chromium 浏览器',
                        onTap: () => showBrowserExtensionWizard(
                          context,
                          BrowserExtensionPlatform.chrome,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _BrowserInstallColumn(
                        icon: const _EdgeLogo(),
                        title: 'Edge',
                        subtitle: 'Microsoft Edge',
                        onTap: () => showBrowserExtensionWizard(
                          context,
                          BrowserExtensionPlatform.edge,
                        ),
                      ),
                    ),
                    Expanded(
                      child: _BrowserInstallColumn(
                        icon: const _FirefoxLogo(),
                        title: 'Firefox',
                        onTap: () => showBrowserExtensionWizard(
                          context,
                          BrowserExtensionPlatform.firefox,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 26),
                Text(
                  '点击图标后会从服务器下载对应扩展，并打开浏览器扩展页引导安装。',
                  textAlign: TextAlign.center,
                  style: MacText.small(p.textSecondary),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _BrowserInstallColumn extends StatefulWidget {
  final Widget icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  const _BrowserInstallColumn({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  @override
  State<_BrowserInstallColumn> createState() => _BrowserInstallColumnState();
}

class _BrowserInstallColumnState extends State<_BrowserInstallColumn> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            color: _hover ? p.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              widget.icon,
              const SizedBox(height: 9),
              Text(
                widget.title,
                style: MacText.style(
                  size: 13,
                  weight: FontWeight.w600,
                  color: p.textSecondary,
                ),
              ),
              if (widget.subtitle != null) ...[
                const SizedBox(height: 3),
                Text(
                  widget.subtitle!,
                  textAlign: TextAlign.center,
                  style: MacText.style(
                    size: 11.5,
                    weight: FontWeight.w500,
                    color: p.textSecondary,
                    height: 1.25,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _FirefoxLogo extends StatelessWidget {
  const _FirefoxLogo();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/browser_icons/firefox.png',
      width: 52,
      height: 52,
      filterQuality: FilterQuality.high,
    );
  }
}

class _EdgeLogo extends StatelessWidget {
  const _EdgeLogo();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/browser_icons/edge.png',
      width: 52,
      height: 52,
      filterQuality: FilterQuality.high,
    );
  }
}

class _ChromeLogo extends StatelessWidget {
  const _ChromeLogo();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/browser_icons/chrome.png',
      width: 52,
      height: 52,
      filterQuality: FilterQuality.high,
    );
  }
}

class _PrefItem {
  final String title;
  final IconData icon;
  final int index;
  final Color color;

  const _PrefItem(this.title, this.icon, this.index, this.color);
}

class _MacSidebarItem extends StatelessWidget {
  final _PrefItem item;
  final bool selected;
  final MacPalette palette;
  final VoidCallback onTap;

  const _MacSidebarItem({
    required this.item,
    required this.selected,
    required this.palette,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 7),
            decoration: BoxDecoration(
              color: selected ? palette.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(7),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.lerp(item.color, Colors.white, 0.22)!,
                        item.color,
                      ],
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Icon(item.icon, size: 17, color: Colors.white),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MacText.style(
                      size: 13,
                      weight: FontWeight.w600,
                      color: selected ? Colors.white : palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
