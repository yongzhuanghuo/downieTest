import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 下载完成 / 失败提示音。
///
/// 不引入额外的音频插件：
/// - macOS：用系统自带的 Ping（成功）/ Basso（失败），与 Downie 的系统提示音一致；
/// - Windows：用 MessageBeep 播放系统 Asterisk / Exclamation 提示音，
///   避免默认 MessageBeep(MB_OK) 在部分系统上无声；
/// - 其他情况回退到 Flutter 的 SystemSound。
class DownloadSounds {
  DownloadSounds._();

  static const _minInterval = Duration(milliseconds: 700);
  static DateTime? _lastPlayed;

  static Future<void> playComplete() => _play(success: true);

  static Future<void> playFailed() => _play(success: false);

  static Future<void> _play({required bool success}) async {
    final now = DateTime.now();
    if (_lastPlayed != null && now.difference(_lastPlayed!) < _minInterval) {
      return;
    }
    _lastPlayed = now;

    try {
      if (Platform.isMacOS) {
        final sound = success ? 'Ping' : 'Basso';
        final path = '/System/Library/Sounds/$sound.aiff';
        if (await File(path).exists()) {
          await Process.run('/usr/bin/afplay', [path]);
          return;
        }
      } else if (Platform.isWindows) {
        // MB_ICONASTERISK = 0x40，MB_ICONEXCLAMATION = 0x30
        if (_playWindowsBeep(success ? 0x40 : 0x30)) {
          return;
        }
      }
    } catch (e) {
      debugPrint('[提示音] 系统提示音播放失败: $e');
    }

    try {
      await SystemSound.play(SystemSoundType.alert);
    } catch (e) {
      debugPrint('[提示音] 提示音播放失败: $e');
    }
  }

  static bool _playWindowsBeep(int type) {
    try {
      final user32 = DynamicLibrary.open('user32.dll');
      final beep = user32.lookupFunction<
          Int32 Function(Uint32),
          int Function(int)>('MessageBeep');
      return beep(type) != 0;
    } catch (e) {
      debugPrint('[提示音] Windows 系统提示音不可用: $e');
      return false;
    }
  }
}
