import 'package:downie_test/core/storage/settings_storage.dart';
import 'package:downie_test/data/models/download_task.dart';
import 'package:downie_test/data/models/format_option.dart';
import 'package:downie_test/data/models/video_info.dart';
import 'package:downie_test/features/downloads/download_provider.dart';
import 'package:downie_test/features/downloads/quick_add.dart';
import 'package:downie_test/features/home/home_provider.dart';
import 'package:downie_test/features/license/license_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDownloads extends DownloadListNotifier {
  _FakeDownloads(super.ref, super.initial) : super.test();

  bool? downloadSubtitles;
  String? subtitleLangs;

  @override
  Future<String> addPlaceholder(String url, {String title = ''}) async =>
      'ph-1';

  @override
  Future<void> setPlaceholderStatus(
    String id,
    DownloadStatus status, {
    String? title,
    String? error,
  }) async {}

  @override
  Future<void> remove(String id) async {}

  @override
  Future<bool> startDownload({
    required VideoInfo videoInfo,
    required FormatOption format,
    String? placeholderId,
    bool downloadSubtitles = false,
    String subtitleLangs = '',
    bool downloadCover = false,
    int throttleKbps = 0,
    String? titleOverride,
    String? destinationDir,
    PostprocessingMode? postprocessing,
  }) async {
    this.downloadSubtitles = downloadSubtitles;
    this.subtitleLangs = subtitleLangs;
    return true;
  }
}

class _YouTubeParse extends ParseNotifier {
  @override
  Future<void> parse(String url) async {
    state = ParseState(
      status: ParseStatus.success,
      videoInfo: VideoInfo(
        url: url,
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
      ),
    );
  }
}

void main() {
  setUp(() async {
    await SettingsStorage.instance.save(AppSettings.defaults);
  });

  testWidgets('添加 YouTube 链接时弹字幕语言框，选定语言写入任务', (tester) async {
    late _FakeDownloads downloads;
    late BuildContext ctx;
    late WidgetRef ref;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          canDownloadProvider.overrideWithValue(true),
          parseProvider.overrideWith((_) => _YouTubeParse()),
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
      'https://youtu.be/mvFrmsDw_0Y',
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(find.text('Downie 发现了几个字幕，需要你选择一个'), findsOneWidget);
    await tester.tap(
      find.text('中文（简体） ← 英语 (自动生成) (Autotranslated)'),
    );
    await tester.pump();
    await tester.tap(find.text('选择'));
    await tester.pumpAndSettle();

    expect(await future, QuickAddResult.added);
    expect(downloads.downloadSubtitles, isTrue);
    expect(downloads.subtitleLangs, 'zh-Hans');
  });
}
