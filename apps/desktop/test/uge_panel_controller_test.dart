import 'package:downie_test/features/downloads/web_capture_dialog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    final current = UgePanelController.instance.current;
    if (current != null) {
      UgePanelController.instance.close(current, null);
    }
  });

  test('open/close completes the future with pending media', () async {
    final request = UgePanelRequest(url: 'https://example.com');
    final future = UgePanelController.instance.open(request);
    expect(UgePanelController.instance.isOpen, isTrue);

    final pending = <CapturedMedia>[];
    UgePanelController.instance.close(request, pending);

    expect(await future, same(pending));
    expect(UgePanelController.instance.isOpen, isFalse);
  });

  test('opening a new request completes the previous one with null', () async {
    final first = UgePanelRequest(url: 'https://a.example');
    final second = UgePanelRequest(url: 'https://b.example');
    final firstFuture = UgePanelController.instance.open(first);
    final secondFuture = UgePanelController.instance.open(second);

    expect(await firstFuture, isNull);
    expect(UgePanelController.instance.current, same(second));

    UgePanelController.instance.close(second, null);
    await secondFuture;
  });

  test('requestClose delegates to the registered handler', () {
    final request = UgePanelRequest(url: 'https://example.com');
    var closed = 0;
    request.closeHandler = () => closed++;
    UgePanelController.instance.open(request);

    UgePanelController.instance.requestClose();

    expect(closed, 1);
  });
}
