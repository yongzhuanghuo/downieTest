import 'dart:convert';

import 'package:downie_test/data/models/download_task.dart';
import 'package:downie_test/features/history/history_entry.dart';
import 'package:downie_test/macos/mac_history_window_app.dart';
import 'package:downie_test/macos/mac_window_bridge.dart';
import 'package:downie_test/macos/pages/mac_history_window.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  HistoryEntry entry(
    String id,
    String title, {
    String url = 'https://example.com/watch?v=1',
    String? outputPath,
  }) {
    return HistoryEntry(
      id: id,
      url: url,
      browserUrl: url,
      title: title,
      thumbnail: '',
      extractor: 'Example',
      formatLabel: '1080P MP4',
      ext: 'mp4',
      height: 1080,
      outputPath: outputPath,
      createdAt: DateTime(2026, 12, 21, 8, 53),
      completedAt: DateTime(2026, 12, 21, 8, 53),
    );
  }

  test('HistoryEntry.fromTask 对自定义提取使用页面地址作为浏览器链接', () {
    final task = DownloadTask(
      id: 'task-1',
      url: 'https://cdn.example.com/video.mp4',
      title: '测试视频',
      thumbnail: 'https://example.com/thumb.jpg',
      extractor: 'GenericWeb',
      formatId: jsonEncode({
        'url': 'https://cdn.example.com/video.mp4',
        'kind': 'direct',
        'referer': 'https://example.com/play/1.html',
      }),
      formatLabel: '用户自定义提取 DIRECT',
      height: 0,
      ext: 'mp4',
      audioOnly: false,
      status: DownloadStatus.completed,
      outputPath: '/tmp/video.mp4',
      createdAt: DateTime(2026, 12, 21, 8, 53),
    );
    final entry = HistoryEntry.fromTask(task);
    expect(entry.url, 'https://cdn.example.com/video.mp4');
    expect(entry.openUrl, 'https://example.com/play/1.html');
    expect(entry.host, 'example.com');
    expect(HistoryEntry.fromMap(entry.toMap()).toMap(), entry.toMap());
  });

  testWidgets('历史记录窗口两列卡片并支持复制、浏览器打开、打开位置、删除', (tester) async {
    tester.view.physicalSize = const Size(940, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final copied = <String>[];
    final openedBrowser = <String>[];
    final openedLocation = <String>[];
    final deleted = <String>[];
    var cleared = false;

    final platformCalls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          platformCalls.add(call);
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: MacThemeData.forBrightness(Brightness.light),
        home: Scaffold(
          body: MacHistoryWindow(
            entries: [
              entry('1', '第一个视频', outputPath: '/tmp/deleted.mp4'),
              entry('2', '第二个视频', outputPath: '/tmp/ok.mp4'),
            ],
            onRefresh: () async {},
            onDelete: (e) async => deleted.add(e.id),
            onClearAll: () async => cleared = true,
            onOpenLocation: (e) async {
              openedLocation.add(e.id);
              return HistoryActionResult(
                ok: false,
                notFound: true,
                path: e.outputPath,
              );
            },
            onOpenInBrowser: (e) async {
              openedBrowser.add(e.id);
              return const HistoryActionResult(ok: true);
            },
          ),
        ),
      ),
    );
    await tester.pump();

    final first = tester.getTopLeft(find.text('第一个视频'));
    final second = tester.getTopLeft(find.text('第二个视频'));
    expect(first.dy, closeTo(second.dy, 0.5));
    expect(second.dx, greaterThan(first.dx));
    expect(find.byTooltip('复制链接地址'), findsNWidgets(2));
    expect(find.byTooltip('在浏览器打开视频'), findsNWidgets(2));
    expect(find.byTooltip('打开'), findsNWidgets(2));

    // 复制链接地址
    await tester.tap(find.byTooltip('复制链接地址').first);
    await tester.pump();
    final clipboardCall = platformCalls.lastWhere(
      (c) => c.method == 'Clipboard.setData',
    );
    final clipArgs = Map<String, dynamic>.from(clipboardCall.arguments as Map);
    expect(clipArgs['text'], 'https://example.com/watch?v=1');
    copied.add(clipArgs['text'] as String);
    expect(copied.single, 'https://example.com/watch?v=1');
    expect(find.text('已复制链接地址'), findsOneWidget);

    // 在浏览器打开视频
    await tester.tap(find.byTooltip('在浏览器打开视频').first);
    await tester.pump();
    expect(openedBrowser, ['1']);

    // 文件不存在时提示找不到文件
    await tester.tap(find.byTooltip('打开').first);
    await tester.pumpAndSettle();
    expect(openedLocation, ['1']);
    expect(find.text('找不到文件'), findsOneWidget);
    expect(find.textContaining('/tmp/deleted.mp4'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('找不到文件'), findsNothing);

    // 删除记录
    await tester.tap(find.byTooltip('删除记录').first);
    await tester.pump();
    expect(deleted, ['1']);

    // 搜索过滤
    await tester.enterText(find.byType(TextField), '第二个');
    await tester.pump();
    expect(find.text('第一个视频'), findsNothing);
    expect(find.text('第二个视频'), findsOneWidget);
    expect(find.text('1 条'), findsOneWidget);

    // 清空
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空').last);
    await tester.pumpAndSettle();
    expect(cleared, isTrue);
  });

  test('openHistory 以独立子窗口创建，已打开时聚焦', () async {
    const channel = MethodChannel('downie6/windows');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'createWindow') return 'history-win-1';
          return null;
        });
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      final close = const StandardMethodCodec().encodeMethodCall(
        const MethodCall('onWindowClosed', {
          'windowId': 'history-win-1',
          'sessionId': 'history',
        }),
      );
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('downie6/windows', close, (_) {});
    });

    await MacWindowBridge.instance.openHistory();
    expect(calls, hasLength(1));
    expect(calls.first.method, 'createWindow');
    final args = Map<String, dynamic>.from(calls.first.arguments as Map);
    expect(args['type'], 'history');
    expect(args['title'], '历史记录');
    expect(args['width'], 940.0);
    expect(args['height'], 600.0);
    expect(args['fullSize'], false);
    final payload = Map<String, dynamic>.from(
      jsonDecode(args['payload'] as String) as Map,
    );
    expect(payload['type'], 'history');

    await MacWindowBridge.instance.openHistory();
    expect(calls, hasLength(2));
    expect(calls.last.method, 'focusWindow');
    expect(
      Map<String, dynamic>.from(calls.last.arguments as Map)['sessionId'],
      'history',
    );
  });

  testWidgets('HistoryChildApp 从主引擎加载、转发打开位置并提示文件不存在', (tester) async {
    const channel = MethodChannel('downie6/window_bridge');
    final calls = <MethodCall>[];
    final sample = [
      entry('1', '独立窗口视频', outputPath: '/tmp/missing.mp4').toMap(),
    ];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'callMain') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            switch (args['method']) {
              case 'history.init':
                return sample;
              case 'history.reveal':
                final p = Map<String, dynamic>.from(args['payload'] as Map);
                return {'ok': false, 'notFound': true, 'path': p['path']};
              case 'history.delete':
                return <Map<String, dynamic>>[];
            }
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(const HistoryChildApp());
    await tester.pumpAndSettle();
    expect(find.text('独立窗口视频'), findsOneWidget);
    expect(calls.any((c) => c.method == 'historyReady'), isTrue);

    final initsBefore = calls
        .where(
          (c) =>
              c.method == 'callMain' &&
              (c.arguments as Map)['method'] == 'history.init',
        )
        .length;
    final open = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('openHistory'),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('downie6/window_bridge', open, (_) {});
    await tester.pumpAndSettle();
    final initsAfter = calls
        .where(
          (c) =>
              c.method == 'callMain' &&
              (c.arguments as Map)['method'] == 'history.init',
        )
        .length;
    expect(initsAfter, greaterThan(initsBefore));

    await tester.tap(find.byTooltip('打开').first);
    await tester.pumpAndSettle();
    expect(find.text('找不到文件'), findsOneWidget);
    expect(find.textContaining('/tmp/missing.mp4'), findsOneWidget);
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('删除记录').first);
    await tester.pumpAndSettle();
    expect(
      calls.any(
        (c) =>
            c.method == 'callMain' &&
            (c.arguments as Map)['method'] == 'history.delete',
      ),
      isTrue,
    );
    expect(find.text('暂无历史记录'), findsOneWidget);
  });
}
