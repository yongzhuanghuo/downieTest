import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/storage/site_registry.dart';
import '../../features/about/about_window.dart';
import '../../features/downloads/add_urls_panel.dart';
import '../../features/downloads/download_provider.dart';
import '../../features/downloads/quick_add.dart';
import '../../features/downloads/web_capture_dialog.dart';
import '../../features/downloads/site_login_dialog.dart';
import '../../features/help/help_window.dart';
import '../../features/help/support_dialog.dart';
import '../../features/history/history_window.dart';
import '../../features/license/license_actions.dart';
import '../../features/license/license_provider.dart';
import '../../features/license/purchase_launcher.dart';
import '../../features/preferences/preferences_window.dart';
import '../../core/version/version_check.dart';
import '../branding/app_brand.dart';
import '../routes/navigator_key.dart';

/// macOS 原生菜单栏（Downie 的 File/Edit/Window/Help 菜单）。
///
/// Windows 不包这层：Windows 使用标题栏菜单 + 托盘菜单。
class AppMenuBar extends ConsumerWidget {
  final Widget child;

  const AppMenuBar({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!Platform.isMacOS) return child;
    return PlatformMenuBar(
      menus: _menus(ref),
      child: child,
    );
  }

  BuildContext? get _ctx => rootNavigatorKey.currentContext;

  List<PlatformMenuItem> _menus(WidgetRef ref) {
    final isPro = ref.watch(isProProvider);
    final trial = ref.watch(trialProvider).asData?.value;
    final trialLabel = trial == null
        ? '试用/授权…'
        : trial.isActive
            ? '试用剩余 ${trialDaysRemaining(trial)} 天…'
            : '试用已结束…';

    return [
      PlatformMenu(
        label: AppBrand.name,
        menus: [
          PlatformMenuItem(
            label: '关于 ${AppBrand.name}',
            onSelected: _openAbout,
          ),
          PlatformMenuItem(
            label: '设置…',
            shortcut: const SingleActivator(
              LogicalKeyboardKey.comma,
              meta: true,
            ),
            onSelected: _openPreferences,
          ),
          if (isPro) ...[
            PlatformMenuItem(
              label: '显示许可证代码…',
              onSelected: _openRegisteredLicense,
            ),
            PlatformMenuItem(
              label: '设备管理…',
              onSelected: _openDeviceManagement,
            ),
            PlatformMenuItem(
              label: '停用用户许可证',
              onSelected: () => _deactivate(ref),
            ),
          ] else ...[
            PlatformMenuItem(
              label: '购买 ${AppBrand.name}…',
              onSelected: () => _openPurchase(ref),
            ),
            PlatformMenuItem(
              label: trialLabel,
              onSelected: _openLicense,
            ),
            PlatformMenuItem(
              label: '输入许可证代码…',
              onSelected: _openActivation,
            ),
            PlatformMenuItem(
              label: '找回许可证代码…',
              onSelected: _openRecovery,
            ),
          ],
          PlatformMenuItem(
            label: '检查更新…',
            onSelected: () => _checkUpdate(ref),
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.hide,
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.hideOtherApplications,
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.showAllApplications,
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.quit,
          ),
        ],
      ),
      PlatformMenu(
        label: '文件',
        menus: [
          PlatformMenuItem(
            label: '打开链接…',
            shortcut: const SingleActivator(
              LogicalKeyboardKey.keyO,
              meta: true,
            ),
            onSelected: () => _openUrls(ref),
          ),
          PlatformMenuItem(
            label: '从粘贴板添加',
            shortcut: const SingleActivator(
              LogicalKeyboardKey.keyV,
              meta: true,
              shift: true,
            ),
            onSelected: () => _addFromClipboard(ref),
          ),
          PlatformMenuItem(
            label: '从文件导入…',
            onSelected: () => _importFromFile(ref),
          ),
          PlatformMenuItem(
            label: '清空已完成',
            onSelected: () => ref
                .read(downloadListProvider.notifier)
                .clearFinished(),
          ),
          PlatformMenuItem(
            label: '关闭窗口',
            shortcut: const SingleActivator(
              LogicalKeyboardKey.keyW,
              meta: true,
            ),
            onSelected: () => windowManager.close(),
          ),
        ],
      ),
      PlatformMenu(
        label: '编辑',
        menus: [
          PlatformMenuItem(label: '剪切', onSelected: _cutSelection),
          PlatformMenuItem(label: '复制', onSelected: _copySelection),
          PlatformMenuItem(label: '粘贴', onSelected: _pasteSelection),
          PlatformMenuItem(label: '全选', onSelected: _selectAllText),
        ],
      ),
      PlatformMenu(
        label: '浏览器',
        menus: [
          PlatformMenuItem(
            label: '登录浏览器…',
            onSelected: _openLoginBrowser,
          ),
          PlatformMenuItem(
            label: '用户自定义视频提取…',
            onSelected: () => _openGuidedExtraction(ref),
          ),
        ],
      ),
      PlatformMenu(
        label: '窗口',
        menus: [
          PlatformMenuItem(
            label: '显示主窗口',
            onSelected: () async {
              await windowManager.show();
              await windowManager.focus();
            },
          ),
          PlatformMenuItem(
            label: '历史记录',
            shortcut: const SingleActivator(
              LogicalKeyboardKey.keyH,
              meta: true,
              shift: true,
            ),
            onSelected: () {
              final ctx = _ctx;
              if (ctx != null) HistoryWindow.show(ctx);
            },
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.minimizeWindow,
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.zoomWindow,
          ),
          const PlatformProvidedMenuItem(
            type: PlatformProvidedMenuItemType.arrangeWindowsInFront,
          ),
        ],
      ),
      PlatformMenu(
        label: '帮助',
        menus: [
          PlatformMenuItem(
            label: '${AppBrand.name} 帮助',
            onSelected: () {
              final ctx = _ctx;
              if (ctx != null) HelpWindow.show(ctx);
            },
          ),
          PlatformMenuItem(
            label: '报告问题…',
            onSelected: () {
              final ctx = _ctx;
              if (ctx != null) SupportDialog.show(ctx);
            },
          ),
        ],
      ),
    ];
  }

  EditableTextState? get _editor {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    return focusContext?.findAncestorStateOfType<EditableTextState>();
  }

  void _cutSelection() {
    _editor?.cutSelection(SelectionChangedCause.keyboard);
  }

  void _copySelection() {
    _editor?.copySelection(SelectionChangedCause.keyboard);
  }

  void _pasteSelection() {
    final editor = _editor;
    if (editor != null) {
      unawaited(editor.pasteText(SelectionChangedCause.keyboard));
    }
  }

  void _selectAllText() {
    _editor?.selectAll(SelectionChangedCause.keyboard);
  }

  void _openPreferences() {
    final ctx = _ctx;
    if (ctx != null) PreferencesWindow.show(ctx);
  }

  void _openLicense() {
    final ctx = _ctx;
    if (ctx != null) unawaited(showLicenseFlow(ctx));
  }

  void _openPurchase(WidgetRef ref) {
    final ctx = _ctx;
    if (ctx != null) unawaited(openPurchasePage(ctx, ref));
  }

  void _openActivation() {
    final ctx = _ctx;
    if (ctx != null) unawaited(showLicenseFlow(ctx, activation: true));
  }

  void _openRegisteredLicense() {
    final ctx = _ctx;
    if (ctx != null) unawaited(showRegisteredLicense(ctx));
  }

  void _openDeviceManagement() {
    final ctx = _ctx;
    if (ctx != null) unawaited(openDeviceManagement(ctx));
  }

  void _deactivate(WidgetRef ref) {
    final ctx = _ctx;
    if (ctx != null) unawaited(confirmAndDeactivateLicense(ctx, ref));
  }

  void _openRecovery() {
    final ctx = _ctx;
    if (ctx != null) unawaited(showRecoverLicenseDialog(ctx));
  }

  void _openAbout() {
    final ctx = _ctx;
    if (ctx != null) AboutWindow.show(ctx);
  }

  void _openUrls(WidgetRef ref) {
    final ctx = _ctx;
    if (ctx != null) AddUrlsPanel.show(ctx, ref: ref);
  }

  Future<void> _openLoginBrowser() async {
    final ctx = _ctx;
    if (ctx == null) return;
    final site = await showDialog<SiteConfig>(
      context: ctx,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('登录浏览器'),
        children: [
          for (final site in kLoginSites)
            SimpleDialogOption(
              onPressed: () => Navigator.of(dialogContext).pop(site),
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(site.name),
                subtitle: Text(site.domains.join(', ')),
              ),
            ),
        ],
      ),
    );
    if (site == null || !ctx.mounted) return;
    await SiteLoginDialog.show(ctx, site);
  }

  Future<void> _openGuidedExtraction(WidgetRef ref) async {
    final ctx = _ctx;
    if (ctx == null) return;
    await WebCaptureDialog.show(
      ctx,
      '',
      onAdd: (media) => enqueueCapturedMediaFromUge(ctx, ref, media),
      onQueuePage: (url) async {
        await quickAddText(ctx, ref, url);
      },
    );
  }

  Future<void> _addFromClipboard(WidgetRef ref) async {
    final ctx = _ctx;
    if (ctx == null) return;
    await quickAddFromClipboard(ctx, ref);
  }

  Future<void> _importFromFile(WidgetRef ref) async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择包含链接的文本文件',
      type: FileType.custom,
      allowedExtensions: const ['txt', 'text', 'csv', 'xml', 'md'],
    );
    final path = result?.files.firstOrNull?.path;
    if (path == null) return;
    final ctx = _ctx;
    if (ctx == null) return;
    try {
      final content = await File(path).readAsString();
      if (ctx.mounted) {
        await AddUrlsPanel.show(ctx, ref: ref, initialText: content);
      }
    } catch (e) {
      debugPrint('[菜单] 导入失败: $e');
    }
  }

  Future<void> _checkUpdate(WidgetRef ref) async {
    final ctx = _ctx;
    if (ctx == null) return;
    try {
      final found = await refreshUpdateState(ref);
      if (!ctx.mounted) return;
      if (found) {
        await showUpdateDialog(ref.read(updateInfoProvider)!);
      } else {
        await showUpToDateDialog();
      }
    } catch (e) {
      debugPrint('[更新] 菜单检查失败: $e');
      await showUpdateCheckFailedDialog();
    }
  }
}
