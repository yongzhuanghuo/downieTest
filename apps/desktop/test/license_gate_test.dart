import 'package:downie_test/core/license/license_client.dart';
import 'package:downie_test/features/license/license_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FixedTrial extends TrialNotifier {
  _FixedTrial(AsyncValue<TrialInfo?> value) : super() {
    state = value;
  }
}

TrialInfo _trial({required bool active}) {
  return TrialInfo(
    status: active ? 'active' : 'expired',
    trialEnd: 0,
    daysRemaining: active ? 5 : 0,
    canDownload: active,
  );
}

void main() {
  test('试用明确到期后锁住下载入口', () {
    final container = ProviderContainer(
      overrides: [
        trialProvider.overrideWith(
          (ref) => _FixedTrial(AsyncValue.data(_trial(active: false))),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(licenseLockedProvider), isTrue);
    expect(container.read(canDownloadProvider), isFalse);
  });

  test('试用有效时不锁', () {
    final container = ProviderContainer(
      overrides: [
        trialProvider.overrideWith(
          (ref) => _FixedTrial(AsyncValue.data(_trial(active: true))),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(licenseLockedProvider), isFalse);
    expect(container.read(canDownloadProvider), isTrue);
  });

  test('试用状态未知（网络失败且无缓存）时放行', () {
    final container = ProviderContainer(
      overrides: [
        trialProvider.overrideWith(
          (ref) => _FixedTrial(AsyncValue.error('offline', StackTrace.empty)),
        ),
      ],
    );
    addTearDown(container.dispose);

    expect(container.read(licenseLockedProvider), isFalse);
    expect(container.read(canDownloadProvider), isTrue);
  });
}
