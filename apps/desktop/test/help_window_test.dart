import 'package:downie_test/features/help/help_content.dart';
import 'package:downie_test/features/help/help_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('帮助列表包含自定义提取主题', () {
    final topic = findHelpTopic(kUgeHelpTopicId);
    expect(topic, isNotNull);
    expect(topic!.title, '用户自定义视频提取');
    final text = topic.paragraphs.join('\n');
    expect(text, contains('地址栏'));
    expect(text, contains('图片'));
    expect(text, contains('字幕'));
    expect(text, contains('书签'));
    expect(text, contains('选项'));
  });

  test('浏览器插件帮助包含安装步骤和使用方法', () {
    final topic = findHelpTopic('浏览器插件');
    expect(topic, isNotNull);
    final text = topic!.paragraphs.join('\n');
    expect(text, contains('Chrome / Edge'));
    expect(text, contains('edge://extensions'));
    expect(text, contains('chrome://extensions'));
    expect(text, contains('about:debugging'));
    expect(text, contains('Ctrl+Shift+D'));
    expect(text, contains('始终允许'));
    expect(text, contains('重新加载'));
    expect(text, contains('Downie4'));
  });

  test('自动化帮助使用 downie4 协议与 Downie4.exe', () {
    final topic = findHelpTopic('自动化添加');
    expect(topic, isNotNull);
    final text = topic!.paragraphs.join('\n');
    expect(text, contains('downie4://'));
    expect(text, contains('Downie4.exe'));
  });

  testWidgets('HelpWindow 带 initialTopic 直接显示自定义提取说明', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HelpWindow(
          initialTopic: kUgeHelpTopicId,
          onClose: () {},
          onSupport: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('在内置浏览器中打开网页，自动捕获页面里的媒体地址。'), findsOneWidget);
    expect(find.text('用户自定义视频提取'), findsWidgets);
  });

  testWidgets('帮助窗口收到 selectTopic 后跳转并定位到自定义提取主题', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HelpWindow(onClose: () {}, onSupport: () {}),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('选择左侧主题查看使用说明，或从「快速开始」开始。'), findsOneWidget);

    ScrollableState sidebarScrollable() => tester.state<ScrollableState>(
      find.descendant(
        of: find.byType(SingleChildScrollView).first,
        matching: find.byType(Scrollable),
      ),
    );
    expect(sidebarScrollable().position.pixels, 0);

    final message = const StandardMethodCodec().encodeMethodCall(
      const MethodCall('selectTopic', kUgeHelpTopicId),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('downie4/window_bridge', message, (_) {});
    await tester.pumpAndSettle();

    expect(find.text('在内置浏览器中打开网页，自动捕获页面里的媒体地址。'), findsOneWidget);
    // 主题在列表下方，应自动滚动使其可见。
    expect(sidebarScrollable().position.pixels, greaterThan(0));
  });

  testWidgets('帮助窗口收到 openHelp 后重置搜索/关闭状态并回到首页或定位主题', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HelpWindow(
          initialTopic: kUgeHelpTopicId,
          onClose: () {},
          onSupport: () {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('在内置浏览器中打开网页，自动捕获页面里的媒体地址。'), findsOneWidget);

    Future<void> send(MethodCall call) async {
      final message = const StandardMethodCodec().encodeMethodCall(call);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('downie4/window_bridge', message, (_) {});
      await tester.pumpAndSettle();
    }

    await send(const MethodCall('openHelp', ''));
    expect(find.text('选择左侧主题查看使用说明，或从「快速开始」开始。'), findsOneWidget);

    await send(const MethodCall('openHelp', kUgeHelpTopicId));
    expect(find.text('在内置浏览器中打开网页，自动捕获页面里的媒体地址。'), findsOneWidget);
  });
}
