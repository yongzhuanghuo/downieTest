import 'package:downie_test/core/sites/plugin_registry.dart';
import 'package:downie_test/core/sites/plugins/kkys_plugin.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('matches kkys detail and play pages only', () {
    final plugin = KkysPlugin();
    expect(
      plugin.matches(Uri.parse('https://www.kkys20.com/detail/431409.html'), ''),
      isTrue,
    );
    expect(
      plugin.matches(
        Uri.parse('https://www.kkys20.com/play/431409-18-678196.html'),
        '',
      ),
      isTrue,
    );
    expect(
      plugin.matches(Uri.parse('https://www.kkys20.com/show/2----2026--.html'), ''),
      isFalse,
    );
    expect(
      plugin.matches(Uri.parse('https://example.com/detail/1.html'), ''),
      isFalse,
    );
    expect(
      PluginRegistry.instance.find('https://www.kkys20.com/detail/431409.html'),
      isA<KkysPlugin>(),
    );
  });

  test('finds first play link on detail page', () {
    const html = '''
<a href="/play/431409-41-7940006.html"><button>立即播放</button></a>
<a href="/play/431409-41-7940007.html">第2集</a>
''';
    expect(KkysPlugin.firstPlayPath(html), '/play/431409-41-7940006.html');
    expect(KkysPlugin.firstPlayPath('<html></html>'), isNull);
  });

  test('extracts inline m3u8 from play page', () {
    const html = '''
const playSource = {
  src: "https://v2.ppqrrs.com/wjv2/202612/09/BpF9q68SNt87/video/index.m3u8?a=1&amp;b=2",
  type: "application/x-mpegURL",
};
''';
    expect(
      KkysPlugin.extractHlsUrl(html),
      'https://v2.ppqrrs.com/wjv2/202612/09/BpF9q68SNt87/video/index.m3u8?a=1&b=2',
    );
  });

  test('extracts escaped m3u8 fallback', () {
    const html = r'var u = "https:\/\/142.248.99.204:21302\/hls\/index.m3u8?sign=abc";';
    expect(
      KkysPlugin.extractHlsUrl(html),
      'https://142.248.99.204:21302/hls/index.m3u8?sign=abc',
    );
  });

  test('cleans title and finds current episode label', () {
    const detail = '<title>云初令-高清免费在线观看-可可影视</title>';
    expect(KkysPlugin.extractTitle(detail), '云初令');
    const play = '<title>云初令-可可影视</title>';
    expect(KkysPlugin.extractTitle(play), '云初令');

    const list = '''
<a href="/play/431409-18-678196.html"
   class="episode-item "
   data-index="2">
   <span>第02集</span>
</a>
''';
    expect(
      KkysPlugin.extractEpisodeLabel(list, '/play/431409-18-678196.html'),
      '第02集',
    );
  });
}
