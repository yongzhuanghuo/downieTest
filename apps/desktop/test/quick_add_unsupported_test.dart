import 'package:downie_test/data/models/download_task.dart';
import 'package:downie_test/features/downloads/download_provider.dart';
import 'package:downie_test/features/downloads/quick_add.dart';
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

void main() {
  testWidgets('解析失败回调触发，选择自定义提取时移除失败占位卡片', (tester) async {
    late _FakeDownloads downloads;
    var parseFailed = 0;
    late BuildContext ctx;
    late WidgetRef ref;
    String? sessionId;

    const nativeChannel = MethodChannel('downie6/windows');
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
    expect(
      downloads.events,
      contains('status:failed:解析失败，请检查链接是否正确'),
    );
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
        .handlePlatformMessage('downie6/windows', message, (_) {});
    await tester.pump();
    expect(await future, QuickAddResult.failed);
  });
}
