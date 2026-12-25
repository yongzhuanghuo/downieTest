import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/engine/ytdlp_runner.dart';
import '../../core/ffmpeg/ffmpeg_runner.dart';
import '../../core/platform/binary_locator.dart';
import '../../core/server/browser_bridge.dart';
import '../../core/server/browser_extension_installer.dart';
import '../../core/storage/settings_storage.dart';
import '../../core/storage/site_cookies.dart';
import '../../core/sites/search_engines.dart';
import '../../macos/mac_window_bridge.dart';
import '../../macos/theme/mac_theme.dart';
import '../../shared/theme/design_tokens.dart';
import '../downloads/download_provider.dart';
import '../help/help_window.dart';
import '../history/history_page.dart';
import 'browser_extension_wizard.dart';
import 'custom_integrations_pane.dart';
import 'proxy_pane.dart';
import 'search_engines_pane.dart';
import 'subtitles_audio_pane.dart';
import 'supported_sites_pane.dart';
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
    _PrefItem('界面', Icons.palette_outlined, 1, Colors.purple),
    _PrefItem('下载目录', Icons.folder_outlined, 2, Colors.orange),
    _PrefItem('历史记录', Icons.history, 3, Colors.teal),
    _PrefItem('浏览器插件', Icons.extension_outlined, 4, Colors.indigo),
    _PrefItem('后期处理', Icons.tune, 5, Colors.grey),
    _PrefItem('字幕、音频与封面', Icons.subtitles_outlined, 6, Colors.deepOrange),
    _PrefItem('代理服务器', Icons.vpn_lock_outlined, 7, Colors.green),
    _PrefItem('支持网站', Icons.public, 8, Colors.lightBlue),
    _PrefItem('自定义集成', Icons.code, 12, Colors.deepPurple),
    _PrefItem('搜索引擎', Icons.search, 9, Colors.blueAccent),
    _PrefItem('家长控制与隐私', Icons.lock_outline, 10, Colors.amber),
    _PrefItem('高级', Icons.build_outlined, 11, Colors.blueGrey),
  ];

  static const _titles = {
    0: '通用',
    1: '界面',
    2: '下载目录',
    3: '历史记录',
    4: '浏览器插件',
    5: '后期处理',
    6: '字幕、音频与封面',
    7: '代理服务器',
    8: '支持网站',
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
                  ButtonSegment(value: 2, label: Text('仅音频')),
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
        return const SubtitlesAudioPane();
      case 7:
        return const ProxySettingsPane();
      case 8:
        return const SupportedSitesPane();
      case 9:
        return const SearchEnginesPane();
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
        return CustomIntegrationsPane(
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
        const Divider(height: 32),
        Text(
          '用户自定义提取地址栏搜索引擎',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          '在提取窗口地址栏输入关键词（不是网址）时，用这个搜索引擎打开。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<int>(
          initialValue: settings.searchEngine,
          decoration: const InputDecoration(
            contentPadding: EdgeInsets.symmetric(
              horizontal: AppSpacing.lg,
              vertical: AppSpacing.sm,
            ),
          ),
          items: [
            for (final engine in kSearchEngines)
              DropdownMenuItem(
                value: engine.id,
                child: Text(engine.name),
              ),
          ],
          onChanged: (value) => notifier.setSearchEngine(value ?? 1),
        ),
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
                        icon: const _ChromiumLogo(),
                        title: 'Chromium 内核浏览器',
                        subtitle: 'Chrome / Edge / Brave\n'
                            'Opera / Vivaldi / Chromium / Arc',
                        onTap: () => showBrowserExtensionWizard(
                          context,
                          BrowserExtensionPlatform.chromium,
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

class _ChromiumLogo extends StatelessWidget {
  const _ChromiumLogo();

  @override
  Widget build(BuildContext context) {
    return Image.asset(
      'assets/browser_icons/chromium.png',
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
