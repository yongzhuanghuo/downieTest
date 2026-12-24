import 'package:downie_test/core/license/license_client.dart';
import 'package:downie_test/features/about/about_window.dart';
import 'package:downie_test/features/license/license_provider.dart';
import 'package:downie_test/features/license/purchase_launcher.dart';
import 'package:downie_test/features/license/trial_window.dart';
import 'package:downie_test/macos/pages/mac_trial_lock_screen.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:downie_test/shared/branding/app_brand.dart';
import 'package:downie_test/shared/widgets/window_menu_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _buyUrl = 'https://www.downle.com.cn/buy.html';

class _FakeTrialNotifier extends TrialNotifier {
  _FakeTrialNotifier(TrialInfo? info) {
    state = AsyncValue.data(info);
  }

  @override
  Future<void> refresh() async {}

  @override
  Future<void> ensureStarted() async {}
}

TrialInfo _activeTrial() {
  return TrialInfo(
    status: 'active',
    trialEnd: DateTime.now()
        .add(const Duration(days: 12))
        .millisecondsSinceEpoch,
    daysRemaining: 12,
    canDownload: true,
  );
}

TrialInfo _expiredTrial() {
  return TrialInfo(
    status: 'expired',
    trialEnd: DateTime.now()
        .subtract(const Duration(days: 1))
        .millisecondsSinceEpoch,
    daysRemaining: 0,
    canDownload: false,
  );
}

Widget _trialHost(TrialInfo? info, {List<Override> overrides = const []}) {
  return ProviderScope(
    overrides: [
      trialProvider.overrideWith((ref) => _FakeTrialNotifier(info)),
      ...overrides,
    ],
    child: MaterialApp(
      theme: MacThemeData.forBrightness(Brightness.light),
      home: const Scaffold(
        body: SizedBox(width: 758, height: 466, child: TrialWindow()),
      ),
    ),
  );
}

void main() {
  test('AppBrand purchase URL points to the website purchase page', () {
    expect(AppBrand.purchaseUrl, _buyUrl);
    expect(Uri.parse(AppBrand.purchaseUrl).scheme, 'https');
  });

  testWidgets('trial window buy button opens buy page and keeps code entry', (
    tester,
  ) async {
    Uri? opened;
    await tester.pumpWidget(
      _trialHost(
        _activeTrial(),
        overrides: [
          purchaseUrlLauncherProvider.overrideWithValue((uri) async {
            opened = uri;
            return true;
          }),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('立即购买'), findsOneWidget);
    expect(find.text('输入许可证代码'), findsOneWidget);

    await tester.tap(find.text('立即购买'));
    await tester.pump();
    expect(opened, Uri.parse(_buyUrl));

    // 购买入口不影响原来的激活码表单。
    await tester.tap(find.text('输入许可证代码'));
    await tester.pump();
    expect(find.text('电子邮箱'), findsOneWidget);
    expect(find.text('许可证代码'), findsOneWidget);
    expect(find.text('激活许可证'), findsOneWidget);
  });

  testWidgets('expired trial window still offers buy and code entry', (
    tester,
  ) async {
    Uri? opened;
    await tester.pumpWidget(
      _trialHost(
        _expiredTrial(),
        overrides: [
          purchaseUrlLauncherProvider.overrideWithValue((uri) async {
            opened = uri;
            return true;
          }),
        ],
      ),
    );
    await tester.pump();

    expect(find.text('继续试用'), findsNothing);
    expect(find.text('立即购买'), findsOneWidget);
    expect(find.text('输入许可证代码'), findsOneWidget);

    await tester.tap(find.text('立即购买'));
    await tester.pump();
    expect(opened, Uri.parse(_buyUrl));
  });

  testWidgets('failed launch shows manual purchase URL hint', (tester) async {
    await tester.pumpWidget(
      _trialHost(
        _activeTrial(),
        overrides: [
          purchaseUrlLauncherProvider.overrideWithValue((uri) async => false),
        ],
      ),
    );
    await tester.pump();

    await tester.tap(find.text('立即购买'));
    await tester.pump();
    expect(find.textContaining('无法打开浏览器'), findsOneWidget);
    expect(find.textContaining(_buyUrl), findsOneWidget);
  });

  testWidgets('expired lock screen buy button opens buy page', (tester) async {
    Uri? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          purchaseUrlLauncherProvider.overrideWithValue((uri) async {
            opened = uri;
            return true;
          }),
        ],
        child: MaterialApp(
          theme: MacThemeData.forBrightness(Brightness.light),
          home: const Scaffold(
            body: SizedBox(
              width: 756,
              height: 360,
              child: MacTrialLockScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('立即购买'), findsOneWidget);
    expect(find.text('输入许可证代码'), findsOneWidget);
    await tester.tap(find.text('立即购买'));
    await tester.pump();
    expect(opened, Uri.parse(_buyUrl));
  });

  testWidgets('lock screen activation form uses new hints and hides helper', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: MacThemeData.forBrightness(Brightness.light),
        home: const Scaffold(
          body: SizedBox(
            width: 756,
            height: 360,
            child: MacTrialLockScreen(),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.text('输入许可证代码'));
    await tester.pump();

    expect(find.text('输入购买时使用的邮箱和许可证代码即可解锁。'), findsNothing);
    expect(find.text('请输入您的电子邮箱'), findsOneWidget);
    expect(find.text('请输入激活码'), findsOneWidget);
  });

  testWidgets('about window shows buy button for unlicensed users', (
    tester,
  ) async {
    Uri? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          purchaseUrlLauncherProvider.overrideWithValue((uri) async {
            opened = uri;
            return true;
          }),
        ],
        child: MaterialApp(
          theme: MacThemeData.forBrightness(Brightness.light),
          home: const Scaffold(
            body: SizedBox(width: 575, height: 490, child: AboutWindow()),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('购买许可证'), findsOneWidget);
    await tester.tap(find.text('购买许可证'));
    await tester.pump();
    expect(opened, Uri.parse(_buyUrl));
  });

  testWidgets('window menu shows purchase entry for unlicensed users', (
    tester,
  ) async {
    Uri? opened;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          trialProvider.overrideWith(
            (ref) => _FakeTrialNotifier(_activeTrial()),
          ),
          purchaseUrlLauncherProvider.overrideWithValue((uri) async {
            opened = uri;
            return true;
          }),
        ],
        child: MaterialApp(
          home: const Scaffold(
            body: Align(
              alignment: Alignment.topRight,
              child: WindowMenuButton(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.tap(find.byTooltip('菜单'));
    await tester.pumpAndSettle();
    final buyItem = find.text('购买 ${AppBrand.name}…');
    expect(buyItem, findsOneWidget);
    await tester.tap(buyItem);
    await tester.pumpAndSettle();
    expect(opened, Uri.parse(_buyUrl));
  });
}
