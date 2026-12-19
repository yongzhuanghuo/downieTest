import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';

import '../../features/license/license_provider.dart';
import '../../macos/pages/mac_trial_lock_screen.dart';
import '../../macos/theme/mac_theme.dart';
import 'window_caption_buttons.dart';

/// 试用到期后的根级闸门：替换主界面，而不是叠一个可关闭的提示。
///
/// macOS / Windows 统一显示整窗锁屏，并把窗口调整到 756×360；
/// Windows 在顶部补窗口拖动区与最小化/最大化/关闭按钮。激活成功后恢复原窗口尺寸。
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
    // 锁屏时 MacWindowShell 不会挂载，试用状态必须由闸门自己启动。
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

    _lockMacWindow();
    if (Platform.isMacOS) return const MacTrialLockScreen();
    return const Stack(
      children: [
        Positioned.fill(child: MacTrialLockScreen()),
        Positioned(top: 0, left: 0, right: 0, height: 28, child: _TrialChrome()),
      ],
    );
  }
}

class _TrialChrome extends StatelessWidget {
  const _TrialChrome();

  @override
  Widget build(BuildContext context) {
    final palette = MacPalette.of(context);
    return Row(
      children: [
        Expanded(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanStart: (_) => windowManager.startDragging(),
            onDoubleTap: () async {
              if (await windowManager.isMaximized()) {
                await windowManager.unmaximize();
              } else {
                await windowManager.maximize();
              }
            },
            child: const SizedBox.expand(),
          ),
        ),
        WindowCaptionButtons(
          color: palette.textSecondary,
          hoverColor: palette.hover,
          closeHoverColor: palette.error,
        ),
      ],
    );
  }
}
