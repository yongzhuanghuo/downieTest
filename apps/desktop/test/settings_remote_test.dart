import 'package:downie_test/core/storage/settings_storage.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AppSettings toMap/fromMap 往返保持全部字段', () {
    final source = AppSettings.defaults.copyWith(
      downloadDir: '/tmp/videos',
      maxConcurrent: 7,
      themeMode: 2,
      autoStart: true,
      proxy: 'socks5://127.0.0.1:7891',
      defaultPostprocessing: 2,
      defaultDownloadSubtitles: true,
      defaultDownloadCover: true,
      historyDays: 30,
      searchEngine: 2,
      cookiesFromBrowser: 'chrome',
      browserBridgeEnabled: true,
      browserBridgeToken: 'abc123',
      subtitleLangs: 'zh,en',
      filenameTemplate: '{title}-{id}',
      playSounds: false,
      preferredAudioFormat: 'm4a',
    );
    final restored = AppSettings.fromMap(source.toMap());
    expect(restored.downloadDir, '/tmp/videos');
    expect(restored.maxConcurrent, 7);
    expect(restored.themeMode, 2);
    expect(restored.autoStart, isTrue);
    expect(restored.proxy, 'socks5://127.0.0.1:7891');
    expect(restored.defaultPostprocessing, 2);
    expect(restored.defaultDownloadSubtitles, isTrue);
    expect(restored.defaultDownloadCover, isTrue);
    expect(restored.historyDays, 30);
    expect(restored.searchEngine, 2);
    expect(restored.cookiesFromBrowser, 'chrome');
    expect(restored.browserBridgeEnabled, isTrue);
    expect(restored.browserBridgeToken, 'abc123');
    expect(restored.subtitleLangs, 'zh,en');
    expect(restored.filenameTemplate, '{title}-{id}');
    expect(restored.playSounds, isFalse);
    expect(restored.preferredAudioFormat, 'm4a');
  });

  test('远程模式保存通过回调转发给主引擎', () async {
    AppSettings? forwarded;
    SettingsStorage.instance.configureRemote(
      onSave: (settings) async => forwarded = settings,
    );
    final next = AppSettings.defaults.copyWith(proxy: 'http://127.0.0.1:7890');
    await SettingsStorage.instance.save(next);
    expect(forwarded?.proxy, 'http://127.0.0.1:7890');
    expect(SettingsStorage.instance.current.proxy, 'http://127.0.0.1:7890');
  });
}
