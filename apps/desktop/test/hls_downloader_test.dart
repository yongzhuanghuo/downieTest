import 'dart:io';
import 'dart:typed_data';

import 'package:downie_test/core/engine/hls_downloader.dart';
import 'package:flutter_test/flutter_test.dart';

const _media = 'ABCDEFGHIJKLMNOP'; // 16 字节，按 5 + 7 + 4 切三段

const _playlist = '''
#EXTM3U
#EXT-X-VERSION:4
#EXT-X-TARGETDURATION:10
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:5.000000,
#EXT-X-BYTERANGE:5@0
video.ts
#EXT-X-DISCONTINUITY
#EXTINF:5.000000,
#EXT-X-BYTERANGE:7@5
video.ts
#EXTINF:5.000000,
#EXT-X-BYTERANGE:4
video.ts
#EXT-X-ENDLIST
''';

void main() {
  late HttpServer server;
  late String baseUrl;
  var honourRange = true;

  setUp(() async {
    honourRange = true;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      final response = request.response;
      if (request.uri.path == '/index.m3u8') {
        response.headers.contentType = ContentType('application', 'vnd.apple.mpegurl');
        response.write(_playlist);
        await response.close();
        return;
      }
      if (request.uri.path == '/redirect.m3u8') {
        response.statusCode = HttpStatus.found;
        response.headers.set(HttpHeaders.locationHeader, '/cdn/index.m3u8');
        await response.close();
        return;
      }
      if (request.uri.path == '/cdn/index.m3u8') {
        response.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        response.write('''
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-TARGETDURATION:5
#EXT-X-MEDIA-SEQUENCE:0
#EXT-X-PLAYLIST-TYPE:VOD
#EXTINF:5.000000,
media.ts
#EXT-X-ENDLIST
''');
        await response.close();
        return;
      }
      if (request.uri.path == '/cdn/media.ts') {
        response.write('REALTS');
        await response.close();
        return;
      }
      if (request.uri.path == '/media.ts') {
        // 重定向前的旧目录返回伪分片，模拟 kkys 的 :21302 源站。
        response.write('OK\n');
        await response.close();
        return;
      }
      if (request.uri.path == '/video.ts') {
        final range = request.headers.value(HttpHeaders.rangeHeader);
        final full = Uint8List.fromList(_media.codeUnits);
        if (honourRange && range != null) {
          final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
          final start = int.parse(match!.group(1)!);
          final end = int.parse(match.group(2)!);
          final slice = full.sublist(start, end + 1);
          response.statusCode = HttpStatus.partialContent;
          response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes $start-$end/${full.length}',
          );
          response.add(slice);
        } else {
          response.statusCode = HttpStatus.ok;
          response.add(full);
        }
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

  test('BYTERANGE 清单按 Range 下载分段并生成本地清单', () async {
    final result = await HlsDownloader.download(
      url: '$baseUrl/index.m3u8',
      connections: 3,
    );
    try {
      expect(result.segments, 3);
      expect(result.bytes, 16);

      final dir = result.tempDir.path;
      expect(await File('$dir/seg_0.ts').readAsString(), 'ABCDE');
      expect(await File('$dir/seg_1.ts').readAsString(), 'FGHIJKL');
      expect(await File('$dir/seg_2.ts').readAsString(), 'MNOP');

      final local = await File(result.playlistPath).readAsString();
      expect(local, contains('#EXTINF:5.000000'));
      expect(local, contains('#EXT-X-DISCONTINUITY'));
      expect(local, contains('seg_0.ts'));
      expect(local, contains('seg_1.ts'));
      expect(local, contains('seg_2.ts'));
      expect(local, contains('#EXT-X-ENDLIST'));
    } finally {
      await result.cleanup();
    }
  });

  test('清单重定向后按最终地址解析相对分片', () async {
    final result = await HlsDownloader.download(
      url: '$baseUrl/redirect.m3u8',
      connections: 2,
    );
    try {
      expect(result.bytes, 6);
      expect(
        await File('${result.tempDir.path}/seg_0.ts').readAsString(),
        'REALTS',
      );
    } finally {
      await result.cleanup();
    }
  });

  test('服务器忽略 Range 时抛 HlsUnsupportedException 交给 yt-dlp', () async {
    honourRange = false;
    expect(
      () => HlsDownloader.download(
        url: '$baseUrl/index.m3u8',
        connections: 2,
      ),
      throwsA(isA<HlsUnsupportedException>()),
    );
  });

  test('代理解析失败时自动改直连重试', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = probe.port;
    await probe.close();
    final result = await HlsDownloader.download(
      url: '$baseUrl/index.m3u8',
      connections: 2,
      proxy: 'http://127.0.0.1:$deadPort',
    );
    try {
      expect(result.segments, 3);
      expect(result.bytes, 16);
    } finally {
      await result.cleanup();
    }
  });

  test('连接被拒时抛 HlsConnectionException 而非裸 SocketException', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = probe.port;
    await probe.close();
    Object? caught;
    try {
      await HlsDownloader.download(
        url: 'http://127.0.0.1:$deadPort/index.m3u8',
        connections: 1,
      );
    } catch (e) {
      caught = e;
    }
    expect(caught, isA<HlsConnectionException>());
  });

  test('代理和直连都失败时抛 HlsConnectionException 交给 yt-dlp 兜底', () async {
    final a = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadProxyPort = a.port;
    await a.close();
    final b = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadTargetPort = b.port;
    await b.close();
    Object? caught;
    try {
      await HlsDownloader.download(
        url: 'http://127.0.0.1:$deadTargetPort/index.m3u8',
        connections: 1,
        proxy: 'http://127.0.0.1:$deadProxyPort',
      );
    } catch (e) {
      caught = e;
    }
    expect(caught, isA<HlsConnectionException>());
  });
}
