import 'package:downie_test/shared/widgets/window_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('WindowPanel renders title and child', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WindowPanel(
            title: '测试窗口',
            width: 360,
            height: 240,
            child: const Text('内容'),
          ),
        ),
      ),
    );

    expect(find.text('测试窗口'), findsOneWidget);
    expect(find.text('内容'), findsOneWidget);
  });

  testWidgets('non-modal panel keeps background tappable', (tester) async {
    var taps = 0;
    late BuildContext panelContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              panelContext = context;
              return Align(
                alignment: Alignment.topLeft,
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text('背景按钮'),
                ),
              );
            },
          ),
        ),
      ),
    );

    final future = showWindowPanel<void>(
      context: panelContext,
      title: '非模态窗口',
      width: 240,
      height: 160,
      nonModal: true,
      child: const Text('面板内容'),
    );
    await tester.pumpAndSettle();

    expect(find.text('非模态窗口'), findsOneWidget);
    expect(find.text('面板内容'), findsOneWidget);

    // 浮层没有全屏遮挡，背景按钮仍可点击。
    await tester.tap(find.text('背景按钮'));
    await tester.pump();
    expect(taps, 1);

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('非模态窗口'), findsNothing);
    await future;
  });
}
