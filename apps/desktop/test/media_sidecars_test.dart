import 'dart:io';

import 'package:downie_test/core/storage/media_sidecars.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

Future<Directory> _tempDir() => Directory.systemTemp.createTemp('sidecar_test_');

Future<File> _write(Directory dir, String name, String content) async {
  final file = File(p.join(dir.path, name));
  await file.writeAsString(content);
  return file;
}

List<String> _names(Directory dir) =>
    dir.listSync().whereType<File>().map((f) => p.basename(f.path)).toList()
      ..sort();

void main() {
  group('normalizeDownloadedSidecars', () {
    test('subtitle drops language code and cover keeps video stem', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');
      await _write(dir, 'Title.jpg', 'cover');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp4'),
        sourceVideoPath: p.join(dir.path, 'Title.mp4'),
        downloadSubtitles: true,
        downloadCover: true,
        preferredSubtitleLangs: 'zh-Hans',
      );

      expect(_names(dir), ['Title.jpg', 'Title.mp4', 'Title.srt']);
      expect(await File(result.primarySubtitle!).readAsString(), 'zh');
      expect(await File(p.join(dir.path, 'Title.srt')).readAsString(), 'zh');
      expect(result.covers, [p.join(dir.path, 'Title.jpg')]);
    });

    test('keeps language suffix for extra subtitle languages', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');
      await _write(dir, 'Title.en.srt', 'en');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp4'),
        downloadSubtitles: true,
        preferredSubtitleLangs: 'en',
      );

      expect(_names(dir), ['Title.mp4', 'Title.srt', 'Title.zh-Hans.srt']);
      expect(await File(p.join(dir.path, 'Title.srt')).readAsString(), 'en');
      expect(result.primarySubtitle, p.join(dir.path, 'Title.srt'));
      expect(result.subtitles, contains(p.join(dir.path, 'Title.zh-Hans.srt')));
    });

    test('prefers Chinese when no language preference is stored', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.en.srt', 'en');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp4'),
        downloadSubtitles: true,
      );

      expect(await File(result.primarySubtitle!).readAsString(), 'zh');
      expect(_names(dir), ['Title.en.srt', 'Title.mp4', 'Title.srt']);
    });

    test('handles postprocessed extension while keeping original stem', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp3', 'audio');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');
      await _write(dir, 'Title.jpg', 'cover');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp3'),
        sourceVideoPath: p.join(dir.path, 'Title.mp4'),
        downloadSubtitles: true,
        downloadCover: true,
        preferredSubtitleLangs: 'zh-Hans',
      );

      expect(_names(dir), ['Title.jpg', 'Title.mp3', 'Title.srt']);
      expect(result.primarySubtitle, p.join(dir.path, 'Title.srt'));
      expect(result.covers, [p.join(dir.path, 'Title.jpg')]);
    });

    test('leaves sidecars alone when options are unchecked', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');
      await _write(dir, 'Title.jpg', 'cover');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp4'),
        preferredSubtitleLangs: 'zh-Hans',
      );

      expect(_names(dir), ['Title.jpg', 'Title.mp4', 'Title.zh-Hans.srt']);
      expect(result.primarySubtitle, isNull);
      expect(result.covers, isEmpty);
    });

    test('does not overwrite an existing canonical subtitle', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.srt', 'old');
      await _write(dir, 'Title.zh-Hans.srt', 'new');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp4'),
        downloadSubtitles: true,
        preferredSubtitleLangs: 'zh-Hans',
      );

      expect(await File(result.primarySubtitle!).readAsString(), 'new');
      expect(
        _names(dir),
        containsAll(['Title.mp4', 'Title.srt', 'Title (2).srt']),
      );
      expect(await File(p.join(dir.path, 'Title (2).srt')).readAsString(), 'old');
    });

    test('canonical subtitle and cover are no-ops', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.srt', 'sub');
      await _write(dir, 'Title.jpg', 'cover');

      final result = await normalizeDownloadedSidecars(
        videoPath: p.join(dir.path, 'Title.mp4'),
        downloadSubtitles: true,
        downloadCover: true,
        preferredSubtitleLangs: 'zh-Hans',
      );

      expect(_names(dir), ['Title.jpg', 'Title.mp4', 'Title.srt']);
      expect(result.primarySubtitle, p.join(dir.path, 'Title.srt'));
      expect(result.covers, [p.join(dir.path, 'Title.jpg')]);
    });
  });

  group('planSidecarRename / applySidecarMoves', () {
    test('renames subtitle and cover with the video', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');
      await _write(dir, 'Title.en.srt', 'en');
      await _write(dir, 'Title.jpg', 'cover');

      final oldPath = p.join(dir.path, 'Title.mp4');
      final newPath = p.join(dir.path, 'New Title.mp4');
      final moves = planSidecarRename(
        oldVideoPath: oldPath,
        newVideoPath: newPath,
        downloadSubtitles: true,
        downloadCover: true,
        preferredSubtitleLangs: 'zh-Hans',
      );
      await applySidecarMoves(moves);

      expect(
        _names(dir),
        ['New Title.en.srt', 'New Title.jpg', 'New Title.srt', 'Title.mp4'],
      );
      expect(await File(p.join(dir.path, 'New Title.srt')).readAsString(), 'zh');
      expect(
        await File(p.join(dir.path, 'New Title.en.srt')).readAsString(),
        'en',
      );
      expect(
        await File(p.join(dir.path, 'New Title.jpg')).readAsString(),
        'cover',
      );
    });

    test('renames legacy language-suffixed subtitle to canonical name', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.zh-Hans.srt', 'zh');

      final moves = planSidecarRename(
        oldVideoPath: p.join(dir.path, 'Title.mp4'),
        newVideoPath: p.join(dir.path, 'Renamed.mp4'),
        downloadSubtitles: true,
        downloadCover: false,
        preferredSubtitleLangs: 'zh-Hans',
      );
      await applySidecarMoves(moves);

      expect(_names(dir), ['Renamed.srt', 'Title.mp4']);
    });

    test('leaves sidecars alone when checkboxes are off', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.mp4', 'video');
      await _write(dir, 'Title.srt', 'sub');
      await _write(dir, 'Title.jpg', 'cover');

      final moves = planSidecarRename(
        oldVideoPath: p.join(dir.path, 'Title.mp4'),
        newVideoPath: p.join(dir.path, 'Renamed.mp4'),
        downloadSubtitles: false,
        downloadCover: false,
      );

      expect(moves, isEmpty);
      expect(_names(dir), ['Title.jpg', 'Title.mp4', 'Title.srt']);
    });

    test('backs up foreign target instead of overwriting it', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'Title.srt', 'new');
      await _write(dir, 'Renamed.srt', 'foreign');

      await applySidecarMoves([
        SidecarMove(
          from: p.join(dir.path, 'Title.srt'),
          to: p.join(dir.path, 'Renamed.srt'),
        ),
      ]);

      expect(await File(p.join(dir.path, 'Renamed.srt')).readAsString(), 'new');
      expect(
        await File(p.join(dir.path, 'Renamed (2).srt')).readAsString(),
        'foreign',
      );
    });

    test('handles swapped names without losing files', () async {
      final dir = await _tempDir();
      addTearDown(() => dir.delete(recursive: true));
      await _write(dir, 'a.srt', 'A');
      await _write(dir, 'b.srt', 'B');

      await applySidecarMoves([
        SidecarMove(
          from: p.join(dir.path, 'a.srt'),
          to: p.join(dir.path, 'b.srt'),
        ),
        SidecarMove(
          from: p.join(dir.path, 'b.srt'),
          to: p.join(dir.path, 'a.srt'),
        ),
      ]);

      expect(await File(p.join(dir.path, 'a.srt')).readAsString(), 'B');
      expect(await File(p.join(dir.path, 'b.srt')).readAsString(), 'A');
    });
  });
}
