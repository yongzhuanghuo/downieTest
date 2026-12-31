import 'dart:convert';
import 'dart:io';

import 'package:downie_test/core/sites/uge_media_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('classifies media types from content type, URL and magic bytes', () {
    expect(
      UgeMediaClassifier.kindFromContentType(
        'application/vnd.apple.mpegurl; charset=utf-8',
      ),
      'hls',
    );
    expect(
      UgeMediaClassifier.kindFromContentType('application/dash+xml'),
      'dash',
    );
    expect(UgeMediaClassifier.kindFromContentType('video/mp4'), 'direct');
    expect(UgeMediaClassifier.kindFromContentType('audio/mpeg'), 'audio');
    expect(UgeMediaClassifier.kindFromContentType('image/webp'), 'image');
    expect(UgeMediaClassifier.kindFromContentType('text/vtt'), 'subtitle');

    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/index.m3u8?x=1'),
      'hls',
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/manifest.mpd'),
      'dash',
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/video.mp4'),
      'direct',
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/song.flac'),
      'audio',
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/poster.webp'),
      'image',
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/sub.zh.srt'),
      'subtitle',
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/a/seg-001.ts'),
      isNull,
    );
    expect(
      UgeMediaClassifier.kindFromUrl('https://cdn.example.com/media-audio-1.m4a'),
      isNull,
    );

    expect(
      UgeMediaClassifier.kindFromBytes(utf8.encode('#EXTM3U\n#EXTINF:4,\n')),
      'hls',
    );
    expect(
      UgeMediaClassifier.kindFromBytes(utf8.encode('<?xml version="1.0"?><MPD>')),
      'dash',
    );
    expect(UgeMediaClassifier.kindFromBytes(utf8.encode('WEBVTT\n')), 'subtitle');
    expect(
      UgeMediaClassifier.kindFromBytes(utf8.encode('1\n00:00:01,000 --> 00:00:02,000\n')),
      'subtitle',
    );
    expect(
      UgeMediaClassifier.kindFromBytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]),
      'image',
    );
    expect(
      UgeMediaClassifier.kindFromBytes([0xFF, 0xD8, 0xFF, 0xE0]),
      'image',
    );
    expect(
      UgeMediaClassifier.kindFromBytes([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D]),
      'direct',
    );
    expect(
      UgeMediaClassifier.kindFromBytes([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x4D, 0x34, 0x41, 0x20]),
      'audio',
    );
  });

  test('parses content-disposition filenames', () {
    expect(
      parseContentDispositionFilename(
        "attachment; filename*=UTF-8''%E4%BA%91%E5%88%9D%E4%BB%A4.vtt",
      ),
      '云初令.vtt',
    );
    expect(
      parseContentDispositionFilename('attachment; filename="poster 1.jpg"'),
      'poster 1.jpg',
    );
    expect(
      parseContentDispositionFilename('attachment; filename=video.mp4'),
      'video.mp4',
    );
    expect(parseContentDispositionFilename(null), isNull);
  });

  test('parses HLS master and media playlists', () {
    const master = '''
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360,CODECS="avc1.4d401e,mp4a.40.2"
360p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2500000,RESOLUTION=1280x720
720p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
1080p/index.m3u8
''';
    final parsed = UgeMediaClassifier.parseHlsManifest(
      master,
      Uri.parse('https://cdn.example.com/video/master.m3u8'),
    );
    expect(parsed.isMaster, isTrue);
    expect(parsed.variants, hasLength(3));
    expect(parsed.variants.first.height, 1080);
    expect(parsed.variants.first.bandwidth, 5000000);
    expect(
      parsed.variants.first.uri.toString(),
      'https://cdn.example.com/video/1080p/index.m3u8',
    );
    expect(parsed.summary, contains('1080p'));

    const media = '''
#EXTM3U
#EXT-X-TARGETDURATION:4
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:4.0,
seg0.ts
#EXTINF:2.5,
seg1.ts
#EXT-X-ENDLIST
''';
    final vod = UgeMediaClassifier.parseHlsManifest(
      media,
      Uri.parse('https://cdn.example.com/index.m3u8'),
    );
    expect(vod.isMaster, isFalse);
    expect(vod.isLive, isFalse);
    expect(vod.segmentCount, 2);
    expect(vod.duration, closeTo(6.5, 0.01));
  });

  group('HTTP probe', () {
    late HttpServer server;
    late String base;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        final path = request.uri.path;
        final response = request.response;
        if (path == '/redirect.m3u8') {
          response.statusCode = HttpStatus.found;
          response.headers.set(HttpHeaders.locationHeader, '/video/master.m3u8');
          await response.close();
          return;
        }
        if (path == '/video/master.m3u8') {
          response.headers.contentType =
              ContentType('application', 'vnd.apple.mpegurl');
          response.write('#EXTM3U\n');
          response.write(
            '#EXT-X-STREAM-INF:BANDWIDTH=1200000,RESOLUTION=1280x720\n720.m3u8\n',
          );
          await response.close();
          return;
        }
        if (path == '/no-head.mp4') {
          if (request.method == 'HEAD') {
            response.statusCode = HttpStatus.methodNotAllowed;
            await response.close();
            return;
          }
          final range = request.headers.value(HttpHeaders.rangeHeader);
          final bytes = List<int>.generate(1024, (i) => i % 256);
          if (range != null) {
            response.statusCode = HttpStatus.partialContent;
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes 0-1023/987654',
            );
            response.headers.contentType = ContentType('video', 'mp4');
            response.add(bytes.sublist(0, 1024));
          } else {
            response.headers.contentType = ContentType('video', 'mp4');
            response.add(bytes);
          }
          await response.close();
          return;
        }
        if (path == '/sniff') {
          if (request.method == 'HEAD') {
            response.headers.contentType =
                ContentType('application', 'octet-stream');
            await response.close();
            return;
          }
          response.headers.contentType =
              ContentType('application', 'octet-stream');
          response.write('#EXTM3U\n#EXT-X-ENDLIST\n');
          await response.close();
          return;
        }
        if (path == '/asset') {
          response.headers.set(
            'content-disposition',
            "attachment; filename*=UTF-8''%E5%B0%81%E9%9D%A2.webp",
          );
          response.headers.contentType = ContentType('image', 'webp');
          response.write('RIFFxxxxWEBPdata');
          await response.close();
          return;
        }
        if (path == '/data/20261206/9WQZ5aH0zgUuqqdFWSDj.mp4') {
          // SPA 回退：未知路径统一返回 index.html。
          response.headers.contentType =
              ContentType('text', 'html', charset: 'utf-8');
          response.write('<!DOCTYPE html><html><body>spa</body></html>');
          await response.close();
          return;
        }
        if (path == '/data/missing.mp4') {
          response.headers.contentType =
              ContentType('text', 'html', charset: 'utf-8');
          response.write('<!DOCTYPE html><html><body>spa</body></html>');
          await response.close();
          return;
        }
        const ossPrefix = '/cloud/api/oss/';
        if (path.startsWith(ossPrefix) && path.endsWith('/preview')) {
          if (request.method == 'HEAD') {
            response.statusCode = HttpStatus.ok;
            response.contentLength = 0;
            await response.close();
            return;
          }
          final token = path.substring(
            ossPrefix.length,
            path.length - '/preview'.length,
          );
          String key = '';
          try {
            key = utf8.decode(base64Decode(token));
          } catch (_) {}
          if (key == 'data/20261206/9WQZ5aH0zgUuqqdFWSDj.mp4') {
            response.statusCode = HttpStatus.found;
            response.headers.set(
              HttpHeaders.locationHeader,
              '/media/9WQZ5aH0zgUuqqdFWSDj.mp4',
            );
            await response.close();
            return;
          }
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        if (path == '/media/9WQZ5aH0zgUuqqdFWSDj.mp4') {
          const total = 663560999;
          final head = List<int>.filled(4096, 0)
            ..setRange(
              0,
              12,
              [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D],
            );
          final range = request.headers.value(HttpHeaders.rangeHeader);
          final match = range == null
              ? null
              : RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
          if (match != null) {
            final start = int.parse(match.group(1)!);
            final end = int.parse(match.group(2)!);
            final len = end - start + 1;
            response.statusCode = HttpStatus.partialContent;
            response.headers.contentType = ContentType('video', 'mp4');
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$end/$total',
            );
            response.add(
              start == 0
                  ? head.sublist(0, len > head.length ? head.length : len)
                  : List<int>.filled(len > 4096 ? 4096 : len, 0),
            );
            await response.close();
            return;
          }
          response.headers.contentType = ContentType('video', 'mp4');
          response.add(head);
          await response.close();
          return;
        }
        response.statusCode = HttpStatus.notFound;
        await response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('probes HLS redirect and parses manifest', () async {
      final result = await UgeMediaProbe.probe(
        '$base/redirect.m3u8',
        fetchManifest: true,
      );
      expect(result, isNotNull);
      expect(result!.kind, 'hls');
      expect(result.finalUrl, endsWith('/video/master.m3u8'));
      expect(result.manifest, isNotNull);
      expect(result.manifest!.isMaster, isTrue);
      expect(result.manifest!.variants.single.height, 720);
    });

    test('falls back to ranged GET when HEAD is rejected', () async {
      final result = await UgeMediaProbe.probe('$base/no-head.mp4');
      expect(result, isNotNull);
      expect(result!.kind, 'direct');
      expect(result.contentLength, 987654);
    });

    test('sniffs extensionless octet-stream body with magic bytes', () async {
      final result = await UgeMediaProbe.probe('$base/sniff');
      expect(result, isNotNull);
      expect(result!.kind, 'hls');
    });

    test('HTML 回退的 .mp4 通过同源 OSS 预览代理解析出真实视频', () async {
      final token = base64Encode(
        utf8.encode('data/20261206/9WQZ5aH0zgUuqqdFWSDj.mp4'),
      );
      final expectedProxy = '$base/cloud/api/oss/$token/preview';
      final result = await UgeMediaProbe.probe(
        '$base/data/20261206/9WQZ5aH0zgUuqqdFWSDj.mp4',
      );
      expect(result, isNotNull);
      expect(result!.kind, 'direct');
      expect(result.htmlResponse, isFalse);
      expect(result.url, expectedProxy);
      expect(result.contentType, 'video/mp4');
      expect(result.contentLength, 663560999);
      expect(result.filename, '9WQZ5aH0zgUuqqdFWSDj.mp4');
      expect(result.finalUrl, endsWith('/media/9WQZ5aH0zgUuqqdFWSDj.mp4'));

      final missing = await UgeMediaProbe.probe('$base/data/missing.mp4');
      expect(missing, isNotNull);
      expect(missing!.kind, isNull);
      expect(missing.htmlResponse, isTrue);
    });

    test('ossPreviewUriFor 只拼接同源预览代理地址', () {
      final uri = UgeMediaClassifier.ossPreviewUriFor(
        Uri.parse('https://cloud.wwgd888.com/data/20261206/abc.mp4?x=1'),
      );
      expect(
        uri.toString(),
        'https://cloud.wwgd888.com/cloud/api/oss/'
        '${base64Encode(utf8.encode('data/20261206/abc.mp4'))}/preview',
      );
      expect(
        UgeMediaClassifier.ossPreviewUriFor(Uri.parse('data:text/plain,a')),
        isNull,
      );
    });

    test('downloads asset with content-disposition name and avoids overwrite',
        () async {
      final dir = await Directory.systemTemp.createTemp('uge_asset_test_');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      final progress = <int>[];
      final first = await UgeAssetDownloader.download(
        url: '$base/asset',
        directory: dir.path,
        preferredName: 'fallback',
        kind: 'image',
        onProgress: (received, total) => progress.add(received),
      );
      expect(first.path, endsWith('/封面.webp'));
      expect(await File(first.path).readAsString(), 'RIFFxxxxWEBPdata');
      expect(progress, isNotEmpty);

      final second = await UgeAssetDownloader.download(
        url: '$base/asset',
        directory: dir.path,
        preferredName: 'fallback',
        kind: 'image',
      );
      expect(second.path, endsWith('/封面 (2).webp'));
    });

    test('asset downloader rejects HTTP errors and leaves no part file',
        () async {
      final dir = await Directory.systemTemp.createTemp('uge_asset_err_');
      addTearDown(() async {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      });
      await expectLater(
        UgeAssetDownloader.download(
          url: '$base/missing.jpg',
          directory: dir.path,
          kind: 'image',
        ),
        throwsA(isA<UgeAssetException>()),
      );
      expect(dir.listSync(), isEmpty);
    });
  });

  test('proxy directive handles http and socks', () {
    expect(UgeProxy.directive('http://127.0.0.1:7897'), 'PROXY 127.0.0.1:7897');
    expect(UgeProxy.directive('127.0.0.1:7897'), 'PROXY 127.0.0.1:7897');
    expect(UgeProxy.directive('socks5://127.0.0.1:7897'), isNull);
    expect(UgeProxy.directive(''), isNull);
  });
}
