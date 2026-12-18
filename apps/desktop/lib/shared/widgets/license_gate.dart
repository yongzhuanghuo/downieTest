import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../features/license/license_provider.dart';
import '../../features/license/trial_window.dart';
import '../../macos/pages/mac_trial_lock_screen.dart';
import '../theme/design_tokens.dart';

/// 试用到期后的根级闸门：替换主界面，而不是叠一个可关闭的提示。
///
/// macOS 显示整窗 Downie 式锁屏，并把窗口调整到 756×360；Windows 沿用
/// 原来的试用窗口，只去掉跳过入口。激活成功后恢复原窗口尺寸。
class LicenseGate extends ConsumerStatefulWidget {
  final Widget child;

  const LicenseGate({super.key, required this.child});

  @override
  ConsumerState<LicenseGate> createState() => _LicenseGateState();
}

class _LicenseGateState extends ConsumerState<LicenseGate> {
  Size? _previousSize;
  bool _resized = false;
  bool _restoreScheduled = false;

  @override
  void initState() {
    super.initState();
    // 锁屏时 WindowShell 不会挂载，试用状态必须由闸门自己启动。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(trialProvider.notifier).ensureStarted());
      }
    });
  }

  void _lockMacWindow() {
    if (_resized) return;
    _resized = true;
    unawaited(() async {
      try {
        _previousSize = await windowManager.getSize();
        await windowManager.setSize(const Size(756, 360));
      } catch (_) {
        // 窗口管理器不可用（测试/开发）时忽略，不影响锁屏本身。
      }
    }());
  }

  void _restoreMacWindow() {
    if (!_resized || _restoreScheduled) return;
    _restoreScheduled = true;
    final size = _previousSize;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        if (size != null) await windowManager.setSize(size);
      } catch (_) {}
      _resized = false;
      _restoreScheduled = false;
      _previousSize = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final locked = ref.watch(licenseLockedProvider);
    if (!locked) {
      _restoreMacWindow();
      return widget.child;
    }

    if (Platform.isMacOS) {
      _lockMacWindow();
      return const MacTrialLockScreen();
    }
    return _WindowsTrialLock();
  }
}

class _WindowsTrialLock extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: dark ? AppTokens.window : AppTokens.windowLight,
      child: Center(
        child: Container(
          width: 758,
          height: 466,
          decoration: BoxDecoration(
            color: dark ? AppTokens.panel : AppTokens.panelLight,
            borderRadius: BorderRadius.circular(AppRadius.window),
            boxShadow: const [
              BoxShadow(
                color: Color(0x44000000),
                blurRadius: 30,
                offset: Offset(0, 12),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: const TrialWindow(blocking: true),
        ),
      ),
    );
  }
}
