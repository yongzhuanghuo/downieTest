import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/platform/automation_queue.dart';
import '../../core/platform/automation_request.dart';
import '../../core/platform/license_automation.dart';
import '../../core/platform/single_instance.dart';
import '../../core/platform/tray_service.dart';
import '../../core/server/browser_bridge.dart';
import '../../core/sites/format_selector.dart';
import '../../core/version/version_check.dart';
import '../../features/downloads/add_urls_panel.dart';
import '../../features/downloads/download_provider.dart';
import '../../features/downloads/queue_search_panel.dart';
import '../../features/downloads/quick_add.dart';
import '../../features/downloads/web_capture_dialog.dart';
import '../../features/history/history_window.dart';
import '../../features/home/home_provider.dart';
import '../../features/license/license_actions.dart';
import '../../features/license/license_provider.dart';
import '../../features/preferences/preferences_window.dart';
import '../../features/settings/settings_provider.dart';
import '../routes/navigator_key.dart';
import '../theme/design_tokens.dart';
import 'window_status_bar.dart';
import 'window_title_bar.dart';

/// 主窗口壳层：标题栏 + 内容 + 底部状态栏。
///
/// 不再使用侧边栏/顶部工具栏；页面通过底部状态栏和菜单切换。
class WindowShell extends ConsumerStatefulWidget {
  final String location;
  final Widget child;

  const WindowShell({super.key, required this.location, required this.child});

  @override
  ConsumerState<WindowShell> createState() => _WindowShellState();
}

class _WindowShellState extends ConsumerState<WindowShell> {
  static const _linkChannel = MethodChannel('downie6/links');

  bool _dropHover = false;
  StreamSubscription<List<String>>? _instanceSub;
  Timer? _licenseCheckTimer;
  late final ValueNotifier<({String location, Widget child})> _content;

  @override
  void initState() {
    super.initState();
    _content = ValueNotifier((location: widget.location, child: widget.child));
    if (Platform.isMacOS) {
      _linkChannel.setMethodCallHandler(_onLinkCall);
      unawaited(_linkChannel.invokeMethod<void>('ready').catchError((_) {}));
    }
    if (Platform.isWindows) {
      _instanceSub = SingleInstance.incoming.listen((args) {
        AutomationQueue.seed(args);
        for (final licenseRequest in AutomationQueue.drainLicenses()) {
          unawaited(_handleLicenseAutomation(licenseRequest));
        }
        for (final request in AutomationQueue.drain()) {
          unawaited(_handleAutomation(request));
        }
      });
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

  @override
  void didUpdateWidget(covariant WindowShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _content.value = (location: widget.location, child: widget.child);
  }

  @override
  void dispose() {
    _licenseCheckTimer?.cancel();
    _linkChannel.setMethodCallHandler(null);
    _instanceSub?.cancel();
    _content.dispose();
    super.dispose();
  }

  /// macOS AppDelegate 转发来的 `open -a` / `downie6://` 链接。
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
    ScaffoldMessenger.maybeOf(
      context,
    )?.showSnackBar(SnackBar(content: Text(message)));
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

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, (previous, next) {
      unawaited(_syncBrowserBridge());
      if (previous?.showInMenuBar != next.showInMenuBar) {
        unawaited(TrayService.instance.setEnabled(next.showInMenuBar));
      }
    });
    final isMac = Platform.isMacOS;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DropRegion(
      formats: const [Formats.uri, Formats.plainText, Formats.plainTextFile],
      hitTestBehavior: HitTestBehavior.opaque,
      onDropOver: _onDropOver,
      onDropEnter: (_) => setState(() => _dropHover = true),
      onDropLeave: (_) => setState(() => _dropHover = false),
      onDropEnded: (_) => setState(() => _dropHover = false),
      onPerformDrop: _onPerformDrop,
      child: Stack(
        children: [
          CallbackShortcuts(
            bindings: {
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
            },
            child: Focus(
              autofocus: true,
              child: Scaffold(
                resizeToAvoidBottomInset: false,
                body: Column(
                  children: [
                    const WindowTitleBar(),
                    Expanded(
                      child: Navigator(
                        key: contentNavigatorKey,
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) =>
                              ValueListenableBuilder<
                                ({String location, Widget child})
                              >(
                                valueListenable: _content,
                                builder: (_, value, __) => _WindowContent(
                                  location: value.location,
                                  child: value.child,
                                ),
                              ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_dropHover)
            Positioned.fill(child: IgnorePointer(child: _dropOverlay(dark))),
        ],
      ),
    );
  }

  Widget _dropOverlay(bool dark) {
    return Container(
      margin: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: (dark ? AppTokens.window : AppTokens.windowLight).withValues(
          alpha: 0.92,
        ),
        border: Border.all(color: AppTokens.accent, width: 2),
        borderRadius: BorderRadius.circular(AppRadius.window),
      ),
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.download, size: 36, color: AppTokens.accent),
          const SizedBox(height: AppSpacing.md),
          Text(
            '松开以添加链接',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: dark ? AppTokens.textPrimary : AppTokens.textPrimaryLight,
            ),
          ),
        ],
      ),
    );
  }

  DropOperation _onDropOver(DropOverEvent event) {
    for (final item in event.session.items) {
      if (item.canProvide(Formats.uri) ||
          item.canProvide(Formats.plainText) ||
          item.canProvide(Formats.plainTextFile)) {
        return DropOperation.copy;
      }
    }
    return DropOperation.none;
  }

  Future<void> _onPerformDrop(PerformDropEvent event) async {
    final urls = <String>[];
    for (final item in event.session.items) {
      final text = await _readDropText(item);
      if (text == null || text.trim().isEmpty) continue;
      final whole = wholeHttpUrl(text);
      if (whole != null) {
        urls.add(whole);
      } else {
        urls.addAll(extractUrls(text));
      }
    }
    if (!mounted) return;
    setState(() => _dropHover = false);
    final unique = urls.toSet().toList();
    if (unique.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('没有识别到可下载的链接')));
      return;
    }
    await AddUrlsPanel.show(context, ref: ref, initialText: unique.join('\n'));
  }

  Future<String?> _readDropText(DropItem item) async {
    final reader = item.dataReader;
    if (reader == null) return null;

    if (reader.canProvide(Formats.uri)) {
      final completer = Completer<NamedUri?>();
      final progress = reader.getValue<NamedUri>(
        Formats.uri,
        (value) {
          if (!completer.isCompleted) completer.complete(value);
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress != null) {
        final value = await completer.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
        if (value != null) return value.uri.toString();
      }
    }

    if (reader.canProvide(Formats.plainText)) {
      final completer = Completer<String?>();
      final progress = reader.getValue<String>(
        Formats.plainText,
        (value) {
          if (!completer.isCompleted) completer.complete(value);
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress != null) {
        final value = await completer.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
        if (value != null) return value;
      }
    }

    if (reader.canProvide(Formats.plainTextFile)) {
      final completer = Completer<String?>();
      final progress = reader.getFile(
        Formats.plainTextFile,
        (file) async {
          try {
            if ((file.fileSize ?? 0) > 1024 * 1024) {
              if (!completer.isCompleted) completer.complete(null);
              return;
            }
            final bytes = await file.readAll();
            if (!completer.isCompleted) {
              completer.complete(utf8.decode(bytes, allowMalformed: true));
            }
          } catch (_) {
            if (!completer.isCompleted) completer.complete(null);
          }
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress != null) {
        return completer.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
      }
    }
    return null;
  }
}

/// 内容区首屏：下载队列 + 底部状态栏。
///
/// 自定义提取打开时在右侧分出一块面板，左侧下载队列和底部状态栏始终
/// 可见、可操作；面板关闭后恢复整宽。
class _WindowContent extends StatefulWidget {
  final String location;
  final Widget child;

  const _WindowContent({required this.location, required this.child});

  @override
  State<_WindowContent> createState() => _WindowContentState();
}

class _WindowContentState extends State<_WindowContent> {
  static const double _splitterWidth = 6;
  static const double _minUge = 440;
  static const double _minDownloads = 340;

  double? _ugeWidth;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: UgePanelController.instance,
      builder: (context, _) {
        final request = UgePanelController.instance.current;
        return Column(
          children: [
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final total = constraints.maxWidth;
                  final hasUge = request != null;
                  final available = total - (hasUge ? _splitterWidth : 0);
                  final maxUge = math.max(_minUge, available - _minDownloads);
                  final ugeWidth = hasUge
                      ? (_ugeWidth ?? available * 0.6)
                          .clamp(_minUge, maxUge)
                          .toDouble()
                      : 0.0;
                  return Stack(
                    children: [
                      // 下载列表固定在右侧；它始终是 Stack 的第一个 child，
                      // 打开/关闭左侧提取面板不会重建列表状态。
                      Positioned(
                        left: hasUge ? ugeWidth + _splitterWidth : 0,
                        top: 0,
                        right: 0,
                        bottom: 0,
                        child: widget.child,
                      ),
                      if (request != null) ...[
                        Positioned(
                          left: 0,
                          top: 0,
                          width: ugeWidth,
                          bottom: 0,
                          child: WebCaptureDialog(
                            key: ObjectKey(request),
                            url: request.url,
                            environment: request.environment,
                            auto: request.auto,
                            onAdd: request.onAdd,
                            onQueuePage: request.onQueuePage,
                            request: request,
                          ),
                        ),
                        Positioned(
                          left: ugeWidth,
                          top: 0,
                          width: _splitterWidth,
                          bottom: 0,
                          child: _buildSplitter(dark, ugeWidth, maxUge),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            WindowStatusBar(location: widget.location),
          ],
        );
      },
    );
  }

  Widget _buildSplitter(bool dark, double currentUge, double maxUge) {
    return MouseRegion(
      cursor: SystemMouseCursors.resizeColumn,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: (details) {
          final next = (currentUge + details.delta.dx)
              .clamp(_minUge, maxUge)
              .toDouble();
          if (next != currentUge) {
            setState(() => _ugeWidth = next);
          }
        },
        child: Container(
          color: Colors.transparent,
          alignment: Alignment.center,
          child: Container(
            width: 1,
            color: dark ? AppTokens.divider : AppTokens.dividerLight,
          ),
        ),
      ),
    );
  }
}
