/// 代理配置（对应 Downie 4 的 HTTPS / SOCKS 代理设置）。
class ProxyConfig {
  final bool enabled;
  final String type; // https / socks
  final String host;
  final String port;
  final String username;
  final String password;

  const ProxyConfig({
    this.enabled = false,
    this.type = 'https',
    this.host = '',
    this.port = '',
    this.username = '',
    this.password = '',
  });

  String get normalizedType => type == 'socks' ? 'socks' : 'https';

  /// 拼成 yt-dlp/Dart 使用的代理 URL；未启用或字段不完整时返回空串。
  String get url => buildProxyUrl(
    enabled: enabled,
    type: type,
    host: host,
    port: port,
    username: username,
    password: password,
  );
}

String buildProxyUrl({
  required bool enabled,
  required String type,
  required String host,
  required String port,
  required String username,
  required String password,
}) {
  if (!enabled) return '';
  final h = host.trim();
  final p = int.tryParse(port.trim()) ?? 0;
  if (h.isEmpty || p < 1 || p > 65535) return '';
  final scheme = type == 'socks' ? 'socks5' : 'http';
  final bracketed =
      h.contains(':') && !h.startsWith('[') && !h.endsWith(']') ? '[$h]' : h;
  final user = username.trim();
  final pass = password;
  var auth = '';
  if (user.isNotEmpty || pass.isNotEmpty) {
    final encodedUser = Uri.encodeComponent(user);
    final encodedPass = Uri.encodeComponent(pass);
    auth = pass.isEmpty ? '$encodedUser@' : '$encodedUser:$encodedPass@';
  }
  return '$scheme://$auth$bracketed:$p';
}

/// 从旧版自由文本代理地址解析出结构化字段，兼容升级前的设置。
ProxyConfig parseProxyUrl(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return const ProxyConfig();
  var normalized = value;
  if (!normalized.contains('://')) normalized = 'http://$normalized';
  final uri = Uri.tryParse(normalized);
  if (uri == null || uri.host.isEmpty) {
    return ProxyConfig(enabled: true, host: value);
  }
  final scheme = uri.scheme.toLowerCase();
  final isSocks = scheme.startsWith('socks');
  var username = '';
  var password = '';
  final info = uri.userInfo;
  if (info.isNotEmpty) {
    final colon = info.indexOf(':');
    if (colon >= 0) {
      username = Uri.decodeComponent(info.substring(0, colon));
      password = Uri.decodeComponent(info.substring(colon + 1));
    } else {
      username = Uri.decodeComponent(info);
    }
  }
  return ProxyConfig(
    enabled: true,
    type: isSocks ? 'socks' : 'https',
    host: uri.host,
    port: uri.hasPort ? '${uri.port}' : '',
    username: username,
    password: password,
  );
}
