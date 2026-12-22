import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:downie_test/core/engine/chunked_http_downloader.dart';

void main() {
  group('ChunkedHttpDownloader', () {
    late HttpServer server;
    late Directory tempDir;
    final data = Uint8List.fromList(
      List<int>.generate(1024 * 1024, (i) => i % 251),
    );
    const chunkSize = 256 * 1024;
    var failSecondChunk = false;
    final requests = <String>[];

    setUp(() async {
      failSecondChunk = true;
      requests.clear();
      tempDir = await Directory.systemTemp.createTemp('chunked_test_');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final range = req.headers.value(HttpHeaders.rangeHeader) ?? '';
        requests.add('${req.method} $range');
        if (req.method == 'HEAD') {
          req.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
          req.response.contentLength = data.length;
          await req.response.close();
          return;
        }
        final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range);
        if (match == null) {
          req.response.statusCode = HttpStatus.ok;
          req.response.contentLength = data.length;
          req.response.add(data);
          await req.response.close();
          return;
        }
        final start = int.parse(match.group(1)!);
        final end = int.parse(match.group(2)!);
        if (failSecondChunk && start == chunkSize && end == 2 * chunkSize - 1) {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        if (start < 0 || end >= data.length || start > end) {
          req.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-$end/${data.length}',
        );
        req.response.contentLength = end - start + 1;
        req.response.add(data.sublist(start, end + 1));
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('分段失败后保留已完成分块，换新直链续传且进度不归零', () async {
      final outputPath = '${tempDir.path}/out.bin';
      final checkpoint = ChunkedDownloadCheckpoint();
      final firstProgress = <int>[];
      await expectLater(
        ChunkedHttpDownloader.download(
          url: 'http://127.0.0.1:${server.port}/video',
          outputPath: outputPath,
          connections: 1,
          chunkSizeBytes: chunkSize,
          checkpoint: checkpoint,
          onProgress: (downloaded, total, speed) {
            firstProgress.add(downloaded);
          },
        ),
        throwsA(isA<ChunkedDownloadException>()),
      );
      // 第 1 块成功，第 2 块 403：已完成进度保留在 checkpoint 里。
      expect(checkpoint.completedChunks, {0});
      expect(firstProgress, isNotEmpty);
      expect(firstProgress.last, chunkSize);
      expect(await File(outputPath).length(), data.length);

      // 模拟刷新直链后重试：第 2 个分块不再报错。
      failSecondChunk = false;
      requests.clear();
      final secondProgress = <int>[];
      final bytes = await ChunkedHttpDownloader.download(
        url: 'http://127.0.0.1:${server.port}/video-fresh',
        outputPath: outputPath,
        connections: 1,
        chunkSizeBytes: chunkSize,
        checkpoint: checkpoint,
        onProgress: (downloaded, total, speed) {
          secondProgress.add(downloaded);
        },
      );
      expect(bytes, data.length);
      expect(await File(outputPath).readAsBytes(), data);
      // 第二次进度从已完成分块继续，不会回到 0。
      expect(secondProgress, isNotEmpty);
      expect(secondProgress.first, greaterThanOrEqualTo(chunkSize));
      expect(secondProgress.every((v) => v >= chunkSize), isTrue);
      // 已完成的第 1 块不会被重复请求（探测请求 bytes=0-0 除外）。
      expect(
        requests.where((r) => r == 'GET bytes=0-${chunkSize - 1}'),
        isEmpty,
      );
    });
  });
}
