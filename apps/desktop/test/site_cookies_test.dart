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

  group('SiteCookies.youTubeCookieStateFromContent', () {
    final now = DateTime.utc(2026, 12, 22);

    test('游客 Cookie 没有登录态', () {
      const content =
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\t__Secure-YNID\tguest\n'
          '.youtube.com\tTRUE\t/\tFALSE\t0\tPREF\thl=en\n';
      final state = SiteCookies.youTubeCookieStateFromContent(
        content,
        now: now,
      );
      expect(state.hasLogin, isFalse);
      expect(state.fingerprint, isEmpty);
    });

    test('登录 Cookie 指纹稳定，不受游客 Cookie、顺序与轮换字段影响', () {
      const a =
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\tSID\tsid-a\n'
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\tLOGIN_INFO\tlogin-a\n'
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\t__Secure-1PSID\tpsid-a\n';
      const b =
          '#HttpOnly_.youtube.com\tTRUE\t/\tTRUE\t2000000000\t__Secure-1PSID\tpsid-a\n'
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\tLOGIN_INFO\tlogin-a\n'
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\t__Secure-1PSIDTS\trotated\n'
          '.youtube.com\tTRUE\t/\tFALSE\t0\tPREF\thl=en\n'
          '.youtube.com\tTRUE\t/\tTRUE\t2000000000\tSID\tsid-a\n';
      final stateA = SiteCookies.youTubeCookieStateFromContent(a, now: now);
      final stateB = SiteCookies.youTubeCookieStateFromContent(b, now: now);
      expect(stateA.hasLogin, isTrue);
      expect(stateB.hasLogin, isTrue);
      expect(stateA.fingerprint, isNotEmpty);
      expect(stateA.fingerprint, stateB.fingerprint);
    });

    test('换账号登录或登录 Cookie 过期后指纹与登录态失效', () {
      const a = '.youtube.com\tTRUE\t/\tTRUE\t2000000000\tSID\tsid-a\n';
      const b = '.youtube.com\tTRUE\t/\tTRUE\t2000000000\tSID\tsid-b\n';
      const expired = '.youtube.com\tTRUE\t/\tTRUE\t1000\tSID\tsid-a\n';
      final stateA = SiteCookies.youTubeCookieStateFromContent(a, now: now);
      final stateB = SiteCookies.youTubeCookieStateFromContent(b, now: now);
      final stateExpired = SiteCookies.youTubeCookieStateFromContent(
        expired,
        now: now,
      );
      expect(stateA.fingerprint, isNot(stateB.fingerprint));
      expect(stateExpired.hasLogin, isFalse);
      expect(stateExpired.fingerprint, isEmpty);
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

  group('hasSiteLoginCookies', () {
    test('B 站只认 SESSDATA，不把 sid/b_lsid 当登录', () {
      expect(
        SiteCookies.hasSiteLoginCookies('bilibili', const [
          (name: 'sid', value: 'guest'),
          (name: 'b_lsid', value: 'abc'),
        ]),
        isFalse,
      );
      expect(
        SiteCookies.hasSiteLoginCookies('bilibili', const [
          (name: 'SESSDATA', value: 'abc%2C123'),
        ]),
        isTrue,
      );
    });

    test('抖音/YouTube/小红书等站点按各自关键 Cookie 判断', () {
      expect(
        SiteCookies.hasSiteLoginCookies('douyin', const [
          (name: 'sid_tt', value: 'x'),
        ]),
        isFalse,
      );
      expect(
        SiteCookies.hasSiteLoginCookies('douyin', const [
          (name: 'sessionid', value: 'x'),
        ]),
        isTrue,
      );
      expect(
        SiteCookies.hasSiteLoginCookies('youtube', const [
          (name: 'VISITOR_INFO1_LIVE', value: 'x'),
        ]),
        isFalse,
      );
      expect(
        SiteCookies.hasSiteLoginCookies('youtube', const [
          (name: 'SID', value: 'x'),
        ]),
        isTrue,
      );
      expect(
        SiteCookies.hasSiteLoginCookies('xiaohongshu', const [
          (name: 'web_session', value: 'x'),
        ]),
        isTrue,
      );
    });

    test('空值不算登录，未知站点回退通用关键词', () {
      expect(
        SiteCookies.hasSiteLoginCookies('bilibili', const [
          (name: 'SESSDATA', value: ''),
        ]),
        isFalse,
      );
      expect(
        SiteCookies.hasSiteLoginCookies('example.com', const [
          (name: 'session_id', value: 'x'),
        ]),
        isTrue,
      );
    });
  });

  group('统一 Cookie 头解析', () {
    test('保留 HttpOnly，过滤过期和空值 Cookie', () {
      final now = DateTime.fromMillisecondsSinceEpoch(2000 * 1000);
      const content =
          '# Netscape HTTP Cookie File\n'
          '#HttpOnly_.bilibili.com\tTRUE\t/\tTRUE\t0\tSESSDATA\tabc%2C123\n'
          '.bilibili.com\tTRUE\t/\tFALSE\t1999\tOLD\texpired\n'
          '.bilibili.com\tTRUE\t/\tFALSE\t3000\tFRESH\tok\n'
          '.bilibili.com\tTRUE\t/\tFALSE\t0\tEMPTY\t\n';
      final header = SiteCookies.cookieHeaderFromNetscape(content, now: now);
      expect(header, 'SESSDATA=abc%2C123; FRESH=ok');
    });

    test('Cookie 头登录态判断复用站点规则', () {
      expect(
        SiteCookies.cookieHeaderHasSiteLogin(
          'bilibili',
          'buvid3=guest; SESSDATA=abc%2C123',
        ),
        isTrue,
      );
      expect(
        SiteCookies.cookieHeaderHasSiteLogin('bilibili', 'buvid3=guest; sid=x'),
        isFalse,
      );
      expect(
        SiteCookies.cookieHeaderHasSiteLogin(
          'douyin',
          'sessionid=abc; sid_tt=x',
        ),
        isTrue,
      );
    });
  });
}
