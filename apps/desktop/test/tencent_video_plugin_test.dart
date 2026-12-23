import 'package:downie_test/core/engine/ytdlp_runner.dart';
import 'package:downie_test/core/sites/plugin_registry.dart';
import 'package:downie_test/core/sites/plugins/tencent_video_plugin.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TencentVideoPlugin', () {
    test('识别 cover/page/query 链接并提取 cid/vid', () {
      final cover = TencentVideoPlugin.parseIdentifiers(
        Uri.parse(
          'https://v.qq.com/x/cover/mzc002007pslg8t/s41024cmzf8.html'
          '?url_from=share&ptag=share_41_11',
        ),
      );
      expect(cover, isNotNull);
      expect(cover!.cid, 'mzc002007pslg8t');
      expect(cover.vid, 's41024cmzf8');

      final page = TencentVideoPlugin.parseIdentifiers(
        Uri.parse('https://v.qq.com/x/page/s41024cmzf8.html'),
      );
      expect(page!.cid, isNull);
      expect(page.vid, 's41024cmzf8');

      final mobile = TencentVideoPlugin.parseIdentifiers(
        Uri.parse(
          'https://m.v.qq.com/x/m/play?cid=mzc002007pslg8t&vid=s41024cmzf8',
        ),
      );
      expect(mobile!.cid, 'mzc002007pslg8t');
      expect(mobile.vid, 's41024cmzf8');
    });

    test('移动播放页统一转成 yt-dlp 支持的桌面页', () {
      final uri = Uri.parse(
        'https://m.v.qq.com/x/m/play?cid=mzc002007pslg8t&vid=s41024cmzf8',
      );
      expect(
        TencentVideoPlugin.ytDlpUrlFor(uri, 's41024cmzf8'),
        'https://v.qq.com/x/page/s41024cmzf8.html',
      );
    });

    test('从移动页提取标题、时长和封面', () {
      const html =
          '<html><head><title>【腾讯视频】 小猪呆呆 01</title>'
          '<meta itemprop="image" content="//puui.qpic.cn/vpic_cover/'
          's41024cmzf8/s41024cmzf8_hz.jpg/496"></head><body>'
          '<script>window.__PINIA__={"global":{},"videoInfo":{'
          '"c_title_detail":"第01话","duration":"81",'
          '"ext_info":{"video_duration":"81"},'
          '"title":"呆呆第一次进城，又闯祸了_01","vid":"s41024cmzf8"}}'
          '</script></body></html>';
      final meta = TencentVideoPlugin.parseMobilePageHtml(html);
      expect(meta.title, '呆呆第一次进城，又闯祸了_01');
      expect(meta.duration, 81);
      expect(
        meta.cover,
        'https://puui.qpic.cn/vpic_cover/s41024cmzf8/s41024cmzf8_hz.jpg/496',
      );
    });

    test('没有 videoInfo 时回退到页面标题', () {
      final meta = TencentVideoPlugin.parseMobilePageHtml(
        '<html><head><title>【腾讯视频】 小猪呆呆 01</title></head></html>',
      );
      expect(meta.title, '小猪呆呆 01');
    });

    test('注册表将腾讯视频链接交给腾讯插件', () {
      final plugin = PluginRegistry.instance.find(
        'https://v.qq.com/x/cover/mzc002007pslg8t/s41024cmzf8.html',
      );
      expect(plugin, isNotNull);
      expect(plugin!.id, 'TencentVideo');
      expect(isTencentVideoUrl('https://v.qq.com/x/cover/a/b.html'), isTrue);
      expect(isTencentVideoUrl('https://youtube.com/watch?v=a'), isFalse);
    });

    test('VQQ 无 codec 的 m3u8_native 组合格式不会被过滤', () {
      final json = <String, dynamic>{
        'formats': [
          {
            'format_id': 'hd-0',
            'ext': 'mp4',
            'protocol': 'm3u8_native',
            'width': 864,
            'height': 486,
            'vcodec': null,
            'acodec': null,
            'video_ext': 'mp4',
            'audio_ext': 'none',
            'format_note': '480P',
          },
          {
            'format_id': 'hd-1',
            'ext': 'mp4',
            'protocol': 'm3u8_native',
            'width': 864,
            'height': 486,
            'vcodec': null,
            'acodec': null,
            'video_ext': 'mp4',
            'audio_ext': 'none',
            'format_note': '480P',
          },
          {
            'format_id': 'shd-0',
            'ext': 'mp4',
            'protocol': 'm3u8_native',
            'width': 1280,
            'height': 720,
            'vcodec': null,
            'acodec': null,
            'video_ext': 'mp4',
            'audio_ext': 'none',
            'format_note': '720P',
          },
          {
            'format_id': 'shd-1',
            'ext': 'mp4',
            'protocol': 'm3u8_native',
            'width': 1280,
            'height': 720,
            'vcodec': null,
            'acodec': null,
            'video_ext': 'mp4',
            'audio_ext': 'none',
            'format_note': '720P',
          },
        ],
      };
      final formats = YtDlpRunner.parseFormatsForTest(json);
      expect(formats.map((f) => f.formatId), ['shd-0', 'hd-0']);
      expect(formats.map((f) => f.height), [720, 486]);
      expect(formats.map((f) => f.label), ['720p MP4', '480p MP4']);
      expect(formats.every((f) => f.needsMerge), isFalse);
    });
  });
}
