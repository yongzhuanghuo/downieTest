import 'package:downie_test/macos/widgets/mac_symbol.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('ellipsis.circle 回退图标绘制圆环与三个点', (tester) async {
    const channel = MethodChannel('downie4/symbols');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: MacSymbol('ellipsis.circle', color: Colors.purple),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('ellipsis-circle-fallback')),
      findsOneWidget,
    );
    final paint = tester.widget<CustomPaint>(
      find.byKey(const ValueKey('ellipsis-circle-fallback')),
    );
    expect(paint.painter, isNotNull);
  });
}
