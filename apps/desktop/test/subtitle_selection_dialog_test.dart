import 'package:downie_test/core/storage/settings_storage.dart';
import 'package:downie_test/data/models/format_option.dart';
import 'package:downie_test/data/models/video_info.dart';
import 'package:downie_test/features/downloads/subtitle_selection_dialog.dart';
import 'package:downie_test/features/settings/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

VideoInfo _info() => VideoInfo(
  url: 'https://youtu.be/mvFrmsDw_0Y',
  title: 'Test video',
  duration: 60,
  uploader: 'Uploader',
  thumbnail: '',
  extractor: 'Youtube',
  videoId: 'mvFrmsDw_0Y',
  formats: const [
    FormatOption(
      formatId: '137+140',
      label: '1080p MP4',
      height: 1080,
      ext: 'mp4',
    ),
  ],
  rawJson: {
    'subtitles': <String, dynamic>{},
    'automatic_captions': {
      'en': [
        {
          'ext': 'json3',
          'url':
              'https://www.youtube.com/api/timedtext?v=x&lang=en&fmt=json3',
          'name': 'English',
        },
      ],
      'zh-Hans': [
        {
          'ext': 'json3',
          'url':
              'https://www.youtube.com/api/timedtext?v=x&lang=en&tlang=zh-Hans&fmt=json3',
          'name': 'Chinese (Simplified)',
        },
      ],
    },
  },
);

void main() {
  setUp(() async {
    await SettingsStorage.instance.save(AppSettings.defaults);
  });

  testWidgets('弹出字幕语言选择框，选中中文后返回 zh-Hans', (tester) async {
    final settings = SettingsNotifier();
    // 需要用按钮触发，避免直接 await 阻塞测试帧。
    late WidgetRef ref;
    late BuildContext ctx;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsProvider.overrideWith((_) => settings)],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                ref = r;
                ctx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    final future = chooseSubtitlesForVideo(ctx, ref, _info());
    await tester.pumpAndSettle();

    expect(find.text('Downie 发现了几个字幕，需要你选择一个'), findsOneWidget);
    expect(find.text('Test video'), findsOneWidget);
    expect(find.text('英语 (自动生成)'), findsOneWidget);
    expect(
      find.text('中文（简体） ← 英语 (自动生成) (Autotranslated)'),
      findsOneWidget,
    );

    await tester.tap(
      find.text('中文（简体） ← 英语 (自动生成) (Autotranslated)'),
    );
    await tester.pump();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();

    final result = await future;
    expect(result.downloadSubtitles, isTrue);
    expect(result.subtitleLangs, 'zh-Hans');
    expect(settings.state.subtitleLangs, isEmpty);
  });

  testWidgets('勾选记住后保存语言并自动匹配', (tester) async {
    final settings = SettingsNotifier();
    late WidgetRef ref;
    late BuildContext ctx;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsProvider.overrideWith((_) => settings)],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                ref = r;
                ctx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    final future = chooseSubtitlesForVideo(ctx, ref, _info());
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('中文（简体） ← 英语 (自动生成) (Autotranslated)'),
    );
    await tester.pump();
    await tester.tap(find.text('记住这个选择'));
    await tester.pump();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();
    expect((await future).subtitleLangs, 'zh-Hans');
    expect(settings.state.subtitleLangs, startsWith('zh-Hans'));
    expect(settings.state.skipSubtitlePrompt, isFalse);

    // 再次添加同类型视频时不再弹框，直接自动选择记住的语言。
    final second = chooseSubtitlesForVideo(ctx, ref, _info());
    await tester.pumpAndSettle();
    expect(find.text('Downie 发现了几个字幕，需要你选择一个'), findsNothing);
    final secondResult = await second;
    expect(secondResult.downloadSubtitles, isTrue);
    expect(secondResult.subtitleLangs, 'zh-Hans');
  });

  testWidgets('勾选记住并跳过后续不再询问字幕', (tester) async {
    final settings = SettingsNotifier();
    late WidgetRef ref;
    late BuildContext ctx;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [settingsProvider.overrideWith((_) => settings)],
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, r, _) {
                ref = r;
                ctx = context;
                return const SizedBox.shrink();
              },
            ),
          ),
        ),
      ),
    );

    final future = chooseSubtitlesForVideo(ctx, ref, _info());
    await tester.pumpAndSettle();
    await tester.tap(find.text('记住这个选择'));
    await tester.pump();
    await tester.tap(find.text('跳过'));
    await tester.pumpAndSettle();
    final result = await future;
    expect(result.downloadSubtitles, isFalse);
    expect(settings.state.skipSubtitlePrompt, isTrue);
  });
}
