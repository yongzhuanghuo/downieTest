import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'core/engine/ytdlp_runner.dart';
import 'core/ffmpeg/ffmpeg_runner.dart';
import 'core/platform/automation_queue.dart';
import 'core/platform/auto_start.dart';
import 'core/platform/binary_initializer.dart';
import 'core/platform/binary_locator.dart';
import 'core/platform/single_instance.dart';
import 'core/sites/custom_integration.dart';
import 'core/sites/site_catalog.dart';
import 'core/storage/legacy_data_migration.dart';
import 'core/storage/settings_storage.dart';
import 'features/license/license_provider.dart';
import 'macos/mac_uge_window_app.dart';
import 'shared/branding/app_brand.dart';

/// 窗口配置常量：macOS / Windows 统一使用紧凑主窗口。
/// 默认略大于原版主窗口，减少首次使用手动拖大的操作；仍可自由缩放。
const Size _defaultWindowSize = Size(720, 600);
const Size _minWindowSize = Size(560, 340);

void main(List<String> args) async {
  // 独立子窗口（macOS / Windows）：原生侧用同一个入口再起一个引擎，
  // 参数形如 ["multi_window", windowId, payload]。不能走单实例逻辑或初始化主窗口。
  if (args.length >= 3 && args.first == 'multi_window') {
    await runMacChildWindow(args);
    return;
  }
  if (await SingleInstance.claim(args)) {
    exit(0);
  }
  AutomationQueue.seed(args);
  WidgetsFlutterBinding.ensureInitialized();

  // 初始化窗口管理器（桌面端）
  await _initWindowManager();

  // Windows 改名后应用数据目录从 Downie6 变为 Downie4：把旧目录里的设置、
  // Cookie 等文件拷过来；旧下载历史不迁移，新历史从空库开始写。
  await LegacyDataMigration.runBeforeStorageInit();

  // 初始化本地存储（Hive KV）—— 设置 + 许可证
  await SettingsStorage.instance.init();
  unawaited(
    AutoStart.migrateLegacy(enabled: SettingsStorage.instance.current.autoStart),
  );
  await LicenseStorage.instance.init();
  await CustomIntegrationsStore.instance.load();
  await SiteCatalogCache.load();

  // 文件日志：把 debugPrint 同时写到日志文件，打包版双击启动也能排查
  await _setupFileLogging();

  // 初始化 yt-dlp / FFmpeg 二进制（后台执行，不阻塞 UI）
  _initBinaries();

  runApp(
    const ProviderScope(
      child: DownloApp(),
    ),
  );
}

/// 初始化桌面窗口
Future<void> _initWindowManager() async {
  await windowManager.ensureInitialized();

  final windowOptions = WindowOptions(
    size: _defaultWindowSize,
    minimumSize: _minWindowSize,
    center: true,
    title: AppBrand.name,
    titleBarStyle: TitleBarStyle.hidden,
    windowButtonVisibility: true,
  );

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });
}

/// 后台初始化二进制引擎
///
/// 查找顺序：
/// 1. 工作目录已有（打包态，首次从 assets 提取过）
/// 2. assets 提取（打包态首次运行）
/// 3. 系统 PATH（开发态，复用 brew 安装）
Future<void> _initBinaries() async {
  try {
    // 1. 尝试从 assets 提取（打包态首次运行）
    final result = await BinaryInitializer.initialize();
    debugPrint('[Engine] Binary init: $result');
  } catch (e) {
    debugPrint('[Engine] assets 提取失败（开发态正常）: $e');
  }

  // 2. 验证 BinaryLocator 能否找到可用二进制（含 PATH fallback）
  final debugInfo = await BinaryLocator.getDebugInfo();
  debugPrint('[Engine] === 引擎路径调试 ===\n$debugInfo');

  // 3. 验证版本
  final ytDlpVersion = await _safeRun(() => YtDlpRunner.getVersion());
  final ffmpegVersion = await _safeRun(() => FFmpegRunner.getVersion());
  debugPrint('[Engine] yt-dlp: $ytDlpVersion');
  debugPrint('[Engine] ffmpeg: $ffmpegVersion');

  if (ytDlpVersion == null || ffmpegVersion == null) {
    debugPrint('[Engine] ⚠️ 引擎未就绪，请确认 yt-dlp / ffmpeg 已安装');
  } else {
    debugPrint('[Engine] ✅ 引擎就绪');
  }

  // 4. 后台自动更新 yt-dlp（fire-and-forget，不阻塞启动）
  _autoUpdateYtDlp();
}

/// 后台自动更新 yt-dlp 到最新版。
///
/// `yt-dlp -U` 内部会对比版本，发现新版才下载替换自己（已最新不会重复下载）。
/// 打包版的内嵌 standalone 二进制支持自更新；开发态走 PATH 的 brew/pip 版
/// 会被禁用，失败静默降级继续用旧版，不影响下载。
/// 套 60s 超时，防止国内 GitHub 慢导致后台进程一直挂着。
void _autoUpdateYtDlp() {
  unawaited(() async {
    try {
      final r = await YtDlpRunner.update().timeout(const Duration(seconds: 60));
      debugPrint('[更新] yt-dlp: ${r.message}');
    } catch (e) {
      debugPrint('[更新] yt-dlp 自动更新失败（降级继续用旧版）: $e');
    }
  }());
}

/// 把 debugPrint 同时写到日志文件（应用支持目录 logs/ 下，按天命名）。
/// 打包版双击启动时 stdout 没有控制台，日志会丢失，写文件后可随时排查。
Future<void> _setupFileLogging() async {
  try {
    final dir = await SettingsStorage.getStorageDir();
    final logDir = Directory('${dir.path}/logs');
    await logDir.create(recursive: true);
    final now = DateTime.now();
    final name = 'app_${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}.log';
    final file = File('${logDir.path}/$name');

    final original = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null) {
        try {
          file.writeAsStringSync(
            '${DateTime.now().toIso8601String()} $message\n',
            mode: FileMode.append,
          );
        } catch (_) {}
      }
      original(message, wrapWidth: wrapWidth);
    };
  } catch (e) {
    debugPrint('日志文件初始化失败: $e');
  }
}

/// 安全执行（错误吞掉，返回 null）
Future<String?> _safeRun(Future<String> Function() fn) async {
  try {
    return await fn();
  } catch (_) {
    return null;
  }
}
