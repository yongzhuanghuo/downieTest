import 'dart:convert';

import 'package:downie_test/features/help/help_content.dart';
import 'package:downie_test/macos/mac_window_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('closeMenuBarPopover 调用原生 closePopover', () async {
    const channel = MethodChannel('downie4/menubar');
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


  test('openHelp 携带主题创建帮助窗口，已打开时 focusWindow 携带主题', () async {
    const channel = MethodChannel('downie4/windows');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'createWindow') return 'help-win-1';
      return null;
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final close = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onWindowClosed', {
          'windowId': 'help-win-1',
          'sessionId': 'help',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('downie4/windows', close, (_) {});
    });

    await MacWindowBridge.instance.openHelp(topic: kUgeHelpTopicId);
    expect(calls, hasLength(1));
    expect(calls.first.method, 'createWindow');
    final args = Map<String, dynamic>.from(calls.first.arguments as Map);
    expect(args['type'], 'help');
    final payload = Map<String, dynamic>.from(
      jsonDecode(args['payload'] as String) as Map,
    );
    expect(payload['type'], 'help');
    expect(payload['topic'], kUgeHelpTopicId);

    await MacWindowBridge.instance.openHelp(topic: kUgeHelpTopicId);
    expect(calls, hasLength(2));
    expect(calls.last.method, 'focusWindow');
    final focusArgs = Map<String, dynamic>.from(calls.last.arguments as Map);
    expect(focusArgs['sessionId'], 'help');
    expect(focusArgs['topic'], kUgeHelpTopicId);
  });

  test('windowCall 中 uge.help 走已注册处理器', () async {
    const channel = MethodChannel('downie4/windows');
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return call.method == 'createWindow' ? 'help-win-2' : null;
    });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      MacWindowBridge.instance.unregisterHandler('uge.help');
      final close = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onWindowClosed', {
          'windowId': 'help-win-2',
          'sessionId': 'help',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('downie4/windows', close, (_) {});
    });

    var handled = 0;
    MacWindowBridge.instance.registerHandler('uge.help', (_) async {
      handled++;
      await MacWindowBridge.instance.openHelp(topic: kUgeHelpTopicId);
      return null;
    });
    final message = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('windowCall', {
        'sessionId': 'uge-session',
        'method': 'uge.help',
        'payload': null,
      }),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('downie4/windows', message, (_) {});
    expect(handled, 1);
    expect(calls, contains('createWindow'));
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
