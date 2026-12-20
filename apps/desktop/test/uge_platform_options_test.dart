import 'package:downie_test/features/downloads/web_capture_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Windows 自定义提取不显示 macOS User-Agent 选项', () {
    expect(ugeUaModesForPlatform(isMacOS: false), ['chrome', 'ios', 'custom']);
    expect(ugeUaModesForPlatform(isMacOS: false), isNot(contains('macos')));
  });

  test('macOS 保留 macOS/iOS/Chrome/自定义选项', () {
    expect(
      ugeUaModesForPlatform(isMacOS: true),
      ['macos', 'ios', 'chrome', 'custom'],
    );
  });
}
