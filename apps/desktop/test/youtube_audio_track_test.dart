import 'package:flutter_test/flutter_test.dart';

import 'package:downie_test/core/engine/ytdlp_runner.dart';
import 'package:downie_test/data/models/format_option.dart';

Map<String, dynamic> videoFormat({
  required String id,
  required String ext,
  required String vcodec,
  required int height,
}) => {
  'format_id': id,
  'ext': ext,
  'video_ext': ext,
  'audio_ext': 'none',
  'vcodec': vcodec,
  'acodec': 'none',
  'protocol': 'https',
  'width': height * 16 ~/ 9,
  'height': height,
  'fps': 24,
  'filesize': 1000000,
};

Map<String, dynamic> audioFormat({
  required String id,
  required String ext,
  required String language,
  int? languagePreference,
  required int abr,
  String? note,
  String? format,
}) => {
  'format_id': id,
  'ext': ext,
  'video_ext': 'none',
  'audio_ext': ext,
  'vcodec': 'none',
  'acodec': ext == 'm4a' ? 'mp4a.40.2' : 'opus',
  'protocol': 'https',
  'language': language,
  'language_preference': languagePreference,
  'abr': abr,
  'filesize': 8000000,
  'format_note': note,
  'format': format,
};

Map<String, dynamic> combinedFormat({
  required String id,
  required int height,
  required String language,
  int? languagePreference,
  String? note,
}) => {
  'format_id': id,
  'ext': 'mp4',
  'video_ext': 'mp4',
  'audio_ext': 'mp4',
  'vcodec': 'avc1.640028',
  'acodec': 'mp4a.40.2',
  'protocol': 'm3u8_native',
  'width': height * 16 ~/ 9,
  'height': height,
  'language': language,
  'language_preference': languagePreference,
  'format_note': note,
  'format': id,
};

FormatOption videoOption(
  List<FormatOption> formats, {
  required int height,
  required String ext,
}) => formats.firstWhere(
  (f) => !f.audioOnly && f.height == height && f.ext == ext,
);

void main() {
  // 模拟 8AkKgyjnMU4：21 条配音 + 英语原声；配音码率反而更高。
  final multilingualFormats = <Map<String, dynamic>>[
    videoFormat(id: '271', ext: 'webm', vcodec: 'vp9', height: 1440),
    videoFormat(id: '400', ext: 'mp4', vcodec: 'av01.0.12M.08', height: 1440),
    audioFormat(
      id: '140-20',
      ext: 'm4a',
      language: 'en-US',
      languagePreference: 10,
      abr: 129,
      note: 'English (US) original (default), medium',
      format: '140-20 - audio only (English (US) original (default), medium)',
    ),
    audioFormat(
      id: '140-7',
      ext: 'm4a',
      language: 'it',
      languagePreference: -1,
      abr: 140,
      note: 'Italian, medium',
      format: '140-7 - audio only (Italian, medium)',
    ),
    audioFormat(
      id: '251-20',
      ext: 'webm',
      language: 'en-US',
      languagePreference: 10,
      abr: 115,
      note: 'English (US) original (default), medium',
      format: '251-20 - audio only (English (US) original (default), medium)',
    ),
    audioFormat(
      id: '251-19',
      ext: 'webm',
      language: 'it',
      languagePreference: -1,
      abr: 136,
      note: 'Italian, medium',
      format: '251-19 - audio only (Italian, medium)',
    ),
  ];

  group('YouTube 多语言音轨选择', () {
    test('配音码率更高时仍选英语原声（WebM / MP4 / MP3）', () {
      final formats = YtDlpRunner.parseFormatsForTest({
        'formats': multilingualFormats,
      });

      expect(
        videoOption(formats, height: 1440, ext: 'webm').formatId,
        '271+251-20',
      );
      expect(
        videoOption(formats, height: 1440, ext: 'mp4').formatId,
        '400+140-20',
      );
      final mp3 = formats.firstWhere((f) => f.audioOnly);
      expect(mp3.formatId, startsWith('140-20/'));
    });

    test('用户指定的音轨优先于原声', () {
      final formats = YtDlpRunner.parseFormatsForTest({
        'formats': multilingualFormats,
      }, preferredAudioTrack: 'it');

      expect(
        videoOption(formats, height: 1440, ext: 'webm').formatId,
        '271+251-19',
      );
      expect(
        videoOption(formats, height: 1440, ext: 'mp4').formatId,
        '400+140-7',
      );
      expect(
        formats.firstWhere((f) => f.audioOnly).formatId,
        startsWith('140-7/'),
      );
    });

    test('用户多个偏好标签按顺序匹配', () {
      final formats = <Map<String, dynamic>>[
        ...multilingualFormats,
        audioFormat(
          id: '140-4',
          ext: 'm4a',
          language: 'fr-FR',
          languagePreference: -1,
          abr: 100,
          note: 'French (FR), medium',
          format: '140-4 - audio only (French (FR), medium)',
        ),
      ];
      final parsed = YtDlpRunner.parseFormatsForTest({
        'formats': formats,
      }, preferredAudioTrack: 'fr, it');

      expect(
        videoOption(parsed, height: 1440, ext: 'mp4').formatId,
        '400+140-4',
      );
    });

    test('原声 DRC 音轨排在普通原声之后', () {
      final formats = <Map<String, dynamic>>[
        videoFormat(id: '271', ext: 'webm', vcodec: 'vp9', height: 1440),
        audioFormat(
          id: '251-drc',
          ext: 'webm',
          language: 'en-US',
          languagePreference: 10,
          abr: 130,
          note: 'English (US) original (default), medium, DRC',
          format: '251-drc - audio only (English (US) original, DRC)',
        ),
        audioFormat(
          id: '251-20',
          ext: 'webm',
          language: 'en-US',
          languagePreference: 10,
          abr: 115,
          note: 'English (US) original (default), medium',
          format: '251-20 - audio only (English (US) original)',
        ),
      ];
      final parsed = YtDlpRunner.parseFormatsForTest({'formats': formats});
      expect(
        videoOption(parsed, height: 1440, ext: 'webm').formatId,
        '271+251-20',
      );
    });

    test('组合 HLS 多语言流同分辨率去重时选原声', () {
      final formats = <Map<String, dynamic>>[
        combinedFormat(id: '96-0', height: 1080, language: 'it'),
        combinedFormat(
          id: '96-21',
          height: 1080,
          language: 'en-US',
          languagePreference: 10,
          note: '(original)',
        ),
      ];
      final parsed = YtDlpRunner.parseFormatsForTest({'formats': formats});
      final hd = videoOption(parsed, height: 1080, ext: 'mp4');
      expect(hd.formatId, '96-21');
      expect(hd.label, '1080p MP4');
    });

    test('组合 HLS 多语言流也尊重用户偏好的语言', () {
      final formats = <Map<String, dynamic>>[
        combinedFormat(id: '96-0', height: 1080, language: 'it'),
        combinedFormat(
          id: '96-21',
          height: 1080,
          language: 'en-US',
          languagePreference: 10,
          note: '(original)',
        ),
      ];
      final parsed = YtDlpRunner.parseFormatsForTest({
        'formats': formats,
      }, preferredAudioTrack: 'it');
      expect(videoOption(parsed, height: 1080, ext: 'mp4').formatId, '96-0');
    });

    test('没有原声/语言标记时保持按码率选择', () {
      final formats = <Map<String, dynamic>>[
        videoFormat(id: '271', ext: 'webm', vcodec: 'vp9', height: 1440),
        audioFormat(
          id: '251-a',
          ext: 'webm',
          language: 'fr',
          abr: 90,
          note: 'French, medium',
        ),
        audioFormat(
          id: '251-b',
          ext: 'webm',
          language: 'de',
          abr: 130,
          note: 'German, medium',
        ),
      ];
      final parsed = YtDlpRunner.parseFormatsForTest({'formats': formats});
      expect(
        videoOption(parsed, height: 1440, ext: 'webm').formatId,
        '271+251-b',
      );
    });

    test('compareAudioTracks 原声优先级高于 language_preference 缺省项', () {
      final original = <String, dynamic>{
        'format_id': '251-21',
        'language': 'en-US',
        'language_preference': 10,
        'format_note': 'English (US) original (default), medium',
        'abr': 115,
        'ext': 'webm',
      };
      final dubbed = <String, dynamic>{
        'format_id': '251-0',
        'language': 'it',
        'language_preference': -1,
        'format_note': 'Italian, medium',
        'abr': 136,
        'ext': 'webm',
      };
      expect(YtDlpRunner.compareAudioTracks(original, dubbed), lessThan(0));
      expect(YtDlpRunner.compareAudioTracks(dubbed, original), greaterThan(0));
    });
  });
}
