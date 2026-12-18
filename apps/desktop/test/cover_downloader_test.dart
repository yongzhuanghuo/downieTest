import 'dart:io';

import 'package:downie_test/core/engine/cover_downloader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _jpeg = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10];

void main() {
  test('downloads cover next to video with the same stem', () async {
    final dir = await Directory.systemTemp.createTemp('cover_test_');
    addTearDown(() => dir.delete(recursive: true));
    final video = File(p.join(dir.path, 'Title.mp4'));
    await video.writeAsString('video');

    var requests = 0;
    String? referer;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      requests++;
      referer = req.headers.value(HttpHeaders.refererHeader);
      req.response.headers.contentType = ContentType('image', 'jpeg');
      req.response.add(_jpeg);
      await req.response.close();
    });

    final cover = await fetchCoverSidecar(
      videoPath: video.path,
      coverUrl: 'http://127.0.0.1:${server.port}/thumb',
      pageUrl: 'https://www.bilibili.com/video/BV1xx?p=1',
      proxyOverride: '',
    );

    expect(cover, p.join(dir.path, 'Title.jpg'));
    expect(await File(cover!).readAsBytes(), _jpeg);
    expect(referer, 'https://www.bilibili.com/');
    expect(requests, 1);

    // 已有同名封面时不重复下载。
    final again = await fetchCoverSidecar(
      videoPath: video.path,
      coverUrl: 'http://127.0.0.1:${server.port}/thumb',
      proxyOverride: '',
    );
    expect(again, cover);
    expect(requests, 1);
  });

  test('uses image content type when url has no extension', () async {
    final dir = await Directory.systemTemp.createTemp('cover_test_');
    addTearDown(() => dir.delete(recursive: true));
    final video = File(p.join(dir.path, 'My Video.mp4'));
    await video.writeAsString('video');

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.headers.contentType = ContentType('image', 'png');
      req.response.add(const [0x89, 0x50, 0x4E, 0x47]);
      await req.response.close();
    });

    final cover = await fetchCoverSidecar(
      videoPath: video.path,
      coverUrl: 'http://127.0.0.1:${server.port}/cover',
      proxyOverride: '',
    );
    expect(cover, p.join(dir.path, 'My Video.png'));
    expect(await File(cover!).exists(), isTrue);
  });

  test('returns null for failures without touching video', () async {
    final dir = await Directory.systemTemp.createTemp('cover_test_');
    addTearDown(() => dir.delete(recursive: true));
    final video = File(p.join(dir.path, 'Title.mp4'));
    await video.writeAsString('video');

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) async {
      req.response.statusCode = HttpStatus.notFound;
      await req.response.close();
    });

    final cover = await fetchCoverSidecar(
      videoPath: video.path,
      coverUrl: 'http://127.0.0.1:${server.port}/missing.jpg',
      proxyOverride: '',
    );
    expect(cover, isNull);
    expect(await video.readAsString(), 'video');
    expect(
      dir.listSync().map((e) => p.basename(e.path)).toList(),
      ['Title.mp4'],
    );
  });

  test('ignores empty and non-http urls', () async {
    final dir = await Directory.systemTemp.createTemp('cover_test_');
    addTearDown(() => dir.delete(recursive: true));
    final video = File(p.join(dir.path, 'Title.mp4'));
    await video.writeAsString('video');
    expect(
      await fetchCoverSidecar(
        videoPath: video.path,
        coverUrl: '',
        proxyOverride: '',
      ),
      isNull,
    );
    expect(
      await fetchCoverSidecar(
        videoPath: video.path,
        coverUrl: 'file:///tmp/a.jpg',
        proxyOverride: '',
      ),
      isNull,
    );
  });
}
