import 'dart:convert';

import 'package:downie_test/features/preferences/preferences_window.dart';
import 'package:downie_test/macos/mac_window_bridge.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('偏好设置以独立子窗口创建，已打开时聚焦而不是嵌套', () async {
    const channel = MethodChannel('downie6/windows');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'createWindow') return 'prefs-win-1';
          return null;
        });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final close = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onWindowClosed', {
          'windowId': 'prefs-win-1',
          'sessionId': 'preferences',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('downie6/windows', close, (_) {});
    });

    // 菜单/快捷键最终通过桥入口创建独立窗口。
    await MacWindowBridge.instance.openPreferences();
    expect(calls, hasLength(1));
    expect(calls.first.method, 'createWindow');
    final args = Map<String, dynamic>.from(calls.first.arguments as Map);
    expect(args['type'], 'preferences');
    expect(args['title'], '偏好设置');
    expect(args['width'], 940.0);
    expect(args['height'], 630.0);
    expect(args['fullSize'], false);
    final payload = Map<String, dynamic>.from(
      jsonDecode(args['payload'] as String) as Map,
    );
    expect(payload['type'], 'preferences');

    await MacWindowBridge.instance.openPreferences();
    expect(calls, hasLength(2));
    expect(calls.last.method, 'focusWindow');
    final focusArgs = Map<String, dynamic>.from(calls.last.arguments as Map);
    expect(focusArgs['sessionId'], 'preferences');
  });

  testWidgets('偏好设置独立窗口 940×630 下布局完整不溢出', (tester) async {
    tester.view.physicalSize = const Size(940, 630);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MacThemeData.forBrightness(Brightness.light),
          home: const Scaffold(
            body: SizedBox(width: 940, height: 630, child: PreferencesWindow()),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('设置'), findsOneWidget);
    expect(find.text('家长控制与隐私'), findsOneWidget);

    await tester.tap(find.text('浏览器扩展').last);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Chrome'), findsOneWidget);

    await tester.tap(find.text('后处理').last);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('自定义脚本'), findsOneWidget);
  });
}
