import 'dart:convert';

import 'package:downie_test/core/sites/plugin_registry.dart';
import 'package:downie_test/core/sites/plugins/freedrama_plugin.dart';
import 'package:flutter_test/flutter_test.dart';

const _episodeUrl =
    'https://freedrama.ai/zh-cn/show/the-thief-who-stole-my-heart-fd256ba9/1';

void main() {
  test('matches freedrama episode URLs and wins over generic fallback', () {
    final registry = PluginRegistry.instance.find(_episodeUrl);
    expect(registry?.id, 'Freedrama');

    final plugin = FreedramaPlugin();
    expect(plugin.matches(Uri.parse(_episodeUrl), _episodeUrl), isTrue);
    expect(
      plugin.matches(
        Uri.parse('https://freedrama.ai/en/show/other-slug-1234abcd/12'),
        'https://freedrama.ai/en/show/other-slug-1234abcd/12',
      ),
      isTrue,
    );
    expect(
      plugin.matches(
        Uri.parse('https://freedrama.ai/zh-cn/browse'),
        'https://freedrama.ai/zh-cn/browse',
      ),
      isFalse,
    );
    expect(
      plugin.matches(
        Uri.parse('https://example.com/show/x/1'),
        'https://example.com/show/x/1',
      ),
      isFalse,
    );
  });

  test('parses ordinal, series prefix and locale from the URL', () {
    final uri = Uri.parse(_episodeUrl);
    expect(FreedramaPlugin.ordinalFromUri(uri), 1);
    expect(FreedramaPlugin.seriesPrefixFromUri(uri), 'fd256ba9');
    expect(FreedramaPlugin.localeFromUri(uri), 'zh-CN');
    expect(
      FreedramaPlugin.ordinalFromUri(Uri.parse('https://freedrama.ai/show/x-1/7')),
      7,
    );
  });

  test('extracts the series UUID matching the slug prefix', () {
    const html = '''
      <img src="https://cdn/series/aaaaaaaa-1111-2222-3333-444444444444/x.jpg">
      <meta property="og:image"
        content="https://freedrama.ai/api/share-card/fd256ba9-320e-48a5-901f-63c0675045c7?l=zh-CN">
    ''';
    expect(
      FreedramaPlugin.seriesUuidFromHtml(html, 'fd256ba9'),
      'fd256ba9-320e-48a5-901f-63c0675045c7',
    );
    expect(FreedramaPlugin.seriesUuidFromHtml('no uuid', 'fd256ba9'), isNull);
  });

  test('builds sorted HLS formats from the playback response', () {
    final playback = <String, dynamic>{
      'episodeId': 'a903338c-cb26-46ef-a2c9-7c57027943de',
      'durationS': 264,
      'renditions': [
        {
          'height': 960,
          'width': 540,
          'bandwidth': 1659973,
          'url': 'https://cdn.freedrama.ai/960/index.m3u8?token=1',
          'expiresAt': 1797219060,
        },
        {
          'height': 1920,
          'width': 1080,
          'bandwidth': 3611629,
          'url': 'https://cdn.freedrama.ai/1920/index.m3u8?token=1',
          'expiresAt': 1797219060,
        },
      ],
    };

    final formats = FreedramaPlugin.formatsFromPlayback(
      playback,
      pageUrl: _episodeUrl,
      cookie: 'a=b',
      lang: 'zh-CN',
    );

    expect(formats, hasLength(2));
    expect(formats.first.height, 1080);
    expect(formats.first.label, contains('1080p'));
    expect(formats.last.height, 540);
    expect(formats.last.label, contains('540p'));

    final spec = jsonDecode(formats.first.formatId) as Map<String, dynamic>;
    expect(spec['kind'], 'hls');
    expect(spec['url'], 'https://cdn.freedrama.ai/1920/index.m3u8?token=1');
    expect(spec['referer'], _episodeUrl);
    expect(spec['cookie'], 'a=b');
    expect(spec['episodeId'], 'a903338c-cb26-46ef-a2c9-7c57027943de');
    expect(spec['height'], 1080);
    expect(spec['expiresAt'], 1797219060);
  });

  test('empty playback yields no formats', () {
    expect(
      FreedramaPlugin.formatsFromPlayback(
        const {'renditions': []},
        pageUrl: _episodeUrl,
        cookie: '',
        lang: 'zh-CN',
      ),
      isEmpty,
    );
  });
}
