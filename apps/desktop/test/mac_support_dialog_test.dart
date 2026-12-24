import 'dart:convert';

import 'package:downie_test/features/help/support_dialog.dart';
import 'package:downie_test/macos/mac_support_window_app.dart';
import 'package:downie_test/macos/pages/mac_support_dialog.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('direct report entry opens link form with URL prefilled', (
    tester,
  ) async {
    const url = 'https://v.qq.com/x/cover/demo/vid.html';
    await tester.pumpWidget(
      MaterialApp(
        theme: MacThemeData.forBrightness(Brightness.dark),
        home: const MacSupportFlow(
          reportUrl: url,
          account: 'TencentVideo',
          initialMessage: '错误：解析超时',
          initialEmail: 'user@example.com',
        ),
      ),
    );
    await tester.pump();

    expect(find.text('我们能为您提供什么帮助？'), findsNothing);
    expect(find.text('报告链接'), findsWidgets);
    expect(find.text(url), findsOneWidget);
    expect(find.textContaining('错误：解析超时'), findsOneWidget);
    expect(find.text('user@example.com'), findsOneWidget);
  });

  testWidgets('support opens as a standalone child window', (tester) async {
    const windowChannel = MethodChannel('downie4/windows');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(windowChannel, (call) async {
          calls.add(call);
          if (call.method == 'createWindow') return 'support-win-1';
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(windowChannel, null),
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: MacThemeData.forBrightness(Brightness.light),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: ElevatedButton(
                onPressed: () => SupportDialog.show(
                  context,
                  reportUrl: 'https://v.qq.com/x/cover/demo/vid.html',
                  account: 'TencentVideo',
                  initialMessage: '错误：解析超时',
                  taskId: 'task-1',
                ),
                child: const Text('打开支持'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开支持'));
    await tester.pump();

    // 主窗口页面保持原样，支持界面由原生独立子窗口承载。
    expect(find.text('打开支持'), findsOneWidget);
    expect(find.byType(MacSupportFlow), findsNothing);

    expect(calls, hasLength(1));
    final call = calls.single;
    expect(call.method, 'createWindow');
    final args = Map<String, dynamic>.from(call.arguments as Map);
    expect(args['type'], 'support');
    expect(args['sessionId'], 'support');
    expect(args['title'], '联系支持');
    expect(args['fullSize'], isFalse);
    expect(args['width'], 791.0);
    expect(args['height'], 567.0);
    final payload = jsonDecode(args['payload'] as String) as Map;
    expect(payload['type'], 'support');
    expect(
      payload['reportUrl'],
      'https://v.qq.com/x/cover/demo/vid.html',
    );
    expect(payload['account'], 'TencentVideo');
    expect(payload['initialMessage'], '错误：解析超时');
    expect(payload['taskId'], 'task-1');
  });

  testWidgets('support child window loads account and diagnostics and closes', (
    tester,
  ) async {
    const bridgeChannel = MethodChannel('downie4/window_bridge');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridgeChannel, (call) async {
          calls.add(call);
          if (call.method == 'callMain') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            final method = args['method'];
            if (method == 'support.init') {
              return {'email': 'user@example.com'};
            }
            if (method == 'support.diagnostics') {
              return '=== 诊断信息 ===\n应用版本：4.0.21 (88)';
            }
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridgeChannel, null),
    );

    await tester.pumpWidget(
      const MacSupportWindowApp(
        reportUrl: 'https://v.qq.com/x/cover/demo/vid.html',
        account: 'TencentVideo',
        initialMessage: '错误：解析超时',
        taskId: 'task-1',
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(MacSupportFlow), findsOneWidget);
    expect(find.text('报告链接'), findsWidgets);
    expect(find.text('https://v.qq.com/x/cover/demo/vid.html'), findsOneWidget);
    expect(find.textContaining('错误：解析超时'), findsOneWidget);

    final fields = tester.widgetList<TextField>(find.byType(TextField)).toList();
    expect(fields.first.controller?.text, 'user@example.com');
    expect(
      calls.where((c) => c.method == 'callMain').map((c) {
        final args = Map<String, dynamic>.from(c.arguments as Map);
        return args['method'];
      }),
      containsAll(<String>['support.init', 'support.diagnostics']),
    );
    final diagnosticsCall = calls.firstWhere((c) {
      if (c.method != 'callMain') return false;
      final args = Map<String, dynamic>.from(c.arguments as Map);
      return args['method'] == 'support.diagnostics';
    });
    final diagnosticsArgs = Map<String, dynamic>.from(
      diagnosticsCall.arguments as Map,
    );
    expect(diagnosticsArgs['payload'], {'taskId': 'task-1'});

    await tester.tap(find.text('取消').last);
    await tester.pump();
    expect(calls.any((c) => c.method == 'closeSelf'), isTrue);
  });

  testWidgets('support child window opens help and closes itself', (
    tester,
  ) async {
    const bridgeChannel = MethodChannel('downie4/window_bridge');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(bridgeChannel, (call) async {
          calls.add(call);
          if (call.method == 'callMain') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            if (args['method'] == 'support.init') {
              return {'email': 'user@example.com'};
            }
            if (args['method'] == 'support.diagnostics') return '';
          }
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(bridgeChannel, null),
    );

    await tester.pumpWidget(
      const MacSupportWindowApp(reportUrl: 'https://example.com/v/1'),
    );
    await tester.pump();
    await tester.pump();

    await tester.tap(find.text('显示帮助'));
    await tester.pump();

    expect(
      calls.any((c) {
        if (c.method != 'callMain') return false;
        final args = Map<String, dynamic>.from(c.arguments as Map);
        return args['method'] == 'support.help';
      }),
      isTrue,
    );
    expect(calls.any((c) => c.method == 'closeSelf'), isTrue);
  });

  testWidgets('support flow fits inside a small window without overflow', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(560, 340);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: MacThemeData.forBrightness(Brightness.light),
        home: Scaffold(
          body: MacSupportFlow(
            initialEmail: 'user@example.com',
            loadDiagnostics: () async => '',
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(MacSupportFlow), findsOneWidget);
    expect(find.text('我们能为您提供什么帮助？'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
