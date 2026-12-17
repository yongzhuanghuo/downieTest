import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'binary_locator.dart';
import '../storage/settings_storage.dart';

/// 二进制初始化器
///
/// 负责首次运行时把打包在 assets 里的 yt-dlp / FFmpeg 二进制
/// 复制到应用支持目录，并赋予执行权限。
///
/// 开发态：assets 不打包二进制文件，直接走系统 PATH 查找（brew 安装等）
/// 打包态：assets 含二进制，首次复制到 APPDATA 执行
class BinaryInitializer {
  BinaryInitializer._();

  /// 初始化二进制（幂等操作，已就绪则跳过）
  static Future<BinaryInitResult> initialize() async {
    try {
      // 升级后把旧的 yt-dlp 换成新构建（SABR 版），否则已提取的旧二进制
      // 会一直挡在前面，用户升级 App 也拿不到 YouTube 1080p 修复。
      await _syncYtDlpBuild();

      // node + 抖音签名 JS 与 yt-dlp/ffmpeg 独立，任何时候都要提取（幂等），
      // 不能放进下面的「已就绪则跳过」分支，否则老用户升级后 node 永远不落盘。
      // macOS universal 包同时带 node_arm64 / node_x86_64，按当前架构提取成 node。
      await _syncNodeBuild();
      await _extractDouyinSign();

      final ready = await BinaryLocator.isReady();
      if (ready) {
        final ytDlpVersion = await _safeGetVersion('ytdlp');
        final ffmpegVersion = await _safeGetVersion('ffmpeg');
        return BinaryInitResult(
          success: true,
          ytDlpVersion: ytDlpVersion,
          ffmpegVersion: ffmpegVersion,
        );
      }

      // 尝试从 assets 复制二进制（打包态）；
      // 开发态 assets 为空 → 忽略异常，走下面系统 PATH 判断
      await _extractBinaryOrSkip(BinaryLocator.ytDlpFileName);
      await _extractBinaryOrSkip(BinaryLocator.ffmpegFileName);

      // 再次验证（可能系统 PATH 已有，开发态常见）
      final readyAfter = await BinaryLocator.isReady();
      final ytDlpVersion = await _safeGetVersion('ytdlp');
      final ffmpegVersion = await _safeGetVersion('ffmpeg');

      if (!readyAfter) {
        String? hint;
        if (ytDlpVersion == null) {
          hint = '未找到 yt-dlp：macOS 可执行 `brew install yt-dlp`';
          if (ffmpegVersion == null) {
            hint = '$hint，且未找到 ffmpeg：执行 `brew install ffmpeg`';
          }
        } else if (ffmpegVersion == null) {
          hint = '未找到 ffmpeg：macOS 可执行 `brew install ffmpeg`';
        }
        return BinaryInitResult(
          success: false,
          ytDlpVersion: ytDlpVersion,
          ffmpegVersion: ffmpegVersion,
          error: hint ?? '二进制未就绪',
        );
      }

      return BinaryInitResult(
        success: true,
        ytDlpVersion: ytDlpVersion,
        ffmpegVersion: ffmpegVersion,
      );
    } catch (e) {
      return BinaryInitResult(success: false, error: e.toString());
    }
  }

  /// 按构建标识同步 yt-dlp：只有 CI 传了 `YTDLP_BUILD` 才强制替换。
  ///
  /// - 标记文件与当前构建一致 → 不重复提取
  /// - 架构专用 asset（SABR 版）缺失 → 回退官方 `yt-dlp` universal 包
  static Future<void> _syncYtDlpBuild() async {
    final buildId = BinaryLocator.ytDlpBuildId;
    if (buildId.isEmpty) return;
    try {
      final binDir = await BinaryLocator.getBinDirectory();
      final marker = File('${binDir.path}/.yt-dlp-build');
      final current = marker.existsSync()
          ? marker.readAsStringSync().trim()
          : '';
      if (current == buildId) return;

      try {
        await _extractBinary(
          BinaryLocator.ytDlpFileName,
          assetName: BinaryLocator.ytDlpAssetName,
          force: true,
        );
        debugPrint(
          '[BinaryInit] yt-dlp 已更新：${BinaryLocator.ytDlpAssetName}（$buildId）',
        );
      } catch (e) {
        debugPrint(
          '[BinaryInit] ${BinaryLocator.ytDlpAssetName} 不可用，回退官方 yt-dlp：$e',
        );
        await _extractBinary(BinaryLocator.ytDlpFileName, force: true);
      }
      await marker.writeAsString(buildId);
    } catch (e) {
      // 同步失败不阻断启动；后续 isReady() 会继续走系统 PATH/旧二进制
      debugPrint('[BinaryInit] 同步 yt-dlp 构建失败：$e');
    }
  }

  /// 按当前架构同步 node：universal 包里 `node_arm64` / `node_x86_64`
  /// 共用同一个运行时文件名 `node`。构建标识变化时强制重新提取。
  static Future<void> _syncNodeBuild() async {
    // 开发态 / 未注入 YTDLP_BUILD 的构建：assets 不含二进制。此时直接跳过，
    // 否则提取失败会把打包版已提取的 node 删掉，YouTube n-sig 求解直接失效。
    if (BinaryLocator.ytDlpBuildId.isEmpty) return;
    try {
      final binDir = await BinaryLocator.getBinDirectory();
      final assetName = BinaryLocator.nodeAssetName;
      final marker = File('${binDir.path}/.node-build');
      final buildId = '$assetName:${BinaryLocator.ytDlpBuildId}';
      final target = File('${binDir.path}/${BinaryLocator.nodeFileName}');
      final targetOk = target.existsSync() && target.statSync().size > 1024;
      if (targetOk &&
          marker.existsSync() &&
          marker.readAsStringSync().trim() == buildId) {
        return;
      }

      try {
        await _extractBinary(
          BinaryLocator.nodeFileName,
          assetName: assetName,
          force: true,
        );
      } catch (e) {
        debugPrint('[BinaryInit] $assetName 不可用，回退 node：$e');
        await _extractBinary(BinaryLocator.nodeFileName, force: true);
      }
      await marker.writeAsString(buildId);
    } catch (e) {
      // 同步失败不阻断启动，后续走系统 PATH
      debugPrint('[BinaryInit] 同步 node 失败：$e');
    }
  }

  /// 从 assets 提取单个二进制；失败（如开发态 assets 为空）仅记录日志不抛异常
  static Future<void> _extractBinaryOrSkip(String fileName) async {
    try {
      await _extractBinary(fileName);
    } catch (e) {
      debugPrint('[BinaryInit] assets 中未找到 $fileName（开发态正常，将走系统 PATH）: $e');
    }
  }

  /// 从 assets 提取单个二进制（失败抛异常，由上层捕获）
  ///
  /// [force] 为 true 时覆盖已有文件；加载 asset 成功后才删除旧文件，
  /// 提取失败时保留原二进制，避免把可用版本删没。
  static Future<void> _extractBinary(
    String fileName, {
    String? assetName,
    bool force = false,
  }) async {
    final binDir = await BinaryLocator.getBinDirectory();
    final targetPath = '${binDir.path}/$fileName';
    final targetFile = File(targetPath);

    if (!force && targetFile.existsSync()) {
      // 对空文件/占位文件重新提取（之前启动可能只写了 0 字节）
      if (targetFile.statSync().size > 1024) return;
    }

    final platformDir = _getPlatformDir();
    final assetPath = 'assets/bin/$platformDir/${assetName ?? fileName}';

    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List();
    if (bytes.isEmpty) {
      throw Exception('asset $assetPath 为空');
    }
    if (targetFile.existsSync()) {
      await targetFile.delete();
    }
    await targetFile.writeAsBytes(bytes);

    // Unix 系统赋予执行权限
    if (!Platform.isWindows) {
      await _makeExecutable(targetPath);
    }
  }

  /// 赋予执行权限
  static Future<void> _makeExecutable(String path) async {
    final result = await Process.run('chmod', ['+x', path]);
    if (result.exitCode != 0) {
      // chmod 失败不致命，yt-dlp 仍可能可通过 shell 执行
    }
  }

  /// 把抖音 a_bogus 签名的 JS 文件（abogus.js + 同目录依赖）复制到支持目录。
  /// node 执行 abogus.js 时靠 __dirname 读同目录依赖，所以 4 个文件都要落盘。
  static Future<void> _extractDouyinSign() async {
    const files = ['abogus.js', 'sm3.js', 'utils.js', 'vm_decode.js'];
    final supportDir = await SettingsStorage.getStorageDir();
    final targetDir = Directory('${supportDir.path}/douyin_sign');
    await targetDir.create(recursive: true);
    for (final name in files) {
      try {
        final data = await rootBundle.load('assets/douyin_sign/$name');
        await File(
          '${targetDir.path}/$name',
        ).writeAsBytes(data.buffer.asUint8List());
      } catch (e) {
        debugPrint('[BinaryInit] douyin_sign/$name 提取失败（开发态正常）: $e');
      }
    }
  }

  /// douyin_sign JS 所在目录（下载的 node 脚本路径给 douyin_parser 用）
  static Future<String> getDouyinSignDir() async {
    final supportDir = await SettingsStorage.getStorageDir();
    return '${supportDir.path}/douyin_sign';
  }

  /// 安全获取版本（失败返回 null）
  static Future<String?> _safeGetVersion(String which) async {
    try {
      // 延迟导入避免循环依赖
      if (which == 'ytdlp') {
        return await _getYtDlpVersionSafe();
      } else {
        return await _getFFmpegVersionSafe();
      }
    } catch (_) {
      return null;
    }
  }

  static Future<String?> _getYtDlpVersionSafe() async {
    final path = await BinaryLocator.getYtDlpPath();
    final result = await Process.run(path, ['--version']);
    if (result.exitCode != 0) return null;
    return (result.stdout as String).trim();
  }

  static Future<String?> _getFFmpegVersionSafe() async {
    final path = await BinaryLocator.getFFmpegPath();
    final result = await Process.run(path, ['-version']);
    if (result.exitCode != 0) return null;
    final firstLine = (result.stdout as String).split('\n').first;
    return firstLine.trim();
  }

  static String _getPlatformDir() {
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isLinux) return 'linux';
    throw UnsupportedError('不支持的平台');
  }
}
