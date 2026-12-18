import 'package:downie_test/macos/mac_window_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('closeMenuBarPopover 调用原生 closePopover', () async {
    const channel = MethodChannel('downie6/menubar');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await MacWindowBridge.instance.closeMenuBarPopover();
    expect(calls, ['closePopover']);
  });

  test('解析子窗口 uge.add 的嵌套 media payload', () {
    final media = parseUgeAddMediaPayload({
      'media': {
        'url': 'https://cdn.example.com/index.m3u8?sign=1',
        'kind': 'hls',
        'pageUrl': 'https://example.com/play/1.html',
        'title': '云初令-可可影视',
        'referer': 'https://example.com/play/1.html',
        'cookie': 'a=1',
        'userAgent': 'Safari',
      },
    });
    expect(media, isNotNull);
    expect(media!.url, 'https://cdn.example.com/index.m3u8?sign=1');
    expect(media.kind, 'hls');
    expect(media.title, '云初令-可可影视');
    expect(media.referer, 'https://example.com/play/1.html');
    expect(media.userAgent, 'Safari');
  });

  test('兼容平铺的媒体 payload', () {
    final media = parseUgeAddMediaPayload({
      'url': 'https://cdn.example.com/a.mp4',
      'kind': 'direct',
    });
    expect(media?.url, 'https://cdn.example.com/a.mp4');
    expect(media?.kind, 'direct');
  });

  test('地址为空或 payload 非法时返回 null', () {
    expect(parseUgeAddMediaPayload({'media': {'url': ''}}), isNull);
    expect(parseUgeAddMediaPayload({'url': ''}), isNull);
    expect(parseUgeAddMediaPayload({'media': 'oops'}), isNull);
    expect(parseUgeAddMediaPayload(null), isNull);
    expect(parseUgeAddMediaPayload('not-a-map'), isNull);
  });
}
