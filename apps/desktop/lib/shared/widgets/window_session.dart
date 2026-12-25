import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/platform/automation_queue.dart';
import '../../core/platform/file_reveal.dart';
import '../../core/platform/automation_request.dart';
import '../../core/platform/license_automation.dart';
import '../../core/platform/single_instance.dart';
import '../../core/platform/tray_service.dart';
import '../../core/server/browser_bridge.dart';
import '../../core/sites/custom_integration.dart';
import '../../core/sites/format_selector.dart';
import '../../core/storage/downloads_dao.dart';
import '../../core/storage/settings_storage.dart';
import '../../core/version/version_check.dart';
import '../../features/about/about_window.dart';
import '../../features/downloads/add_urls_panel.dart';
import '../../features/downloads/download_provider.dart';
import '../../features/downloads/queue_search_panel.dart';
import '../../features/downloads/quick_add.dart';
import '../../features/downloads/web_capture_dialog.dart';
import '../../data/models/download_task.dart';
import '../../features/history/history_entry.dart';
import '../../features/history/history_page.dart';
import '../../features/history/history_window.dart';
import '../../features/preferences/custom_integrations_pane.dart';
import '../../features/help/help_content.dart';
import '../../features/help/support_dialog.dart';
import '../../features/help/support_report.dart';
import '../../features/home/home_provider.dart';
import '../../features/license/license_actions.dart';
import '../../features/license/license_provider.dart';
import '../../features/preferences/preferences_window.dart';
import '../../features/settings/settings_provider.dart';
import '../../macos/mac_window_bridge.dart';
import '../../macos/widgets/mac_task_options_dialog.dart';
import '../routes/navigator_key.dart';

/// 主窗口外壳的共用行为：托盘、外部链接、浏览器接收、授权检查和快捷键。
///
/// 只管与外观无关的部分。Windows 和 macOS 外壳各自实现布局，都混入这里。
mixin WindowSession<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  static const _linkChannel = MethodChannel('downie4/links');

  StreamSubscription<List<String>>? _instanceSub;
  Timer? _licenseCheckTimer;
  Future<void> _prefsSaveQueue = Future<void>.value();

  void initWindowSession() {
    if (Platform.isMacOS || Platform.isWindows) {
      MacWindowBridge.instance.registerHandler('help.support', (_) async {
        final ctx = rootNavigatorKey.currentContext;
        if (ctx != null) unawaited(SupportDialog.show(ctx));
        return null;
      });
      // 独立联系支持子窗口：读取账户邮箱/诊断信息在主引擎执行。
      MacWindowBridge.instance.registerHandler('support.init', (_) async {
        return {'email': LicenseStorage.instance.current?.email ?? ''};
      });
      MacWindowBridge.instance.registerHandler('support.diagnostics', (
        payload,
      ) async {
        final raw = payload is Map ? payload['taskId']?.toString() : null;
        final taskId = raw?.trim() ?? '';
        return collectSupportDiagnostics(
          taskId: taskId.isEmpty ? null : taskId,
        );
      });
      MacWindowBridge.instance.registerHandler('support.help', (_) async {
        unawaited(MacWindowBridge.instance.openHelp());
        return null;
      });
      MacWindowBridge.instance.registerHandler('uge.help', (_) async {
        unawaited(MacWindowBridge.instance.openHelp(topic: kUgeHelpTopicId));
        return null;
      });
      // 独立偏好设置子窗口：读取/保存设置与主引擎专属操作都转发到这里。
      MacWindowBridge.instance.registerHandler('prefs.init', (_) async {
        return SettingsStorage.instance.current.toMap();
      });
      MacWindowBridge.instance.registerHandler('prefs.save', (payload) async {
        if (payload is! Map) return null;
        final next = AppSettings.fromMap(Map<String, dynamic>.from(payload));
        final done = Completer<void>();
        _prefsSaveQueue = _prefsSaveQueue
            .then((_) async {
              try {
                await SettingsStorage.instance.save(next);
                if (mounted) {
                  ref.read(settingsProvider.notifier).applyExternal(next);
                }
              } catch (e) {
                debugPrint('[偏好设置] 保存设置失败: $e');
              }
            })
            .whenComplete(done.complete);
        await done.future;
        return null;
      });
      MacWindowBridge.instance.registerHandler('prefs.clearFinished', (
        _,
      ) async {
        if (!mounted) return null;
        await ref.read(downloadListProvider.notifier).clearFinished();
        ref.invalidate(historyProvider);
        return null;
      });
      MacWindowBridge.instance.registerHandler('prefs.customChanged', (
        _,
      ) async {
        if (!mounted) return null;
        await CustomIntegrationsStore.instance.load();
        ref.invalidate(customIntegrationsProvider);
        return null;
      });
      MacWindowBridge.instance.registerHandler('prefs.license', (_) async {
        final ctx = rootNavigatorKey.currentContext;
        if (ctx != null) {
          await showMainWindow();
          unawaited(showLicenseFlow(ctx));
        }
        return null;
      });
      // 独立历史记录子窗口：查库与系统操作在主引擎执行，子窗口只展示。
      MacWindowBridge.instance.registerHandler('history.init', (_) async {
        return _historySnapshot();
      });
      MacWindowBridge.instance.registerHandler('history.refresh', (_) async {
        return _historySnapshot();
      });
      MacWindowBridge.instance.registerHandler('history.delete', (
        payload,
      ) async {
        final id = payload is Map ? (payload['id']?.toString() ?? '') : '';
        if (id.isNotEmpty) {
          await ref.read(historyProvider.notifier).delete(id);
        }
        return _historySnapshot();
      });
      MacWindowBridge.instance.registerHandler('history.clear', (_) async {
        await ref.read(historyProvider.notifier).clearAll();
        return _historySnapshot();
      });
      MacWindowBridge.instance.registerHandler('history.reveal', (
        payload,
      ) async {
        final path = payload is Map ? (payload['path']?.toString() ?? '') : '';
        if (path.trim().isEmpty || !File(path).existsSync()) {
          return <String, dynamic>{'ok': false, 'notFound': true, 'path': path};
        }
        try {
          await revealInFileManager(path);
          return <String, dynamic>{'ok': true};
        } catch (e) {
          return <String, dynamic>{'ok': false, 'message': '$e'};
        }
      });
      MacWindowBridge.instance.registerHandler('history.openUrl', (
        payload,
      ) async {
        final raw = payload is Map ? (payload['url']?.toString() ?? '') : '';
        final url = raw.trim();
        final uri = Uri.tryParse(url);
        if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
          return <String, dynamic>{
            'ok': false,
            'message': url.isEmpty ? '没有可打开的链接' : '链接地址无效',
          };
        }
        try {
          final opened = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
          if (!opened) {
            return <String, dynamic>{'ok': false, 'message': '无法打开浏览器'};
          }
          return <String, dynamic>{'ok': true};
        } catch (e) {
          return <String, dynamic>{'ok': false, 'message': '无法打开浏览器：$e'};
        }
      });
    }
    if (Platform.isMacOS) {
      _linkChannel.setMethodCallHandler(_onLinkCall);
      unawaited(_linkChannel.invokeMethod<void>('ready').catchError((_) {}));
      _registerMenuBarHandlers();
    }
    if (Platform.isWindows) {
      _instanceSub = SingleInstance.incoming.listen(_handleIncomingArgs);
      for (final args in SingleInstance.takePendingIncoming()) {
        _handleIncomingArgs(args);
      }
    }
    unawaited(_initTrial());
    unawaited(ref.read(licenseNotifierProvider.notifier).verifyCurrentDevice());
    // 长驻应用也要感知服务端吊销/过期，否则退款或撤销后一直保持 PRO。
    _licenseCheckTimer = Timer.periodic(
      const Duration(hours: 6),
      (_) => unawaited(
        ref.read(licenseNotifierProvider.notifier).verifyCurrentDevice(),
      ),
    );
    unawaited(_syncBrowserBridge());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        TrayService.instance.configure(
          show: showMainWindow,
          startAll: () => ref.read(downloadListProvider.notifier).startAll(),
          pauseAll: () => ref.read(downloadListProvider.notifier).pauseAll(),
          history: () {
            if (mounted) HistoryWindow.show(context);
          },
          settings: () {
            if (mounted) PreferencesWindow.show(context);
          },
          quit: () => windowManager.close(),
          enabled: ref.read(settingsProvider).showInMenuBar,
        ),
      );
      for (final licenseRequest in AutomationQueue.drainLicenses()) {
        unawaited(_handleLicenseAutomation(licenseRequest));
      }
      for (final request in AutomationQueue.drain()) {
        unawaited(_handleAutomation(request));
      }
    });
    unawaited(() async {
      await Future<void>.delayed(const Duration(seconds: 3));
      if (!mounted) return;
      if (!ref.read(settingsProvider).autoCheckUpdates) return;
      try {
        if (await refreshUpdateState(ref) && mounted) {
          await showUpdateDialog(ref.read(updateInfoProvider)!);
        }
      } catch (e) {
        debugPrint('[更新] 版本检查失败（静默）: $e');
      }
    }());
  }

  void _registerMenuBarHandlers() {
    final bridge = MacWindowBridge.instance;
    bridge.registerHandler('menubar.snapshot', (_) async => _menuBarSnapshot());
    bridge.registerHandler('menubar.show', (_) async {
      await showMainWindow();
      return null;
    });
    bridge.registerHandler('menubar.add', (_) async {
      if (!mounted) return null;
      final ctx = rootNavigatorKey.currentContext ?? context;
      final data = await Clipboard.getData('text/plain');
      final text = data?.text?.trim() ?? '';
      debugPrint('[菜单栏] 添加链接: ${text.length} 字符');
      if (text.isEmpty) {
        // 没有可解析的链接时才需要主窗口里的“添加链接”面板。
        unawaited(MacWindowBridge.instance.closeMenuBarPopover());
        unawaited(showMainWindow());
        unawaited(AddUrlsPanel.show(ctx, ref: ref));
      } else {
        // 在浮层里直接入队并开始解析；解析失败或需要弹窗（自定义提取、
        // 字幕语言选择等）时关闭浮层，把对话框交给主窗口（对齐 Downie）。
        void bringMainForDialog() {
          unawaited(MacWindowBridge.instance.closeMenuBarPopover());
          unawaited(showMainWindow());
        }

        unawaited(
          quickAddText(
            ctx,
            ref,
            text,
            onParseFailed: bringMainForDialog,
            onPrompt: bringMainForDialog,
          ),
        );
      }
      return null;
    });
    bridge.registerHandler('menubar.history', (_) async {
      unawaited(showMainWindow());
      if (!mounted) return null;
      final ctx = rootNavigatorKey.currentContext ?? context;
      unawaited(HistoryWindow.show(ctx));
      return null;
    });
    bridge.registerHandler('menubar.help', (_) async {
      unawaited(MacWindowBridge.instance.openHelp());
      return null;
    });
    bridge.registerHandler('menubar.support', (_) async {
      final ctx = rootNavigatorKey.currentContext ?? context;
      unawaited(SupportDialog.show(ctx));
      return null;
    });
    bridge.registerHandler('menubar.uge', (_) async {
      unawaited(showMainWindow());
      if (!mounted) return null;
      final ctx = rootNavigatorKey.currentContext ?? context;
      unawaited(
        WebCaptureDialog.show(
          ctx,
          '',
          onAdd: (media) => enqueueCapturedMediaFromUge(ctx, ref, media),
          onQueuePage: (url) async {
            unawaited(AddUrlsPanel.show(ctx, ref: ref, initialText: url));
          },
        ),
      );
      return null;
    });
    bridge.registerHandler('menubar.clear', (_) async {
      await ref.read(downloadListProvider.notifier).clearFinished();
      return null;
    });
    bridge.registerHandler('menubar.settings', (_) async {
      unawaited(showMainWindow());
      if (!mounted) return null;
      final ctx = rootNavigatorKey.currentContext ?? context;
      unawaited(PreferencesWindow.show(ctx));
      return null;
    });
    bridge.registerHandler('menubar.about', (_) async {
      unawaited(showMainWindow());
      if (!mounted) return null;
      final ctx = rootNavigatorKey.currentContext ?? context;
      unawaited(AboutWindow.show(ctx));
      return null;
    });
    bridge.registerHandler('menubar.quit', (_) async {
      await windowManager.close();
      return null;
    });
    bridge.registerHandler('menubar.open', (payload) async {
      final id = _payloadString(payload, 'id');
      final task = _findMenuTask(id);
      final path = task?.outputPath;
      if (path != null && path.isNotEmpty) {
        await revealInFileManager(path);
      }
      return null;
    });
    bridge.registerHandler('menubar.pause', (payload) async {
      await ref
          .read(downloadListProvider.notifier)
          .pause(_payloadString(payload, 'id'));
      return null;
    });
    bridge.registerHandler('menubar.resume', (payload) async {
      await ref
          .read(downloadListProvider.notifier)
          .resume(_payloadString(payload, 'id'));
      return null;
    });
    bridge.registerHandler('menubar.retry', (payload) async {
      await ref
          .read(downloadListProvider.notifier)
          .retry(_payloadString(payload, 'id'));
      return null;
    });
    bridge.registerHandler('menubar.remove', (payload) async {
      await ref
          .read(downloadListProvider.notifier)
          .remove(_payloadString(payload, 'id'));
      return null;
    });
    bridge.registerHandler('menubar.setFormat', (payload) async {
      final id = _payloadString(payload, 'id');
      final formatId = _payloadString(payload, 'formatId');
      final task = _findMenuTask(id);
      if (task == null) return null;
      for (final format in task.availableFormats) {
        if (format.formatId == formatId) {
          await ref.read(downloadListProvider.notifier).setFormat(id, format);
          break;
        }
      }
      return null;
    });
    bridge.registerHandler('menubar.setPostprocessing', (payload) async {
      final id = _payloadString(payload, 'id');
      final mode = payload is Map ? (payload['mode'] as num?)?.toInt() : null;
      if (mode == null ||
          mode < 0 ||
          mode >= PostprocessingMode.values.length) {
        return null;
      }
      await ref
          .read(downloadListProvider.notifier)
          .setPostprocessing(id, PostprocessingMode.values[mode]);
      return null;
    });
    bridge.registerHandler('menubar.subtitles', (payload) async {
      final id = _payloadString(payload, 'id');
      final value = payload is Map && payload['value'] == true;
      await ref
          .read(downloadListProvider.notifier)
          .setDownloadSubtitles(id, value);
      return null;
    });
    bridge.registerHandler('menubar.cover', (payload) async {
      final id = _payloadString(payload, 'id');
      final value = payload is Map && payload['value'] == true;
      await ref.read(downloadListProvider.notifier).setDownloadCover(id, value);
      return null;
    });
    bridge.registerHandler('menubar.play', (payload) async {
      final path = _findMenuTask(_payloadString(payload, 'id'))?.outputPath;
      if (path != null && path.isNotEmpty && File(path).existsSync()) {
        await Process.run('open', [path]);
        return null;
      }
      unawaited(showMainWindow());
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(const SnackBar(content: Text('文件不存在或已被移动')));
      return null;
    });
    bridge.registerHandler('menubar.openUrl', (payload) async {
      final url = _findMenuTask(_payloadString(payload, 'id'))?.url;
      if (url != null && url.isNotEmpty) {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      }
      return null;
    });
    bridge.registerHandler('menubar.copyUrl', (payload) async {
      final url = _findMenuTask(_payloadString(payload, 'id'))?.url;
      if (url != null && url.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: url));
      }
      return null;
    });
    bridge.registerHandler('menubar.deleteHistory', (payload) async {
      await ref
          .read(historyProvider.notifier)
          .delete(_payloadString(payload, 'id'));
      return null;
    });
    bridge.registerHandler('menubar.options', (payload) async {
      final id = _payloadString(payload, 'id');
      unawaited(showMainWindow());
      if (!mounted) return null;
      final ctx = rootNavigatorKey.currentContext ?? context;
      unawaited(MacTaskOptionsDialog.show(ctx, id));
      return null;
    });
    bridge.registerHandler('menubar.rename', (payload) async {
      final id = _payloadString(payload, 'id');
      final task = _findMenuTask(id);
      if (task == null) return null;
      unawaited(showMainWindow());
      final ctx = rootNavigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return null;
      final controller = TextEditingController(
        text: task.title.isEmpty ? '未命名视频' : task.title,
      );
      final value = await showDialog<String>(
        context: ctx,
        builder: (dialogContext) => AlertDialog(
          title: const Text('重命名'),
          content: SizedBox(
            width: 360,
            child: TextField(
              controller: controller,
              autofocus: true,
              onSubmitted: (text) => Navigator.of(dialogContext).pop(text),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(controller.text),
              child: const Text('好'),
            ),
          ],
        ),
      );
      controller.dispose();
      final title = value?.trim() ?? '';
      if (title.isNotEmpty) {
        await ref.read(downloadListProvider.notifier).rename(id, title);
      }
      return null;
    });
  }

  String _menuBarStatus(DownloadTask task) {
    switch (task.status) {
      case DownloadStatus.loading:
        return '加载中';
      case DownloadStatus.preparing:
        return '准备中...';
      case DownloadStatus.pending:
        return '等待中';
      case DownloadStatus.downloading:
        final parts = <String>['${task.percentValue}%'];
        if (task.speed > 0) parts.add(_formatBytes(task.speed) + '/s');
        return parts.join(' · ');
      case DownloadStatus.merging:
        return '合并中 · ${task.percentValue}%';
      case DownloadStatus.completed:
        return '已完成';
      case DownloadStatus.failed:
        return task.error == null || task.error!.isEmpty
            ? '下载失败'
            : '失败：${task.error}';
      case DownloadStatus.cancelled:
        return '已取消';
      case DownloadStatus.paused:
        return task.percentValue > 0 ? '已暂停 · ${task.percentValue}%' : '已暂停';
    }
  }

  String _payloadString(dynamic payload, String key) {
    return payload is Map ? (payload[key]?.toString() ?? '') : '';
  }

  DownloadTask? _findMenuTask(String id) {
    if (id.isEmpty) return null;
    for (final task in ref.read(downloadListProvider)) {
      if (task.id == id) return task;
    }
    final history = ref.read(historyProvider).asData?.value ?? const [];
    for (final task in history) {
      if (task.id == id) return task;
    }
    return null;
  }

  Map<String, dynamic> _menuTaskActions(DownloadTask t) {
    return {
      'id': t.id,
      'formatLabel': t.formatLabel,
      'ext': t.ext,
      'audioOnly': t.audioOnly,
      'formats': t.availableFormats
          .map(
            (f) => {
              'formatId': f.formatId,
              'label': f.label.isNotEmpty
                  ? f.label
                  : (f.height > 0 ? '${f.height}p' : f.ext.toUpperCase()),
              'height': f.height,
              'ext': f.ext,
              'audioOnly': f.audioOnly,
            },
          )
          .toList(),
      'postprocessing': t.postprocessing.index,
      'subtitles': t.downloadSubtitles,
      'cover': t.downloadCover,
      'canConfigure': t.canConfigure,
      'canOpen': t.outputPath != null && t.outputPath!.isNotEmpty,
      'running': t.isRunning,
      'paused': t.isPaused,
      'retryable': t.isFailed || t.status == DownloadStatus.cancelled,
    };
  }

  String _menuBarSnapshot() {
    final tasks = ref.read(downloadListProvider);
    final history =
        ref.read(historyProvider).asData?.value ?? const <DownloadTask>[];
    final queue = tasks.take(8).map((t) {
      String two(int v) => v.toString().padLeft(2, '0');
      final parts = <String>[
        if (t.extractor.isNotEmpty) t.extractor,
        if (t.audioOnly) '音频' else if (t.ext.isNotEmpty) t.ext.toUpperCase(),
        if (t.height > 0) '${t.height}p',
        if (t.duration > 0) '${two(t.duration ~/ 60)}:${two(t.duration % 60)}',
        if (t.fileSize > 0) _formatBytes(t.fileSize),
      ];
      return {
        'title': t.title,
        'meta': parts.join(' · '),
        'status': _menuBarStatus(t),
        'percent': t.percentValue,
        'thumbnail': t.thumbnail,
        'done': t.isCompleted,
        'failed': t.isFailed,
        'loading':
            t.status == DownloadStatus.loading ||
            t.status == DownloadStatus.preparing,
        ..._menuTaskActions(t),
      };
    }).toList();
    final shown = tasks.map((t) => t.id).toSet();
    final recent = history.where((t) => !shown.contains(t.id)).take(8).map((t) {
      final when = t.completedAt ?? t.createdAt;
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp =
          '${when.year}/${two(when.month)}/${two(when.day)} '
          '${two(when.hour)}:${two(when.minute)}';
      final done = t.status == DownloadStatus.completed;
      final failed = t.isFailed;
      return {
        'title': t.title,
        'meta': [
          if (t.extractor.isNotEmpty) t.extractor,
          stamp,
          if (t.fileSize > 0) _formatBytes(t.fileSize),
        ].join(' · '),
        'status': t.statusText,
        'percent': done ? 100 : t.percentValue,
        'thumbnail': t.thumbnail,
        'done': done,
        'failed': failed,
        ..._menuTaskActions(t),
      };
    }).toList();
    return jsonEncode({
      'queue': queue,
      'history': recent,
      'count': tasks.length,
    });
  }

  String _formatBytes(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(unit == 0 ? 0 : 1)}${units[unit]}';
  }

  void _handleIncomingArgs(List<String> args) {
    AutomationQueue.seed(args);
    for (final licenseRequest in AutomationQueue.drainLicenses()) {
      unawaited(_handleLicenseAutomation(licenseRequest));
    }
    for (final request in AutomationQueue.drain()) {
      unawaited(_handleAutomation(request));
    }
  }

  void disposeWindowSession() {
    _licenseCheckTimer?.cancel();
    _linkChannel.setMethodCallHandler(null);
    _instanceSub?.cancel();
    _instanceSub = null;
    if (Platform.isMacOS || Platform.isWindows) {
      for (final name in const [
        'help.support',
        'support.init',
        'support.diagnostics',
        'support.help',
        'uge.help',
        'prefs.init',
        'prefs.save',
        'prefs.clearFinished',
        'prefs.customChanged',
        'prefs.license',
        'history.init',
        'history.refresh',
        'history.delete',
        'history.clear',
        'history.reveal',
        'history.openUrl',
        'menubar.snapshot',
        'menubar.show',
        'menubar.add',
        'menubar.history',
        'menubar.help',
        'menubar.support',
        'menubar.uge',
        'menubar.clear',
        'menubar.settings',
        'menubar.about',
        'menubar.quit',
        'menubar.open',
        'menubar.pause',
        'menubar.resume',
        'menubar.retry',
        'menubar.remove',
        'menubar.setFormat',
        'menubar.setPostprocessing',
        'menubar.subtitles',
        'menubar.cover',
        'menubar.play',
        'menubar.openUrl',
        'menubar.copyUrl',
        'menubar.deleteHistory',
        'menubar.options',
        'menubar.rename',
      ]) {
        MacWindowBridge.instance.unregisterHandler(name);
      }
    }
  }

  Future<List<Map<String, dynamic>>> _historySnapshot() async {
    // 直接查库而不是读 historyProvider 缓存：下载完成后 provider 可能还没
    // 被 invalidate，历史窗口会拿到旧数据甚至空列表。
    final tasks = await DownloadsDao.instance.findHistory(limit: 500);
    return [for (final task in tasks) HistoryEntry.fromTask(task).toMap()];
  }

  /// 外壳设置变化时调用，控制浏览器接收端口和菜单栏图标。
  void onWindowSettingsChanged(AppSettings? previous, AppSettings next) {
    unawaited(_syncBrowserBridge());
    if (previous?.showInMenuBar != next.showInMenuBar) {
      unawaited(TrayService.instance.setEnabled(next.showInMenuBar));
    }
  }

  /// 未授权时每天首次启动弹一次试用大窗口；已授权则完全跳过。
  Future<void> _initTrial() async {
    // 网络慢时不阻塞启动；试用标签会在请求完成后自行更新。
    await ref
        .read(trialProvider.notifier)
        .ensureStarted()
        .timeout(const Duration(seconds: 5), onTimeout: () {});
    if (!mounted) return;

    // 给首帧和可能存在的授权 URL 处理留出时间，避免弹窗叠在一起。
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted || ref.read(isProProvider)) return;

    final trial = ref.read(trialProvider).asData?.value;
    if (trial == null) return;
    // 到期由根部的试用锁屏接管，这里不再叠一个可关闭的提醒窗。
    if (!trial.isActive) return;

    final today = _dayKey(DateTime.now());
    if (LicenseStorage.instance.lastTrialReminderDay == today) return;
    await LicenseStorage.instance.saveTrialReminderDay(today);
    if (!mounted) return;
    await showLicenseFlow(context);
  }

  String _dayKey(DateTime date) {
    final y = date.year.toString().padLeft(4, '0');
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// macOS AppDelegate 转发来的 `open -a` / `downie4://` 链接。
  Future<dynamic> _onLinkCall(MethodCall call) async {
    if (call.method != 'openUrl') return null;
    final raw = call.arguments;
    if (raw is! String) return null;
    final licenseRequest = parseLicenseAutomation(raw);
    if (licenseRequest != null) {
      await _handleLicenseAutomation(licenseRequest);
      return null;
    }
    final request = parseAutomationRequest(raw);
    if (request == null) {
      debugPrint('[自动化] 忽略无法识别的链接: $raw');
      return null;
    }
    await _handleAutomation(request);
    return null;
  }

  Future<void> _handleLicenseAutomation(
    LicenseAutomationRequest request,
  ) async {
    await windowManager.show();
    await windowManager.focus();
    if (!mounted) return;
    final notifier = ref.read(licenseNotifierProvider.notifier);
    final (ok, message) = request.activate
        ? await notifier.activate(request.code, email: request.email)
        : await notifier.deactivateWithCode(request.code, email: request.email);
    if (request.activate && ok && request.hide) {
      await ref.read(settingsProvider.notifier).setHideLicenseCode(true);
    }
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _handleAutomation(AutomationRequest request) async {
    await windowManager.show();
    await windowManager.focus();
    if (!mounted) return;
    await quickAddAutomation(context, ref, request);
  }

  /// 启动/停止浏览器接收端口；设置变化时由 ref.listen 重新调用。
  Future<void> _syncBrowserBridge() async {
    final settings = ref.read(settingsProvider);
    if (!settings.browserBridgeEnabled || settings.browserBridgeToken.isEmpty) {
      await BrowserBridge.instance.stop();
      return;
    }
    final ok = await BrowserBridge.instance.start(
      token: settings.browserBridgeToken,
      onUrl: _handleBrowserUrl,
    );
    if (!ok) {
      debugPrint('[浏览器接收] 端口 ${BrowserBridge.defaultPort} 启动失败，可能被占用');
    }
  }

  Future<bool> _handleBrowserUrl(String url) async {
    try {
      await ref.read(parseProvider.notifier).parse(url);
      if (!mounted) return false;
      final parse = ref.read(parseProvider);
      final info = parse.videoInfo;
      if (parse.isError || info == null) return false;
      if (!ref.read(canDownloadProvider)) return false;
      final settings = ref.read(settingsProvider);
      final format = selectFormatForDownload(
        info,
        qualityPreference: settings.qualityPreference,
        preferMp4: settings.preferMp4,
        forceMp4: settings.forceMp4,
      );
      if (format == null) return false;
      return await ref
          .read(downloadListProvider.notifier)
          .startDownload(
            videoInfo: info,
            format: format,
            downloadSubtitles: settings.defaultDownloadSubtitles,
            downloadCover: settings.defaultDownloadCover,
          );
    } catch (e) {
      debugPrint('[浏览器接收] 解析失败: $e');
      return false;
    }
  }

  /// 两个外壳共用的键盘命令。快捷键跟随平台习惯（⌘ / Ctrl）。
  Map<ShortcutActivator, VoidCallback> windowShortcutBindings({
    required bool isMac,
  }) {
    return {
      SingleActivator(
        LogicalKeyboardKey.keyO,
        meta: isMac,
        control: !isMac,
      ): () =>
          AddUrlsPanel.show(context, ref: ref),
      SingleActivator(
        LogicalKeyboardKey.comma,
        meta: isMac,
        control: !isMac,
      ): () =>
          PreferencesWindow.show(context),
      SingleActivator(
        LogicalKeyboardKey.keyH,
        meta: isMac,
        control: !isMac,
        shift: true,
      ): () =>
          HistoryWindow.show(context),
      SingleActivator(
        LogicalKeyboardKey.keyF,
        meta: isMac,
        control: !isMac,
      ): () =>
          QueueSearchPanel.show(context),
      SingleActivator(
        LogicalKeyboardKey.keyE,
        meta: isMac,
        control: !isMac,
      ): () =>
          AddUrlsPanel.show(context, ref: ref),
      SingleActivator(
        LogicalKeyboardKey.keyQ,
        meta: isMac,
        control: !isMac,
      ): () =>
          windowManager.close(),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        // 根路由被对话框盖住时不要误关背后的提取面板。
        if (ModalRoute.of(context)?.isCurrent == false) return;
        UgePanelController.instance.requestClose();
      },
    };
  }
}
