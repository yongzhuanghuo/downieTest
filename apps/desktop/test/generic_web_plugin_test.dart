import 'package:downie_test/core/sites/plugin_registry.dart';
import 'package:downie_test/core/sites/plugins/generic_web_plugin.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('detect media kinds', () {
    expect(detectMediaKind('https://x/a.m3u8?token=1'), 'hls');
    expect(detectMediaKind('https://x/a.mpd'), 'dash');
    expect(detectMediaKind('https://x/a.mp4?x=1'), 'direct');
    expect(detectMediaKind('https://x/a.flv'), 'direct');
    expect(
      detectMediaKind('https://x/video?mime_type=video_mp4&a=1'),
      'direct',
    );
    expect(
      detectMediaKind('https://x/media-video-avc1/?a=1'),
      'direct',
    );
    expect(
      detectMediaKind('https://x/media-audio-und-mp4a/?a=1'),
      isNull,
    );
    expect(detectMediaKind('https://x/a.ts'), isNull);
    expect(detectMediaKind('https://x/a.m4s'), isNull);
    expect(detectMediaKind('https://x/a.jpg'), isNull);
    expect(detectMediaKind('https://x/a.mp3'), 'audio');
    expect(detectMediaKind('https://x/a.m4a?token=1'), 'audio');
    expect(detectMediaKind('https://x/a.flac'), 'audio');
  });

  test('media extension keeps audio suffixes', () {
    expect(mediaExtensionForUrl('https://x/a.mp3', 'audio'), 'mp3');
    expect(mediaExtensionForUrl('https://x/a.m4a?t=1', 'audio'), 'm4a');
    expect(mediaExtensionForUrl('https://x/index.m3u8', 'hls'), 'mp4');
    expect(mediaExtensionForUrl('https://x/a.flv', 'direct'), 'flv');
    expect(mediaExtensionForUrl('https://x/stream?id=1', 'direct'), 'mp4');
  });

  test('generic plugin is registered but does not match URLs', () {
    final plugin = PluginRegistry.instance.byId('GenericWeb');
    expect(plugin, isNotNull);
    expect(
      plugin!.matches(Uri.parse('https://example.com/a.mp4'), ''),
      isFalse,
    );
    expect(
      PluginRegistry.instance.find('https://example.com/a.mp4'),
      isNull,
    );
  });
}
