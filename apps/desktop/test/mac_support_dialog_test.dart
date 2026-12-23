import 'package:downie_test/macos/pages/mac_support_dialog.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:flutter/material.dart';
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
        ),
      ),
    );
    await tester.pump();

    expect(find.text('我们能为您提供什么帮助？'), findsNothing);
    expect(find.text('报告链接'), findsWidgets);
    expect(find.text(url), findsOneWidget);
    expect(find.textContaining('错误：解析超时'), findsOneWidget);
  });
}
