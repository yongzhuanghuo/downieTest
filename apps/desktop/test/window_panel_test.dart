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

  testWidgets('非模态浮层里的下拉菜单应该浮在浮层之上', (tester) async {
    var changed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showWindowPanel<void>(
                  context: context,
                  title: '测试',
                  width: 400,
                  height: 300,
                  nonModal: true,
                  child: ListView(
                    children: [
                      DropdownButtonFormField<int>(
                        initialValue: 0,
                        items: const [
                          DropdownMenuItem(value: 0, child: Text('自动选择最佳画质')),
                          DropdownMenuItem(value: 1, child: Text('限制到 4K')),
                        ],
                        onChanged: (_) => changed = true,
                      ),
                    ],
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('自动选择最佳画质'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();

    // 菜单项必须在浮层之上、可点击；旧实现里菜单被浮层的 OverlayEntry 盖住。
    expect(find.text('限制到 4K').hitTestable(), findsOneWidget);
    await tester.tap(find.text('限制到 4K').hitTestable());
    await tester.pumpAndSettle();
    expect(changed, isTrue);
  });

  testWidgets('非模态浮层里的对话框应该浮在浮层之上', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showWindowPanel<void>(
                  context: context,
                  title: '测试',
                  width: 400,
                  height: 300,
                  nonModal: true,
                  child: Builder(
                    builder: (inner) => TextButton(
                      onPressed: () => showDialog<void>(
                        context: inner,
                        builder: (_) => const AlertDialog(
                          title: Text('浮层里的对话框'),
                        ),
                      ),
                      child: const Text('打开对话框'),
                    ),
                  ),
                ),
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开对话框'));
    await tester.pumpAndSettle();

    expect(find.text('浮层里的对话框').hitTestable(), findsOneWidget);
  });
}
