import 'package:downie_test/features/preferences/preferences_window.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:downie_test/macos/widgets/mac_window_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('偏好设置在主窗口内以浮层打开，主窗口保持可见且尺寸不变', (tester) async {
    tester.view.physicalSize = const Size(720, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: MacThemeData.forBrightness(Brightness.light),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('主窗口内容'),
                    TextButton(
                      onPressed: () => PreferencesWindow.show(context),
                      child: const Text('打开偏好设置'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开偏好设置'));
    await tester.pumpAndSettle();

    expect(find.byType(PreferencesWindow), findsOneWidget);
    expect(find.text('偏好设置'), findsOneWidget);
    expect(find.text('主窗口内容'), findsOneWidget);
    expect(tester.getSize(find.byType(MacWindowPanel)), const Size(688, 568));

    // 较窄弹框里切换到浏览器扩展页不应溢出。
    await tester.tap(find.text('浏览器扩展').last);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Chrome'), findsOneWidget);

    // 点标题栏红点关闭，回到主窗口。
    final panelTopLeft = tester.getTopLeft(find.byType(MacWindowPanel));
    await tester.tapAt(panelTopLeft + const Offset(18, 16));
    await tester.pumpAndSettle();
    expect(find.byType(PreferencesWindow), findsNothing);
    expect(find.text('主窗口内容'), findsOneWidget);
  });
}
