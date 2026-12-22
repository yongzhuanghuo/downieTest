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
