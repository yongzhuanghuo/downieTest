import 'package:downie_test/core/storage/settings_storage.dart';
import 'package:downie_test/macos/mac_preferences_window_app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('偏好设置子窗口从主引擎同步设置并转发修改', (tester) async {
    const channel = MethodChannel('downie4/window_bridge');
    final calls = <MethodCall>[];
    final initial = AppSettings.defaults.copyWith(
      maxConcurrent: 5,
      proxy: 'http://127.0.0.1:7890',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'callMain') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            if (args['method'] == 'prefs.init') return initial.toMap();
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(const PreferencesChildApp());
    await tester.pumpAndSettle();

    expect(find.text('设置'), findsOneWidget);
    expect(
      calls.where((c) => c.method == 'callMain').map((c) {
        final args = Map<String, dynamic>.from(c.arguments as Map);
        return args['method'];
      }),
      contains('prefs.init'),
    );
    expect(calls.any((c) => c.method == 'prefsReady'), isTrue);

    // 切到代理服务器页：旧版 proxy 地址会还原为 HTTPS 主机/端口字段。
    await tester.tap(find.text('代理服务器').last);
    await tester.pumpAndSettle();
    expect(find.text('使用代理服务器'), findsOneWidget);
    final hostField = find.descendant(
      of: find.byKey(const ValueKey('proxy-host')),
      matching: find.byType(TextField),
    );
    expect(hostField, findsOneWidget);
    expect(tester.widget<TextField>(hostField).controller?.text, '127.0.0.1');
    // 切换为 SOCKS 并修改端口，通过 prefs.save 同步给主引擎。
    await tester.tap(find.text('HTTPS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOCKS').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('proxy-port')),
        matching: find.byType(TextField),
      ),
      '7891',
    );
    await tester.pumpAndSettle();
    final save = calls.lastWhere((c) {
      if (c.method != 'callMain') return false;
      final args = Map<String, dynamic>.from(c.arguments as Map);
      return args['method'] == 'prefs.save';
    });
    final saveArgs = Map<String, dynamic>.from(save.arguments as Map);
    final payload = Map<String, dynamic>.from(saveArgs['payload'] as Map);
    expect(payload['proxy'], 'socks5://127.0.0.1:7891');
    expect(payload['proxyEnabled'], isTrue);
    expect(payload['proxyType'], 'socks');
    expect(payload['proxyHost'], '127.0.0.1');
    expect(payload['proxyPort'], '7891');
    expect(payload['maxConcurrent'], 5);

    // 再次打开（复用隐藏窗口）应重新拉取主引擎设置。
    final before = calls.where((c) {
      if (c.method != 'callMain') return false;
      final args = Map<String, dynamic>.from(c.arguments as Map);
      return args['method'] == 'prefs.init';
    }).length;
    final open = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('openPrefs'),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('downie4/window_bridge', open, (_) {});
    await tester.pumpAndSettle();
    final after = calls.where((c) {
      if (c.method != 'callMain') return false;
      final args = Map<String, dynamic>.from(c.arguments as Map);
      return args['method'] == 'prefs.init';
    }).length;
    expect(after, greaterThan(before));
  });
}
