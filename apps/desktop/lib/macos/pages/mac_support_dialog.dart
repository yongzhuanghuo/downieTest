import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../../features/help/help_window.dart';
import '../../features/help/support_report.dart';
import '../../features/license/license_provider.dart';
import '../../shared/branding/app_brand.dart';
import '../../shared/routes/navigator_key.dart';
import '../../shared/widgets/window_caption_buttons.dart';
import '../theme/mac_theme.dart';

/// Downie 4 式支持窗口：791×567 的整窗弹框，先选支持类型，再填表单。
class MacSupportFlow extends StatefulWidget {
  final String reportUrl;
  final String initialMessage;
  final String account;
  final String? taskId;

  const MacSupportFlow({
    super.key,
    this.reportUrl = '',
    this.initialMessage = '',
    this.account = '',
    this.taskId,
  });

  static Future<void> show(
    BuildContext context, {
    String reportUrl = '',
    String initialMessage = '',
    String account = '',
    String? taskId,
  }) async {
    final previousSize = await windowManager.getSize();
    await windowManager.setSize(const Size(791, 567));
    if (!context.mounted) {
      await windowManager.setSize(previousSize);
      return;
    }
    try {
      await Navigator.of(context, rootNavigator: true).push<void>(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: Duration.zero,
          reverseTransitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) => MacSupportFlow(
            reportUrl: reportUrl,
            initialMessage: initialMessage,
            account: account,
            taskId: taskId,
          ),
        ),
      );
    } finally {
      await windowManager.setSize(previousSize);
    }
  }

  @override
  State<MacSupportFlow> createState() => _MacSupportFlowState();
}

enum _SupportKind { link, general, help }

class _MacSupportFlowState extends State<MacSupportFlow> {
  final _emailController = TextEditingController();
  final _urlController = TextEditingController();
  final _accountController = TextEditingController();
  final _messageController = TextEditingController();

  bool _form = false;
  _SupportKind? _kind;
  bool _includeDiagnostics = true;
  bool _sending = false;
  bool _sent = false;
  String? _error;
  String _diagnostics = '';
  Future<String>? _diagnosticsFuture;
  SupportReport? _lastReport;

  @override
  void initState() {
    super.initState();
    _emailController.text = LicenseStorage.instance.current?.email ?? '';
    _urlController.text = widget.reportUrl;
    _accountController.text = widget.account;
    _messageController.text = widget.initialMessage;
    final hasReportUrl = widget.reportUrl.trim().isNotEmpty;
    final hasMessage = widget.initialMessage.trim().isNotEmpty;
    _form = hasReportUrl || hasMessage;
    _kind = hasReportUrl
        ? _SupportKind.link
        : (hasMessage ? _SupportKind.general : null);
    _diagnosticsFuture = collectSupportDiagnostics(taskId: widget.taskId);
    unawaited(_loadDiagnostics());
  }

  Future<void> _loadDiagnostics() async {
    final future = _diagnosticsFuture;
    if (future == null) return;
    try {
      final text = await future;
      if (mounted && _diagnostics.isEmpty) {
        setState(() => _diagnostics = text);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _emailController.dispose();
    _urlController.dispose();
    _accountController.dispose();
    _messageController.dispose();
    super.dispose();
  }

  SupportReport _report() => buildSupportReport(
    email: _emailController.text,
    url: _urlController.text,
    account: _accountController.text,
    message: _messageController.text,
    diagnostics: _includeDiagnostics ? _diagnostics : '',
  );

  Future<void> _send() async {
    final emailError = validateSupportEmail(_emailController.text);
    if (emailError != null) {
      setState(() => _error = emailError);
      return;
    }
    final url = _urlController.text.trim();
    final message = _messageController.text.trim();
    if (message.isEmpty && (url.isEmpty || _kind == _SupportKind.general)) {
      setState(() => _error = '请填写问题描述或链接');
      return;
    }
    // 用户点得很快时诊断日志可能还在收集，发送前等它完成。
    if (_includeDiagnostics &&
        _diagnostics.trim().isEmpty &&
        _diagnosticsFuture != null) {
      try {
        _diagnostics = await _diagnosticsFuture!;
      } catch (_) {}
      if (!mounted) return;
    }
    setState(() {
      _error = null;
      _sending = true;
      _lastReport = _report();
    });
    final report = _lastReport!;
    final result = await sendSupportReport(report);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (result.ok) {
        _sent = true;
      } else {
        _error = result.message;
      }
    });
  }

  Future<void> _openHelp() async {
    final ctx = rootNavigatorKey.currentContext;
    Navigator.of(context).maybePop();
    if (ctx != null) await HelpWindow.show(ctx);
  }

  void _pick(_SupportKind kind) {
    if (kind == _SupportKind.help) {
      unawaited(_openHelp());
      return;
    }
    setState(() {
      _kind = kind;
      _form = true;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = MacPalette.of(context);
    final content = Material(
      color: p.panel,
      child: _sent ? _buildSent(p) : _form ? _buildForm(p) : _buildChooser(p),
    );
    if (!Platform.isWindows) return content;
    void close() => Navigator.of(context).maybePop();
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape): close,
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): close,
      },
      child: Focus(
        autofocus: true,
        child: Material(
          color: p.panel,
          child: Column(
            children: [
              Container(
                height: 28,
                color: p.panel,
                child: Row(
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
                      onClose: close,
                      color: p.textSecondary,
                      hoverColor: p.hover,
                      closeHoverColor: p.error,
                    ),
                  ],
                ),
              ),
              Expanded(child: content),
            ],
          ),
        ),
      ),
    );
  }

  Widget _brand(MacPalette p) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Image.asset(AppBrand.logoAsset, width: 18, height: 18),
          const SizedBox(width: 6),
          Text(
            AppBrand.name,
            style: MacText.body(p.textSecondary).copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChooser(MacPalette p) {
    return Column(
      children: [
        _brand(p),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(40, 18, 40, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Image.asset(
                      AppBrand.logoAsset,
                      width: 62,
                      height: 62,
                    ),
                    const SizedBox(width: 22),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '我们能为您提供什么帮助？',
                            style: MacText.style(
                              size: 24,
                              weight: FontWeight.w700,
                              color: p.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '我们会尽快回复您的报告，通常在 24 小时之内。'
                            '不会有任何报告被遗漏，我们对每一个报告都会作出回应。'
                            '在周末和公共假期，可能会有额外的延迟。谢谢您的理解。',
                            style: MacText.style(
                              size: 13,
                              color: p.textPrimary,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 28),
                _ChoiceRow(
                  symbol: 'safari',
                  iconColors: const [Color(0xFF3EA2F5), Color(0xFF2F7BD8)],
                  title: '报告链接',
                  subtitle: '视频没有下载？请报告给我们，我们会尽力解决！',
                  palette: p,
                  onTap: () => _pick(_SupportKind.link),
                ),
                const SizedBox(height: 8),
                _ChoiceRow(
                  icon: Icons.mail_outline_rounded,
                  iconColors: const [Color(0xFF3A3A3C), Color(0xFF1C1C1E)],
                  title: '通用报告',
                  subtitle: '遇到了使用问题或是有建议反馈？欢迎随时通过电子邮件联系我们！',
                  palette: p,
                  onTap: () => _pick(_SupportKind.general),
                ),
                const SizedBox(height: 8),
                _ChoiceRow(
                  icon: Icons.help_rounded,
                  iconColors: const [Color(0xFFFFB020), Color(0xFFF57C00)],
                  title: '打开帮助',
                  subtitle:
                      '浏览帮助 - ${AppBrand.name} 附带一本帮助手册，其中可能包含您正在寻找的答案。',
                  palette: p,
                  onTap: () => _pick(_SupportKind.help),
                ),
              ],
            ),
          ),
        ),
        _footer(
          p,
          onPrimary: _sending
              ? null
              : () => setState(() {
                  _kind ??= _SupportKind.general;
                  _form = true;
                }),
        ),
      ],
    );
  }

  Widget _buildForm(MacPalette p) {
    final title = _kind == _SupportKind.link ? '报告链接' : '通用报告';
    return Column(
      children: [
        _brand(p),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(40, 4, 40, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    _BackButton(palette: p, onTap: () {
                      setState(() {
                        _form = false;
                        _error = null;
                      });
                    }),
                    const SizedBox(width: 4),
                    Text(
                      title,
                      style: MacText.style(
                        size: 22,
                        weight: FontWeight.w700,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _FieldLabel('联系邮箱', p),
                TextField(
                  controller: _emailController,
                  style: MacText.body(p.textPrimary),
                  decoration: const InputDecoration(hintText: 'name@example.com'),
                ),
                const SizedBox(height: 12),
                if (_kind == _SupportKind.link) ...[
                  _FieldLabel('报告链接', p),
                  TextField(
                    controller: _urlController,
                    autofocus: true,
                    style: MacText.body(p.textPrimary),
                    decoration: const InputDecoration(
                      hintText: '粘贴没有下载成功的视频链接',
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                _FieldLabel('需要登录的站点 / 账户（可选）', p),
                TextField(
                  controller: _accountController,
                  style: MacText.body(p.textPrimary),
                  decoration: const InputDecoration(
                    hintText: '例如 bilibili.com / 账号名',
                  ),
                ),
                const SizedBox(height: 12),
                _FieldLabel('问题描述', p),
                TextField(
                  controller: _messageController,
                  minLines: 4,
                  maxLines: 6,
                  style: MacText.body(p.textPrimary),
                  decoration: const InputDecoration(
                    hintText: '发生了什么？是哪个链接或哪一步出错？',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(
                        () => _includeDiagnostics = !_includeDiagnostics,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _includeDiagnostics
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank,
                            size: 16,
                            color: _includeDiagnostics
                                ? p.accent
                                : p.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            '附带诊断信息（版本、系统、设置摘要、脱敏后的最近日志）',
                            style: MacText.small(p.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: MacText.small(p.error),
                  ),
                  if (_lastReport != null) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      children: [
                        _FooterLink(
                          label: '复制报告',
                          color: p.accent,
                          onTap: () async {
                            await Clipboard.setData(
                              ClipboardData(
                                text: _lastReport!.clipboardText,
                              ),
                            );
                          },
                        ),
                        _FooterLink(
                          label: '用邮件发送',
                          color: p.accent,
                          onTap: () => launchUrl(
                            _lastReport!.mailtoUri,
                            mode: LaunchMode.externalApplication,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
        _footer(p, onPrimary: _sending ? null : _send),
      ],
    );
  }

  Widget _buildSent(MacPalette p) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_circle_rounded, size: 46, color: p.success),
            const SizedBox(height: 14),
            Text(
              '报告已发送',
              style: MacText.style(
                size: 22,
                weight: FontWeight.w700,
                color: p.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '我们通常会在 24 小时内回复。',
              style: MacText.body(p.textSecondary),
            ),
            const SizedBox(height: 22),
            Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 26),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: p.accent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: GestureDetector(
                onTap: () => Navigator.of(context).maybePop(),
                child: Text(
                  '完成',
                  style: MacText.body(Colors.white).copyWith(
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _footer(MacPalette p, {required VoidCallback? onPrimary}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(40, 4, 40, 16),
      child: Column(
        children: [
          Row(
            children: [
              _FooterLink(
                icon: Icons.pan_tool_alt_outlined,
                label: '隐私信息…',
                color: p.textSecondary,
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('隐私信息'),
                    content: SizedBox(
                      width: 420,
                      child: Text(
                        '${AppBrand.privacyNote}\n\n'
                        '诊断信息只包含版本、系统、设置摘要和最近日志；'
                        '日志中的 Cookie、Token、签名参数会自动替换为 ***。',
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('好'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 18),
              _FooterLink(
                label: '显示帮助',
                color: p.textSecondary,
                onTap: _openHelp,
              ),
              const Spacer(),
              _SecondaryButton(
                label: '取消',
                onTap: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 10),
              _PrimaryButton(
                label: _sending ? '发送中…' : '发送',
                onTap: onPrimary,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChoiceRow extends StatefulWidget {
  final String? symbol;
  final IconData? icon;
  final List<Color> iconColors;
  final String title;
  final String subtitle;
  final MacPalette palette;
  final VoidCallback onTap;

  const _ChoiceRow({
    this.symbol,
    this.icon,
    required this.iconColors,
    required this.title,
    required this.subtitle,
    required this.palette,
    required this.onTap,
  });

  @override
  State<_ChoiceRow> createState() => _ChoiceRowState();
}

class _ChoiceRowState extends State<_ChoiceRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _hover ? p.hover : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: widget.iconColors,
                  ),
                ),
                alignment: Alignment.center,
                child: widget.icon != null
                    ? Icon(widget.icon, color: Colors.white, size: 23)
                    : Icon(Icons.explore_rounded, color: Colors.white, size: 23),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      style: MacText.style(
                        size: 15,
                        weight: FontWeight.w600,
                        color: p.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle,
                      style: MacText.style(
                        size: 13,
                        color: p.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  final String text;
  final MacPalette palette;

  const _FieldLabel(this.text, this.palette);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Text(
        text,
        style: MacText.small(palette.textSecondary).copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _BackButton extends StatelessWidget {
  final MacPalette palette;
  final VoidCallback onTap;

  const _BackButton({required this.palette, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: '返回',
      icon: Icon(Icons.chevron_left_rounded, color: palette.textSecondary),
      iconSize: 24,
      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
      padding: EdgeInsets.zero,
    );
  }
}

class _FooterLink extends StatelessWidget {
  final IconData? icon;
  final String label;
  final Color color;
  final VoidCallback onTap;

  const _FooterLink({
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
  final VoidCallback? onTap;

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
        padding: const EdgeInsets.symmetric(horizontal: 18),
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
        constraints: const BoxConstraints(minWidth: 92),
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
