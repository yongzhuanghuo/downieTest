import 'dart:convert';

import 'package:downie_test/macos/mac_menu_bar_app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('downie6/window_bridge');
  late String snapshot;

  setUp(() {
    snapshot = jsonEncode({
      'queue': <Map<String, dynamic>>[],
      'history': <Map<String, dynamic>>[],
      'count': 0,
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'callMain' &&
          call.arguments is Map &&
          (call.arguments as Map)['method'] == 'menubar.snapshot') {
        return snapshot;
      }
      return null;
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  testWidgets('准备中任务在悬浮框卡片里显示 loading 指示器', (tester) async {
    snapshot = jsonEncode({
      'queue': [
        {
          'id': 't1',
          'title': '云初令-可可影视',
          'meta': 'GenericWeb · MP4',
          'status': '准备中...',
          'percent': 0,
          'done': false,
          'failed': false,
          'loading': true,
        },
      ],
      'history': <Map<String, dynamic>>[],
      'count': 1,
    });

    await tester.pumpWidget(const MacMenuBarApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('准备中...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    // 释放 _PopoverHome 的周期刷新 Timer 和 spinner ticker。
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('普通下载卡片不显示 loading 指示器', (tester) async {
    snapshot = jsonEncode({
      'queue': [
        {
          'id': 't2',
          'title': '云初令-可可影视',
          'meta': 'GenericWeb · MP4',
          'status': '59% · 163B/s',
          'percent': 59,
          'done': false,
          'failed': false,
          'loading': false,
        },
      ],
      'history': <Map<String, dynamic>>[],
      'count': 1,
    });

    await tester.pumpWidget(const MacMenuBarApp());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('59% · 163B/s'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
