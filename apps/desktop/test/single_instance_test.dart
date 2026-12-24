import 'package:downie_test/core/platform/single_instance.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('incoming stream supports remounting and multiple listeners', () async {
    expect(SingleInstance.incoming.isBroadcast, isTrue);

    final first = SingleInstance.incoming.listen((_) {});
    await first.cancel();
    final second = SingleInstance.incoming.listen((_) {});
    final third = SingleInstance.incoming.listen((_) {});
    await second.cancel();
    await third.cancel();
    expect(SingleInstance.takePendingIncoming(), isEmpty);
  });
}
