import 'package:downie_test/core/server/browser_bridge.dart';
import 'package:downie_test/core/server/browser_extension_installer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detects installed Chromium browsers on macOS with extension pages', () {
    final targets = BrowserExtensionInstaller.chromiumTargets(
      operatingSystem: 'macos',
      environment: const {'HOME': '/Users/demo'},
      exists: (path) =>
          path == '/Applications/Microsoft Edge.app' ||
          path == '/Users/demo/Applications/Google Chrome.app',
    );
    expect(targets.map((t) => t.id), ['chrome', 'edge']);
    expect(targets.first.name, 'Google Chrome');
    expect(targets.first.extensionUrl, 'chrome://extensions');
    expect(targets.last.name, 'Microsoft Edge');
    expect(targets.last.extensionUrl, 'edge://extensions');
  });

  test('detects Chromium browsers on Windows', () {
    const env = {
      'PROGRAMFILES': r'C:\Program Files',
      'PROGRAMFILES(X86)': r'C:\Program Files (x86)',
      'LOCALAPPDATA': r'C:\Users\demo\AppData\Local',
    };
    final targets = BrowserExtensionInstaller.chromiumTargets(
      operatingSystem: 'windows',
      environment: env,
      exists: (path) =>
          path == r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe' ||
          path == r'C:\Program Files\Google\Chrome\Application\chrome.exe',
    );
    expect(targets.map((t) => t.id), ['chrome', 'edge']);
    expect(targets.first.executablePath, contains('chrome.exe'));
    expect(targets.last.extensionUrl, 'edge://extensions');
  });

  test('finds Firefox and uses its extension debugging page', () {
    final mac = BrowserExtensionInstaller.firefoxTarget(
      operatingSystem: 'macos',
      environment: const {'HOME': '/Users/demo'},
      exists: (path) => path == '/Applications/Firefox.app',
    );
    expect(mac, isNotNull);
    expect(mac!.extensionUrl, 'about:debugging#/runtime/this-firefox');

    final win = BrowserExtensionInstaller.firefoxTarget(
      operatingSystem: 'windows',
      environment: const {'PROGRAMFILES': r'C:\Program Files'},
      exists: (path) =>
          path == r'C:\Program Files\Mozilla Firefox\firefox.exe',
    );
    expect(win, isNotNull);
    expect(win!.id, 'firefox');
  });

  test('platform packages point to OSS extension URLs', () {
    expect(BrowserExtensionPlatform.values, [
      BrowserExtensionPlatform.chromium,
      BrowserExtensionPlatform.firefox,
    ]);
    expect(
      BrowserBridge.extensionDownloadUrl(
        BrowserExtensionPlatform.chromium.packageName,
      ),
      'https://4kdownlebucket.oss-cn-shanghai.aliyuncs.com/extensions/Downie4-Chrome.zip',
    );
    expect(BrowserExtensionPlatform.chromium.packageName, 'Downie4-Chrome.zip');
    expect(BrowserExtensionPlatform.firefox.packageName, 'Downie4-Firefox.zip');
    expect(BrowserExtensionPlatform.chromium.id, 'chromium');
  });

  test('prefers requested Chromium browser and falls back', () {
    final targets = BrowserExtensionInstaller.chromiumTarget(
      preferredId: 'edge',
      operatingSystem: 'macos',
      environment: const {'HOME': '/Users/demo'},
      exists: (path) =>
          path == '/Applications/Google Chrome.app' ||
          path == '/Applications/Microsoft Edge.app',
    );
    expect(targets?.id, 'edge');

    final fallback = BrowserExtensionInstaller.chromiumTarget(
      preferredId: 'edge',
      operatingSystem: 'macos',
      environment: const {'HOME': '/Users/demo'},
      exists: (path) => path == '/Applications/Google Chrome.app',
    );
    expect(fallback?.id, 'chrome');
  });

  test('returns empty when no browser is installed', () {
    expect(
      BrowserExtensionInstaller.chromiumTargets(
        operatingSystem: 'macos',
        environment: const {'HOME': '/Users/demo'},
        exists: (_) => false,
      ),
      isEmpty,
    );
    expect(
      BrowserExtensionInstaller.firefoxTarget(
        operatingSystem: 'macos',
        environment: const {'HOME': '/Users/demo'},
        exists: (_) => false,
      ),
      isNull,
    );
  });
}
