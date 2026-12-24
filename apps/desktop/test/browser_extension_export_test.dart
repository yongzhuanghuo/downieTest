import 'dart:convert';
import 'dart:io';

import 'package:downie_test/core/server/browser_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('exports Downie-style extension without popup or token', () async {
    final dir = await BrowserBridge.exportExtension();
    final manifest =
        jsonDecode(await File('$dir/manifest.json').readAsString())
            as Map<String, dynamic>;
    expect(manifest['manifest_version'], 3);
    expect(manifest['background']['service_worker'], 'background.js');
    expect(manifest['action'].containsKey('default_popup'), isFalse);
    expect(manifest['permissions'], contains('contextMenus'));
    final background = await File('$dir/background.js').readAsString();
    expect(background, contains("const SCHEME = 'downie4'"));
    expect(background, contains('XUOpenLink'));
    expect(background, contains('chrome.contextMenus'));
    expect(background, contains('chrome.action.onClicked'));
    expect(await File('$dir/options.html').exists(), isTrue);
    expect(await File('$dir/icons/icon128.png').length(), greaterThan(100));
    expect(await File('$dir/popup.html').exists(), isFalse);
    expect(await File('$dir/popup.js').exists(), isFalse);
  });

  test('exports extension into a chosen parent folder', () async {
    final parent = Directory.systemTemp.createTempSync('downie-ext-export-');
    addTearDown(() => parent.deleteSync(recursive: true));
    final dir = await BrowserBridge.exportExtension(parentDir: parent.path);
    expect(dir, endsWith('Downie Extension'));
    expect(await File('$dir/manifest.json').exists(), isTrue);
    expect(await File('$dir/background.js').exists(), isTrue);
    expect(await File('$dir/icons/icon128.png').exists(), isTrue);
  });
}
