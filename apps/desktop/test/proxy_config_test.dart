import 'package:downie_test/core/storage/proxy_config.dart';
import 'package:downie_test/core/storage/settings_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('builds HTTPS and SOCKS proxy URLs from fields', () {
    expect(
      buildProxyUrl(
        enabled: true,
        type: 'https',
        host: '127.0.0.1',
        port: '7890',
        username: '',
        password: '',
      ),
      'http://127.0.0.1:7890',
    );
    expect(
      buildProxyUrl(
        enabled: true,
        type: 'socks',
        host: '127.0.0.1',
        port: '1080',
        username: 'user',
        password: 'p@ss',
      ),
      'socks5://user:p%40ss@127.0.0.1:1080',
    );
    expect(
      buildProxyUrl(
        enabled: false,
        type: 'https',
        host: '127.0.0.1',
        port: '7890',
        username: '',
        password: '',
      ),
      isEmpty,
    );
    expect(
      buildProxyUrl(
        enabled: true,
        type: 'https',
        host: '',
        port: '7890',
        username: '',
        password: '',
      ),
      isEmpty,
    );
    expect(
      buildProxyUrl(
        enabled: true,
        type: 'https',
        host: '127.0.0.1',
        port: '99999',
        username: '',
        password: '',
      ),
      isEmpty,
    );
    expect(
      buildProxyUrl(
        enabled: true,
        type: 'https',
        host: '::1',
        port: '7890',
        username: '',
        password: '',
      ),
      'http://[::1]:7890',
    );
  });

  test('parses legacy proxy strings into structured fields', () {
    final socks = parseProxyUrl('socks5://user:pass@127.0.0.1:1080');
    expect(socks.enabled, isTrue);
    expect(socks.type, 'socks');
    expect(socks.host, '127.0.0.1');
    expect(socks.port, '1080');
    expect(socks.username, 'user');
    expect(socks.password, 'pass');

    final http = parseProxyUrl('http://127.0.0.1:7890');
    expect(http.enabled, isTrue);
    expect(http.type, 'https');
    expect(http.host, '127.0.0.1');
    expect(http.port, '7890');

    expect(parseProxyUrl('').enabled, isFalse);
  });

  test('round-trips structured proxy settings through AppSettings', () {
    final settings = AppSettings.defaults.copyWith(
      proxyEnabled: true,
      proxyType: 'socks',
      proxyHost: 'proxy.local',
      proxyPort: '1080',
      proxyUsername: 'alice',
      proxyPassword: 'secret',
    );
    expect(settings.proxy, 'socks5://alice:secret@proxy.local:1080');
    final restored = AppSettings.fromMap(settings.toMap());
    expect(restored.proxyEnabled, isTrue);
    expect(restored.proxyType, 'socks');
    expect(restored.proxyHost, 'proxy.local');
    expect(restored.proxyPort, '1080');
    expect(restored.proxyUsername, 'alice');
    expect(restored.proxyPassword, 'secret');
    expect(restored.proxy, settings.proxy);
  });

  test('keeps legacy proxy setting readable and disabling clears proxy URL', () {
    final legacy = AppSettings.fromMap({'proxy': 'http://127.0.0.1:7890'});
    expect(legacy.proxyEnabled, isTrue);
    expect(legacy.proxyHost, '127.0.0.1');
    expect(legacy.proxyPort, '7890');
    expect(legacy.proxy, 'http://127.0.0.1:7890');

    final disabled = legacy.copyWith(proxyEnabled: false);
    expect(disabled.proxyEnabled, isFalse);
    expect(disabled.proxy, isEmpty);
    expect(disabled.proxyHost, '127.0.0.1');
  });
}
