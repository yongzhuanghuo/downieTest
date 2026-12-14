import 'dart:convert';

import 'package:downie_test/core/sites/custom_integration.dart';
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
}
