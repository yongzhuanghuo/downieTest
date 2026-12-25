import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/proxy_config.dart';
import '../../macos/theme/mac_theme.dart';
import '../settings/settings_provider.dart';

/// 设置 → 代理服务器（对齐 Downie 4 的 HTTPS / SOCKS 代理配置）。
class ProxySettingsPane extends ConsumerStatefulWidget {
  const ProxySettingsPane({super.key});

  @override
  ConsumerState<ProxySettingsPane> createState() => _ProxySettingsPaneState();
}

class _ProxySettingsPaneState extends ConsumerState<ProxySettingsPane> {
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _username;
  late final TextEditingController _password;

  @override
  void initState() {
    super.initState();
    final s = ref.read(settingsProvider);
    _host = TextEditingController(text: s.proxyHost);
    _port = TextEditingController(text: s.proxyPort);
    _username = TextEditingController(text: s.proxyUsername);
    _password = TextEditingController(text: s.proxyPassword);
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  ProxyConfig _current({bool? enabled, String? type}) {
    final s = ref.read(settingsProvider);
    return ProxyConfig(
      enabled: enabled ?? s.proxyEnabled,
      type: type ?? s.proxyType,
      host: _host.text,
      port: _port.text,
      username: _username.text,
      password: _password.text,
    );
  }

  Future<void> _save() async {
    await ref.read(settingsProvider.notifier).setProxyConfig(_current());
  }

  Future<void> _toggleEnabled(bool next) async {
    if (!next) {
      await ref
          .read(settingsProvider.notifier)
          .setProxyConfig(_current(enabled: false));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('使用代理服务器'),
        content: const Text(
          '错误的代理服务器设置可能导致意外的行为且不能下载任何东西。\n\n'
          '除非您知道您正在做什么，否则请不要开启此选项。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('继续'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref
        .read(settingsProvider.notifier)
        .setProxyConfig(_current(enabled: true));
  }

  void _syncControllersFromSettings() {
    final s = ref.read(settingsProvider);
    void sync(TextEditingController c, String value) {
      if (c.text == value) return;
      c.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }

    sync(_host, s.proxyHost);
    sync(_port, s.proxyPort);
    sync(_username, s.proxyUsername);
    sync(_password, s.proxyPassword);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(settingsProvider, (_, __) {
      _syncControllersFromSettings();
    });
    final settings = ref.watch(settingsProvider);
    final palette = MacPalette.of(context);
    final enabled = settings.proxyEnabled;
    final secondary = palette.textSecondary;

    return ListView(
      padding: const EdgeInsets.fromLTRB(34, 22, 24, 28),
      children: [
        InkWell(
          onTap: () => _toggleEnabled(!enabled),
          borderRadius: BorderRadius.circular(6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: Checkbox(
                  value: enabled,
                  onChanged: (v) => _toggleEnabled(v ?? false),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 7),
              Text(
                '使用代理服务器',
                style: MacText.style(
                  size: 13,
                  weight: FontWeight.w600,
                  color: palette.textPrimary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: Text(
            '启用代理服务器设置来下载仅在世界某些地方可用的视频。',
            textAlign: TextAlign.center,
            style: MacText.style(
              size: 13,
              weight: FontWeight.w600,
              color: palette.textPrimary,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Center(
          child: Text(
            'Downie 可以利用 HTTPS 代理下载 HTTP 内容，也可以使用 SOCKS 代理下载任何内容',
            textAlign: TextAlign.center,
            style: MacText.small(secondary).copyWith(height: 1.35),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          '注意：用户引导提取和登录浏览器功能还不支持代理服务器',
          style: MacText.small(secondary),
        ),
        if (enabled) ...[
          const SizedBox(height: 18),
          Divider(height: 1, color: palette.divider),
          const SizedBox(height: 14),
          _FormRow(
            label: '类型',
            palette: palette,
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: settings.proxyType == 'socks' ? 'socks' : 'https',
                isExpanded: true,
                isDense: true,
                style: MacText.body(palette.textPrimary),
                items: const [
                  DropdownMenuItem(value: 'https', child: Text('HTTPS')),
                  DropdownMenuItem(value: 'socks', child: Text('SOCKS')),
                ],
                onChanged: (value) async {
                  await ref
                      .read(settingsProvider.notifier)
                      .setProxyConfig(_current(type: value ?? 'https'));
                },
              ),
            ),
          ),
          const SizedBox(height: 10),
          _FormRow(
            label: '主机',
            palette: palette,
            child: _ProxyTextField(
              key: const ValueKey('proxy-host'),
              controller: _host,
              hintText: '127.0.0.1',
              palette: palette,
              onChanged: (_) => _save(),
            ),
          ),
          const SizedBox(height: 10),
          _FormRow(
            label: '端口',
            palette: palette,
            child: _ProxyTextField(
              key: const ValueKey('proxy-port'),
              controller: _port,
              hintText: '7890',
              palette: palette,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: (_) => _save(),
            ),
          ),
          const SizedBox(height: 10),
          _FormRow(
            label: '用户名',
            palette: palette,
            child: _ProxyTextField(
              key: const ValueKey('proxy-username'),
              controller: _username,
              hintText: '可选',
              palette: palette,
              onChanged: (_) => _save(),
            ),
          ),
          const SizedBox(height: 10),
          _FormRow(
            label: '密码',
            palette: palette,
            child: _ProxyTextField(
              key: const ValueKey('proxy-password'),
              controller: _password,
              hintText: '可选',
              palette: palette,
              obscureText: true,
              onChanged: (_) => _save(),
            ),
          ),
        ],
      ],
    );
  }
}

class _FormRow extends StatelessWidget {
  final String label;
  final Widget child;
  final MacPalette palette;

  const _FormRow({
    required this.label,
    required this.child,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: MacText.style(
              size: 12.5,
              weight: FontWeight.w500,
              color: palette.textPrimary,
            ),
          ),
        ),
        Expanded(
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: palette.panel,
              border: Border.all(color: palette.divider),
              borderRadius: BorderRadius.circular(6),
            ),
            child: child,
          ),
        ),
      ],
    );
  }
}

class _ProxyTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hintText;
  final MacPalette palette;
  final ValueChanged<String> onChanged;
  final bool obscureText;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;

  const _ProxyTextField({
    super.key,
    required this.controller,
    required this.hintText,
    required this.palette,
    required this.onChanged,
    this.obscureText = false,
    this.keyboardType,
    this.inputFormatters,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      style: MacText.body(palette.textPrimary),
      decoration: InputDecoration(
        isCollapsed: true,
        border: InputBorder.none,
        hintText: hintText,
        hintStyle: MacText.body(palette.textTertiary),
      ),
      onChanged: onChanged,
    );
  }
}
