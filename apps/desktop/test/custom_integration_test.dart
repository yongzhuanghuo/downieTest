import 'dart:convert';

import 'package:downie_test/core/sites/custom_integration.dart';
import 'package:downie_test/core/sites/dci_format.dart';
import 'package:flutter_test/flutter_test.dart';

const _integration = CustomIntegration(
  id: 'vjbgm',
  name: 'vjbgm 音乐',
  urlRegex: r'^https?://(www\.)?vjbgm\.com/detail/',
  userAgent: 'Mozilla/5.0 Test',
  postLoadDelayMs: 800,
  js: "window.downie.reportDownload({url: document.title});"
      "window.downie.reportDone();",
  enabled: true,
  updatedAt: 123,
);

void main() {
  test('matches URL regex and ignores disabled or invalid rules', () {
    expect(_integration.matches('https://www.vjbgm.com/detail/77211'), isTrue);
    expect(_integration.matches('https://vjbgm.com/detail/1'), isTrue);
    expect(_integration.matches('https://other.com/detail/1'), isFalse);
    expect(_integration.copyWith(enabled: false).matches('https://vjbgm.com/detail/1'), isFalse);
    expect(
      _integration.copyWith(urlRegex: '[invalid').matches('https://vjbgm.com/'),
      isFalse,
    );
    expect(_integration.copyWith(urlRegex: '').hasValidRegex, isFalse);
    expect(_integration.hasValidRegex, isTrue);
  });

  test('JSON round-trip preserves fields', () {
    final encoded = CustomIntegrationsStore.encodeItems([_integration]);
    final decoded = CustomIntegrationsStore.decodeItems(encoded);
    expect(decoded, hasLength(1));
    final item = decoded.single;
    expect(item.id, 'vjbgm');
    expect(item.name, 'vjbgm 音乐');
    expect(item.urlRegex, _integration.urlRegex);
    expect(item.userAgent, 'Mozilla/5.0 Test');
    expect(item.postLoadDelayMs, 800);
    expect(item.js, _integration.js);
    expect(item.enabled, isTrue);
    expect(item.updatedAt, 123);
  });

  test('corrupt stored JSON returns empty list', () {
    expect(CustomIntegrationsStore.decodeItems('{not-json'), isEmpty);
    expect(CustomIntegrationsStore.decodeItems('{"a":1}'), isEmpty);
    expect(CustomIntegrationsStore.decodeItems('[{"name":"no id"}]'), isEmpty);
  });

  test('report parsing accepts objects and JSON strings', () {
    expect(
      CustomIntegrationReport.fromJson(
        '{"url":"https://cdn.example.com/a.mp3","title":"A"}',
      )?.url,
      'https://cdn.example.com/a.mp3',
    );
    expect(
      CustomIntegrationReport.fromJson({'url': 'ftp://x/a.mp3'}),
      isNull,
    );
    expect(CustomIntegrationReport.fromJson({'url': ''}), isNull);
    expect(CustomIntegrationReport.fromJson('nope'), isNull);
    expect(
      CustomIntegrationReport.fromJson(
        {'url': '/media/a.mp3'},
        baseUrl: 'https://vjbgm.com/detail/77211',
      )?.url,
      'https://vjbgm.com/media/a.mp3',
    );
  });

  test('builds a GenericWeb audio format from the first valid report', () {
    final info = videoInfoFromIntegration(
      pageUrl: 'https://www.vjbgm.com/detail/77211',
      pageTitle: '体育激情',
      reports: const [
        CustomIntegrationReport(url: 'https://cdn.example.com/no-kind'),
        CustomIntegrationReport(
          url: 'https://cdn.example.com/music/77211.mp3',
          title: '摇滚 运动',
          preview: 'https://cdn.example.com/cover.jpg',
        ),
      ],
      userAgent: 'UA',
      cookie: 'a=b',
      extractor: 'GenericWeb',
    );
    expect(info, isNotNull);
    expect(info!.title, '摇滚 运动');
    expect(info.thumbnail, 'https://cdn.example.com/cover.jpg');
    expect(info.extractor, 'GenericWeb');
    expect(info.formats, hasLength(1));
    expect(info.formats.single.ext, 'mp3');
    expect(info.formats.single.label, contains('AUDIO'));
    final spec =
        jsonDecode(info.formats.single.formatId) as Map<String, dynamic>;
    expect(spec['kind'], 'audio');
    expect(spec['url'], 'https://cdn.example.com/music/77211.mp3');
    expect(spec['referer'], 'https://www.vjbgm.com/detail/77211');
    expect(spec['cookie'], 'a=b');
    expect(spec['userAgent'], 'UA');
  });

  test('falls back to page title and returns null without valid media', () {
    final info = videoInfoFromIntegration(
      pageUrl: 'https://example.com/watch/1',
      pageTitle: '页面标题',
      reports: const [
        CustomIntegrationReport(url: 'https://cdn.example.com/index.m3u8'),
      ],
      userAgent: '',
      cookie: '',
      extractor: 'GenericWeb',
    );
    expect(info!.title, '页面标题');
    expect(info.formats.single.ext, 'mp4');

    expect(
      videoInfoFromIntegration(
        pageUrl: 'https://example.com/watch/1',
        pageTitle: '',
        reports: const [CustomIntegrationReport(url: 'https://x/unknown')],
        userAgent: '',
        cookie: '',
        extractor: 'GenericWeb',
      ),
      isNull,
    );
  });

  pluginFeatureTests();
}

// ---- 插件升级：资源检测、Downie .dci 导入、qualities 上报 ----

const _stageDci = r'''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>code</key>
	<string></string>
	<key>executionType</key>
	<string>resourceDetection</string>
	<key>identifier</key>
	<string>B7CF62FA-E8EF-43AE-861A-A044F98E6E5B</string>
	<key>isFromOnlineRegistry</key>
	<false/>
	<key>name</key>
	<string>Stage+</string>
	<key>postLoadDelay</key>
	<integer>0</integer>
	<key>resourceDetectionMatch</key>
	<string>playlist.m3u8</string>
	<key>resourceDetectionMatching</key>
	<string>literal</string>
	<key>resourceDetectionScope</key>
	<string>lastPathComponent</string>
	<key>urlRegex</key>
	<string>^https://[^/]+\.stage-plus.com/video/vod_concert/*</string>
	<key>userAgent</key>
	<string>Test UA</string>
	<key>version</key>
	<string>1.0.0</string>
</dict>
</plist>''';

const _downieDci = r'''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
	<key>code</key>
	<string>var u = document.querySelector(&quot;video&quot;).src;
window.downie.reportDownload({&quot;qualities&quot;:[{&quot;url&quot;:u,&quot;height&quot;:720}]});
window.downie.reportDone();</string>
	<key>identifier</key>
	<string>F15951D9-53C6-4941-8F5C-F659654E6AD0</string>
	<key>name</key>
	<string>EggHead.io</string>
	<key>urlRegex</key>
	<string>^https?://([^/]+\.)?egghead\.io/lessons/(?P&lt;ID&gt;[^/]+)/?$</string>
	<key>version</key>
	<string>1.0.2</string>
</dict>
</plist>''';

void pluginFeatureTests() {
  test('normalizes Downie named regex group and captures ID', () {
    final item = customIntegrationFromDci(_downieDci)!;
    expect(item.id, 'F15951D9-53C6-4941-8F5C-F659654E6AD0');
    expect(item.name, 'EggHead.io');
    expect(item.executionType, IntegrationExecutionType.javaScript);
    expect(
      item.matches('https://egghead.io/lessons/git-only-commit'),
      isTrue,
    );
    expect(item.captureId('https://egghead.io/lessons/git-only-commit'),
        'git-only-commit');
    expect(item.hasValidRegex, isTrue);
  });

  test('parses resource detection .dci and matches URL / last path', () {
    final item = customIntegrationFromDci(_stageDci)!;
    expect(item.name, 'Stage+');
    expect(item.executionType, IntegrationExecutionType.resourceDetection);
    expect(item.resourceDetectionScope, ResourceDetectionScope.lastPathComponent);
    expect(item.resourceDetectionMatching, ResourceDetectionMatching.literal);
    expect(item.resourceDetectionMatch, 'playlist.m3u8');
    expect(item.version, '1.0.0');
    expect(item.js, isEmpty);
    expect(
      item.matchesResource(
        'https://cdn.example.com/abc/playlist.m3u8?sign=123',
      ),
      isTrue,
    );
    expect(
      item.matchesResource('https://cdn.example.com/abc/video.m3u8'),
      isFalse,
    );
    expect(
      item.matches('https://www.stage-plus.com/video/vod_concert_ABC'),
      isTrue,
    );

    final regexItem = item.copyWith(
      resourceDetectionScope: ResourceDetectionScope.fullURL,
      resourceDetectionMatching: ResourceDetectionMatching.regex,
      resourceDetectionMatch: r'/playlist\.m3u8(\?|$)',
    );
    expect(
      regexItem.matchesResource(
        'https://cdn.example.com/abc/playlist.m3u8?sign=123',
      ),
      isTrue,
    );
    expect(
      regexItem.matchesResource(
        'https://cdn.example.com/abc/not-playlist.m3u8',
      ),
      isFalse,
    );
  });

  test('.dci export round-trips and import accepts single JSON', () {
    final item = customIntegrationFromDci(_stageDci)!;
    final exported = customIntegrationToDci(item);
    final parsed = customIntegrationFromDci(exported)!;
    expect(parsed.id, item.id);
    expect(parsed.name, item.name);
    expect(parsed.executionType, IntegrationExecutionType.resourceDetection);
    expect(parsed.resourceDetectionMatch, 'playlist.m3u8');
    expect(parsed.resourceDetectionScope, item.resourceDetectionScope);
    expect(parsed.resourceDetectionMatching, item.resourceDetectionMatching);

    final single = parseIntegrationImport(jsonEncode(item.toJson()));
    expect(single, hasLength(1));
    expect(single.single.id, item.id);
    expect(parseIntegrationImport(_stageDci), hasLength(1));
    expect(parseIntegrationImport('not a plugin'), isEmpty);
  });

  test('parses qualities, subtitles, headers, playlist metadata and context', () {
    final report = CustomIntegrationReport.fromJson({
      'qualities': [
        {
          'url': 'https://cdn.example.com/720.m3u8',
          'width': 1280,
          'height': 720,
          'headers': {'Referer': 'https://site.example.com/watch'},
        },
        {'url': 'https://cdn.example.com/1080.mp4', 'height': 1080},
      ],
      'subtitles': [
        {'url': 'https://cdn.example.com/en.vtt', 'title': 'English'},
      ],
      'title': '演示视频',
      'preview': 'https://cdn.example.com/cover.jpg',
      'description': 'desc',
      'playlistName': '合集',
      'playlistIndex': 2,
      'playlistCount': 5,
      'authors': ['作者A'],
      'context': {'playlist': '合集'},
    }, baseUrl: 'https://site.example.com/watch/1');
    expect(report, isNotNull);
    expect(report!.qualities, hasLength(2));
    expect(report.subtitles.single.title, 'English');
    expect(report.playlistIndex, 2);
    expect(report.authors, ['作者A']);
    expect(report.context['playlist'], '合集');

    final info = videoInfoFromIntegration(
      pageUrl: 'https://site.example.com/watch/1',
      pageTitle: '页面标题',
      reports: [report],
      userAgent: 'UA',
      cookie: 'sid=1',
      extractor: 'GenericWeb',
    )!;
    expect(info.title, '演示视频');
    expect(info.uploader, '作者A');
    expect(info.thumbnail, 'https://cdn.example.com/cover.jpg');
    expect(info.playlistTitle, '合集');
    expect(info.formats.map((f) => f.height).toList(), [1080, 720]);
    final hdSpec =
        jsonDecode(info.formats.last.formatId) as Map<String, dynamic>;
    expect(hdSpec['kind'], 'hls');
    expect(hdSpec['headers'], {'Referer': 'https://site.example.com/watch'});
    expect(info.rawJson?['subtitles'], [
      {'url': 'https://cdn.example.com/en.vtt', 'title': 'English'},
    ]);
  });

  test('embedded download reports keep page URL and context', () {
    final report = CustomIntegrationReport.fromJson(
      {
        'url': 'https://player.vimeo.com/video/123',
        'title': 'embedded',
        'context': {'playlist': 'p'},
      },
      baseUrl: 'https://site.example.com/page',
      embedded: true,
    )!;
    expect(report.embedded, isTrue);
    expect(report.url, 'https://player.vimeo.com/video/123');
    expect(report.context['playlist'], 'p');
    expect(
      videoInfoFromIntegration(
        pageUrl: 'https://site.example.com/page',
        pageTitle: 'page',
        reports: [report],
        userAgent: '',
        cookie: '',
        extractor: 'GenericWeb',
      ),
      isNull,
    );
  });
}
