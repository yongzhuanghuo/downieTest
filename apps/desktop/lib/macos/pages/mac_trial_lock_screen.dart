import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/license/license_provider.dart';
import '../../features/license/purchase_launcher.dart';
import '../../features/license/recover_dialog.dart';
import '../../features/help/support_dialog.dart';
import '../../shared/branding/app_brand.dart';
import '../theme/mac_theme.dart';

/// 试用到期后的整窗锁屏，按 Downie 4 的“感谢您试用”窗口重做。
///
/// 不能关闭，只能退出、获取支持、找回许可证或输入许可证代码激活。
class MacTrialLockScreen extends ConsumerStatefulWidget {
  const MacTrialLockScreen({super.key});

  @override
  ConsumerState<MacTrialLockScreen> createState() => _MacTrialLockScreenState();
}

class _MacTrialLockScreenState extends ConsumerState<MacTrialLockScreen> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();
  bool _showActivation = false;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _emailController.text = LicenseStorage.instance.current?.email ?? '';
  }

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    if (_busy) return;
    final code = _codeController.text.trim();
    final email = _emailController.text.trim();
    if (code.isEmpty) {
      setState(() => _message = '请输入许可证代码');
      return;
    }
    if (email.isEmpty) {
      setState(() => _message = '请输入邮箱地址');
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _message = '电子邮箱格式不正确');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final (ok, message) = await ref
        .read(licenseNotifierProvider.notifier)
        .activate(code, email: email);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = ok ? null : message;
    });
  }

  Future<void> _recover() async {
    final email = await showRecoverLicenseDialog(
      context,
      email: _emailController.text.trim(),
    );
    if (email == null || !mounted) return;
    setState(() {
      _emailController.text = email;
      _showActivation = true;
      _message = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    final topBg = p.dark ? const Color(0xFF303033) : const Color(0xFFE4E4E8);
    final bottomBg = p.dark ? const Color(0xFF232325) : const Color(0xFFF5F5F7);
    return Material(
      color: bottomBg,
      child: Column(
        children: [
          Container(
            height: 170,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  topBg.withValues(alpha: 0.72),
                  topBg,
                ],
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  top: 7,
                  left: 84,
                  child: Text(
                    '购买 ${AppBrand.name}',
                    style: MacText.small(p.textSecondary).copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(40, 48, 44, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Image.asset(
                        AppBrand.logoAsset,
                        width: 104,
                        height: 104,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(width: 26),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '感谢您试用 ${AppBrand.name}！',
                                style: MacText.style(
                                  size: 26,
                                  weight: FontWeight.w700,
                                  color: p.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Text(
                                '试用期已过。您需要购买副本或输入有效的许可证代码才能继续使用 ${AppBrand.name}。',
                                style: MacText.style(
                                  size: 14,
                                  color: p.textPrimary,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ColoredBox(
              color: bottomBg,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(32, 20, 32, 14),
                child: _showActivation
                    ? _buildActivation(p)
                    : _buildExpired(p),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExpired(MacPalette p) {
    final canBuy = AppBrand.purchaseUrl.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: Text(
            '试用期已结束',
            style: MacText.style(
              size: 13,
              weight: FontWeight.w600,
              color: p.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          height: 7,
          decoration: BoxDecoration(
            color: p.dark ? const Color(0xFFB3261E) : const Color(0xFFB30000),
            borderRadius: BorderRadius.circular(3.5),
          ),
        ),
        const Spacer(),
        Row(
          children: [
            _LinkText(
              icon: Icons.help_outline_rounded,
              label: '获取支持',
              color: p.textSecondary,
              onTap: () => SupportDialog.show(context),
            ),
            const Spacer(),
            _LinkText(
              icon: Icons.key_outlined,
              label: '许可证代码丢失了?',
              color: p.textSecondary,
              onTap: _recover,
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            _SecondaryButton(
              label: '退出',
              onTap: () => exit(0),
            ),
            const Spacer(),
            if (canBuy) ...[
              _SecondaryButton(
                label: '立即购买',
                onTap: () async {
                  await openPurchasePage(context, ref);
                },
              ),
              const SizedBox(width: 10),
            ],
            _PrimaryButton(
              label: '输入许可证代码',
              onTap: () => setState(() {
                _showActivation = true;
                _message = null;
              }),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActivation(MacPalette p) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '输入许可证代码',
              style: MacText.style(
                size: 16,
                weight: FontWeight.w600,
                color: p.textPrimary,
              ),
            ),
            const Spacer(),
            _LinkText(
              label: '返回',
              color: p.textSecondary,
              onTap: () => setState(() {
                _showActivation = false;
                _message = null;
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _emailController,
                style: MacText.body(p.textPrimary),
                decoration: const InputDecoration(hintText: '请输入您的电子邮箱'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _codeController,
                autofocus: true,
                style: MacText.body(p.textPrimary),
                decoration: const InputDecoration(hintText: '请输入激活码'),
                onSubmitted: (_) => _activate(),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: _message == null
                  ? const SizedBox.shrink()
                  : Text(_message!, style: MacText.small(p.error)),
            ),
            _PrimaryButton(
              label: _busy ? '正在激活…' : '激活',
              onTap: _busy ? null : _activate,
            ),
          ],
        ),
      ],
    );
  }
}

class _LinkText extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _LinkText({
    this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: color),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: MacText.small(color).copyWith(fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }
}

class _SecondaryButton extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _SecondaryButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 30,
        constraints: const BoxConstraints(minWidth: 78),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.dark ? const Color(0xFF3A3A3D) : Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: p.panelBorder),
          boxShadow: [
            BoxShadow(
              color: p.shadow,
              blurRadius: 3,
              offset: const Offset(0, 1),
            ),
          ],
        ),
        child: Text(
          label,
          style: MacText.body(p.textPrimary).copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;

  const _PrimaryButton({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 22),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: onTap == null ? p.accent.withValues(alpha: 0.5) : p.accent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: MacText.body(Colors.white).copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
