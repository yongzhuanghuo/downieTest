import 'dart:io';

import 'package:downie_test/core/storage/uge_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('uge_store_test_');
    UgeStore.instance.debugUseFile(File('${dir.path}/uge_state.json'));
  });

  tearDown(() async {
    UgeStore.instance.debugUseFile(null);
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  });

  test('默认选项与参考实现一致', () {
    const prefs = UgePreferences();
    expect(prefs.mergeHlsStreams, isTrue);
    expect(prefs.compatibilityLayer, isTrue);
    expect(prefs.muted, isFalse);
    expect(prefs.sidebarVisible, isTrue);
    expect(prefs.popupsEnabled, isFalse);
    expect(prefs.warnOnClose, isTrue);
    expect(prefs.imageClearingMode, 0);
    final parsed = UgePreferences.fromJson(const {});
    expect(parsed.compatibilityLayer, isTrue);
    expect(parsed.mergeHlsStreams, isTrue);
  });

  test('persists bookmarks, history and preferences across reload', () async {
    final store = UgeStore.instance;
    await store.ensureLoaded();
    await store.saveBookmarks([
      const UgeBookmark(
        name: '云初令',
        url: 'https://www.kkys20.com/detail/431409.html',
        pageTitle: '云初令-可可影视',
      ),
    ]);
    await store.setPreferences(
      store.state.preferences.copyWith(
        userAgentMode: 'custom',
        customUserAgent: 'MyUA/1.0',
        compatibilityLayer: true,
        mergeHlsStreams: false,
      ),
    );
    await store.recordHistory(
      url: 'https://example.com/play/1',
      title: '第一集',
      host: 'example.com',
      now: DateTime(2026, 12, 19, 10),
    );
    await store.recordHistory(
      url: 'https://example.com/play/2',
      title: '第二集',
      host: 'example.com',
      now: DateTime(2026, 12, 19, 11),
    );

    // 重新加载文件
    store.debugUseFile(File('${dir.path}/uge_state.json'));
    await store.ensureLoaded();
    expect(store.state.bookmarks, hasLength(1));
    expect(store.state.bookmarks.first.name, '云初令');
    expect(store.state.preferences.userAgentMode, 'custom');
    expect(store.state.preferences.customUserAgent, 'MyUA/1.0');
    expect(store.state.preferences.compatibilityLayer, isTrue);
    expect(store.state.preferences.mergeHlsStreams, isFalse);
    expect(store.state.history, hasLength(2));
    expect(store.state.history.first.url, 'https://example.com/play/2');
  });

  test('history dedupes URL and updates title; search matches url/title/host',
      () async {
    final store = UgeStore.instance;
    await store.ensureLoaded();
    await store.recordHistory(
      url: 'https://example.com/page',
      title: '',
      host: 'example.com',
      now: DateTime(2026, 1, 1),
    );
    await store.updateHistoryTitle(
      url: 'https://example.com/page',
      title: '更新后的标题',
    );
    await store.recordHistory(
      url: 'https://example.com/page',
      title: '更新后的标题',
      host: 'example.com',
      now: DateTime(2026, 1, 2),
    );
    expect(store.state.history, hasLength(1));
    expect(store.state.history.first.title, '更新后的标题');
    expect(store.searchHistory('更新').single.url, 'https://example.com/page');
    expect(store.searchHistory('example').single.host, 'example.com');

    await store.clearHistory();
    expect(store.state.history, isEmpty);
  });

  test('skips non-http history and caps history length', () async {
    final store = UgeStore.instance;
    await store.ensureLoaded();
    await store.recordHistory(
      url: 'about:blank',
      title: 'blank',
      host: '',
    );
    await store.recordHistory(
      url: 'file:///tmp/x',
      title: 'local',
      host: '',
    );
    expect(store.state.history, isEmpty);
    for (var i = 0; i < UgeStore.maxHistory + 5; i++) {
      await store.recordHistory(
        url: 'https://example.com/$i',
        title: 'page $i',
        host: 'example.com',
      );
    }
    expect(store.state.history.length, UgeStore.maxHistory);
  });
}
