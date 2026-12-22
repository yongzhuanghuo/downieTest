import 'dart:io';

import 'package:downie_test/core/storage/site_cookies.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SiteCookies.siteForUrl', () {
    test('matches registered domains and subdomains', () {
      expect(
        SiteCookies.siteForUrl('https://www.youtube.com/watch?v=abc')?.id,
        'youtube',
      );
      expect(SiteCookies.siteForUrl('https://youtu.be/abc')?.id, 'youtube');
      expect(
        SiteCookies.siteForUrl('https://x.com/user/status/1')?.id,
        'twitter',
      );
      expect(
        SiteCookies.siteForUrl('https://space.bilibili.com/1')?.id,
        'bilibili',
      );
      expect(
        SiteCookies.siteForUrl('https://xhslink.cn/o/8zFRpFVTFqx')?.id,
        'xiaohongshu',
      );
      expect(
        SiteCookies.siteForUrl('https://xhslink.com/a/abc')?.id,
        'xiaohongshu',
      );
    });

    test('does not match lookalike domains or unknown sites', () {
      expect(
        SiteCookies.siteForUrl('https://notyoutube.com/watch?v=abc'),
        isNull,
      );
      expect(SiteCookies.siteForUrl('https://example.com/video'), isNull);
    });
  });

  group('SiteCookies.mergeNetscapeCookiesForUrl', () {
    test('YouTube 只使用 youtube.txt，不受其它文件里的旧 Cookie 影响', () {
      const youtube =
          '.youtube.com\tTRUE\t/\tTRUE\t1831855915\tSID\tlogin-value\n'
          '.youtube.com\tTRUE\t/\tFALSE\t0\tPREF\tyt-pref\n';
      const douyin =
          '.douyin.com\tTRUE\t/\tFALSE\t0\tttwid\t dy\n'
          '.youtube.com\tTRUE\t/\tFALSE\t0\tSOCS\tstale\n';
      // 故意把 douyin 放在前面，模拟不同机器目录遍历顺序。
      final merged = SiteCookies.mergeNetscapeCookiesForUrl(
        'https://www.youtube.com/watch?v=abc',
        {'cookies/douyin.txt': douyin, 'cookies/youtube.txt': youtube},
      );
      expect(merged, contains('SID\tlogin-value'));
      expect(merged, contains('PREF\tyt-pref'));
      expect(merged, isNot(contains('stale')));
      expect(merged, isNot(contains('ttwid')));
    });

    test('youtu.be 短链也匹配 .youtube.com Cookie', () {
      const youtube =
          '.youtube.com\tTRUE\t/\tTRUE\t1831855915\tSID\tlogin-value\n';
      final merged = SiteCookies.mergeNetscapeCookiesForUrl(
        'https://youtu.be/abc',
        {'cookies/youtube.txt': youtube},
      );
      expect(merged, contains('SID\tlogin-value'));
    });

    test('保留 HttpOnly cookie 行', () {
      const youtube =
          '#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t1831855915\tSID\tlogin-value\n';
      final merged = SiteCookies.mergeNetscapeCookiesForUrl(
        'https://www.youtube.com/watch?v=abc',
        {'cookies/youtube.txt': youtube},
      );
      expect(merged, contains('#HttpOnly_.youtube.com\tTRUE'));
    });

    test('其它站点按域名过滤并保留匹配的 Cookie', () {
      const files = {
        'cookies/bilibili.txt':
            '.bilibili.com\tTRUE\t/\tFALSE\t0\tSESSDATA\tsess\n',
        'cookies/youtube.txt':
            '.youtube.com\tTRUE\t/\tTRUE\t1831855915\tSID\tlogin\n',
      };
      final merged = SiteCookies.mergeNetscapeCookiesForUrl(
        'https://www.bilibili.com/video/BV1xx',
        files,
      );
      expect(merged, contains('SESSDATA\tsess'));
      expect(merged, isNot(contains('SID\tlogin')));
    });
  });

  test('prepareYtDlpCookieFile 生成单个临时合并文件', () async {
    final dir = await Directory.systemTemp.createTemp('d6_cookie_test_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final youtube = File('${dir.path}/youtube.txt')
      ..writeAsStringSync(
        '.youtube.com\tTRUE\t/\tTRUE\t1831855915\tSID\tlogin-value\n',
      );
    final douyin = File('${dir.path}/douyin.txt')
      ..writeAsStringSync(
        '.douyin.com\tTRUE\t/\tFALSE\t0\tttwid\tdy\n'
        '.youtube.com\tTRUE\t/\tFALSE\t0\tSOCS\tstale\n',
      );
    final path = await SiteCookies.prepareYtDlpCookieFile(
      'https://www.youtube.com/watch?v=abc',
      paths: [douyin.path, youtube.path],
    );
    expect(path, isNotNull);
    final content = await File(path!).readAsString();
    expect(content, contains('SID\tlogin-value'));
    expect(content, isNot(contains('stale')));
    expect(content, isNot(contains('ttwid')));
    try {
      await File(path).delete();
    } catch (_) {}
  });

  group('SiteCookies.netscapeExpirySeconds', () {
    test('handles millisecond expiry from macOS', () {
      expect(SiteCookies.netscapeExpirySeconds(1831855915000), 1831855915);
    });

    test('handles second expiry from Windows CDP', () {
      expect(SiteCookies.netscapeExpirySeconds(1831855915), 1831855915);
    });

    test('writes 0 for session or missing expiry', () {
      expect(SiteCookies.netscapeExpirySeconds(null), 0);
      expect(SiteCookies.netscapeExpirySeconds(0), 0);
      expect(SiteCookies.netscapeExpirySeconds(-1), 0);
      expect(
        SiteCookies.netscapeExpirySeconds(1831855915, isSessionOnly: true),
        0,
      );
    });
  });
}
