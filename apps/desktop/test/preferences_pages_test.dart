import 'package:downie_test/core/sites/custom_integration.dart';
import 'package:downie_test/core/storage/settings_storage.dart';
import 'package:downie_test/features/preferences/custom_integrations_pane.dart';
import 'package:downie_test/features/preferences/preferences_window.dart';
import 'package:downie_test/macos/theme/mac_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pumpPrefs(WidgetTester tester) async {
  tester.view.physicalSize = const Size(940, 630);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: MacThemeData.forBrightness(Brightness.light),
        home: const Scaffold(
          body: SizedBox(width: 940, height: 630, child: PreferencesWindow()),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _tapSidebar(WidgetTester tester, String label) async {
  final target = find.text(label);
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      100,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(target.last);
  await tester.pumpAndSettle();
  await tester.tap(target.last);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await SettingsStorage.instance.save(AppSettings.defaults);
  });

  testWidgets('字幕、音频与封面页面包含实际可用选项', (tester) async {
    await SettingsStorage.instance.save(
      AppSettings.defaults.copyWith(
        subtitleLangs: 'zh-Hans,en',
        preferredAudioTrack: 'ja',
        preferredAudioFormat: 'm4a',
        defaultDownloadSubtitles: true,
        defaultDownloadCover: true,
      ),
    );
    await _pumpPrefs(tester);
    await _tapSidebar(tester, '字幕、音频与封面');
    expect(tester.takeException(), isNull);

    expect(find.text('下载字幕'), findsOneWidget);
    expect(find.text('保持原格式'), findsOneWidget);
    expect(find.text('包括自动生成的字幕'), findsOneWidget);
    expect(find.text('不再询问字幕语言（直接跳过）'), findsOneWidget);
    expect(find.text('字幕下载模式'), findsOneWidget);
    expect(find.text('单个模式'), findsOneWidget);
    expect(find.text('多个模式'), findsOneWidget);
    expect(find.text('自动选择字幕标记为:'), findsOneWidget);
    expect(find.text('自动选择音频标记为：'), findsOneWidget);
    expect(find.text('纯音频下载格式'), findsOneWidget);

    expect(
      find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == 'zh-Hans',
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is TextField && w.controller?.text == 'ja',
      ),
      findsOneWidget,
    );

    // 添加字幕标签后写回设置。
    await tester.tap(find.byTooltip('添加').first);
    await tester.pump();
    final emptyField = find.byWidgetPredicate(
      (w) =>
          w is TextField &&
          (w.controller?.text ?? '').isEmpty &&
          (w.decoration?.hintText ?? '').contains('zh-Hans'),
    );
    expect(emptyField, findsOneWidget);
    await tester.enterText(emptyField, 'fr');
    await tester.pump();
    expect(SettingsStorage.instance.current.subtitleLangs, contains('fr'));
    expect(SettingsStorage.instance.current.subtitleLangs, contains('zh-Hans'));

    // 封面默认开关与下载卡片一致（页面可滚动）。
    final contentScrollable = find.descendant(
      of: find.byKey(const ValueKey('subtitles-audio-scroll')),
      matching: find.byType(Scrollable),
    );
    final scrollState = tester.state<ScrollableState>(contentScrollable.first);
    scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.text('下载封面'), findsOneWidget);
    await tester.tap(find.text('下载封面'));
    await tester.pump();
    expect(SettingsStorage.instance.current.defaultDownloadCover, isFalse);
  });

  testWidgets('支持网站页面加载完整站点列表并保存站点覆盖', (tester) async {
    await _pumpPrefs(tester);
    await _tapSidebar(tester, '支持网站');
    await tester.pumpAndSettle(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);

    expect(find.text('共支持 774 个网站'), findsOneWidget);
    expect(find.text('10 play'), findsOneWidget);
    expect(find.text('10play.com.au'), findsOneWidget);
    expect(find.text('所有网站'), findsOneWidget);
    expect(find.text('下载字幕'), findsOneWidget);
    expect(find.text('包括自动生成的字幕'), findsOneWidget);
    expect(find.text('强制重新编码HLS和DASH流'), findsOneWidget);
    expect(find.text('使用本地 M3U8 (HLS) 下载引擎'), findsOneWidget);
    expect(find.text('启用分块下载'), findsOneWidget);
    expect(find.text('最大同时下载任务数'), findsOneWidget);
    expect(find.text('画质选择'), findsOneWidget);

    // 切到选中站点（默认第一项 10 play）的「启用分块下载」
    await tester.tap(find.text('启用分块下载'));
    await tester.pumpAndSettle();
    final options =
        SettingsStorage.instance.current.siteOptions['10 play|10play.com.au'];
    expect(options?.chunkedDownloads, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('搜索引擎开关与代理服务器表单按 Downie 4 布局工作', (tester) async {
    await _pumpPrefs(tester);
    await _tapSidebar(tester, '搜索引擎');
    expect(find.text('Soundcloud'), findsOneWidget);
    expect(find.text('TED'), findsWidgets);
    expect(find.text('Vimeo'), findsOneWidget);
    expect(find.text('YouTube'), findsOneWidget);
    await tester.tap(find.text('YouTube'));
    await tester.pumpAndSettle();
    expect(
      SettingsStorage.instance.current.disabledSearchEngines,
      contains('youtube'),
    );

    await _tapSidebar(tester, '代理服务器');
    expect(find.text('使用代理服务器'), findsOneWidget);
    expect(find.text('主机'), findsNothing);
    // 开启时需要确认警告。
    await tester.tap(find.text('使用代理服务器'));
    await tester.pumpAndSettle();
    expect(find.textContaining('错误的代理服务器设置可能导致意外的行为且不能下载任何东西'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(SettingsStorage.instance.current.proxyEnabled, isFalse);
    expect(find.text('主机'), findsNothing);

    await tester.tap(find.text('使用代理服务器'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('继续'));
    await tester.pumpAndSettle();
    expect(find.text('类型'), findsOneWidget);
    expect(find.text('主机'), findsOneWidget);
    expect(find.text('端口'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);

    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('proxy-host')),
        matching: find.byType(TextField),
      ),
      '127.0.0.1',
    );
    await tester.pump();
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('proxy-port')),
        matching: find.byType(TextField),
      ),
      '7890',
    );
    await tester.pumpAndSettle();
    final settings = SettingsStorage.instance.current;
    expect(settings.proxyEnabled, isTrue);
    expect(settings.proxy, 'http://127.0.0.1:7890');
    expect(tester.takeException(), isNull);
  });

  testWidgets('自定义集成页面为左右两栏编辑器并支持切换执行类型', (tester) async {
    final memory = _MemoryIntegrations([
      const CustomIntegration(
        id: 'demo',
        name: '示例站点',
        urlRegex: r'^https?://example\.com/',
        js: '',
        executionType: IntegrationExecutionType.resourceDetection,
        resourceDetectionMatch: 'playlist.m3u8',
      ),
    ]);
    tester.view.physicalSize = const Size(720, 630);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [customIntegrationsProvider.overrideWith(() => memory)],
        child: MaterialApp(
          theme: MacThemeData.forBrightness(Brightness.light),
          home: const Scaffold(
            body: SizedBox(
              width: 720,
              height: 630,
              child: CustomIntegrationsPane(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    expect(find.text('示例站点'), findsWidgets);
    expect(find.text(r'^https?://example\.com/'), findsWidgets);
    expect(find.text('名称:'), findsOneWidget);
    expect(find.text('URL Regex:'), findsOneWidget);
    expect(find.text('执行类型:'), findsOneWidget);
    expect(find.text('匹配选项'), findsOneWidget);
    expect(find.text('匹配类型'), findsOneWidget);
    expect(find.text('字面文本'), findsOneWidget);
    expect(find.text('匹配范围'), findsOneWidget);
    expect(find.text('完整 URL'), findsOneWidget);
    expect(find.text('下载选项'), findsOneWidget);
    expect(find.text('限制连接数'), findsOneWidget);

    // 切换执行类型到 JavaScript，显示延迟和代码编辑器。
    await tester.tap(find.text('资源检测'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('JavaScript').last);
    await tester.pumpAndSettle();
    expect(find.text('加载后延迟：'), findsOneWidget);
    expect(find.byKey(const ValueKey('integration-code')), findsOneWidget);
    expect(
      memory.items.single.executionType,
      IntegrationExecutionType.javaScript,
    );

    // 添加菜单创建新集成。
    await tester.tap(find.byTooltip('添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建新的'));
    await tester.pumpAndSettle();
    expect(memory.items, hasLength(2));
    expect(tester.takeException(), isNull);
  });
}

class _MemoryIntegrations extends CustomIntegrationsNotifier {
  _MemoryIntegrations(this.items);

  List<CustomIntegration> items;

  @override
  Future<List<CustomIntegration>> build() async => items;

  @override
  Future<void> upsert(CustomIntegration item) async {
    final next = List<CustomIntegration>.of(items);
    final index = next.indexWhere((e) => e.id == item.id);
    if (index >= 0) {
      next[index] = item;
    } else {
      next.add(item);
    }
    items = next;
    state = AsyncData(List.unmodifiable(next));
  }

  @override
  Future<void> remove(String id) async {
    items = items.where((e) => e.id != id).toList();
    state = AsyncData(List.unmodifiable(items));
  }

  @override
  Future<void> appendImported(List<CustomIntegration> imported) async {
    items = [...items, ...imported];
    state = AsyncData(List.unmodifiable(items));
  }
}
