import 'dart:convert';
import 'dart:io';

import 'package:downie_test/features/help/support_report.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('email validation', () {
    expect(validateSupportEmail(''), isNotNull);
    expect(validateSupportEmail('not-an-email'), isNotNull);
    expect(validateSupportEmail('a@b'), isNotNull);
    expect(validateSupportEmail('buyer@example.com'), isNull);
  });

  test('link report includes all fields', () {
    final report = buildSupportReport(
      email: 'buyer@example.com',
      url: 'https://youtu.be/PHkxkeeoLyw',
      account: 'YouTube',
      message: '无效的配置',
      diagnostics: '版本：2.0.33\n系统：macOS',
    );
    expect(report.subject, contains('报告链接'));
    expect(report.body, contains('buyer@example.com'));
    expect(report.body, contains('https://youtu.be/PHkxkeeoLyw'));
    expect(report.body, contains('需要账户：YouTube'));
    expect(report.body, contains('无效的配置'));
    expect(report.body, contains('--- 诊断信息 ---'));
    expect(report.body, contains('版本：2.0.33'));
  });

  test('general report omits empty link/account and diagnostics', () {
    final report = buildSupportReport(
      email: 'buyer@example.com',
      message: '建议',
    );
    expect(report.subject, contains('反馈'));
    expect(report.body, isNot(contains('链接：')));
    expect(report.body, isNot(contains('需要账户：')));
    expect(report.body, isNot(contains('--- 诊断信息 ---')));
  });

  test('mailto URI encodes subject and body', () {
    final report = buildSupportReport(
      email: 'buyer@example.com',
      url: 'https://example.com/watch?v=1&t=2',
      message: '中文 & 特殊字符',
    );
    final uri = report.mailtoUri;
    expect(uri.scheme, 'mailto');
    expect(uri.path, 'huoyongzhuang@qq.com');
    expect(uri.queryParameters['subject'], report.subject);
    expect(uri.queryParameters['body'], report.body);
    expect(uri.toString(), contains('%26'));
  });

  test('clipboard text has recipient and subject', () {
    final report = buildSupportReport(
      email: 'buyer@example.com',
      message: 'hello',
    );
    expect(report.clipboardText, contains('收件人：huoyongzhuang@qq.com'));
    expect(report.clipboardText, contains('主题：'));
    expect(report.clipboardText, contains('hello'));
  });

  test('server payload keeps all form fields', () {
    final report = buildSupportReport(
      email: 'buyer@example.com',
      url: 'https://youtu.be/PHkxkeeoLyw',
      account: 'YouTube',
      message: '无效的配置',
      diagnostics: '版本：2.0.33',
    );
    expect(report.toJson(), {
      'email': 'buyer@example.com',
      'url': 'https://youtu.be/PHkxkeeoLyw',
      'account': 'YouTube',
      'message': '无效的配置',
      'diagnostics': '版本：2.0.33',
    });
  });

  test('sendSupportReport posts to server and parses success', () async {
    late http.Request captured;
    final client = MockClient((request) async {
      captured = request;
      return http.Response.bytes(
        utf8.encode(jsonEncode({'ok': true, 'message': '已发送'})),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final report = buildSupportReport(
      email: 'buyer@example.com',
      url: 'https://youtu.be/PHkxkeeoLyw',
      message: '无效的配置',
    );
    final result = await sendSupportReport(report, client: client);
    expect(result.ok, isTrue);
    expect(result.message, '已发送');
    expect(captured.url.path, '/api/support/report');
    expect(captured.method, 'POST');
    final body = jsonDecode(captured.body) as Map<String, dynamic>;
    expect(body['email'], 'buyer@example.com');
    expect(body['platform'], Platform.operatingSystem);
  });

  test('sendSupportReport surfaces server failure message', () async {
    final client = MockClient(
      (_) async => http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'ok': false,
            'error': 'MAIL_NOT_CONFIGURED',
            'message': '服务端未配置支持邮箱',
          }),
        ),
        503,
        headers: {'content-type': 'application/json; charset=utf-8'},
      ),
    );
    final result = await sendSupportReport(
      buildSupportReport(email: 'buyer@example.com', message: 'hello'),
      client: client,
    );
    expect(result.ok, isFalse);
    expect(result.message, contains('未配置支持邮箱'));
  });
  test(
    'diagnostic sanitizer masks cookies, headers and signed query params',
    () {
      expect(
        sanitizeSupportDiagnosticLine('2026-12-23 [解析] cookie: 无'),
        '2026-12-23 [解析] cookie: 无',
      );
      final maskedCookie = sanitizeSupportDiagnosticLine(
        'cookie: SESSDATA=secret123; bili_jct=csrf456; buvid3=keepme',
      );
      expect(maskedCookie, contains('cookie: ***'));
      expect(maskedCookie, isNot(contains('secret123')));
      expect(maskedCookie, isNot(contains('csrf456')));
      expect(maskedCookie, isNot(contains('keepme')));
      expect(
        sanitizeSupportDiagnosticLine(
          'Cookie: SID=abc; __Secure-1PSID=xyz; PREF=f6=400',
        ),
        isNot(contains('abc')),
      );
      expect(
        sanitizeSupportDiagnosticLine('Authorization: Bearer top-secret-token'),
        'Authorization: ***',
      );
      final maskedJson = sanitizeSupportDiagnosticLine(
        '{"url":"https://cdn.example/v.mp4?sig=abc","cookie":"buvid3=secret; SESSDATA=x"}',
      );
      expect(maskedJson, isNot(contains('secret')));
      expect(maskedJson, isNot(contains('SESSDATA')));
      expect(maskedJson, isNot(contains('sig=abc')));
      expect(maskedJson, contains('"cookie":"***"'));
      expect(maskedJson, contains('?sig=***'));
      expect(jsonDecode(maskedJson), isA<Map<String, dynamic>>());
      expect(
        sanitizeSupportDiagnosticLine(
          'GET https://example.com/video.mp4?sig=deadbeef&expire=123&ok=1',
        ),
        contains('sig=***'),
      );
      expect(
        sanitizeSupportDiagnosticLine(
          'GET https://example.com/video.mp4?sig=deadbeef&expire=123&ok=1',
        ),
        contains('ok=1'),
      );
      expect(
        sanitizeSupportDiagnosticLine(
          'LOGIN_INFO=abc; __Secure-3PSID=hunter2; msToken=tok',
        ),
        isNot(contains('hunter2')),
      );
      expect(
        sanitizeSupportDiagnosticLine('ERROR: [youtube] abc: HTTP Error 403'),
        'ERROR: [youtube] abc: HTTP Error 403',
      );
    },
  );

  test('log formatter filters cookie noise and keeps errors', () {
    final text = formatSupportDiagnosticLogs([
      '[解析]   名字: SESSDATA, bili_jct',
      '[解析] plugin=Bilibili target=https://www.bilibili.com/video/BV1',
      '[登录]   cookie: SESSDATA=secret',
      'ERROR: [youtube] abc: Unable to download webpage',
    ]);
    expect(text, contains('plugin=Bilibili'));
    expect(text, contains('ERROR: [youtube] abc'));
    expect(text, isNot(contains('名字:')));
    expect(text, isNot(contains('secret')));
  });

  test('log formatter collapses long download progress runs', () {
    final lines = <String>[
      '[download] Destination: video.mp4',
      for (var i = 0; i < 100; i++)
        '[download] ${i}.0% of 10.00MiB at 1.00MiB/s',
      'ERROR: [youtube] abc: HTTP Error 403',
    ];
    final text = formatSupportDiagnosticLogs(
      lines,
      collapseProgress: true,
      maxLines: 50,
    );
    expect(text, contains('省略 97 条进度输出'));
    expect(text, contains('99.0% of 10.00MiB'));
    expect(text, contains('ERROR: [youtube] abc'));
    expect(text, contains('[download] Destination: video.mp4'));
  });

  test('log formatter keeps newest tail and bounds length', () {
    final lines = [for (var i = 0; i < 50; i++) 'line-$i'];
    final tail = formatSupportDiagnosticLogs(lines, maxLines: 5);
    expect(tail, 'line-45\nline-46\nline-47\nline-48\nline-49');
    final capped = formatSupportDiagnosticLogs([
      for (var i = 0; i < 200; i++) 'x' * 100,
    ], maxChars: 500);
    expect(capped.length, lessThanOrEqualTo(500));
    expect(capped, contains('较早日志已截断'));
  });
}
