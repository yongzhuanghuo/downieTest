import 'package:downie_test/data/models/download_task.dart';
import 'package:downie_test/features/downloads/download_provider.dart';
import 'package:downie_test/features/downloads/quick_add.dart';
import 'package:downie_test/features/downloads/site_login_prompt.dart';
import 'package:downie_test/features/home/home_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDownloads extends DownloadListNotifier {
  _FakeDownloads(super.ref, super.initial) : super.test();

  final events = <String>[];

  @override
  Future<String> addPlaceholder(String url, {String title = ''}) async {
    events.add('addPlaceholder');
    return 'ph-1';
  }

  @override
  Future<void> setPlaceholderStatus(
    String id,
    DownloadStatus status, {
    String? title,
    String? error,
  }) async {
    events.add('status:${status.name}:${error ?? ''}');
  }

  @override
  Future<void> remove(String id) async {
    events.add('remove:$id');
  }
}

class _FailingParse extends ParseNotifier {
  @override
  Future<void> parse(String url) async {
    state = const ParseState(
      status: ParseStatus.error,
      error: '解析失败，请检查链接是否正确',
    );
  }
}

class _LoginFailingParse extends ParseNotifier {
  final String? error;
  final bool loginAttempted;

  _LoginFailingParse({this.error, this.loginAttempted = false});

  @override
  Future<void> parse(String url) async {
    state = ParseState(
      status: ParseStatus.error,
      error: error ?? loginRequiredMessage(url),
      loginAttempted: loginAttempted,
    );
  }
}

void main() {
  testWidgets('解析失败回调触发，选择自定义提取时移除失败占位卡片', (tester) async {
    late _FakeDownloads downloads;
    var parseFailed = 0;
    late BuildContext ctx;
    late WidgetRef ref;
    String? sessionId;

    const nativeChannel = MethodChannel('downie4/windows');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, (call) async {
          if (call.method == 'createWindow') {
            final args = Map<String, dynamic>.from(call.arguments as Map);
            sessionId = args['sessionId'] as String?;
            return 'win-1';
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          parseProvider.overrideWith((_) => _FailingParse()),
          downloadListProvider.overrideWith((ref) {
            downloads = _FakeDownloads(ref, const []);
            return downloads;
          }),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, r, _) {
              ctx = context;
              ref = r;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    final future = quickAddText(
      ctx,
      ref,
      'https://www.kkys20.com/detail/431409.html',
      onParseFailed: () => parseFailed++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(parseFailed, 1);
    expect(downloads.events, contains('status:failed:解析失败，请检查链接是否正确'));
    expect(find.text('尝试使用「用户自定义提取」'), findsOneWidget);

    await tester.tap(find.text('尝试使用「用户自定义提取」'));
    await tester.pump();
    await tester.pump();

    expect(downloads.events, contains('remove:ph-1'));
    expect(sessionId, isNotNull);

    // 关闭自定义提取会话，让挂起的 quickAddText Future 正常结束。
    final message = const StandardMethodCodec().encodeMethodCall(
      MethodCall('windowCall', {
        'sessionId': sessionId,
        'method': 'uge.closed',
        'payload': {'pending': <dynamic>[]},
      }),
    );
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage('downie4/windows', message, (_) {});
    await tester.pump();
    expect(await future, QuickAddResult.failed);
  });

  testWidgets('登录/风控失败不弹不支持的链接对话框也不自动打开自定义提取', (tester) async {
    late _FakeDownloads downloads;
    var parseFailed = 0;
    late BuildContext ctx;
    late WidgetRef ref;

    const nativeChannel = MethodChannel('downie4/windows');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, (call) async {
          fail('登录失败时不应打开自定义提取窗口: ${call.method}');
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          parseProvider.overrideWith((_) => _LoginFailingParse()),
          downloadListProvider.overrideWith((ref) {
            downloads = _FakeDownloads(ref, const []);
            return downloads;
          }),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, r, _) {
              ctx = context;
              ref = r;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    final future = quickAddText(
      ctx,
      ref,
      'https://www.youtube.com/watch?v=ybG_s3-KsyQ&t=460s',
      onParseFailed: () => parseFailed++,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(parseFailed, 1);
    expect(
      downloads.events,
      contains(contains('status:failed:YouTube 风控要求登录/验证')),
    );
    expect(find.text('尝试使用「用户自定义提取」'), findsNothing);
    expect(await future, QuickAddResult.failed);
  });

  testWidgets('登录成功重试后的其它解析失败也不会跳到自定义提取', (tester) async {
    late _FakeDownloads downloads;
    late BuildContext ctx;
    late WidgetRef ref;

    const nativeChannel = MethodChannel('downie4/windows');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, (call) async {
          fail('登录重试失败后不应打开自定义提取窗口: ${call.method}');
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          parseProvider.overrideWith(
            (_) => _LoginFailingParse(
              error: '解析失败，请检查链接是否正确',
              loginAttempted: true,
            ),
          ),
          downloadListProvider.overrideWith((ref) {
            downloads = _FakeDownloads(ref, const []);
            return downloads;
          }),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, r, _) {
              ctx = context;
              ref = r;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    final future = quickAddText(
      ctx,
      ref,
      'https://www.youtube.com/watch?v=ybG_s3-KsyQ&t=460s',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('尝试使用「用户自定义提取」'), findsNothing);
    expect(await future, QuickAddResult.failed);
    expect(downloads.events, contains('status:failed:解析失败，请检查链接是否正确'));
  });

  testWidgets('非 YouTube 链接解析超时会弹不支持的链接对话框（对齐 Downie）', (tester) async {
    late _FakeDownloads downloads;
    late BuildContext ctx;
    late WidgetRef ref;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          parseProvider.overrideWith(
            (_) => _LoginFailingParse(error: '解析超时，请检查网络或代理后重试'),
          ),
          downloadListProvider.overrideWith((ref) {
            downloads = _FakeDownloads(ref, const []);
            return downloads;
          }),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, r, _) {
              ctx = context;
              ref = r;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    final future = quickAddText(
      ctx,
      ref,
      'https://cloud.wwgd888.com/courseInfo?id=6b1126d7b0ad2c4d79595a4a&exclusiveId=0e8ogs',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('尝试使用「用户自定义提取」'), findsOneWidget);
    expect(downloads.events, contains('status:failed:解析超时，请检查网络或代理后重试'));

    await tester.tap(find.text('忽略'));
    await tester.pumpAndSettle();
    expect(await future, QuickAddResult.failed);
  });

  testWidgets('解析超时不会弹不支持的链接对话框，也不会自动打开自定义提取', (tester) async {
    late _FakeDownloads downloads;
    late BuildContext ctx;
    late WidgetRef ref;

    const nativeChannel = MethodChannel('downie4/windows');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(nativeChannel, (call) async {
          fail('解析超时不应打开自定义提取窗口: ${call.method}');
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(nativeChannel, null);
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          parseProvider.overrideWith(
            (_) => _LoginFailingParse(error: '解析超时，请检查网络或代理后重试'),
          ),
          downloadListProvider.overrideWith((ref) {
            downloads = _FakeDownloads(ref, const []);
            return downloads;
          }),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, r, _) {
              ctx = context;
              ref = r;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    final future = quickAddText(
      ctx,
      ref,
      'https://www.youtube.com/watch?v=ybG_s3-KsyQ&t=460s',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('尝试使用「用户自定义提取」'), findsNothing);
    expect(await future, QuickAddResult.failed);
    expect(downloads.events, contains('status:failed:解析超时，请检查网络或代理后重试'));
  });
}
