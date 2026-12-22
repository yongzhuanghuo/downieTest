import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:path/path.dart' as p;

import 'settings_storage.dart';
import 'site_registry.dart';

/// 站点登录 Cookie 统一层（唯一持久化存储：`cookies/{siteId}.txt`）
///
/// 设计：
/// - 登录弹窗抓到的 Cookie 统一写成 Netscape 格式 `cookies/{siteId}.txt`；
/// - 站点 HTTP 插件统一通过 [loadCookieHeader] / [loadCookieHeaderForUrl]
///   读取（域名过滤、去重、过期过滤都在这里做）；
/// - yt-dlp 只接受单个 `--cookies` 文件，所以 [prepareYtDlpCookieFile]
///   从同一份存储过滤合并出一个临时副本（只是子进程适配层，不保存状态）；
/// - 各站点的登录态判断规则统一放在 [siteLoginCookieNames] /
///   [hasSiteLoginCookies]，登录弹窗和解析逻辑共用。
class SiteCookies {
  SiteCookies._();

  static Future<Directory> _cookieDir() async {
    final dir = await SettingsStorage.getStorageDir();
    final cdir = Directory('${dir.path}/cookies');
    if (!await cdir.exists()) await cdir.create(recursive: true);
    return cdir;
  }

  static Future<File> cookieFile(String siteId) async {
    final dir = await _cookieDir();
    return File('${dir.path}/$siteId.txt');
  }

  static Future<bool> hasCookies(String siteId) async {
    try {
      final f = await cookieFile(siteId);
      return await f.exists() && await f.length() > 0;
    } catch (_) {
      return false;
    }
  }

  /// 将 WebView cookie 的过期时间换算成 Netscape 格式需要的 Unix 秒。
  ///
  /// 各平台插件返回值不统一：
  /// - macOS 返回毫秒；
  /// - Windows（flutter_inappwebview_windows 0.6.0）直接透传 CDP 的
  ///   `expires`，单位是秒。
  ///
  /// 之前一律按毫秒除以 1000，Windows 上所有持久 cookie 会变成 1970 年，
  /// yt-dlp 重试时拿不到登录态（仍报 bot check），随后被误判为不支持链接。
  @visibleForTesting
  static int netscapeExpirySeconds(int? expiresDate, {bool? isSessionOnly}) {
    if (isSessionOnly == true) return 0;
    final value = expiresDate ?? 0;
    if (value <= 0) return 0;
    // 1e11 秒约等于公元 5138 年，毫秒时间戳则从 1973 年起就超过该值。
    return value >= 100000000000 ? value ~/ 1000 : value;
  }

  /// YouTube 用来识别账号登录身份的稳定 Cookie（不含会频繁轮换的
  /// `__Secure-*PSIDTS` / `SIDCC` 等，避免指纹因正常刷新而误判）。
  static const _youTubeIdentityCookieNames = <String>{
    'SID',
    'HSID',
    'SSID',
    'APISID',
    'SAPISID',
    'LOGIN_INFO',
    '__Secure-1PSID',
    '__Secure-3PSID',
    '__Secure-1PAPISID',
    '__Secure-3PAPISID',
  };

  /// 有其中任意一个才算仍有 YouTube 登录态，否则只是游客 Cookie。
  static const _youTubeLoginCookieNames = <String>{
    'SID',
    'LOGIN_INFO',
    '__Secure-1PSID',
    '__Secure-3PSID',
  };

  /// 从 Netscape Cookie 文本中提取 YouTube 登录态指纹。
  ///
  /// 参考 Downie 4 的 `youTubeCookieFingerprint` 思路：只对登录身份相关的
  /// Cookie 计算稳定哈希，忽略游客 Cookie 与频繁轮换字段；同时判断是否
  /// 还存在未过期的登录 Cookie，供登录前清理旧 Cookie 使用。
  @visibleForTesting
  static ({String fingerprint, bool hasLogin}) youTubeCookieStateFromContent(
    String content, {
    DateTime? now,
  }) {
    final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final values = <String, String>{};
    var hasLogin = false;
    for (final raw in content.split('\n')) {
      final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (line.trim().isEmpty) continue;
      final httpOnly = line.startsWith('#HttpOnly_');
      if (!httpOnly && line.startsWith('#')) continue;
      final fields = line.split('\t');
      if (fields.length < 7) continue;
      final domain =
          (httpOnly ? fields[0].substring('#HttpOnly_'.length) : fields[0])
              .toLowerCase()
              .replaceFirst(RegExp(r'^\.'), '');
      if (domain != 'youtube.com' && !domain.endsWith('.youtube.com')) {
        continue;
      }
      final name = fields[5];
      if (!_youTubeIdentityCookieNames.contains(name)) continue;
      final value = fields[6];
      if (value.isEmpty) continue;
      final expiry = int.tryParse(fields[4]) ?? 0;
      if (expiry > 0 && expiry <= nowSec) continue;
      if (_youTubeLoginCookieNames.contains(name)) hasLogin = true;
      values['$name|$domain|${fields[2]}'] = value;
    }
    if (values.isEmpty) return (fingerprint: '', hasLogin: false);
    final canonical =
        (values.entries.map((e) => '${e.key}=${e.value}').toList()..sort())
            .join('\n');
    final fingerprint = sha256.convert(utf8.encode(canonical)).toString();
    return (fingerprint: fingerprint, hasLogin: hasLogin);
  }

  /// 读取当前 `cookies/youtube.txt` 的登录状态指纹。
  static Future<({String fingerprint, bool hasLogin})>
  youTubeCookieState() async {
    try {
      final file = await cookieFile('youtube');
      if (!await file.exists()) return (fingerprint: '', hasLogin: false);
      return youTubeCookieStateFromContent(await file.readAsString());
    } catch (_) {
      return (fingerprint: '', hasLogin: false);
    }
  }

  /// 各站点真正的登录态 Cookie 名称（全部小写，值非空才算已登录）。
  ///
  /// B 站游客页也会带 sid / b_lsid 等，抖音游客页也有大量 sid_guard 之类，
  /// 不能再用 "名字里含 sid/session" 的通用关键词，否则未登录也会被误判。
  static const Map<String, Set<String>> siteLoginCookieNames = {
    'youtube': {'sid', 'login_info', '__secure-1psid', '__secure-3psid'},
    'douyin': {'sessionid', 'sessionid_ss'},
    'bilibili': {'sessdata'},
    'xiaohongshu': {'web_session'},
    'kuaishou': {'passtoken', 'kuaishou.web.cp.api_st'},
    'weibo': {'sub', 'subp'},
    'twitter': {'auth_token'},
    'vimeo': {'vimeo'},
    'twitch': {'auth-token'},
    'instagram': {'sessionid', 'ds_user_id'},
    'tiktok': {'sessionid', 'sessionid_ss'},
  };

  /// 按站点规则判断 Cookie 列表里是否存在有效登录态。
  ///
  /// 已知站点只认关键登录 Cookie；未知站点才回退到通用关键词。
  @visibleForTesting
  static bool hasSiteLoginCookies(
    String siteId,
    Iterable<({String name, String value})> cookies,
  ) {
    final expected = siteLoginCookieNames[siteId];
    if (expected != null) {
      return cookies.any(
        (c) =>
            expected.contains(c.name.toLowerCase()) &&
            c.value.trim().isNotEmpty,
      );
    }
    return cookies.any((c) {
      final n = c.name.toLowerCase();
      final v = c.value.trim();
      if (v.isEmpty) return false;
      return n.contains('session') ||
          n.contains('sid') ||
          n.contains('sess') ||
          n.contains('login');
    });
  }

  /// 把 webview 抓到的 cookie 写成 Netscape 格式
  static Future<void> saveCookies(String siteId, List<Cookie> cookies) async {
    final buf = StringBuffer();
    buf.writeln('# Netscape HTTP Cookie File');
    buf.writeln('# This file is generated by Downie. Do not edit.');
    buf.writeln();
    for (final c in cookies) {
      final domain = c.domain;
      if (domain == null || domain.isEmpty) continue;
      final path = (c.path?.isNotEmpty ?? false) ? c.path! : '/';
      final secure = (c.isSecure ?? false) ? 'TRUE' : 'FALSE';
      // includeSubdomains 必须和域名是否以 . 开头一致（.douyin.com→TRUE，www.douyin.com→FALSE），
      // 否则 Python http.cookiejar 会 assert domain_specified == initial_dot 报错
      final includeSubdomains = domain.startsWith('.') ? 'TRUE' : 'FALSE';
      final expiry = netscapeExpirySeconds(
        c.expiresDate,
        isSessionOnly: c.isSessionOnly,
      );
      buf.writeln(
        '$domain\t$includeSubdomains\t$path\t$secure\t$expiry\t${c.name}\t${c.value}',
      );
    }
    final f = await cookieFile(siteId);
    await f.writeAsString(buf.toString());
    debugPrint('[Cookie] 保存 ${cookies.length} 条到 ${f.path}');
  }

  static Future<void> clearCookies(String siteId) async {
    try {
      final f = await cookieFile(siteId);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 清除所有站点的登录 cookie 文件
  static Future<int> clearAllSites() async {
    var removed = 0;
    try {
      final dir = await _cookieDir();
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.txt')) {
          await entity.delete();
          removed++;
        }
      }
    } catch (_) {}
    return removed;
  }

  /// 把 Netscape Cookie 文本解析成 HTTP `Cookie` 头。
  ///
  /// 统一处理 `#HttpOnly_`、过期时间（`expiry > 0 && <= now` 丢弃）和空值，
  /// 供站点插件直连请求使用。
  @visibleForTesting
  static String cookieHeaderFromNetscape(String content, {DateTime? now}) {
    final nowSec = (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000;
    final parts = <String>[];
    for (final raw in content.split('\n')) {
      final line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw;
      if (line.trim().isEmpty) continue;
      final httpOnly = line.startsWith('#HttpOnly_');
      if (!httpOnly && line.startsWith('#')) continue;
      final fields = line.split('\t');
      if (fields.length < 7) continue;
      final expiry = int.tryParse(fields[4]) ?? 0;
      if (expiry > 0 && expiry <= nowSec) continue;
      final name = fields[5].trim();
      final value = fields[6].trim();
      if (name.isEmpty || value.isEmpty) continue;
      parts.add('$name=$value');
    }
    return parts.join('; ');
  }

  /// 判断 HTTP Cookie 头里是否包含该站点的登录态 Cookie。
  @visibleForTesting
  static bool cookieHeaderHasSiteLogin(String siteId, String header) {
    final cookies = <({String name, String value})>[];
    for (final part in header.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      cookies.add((
        name: part.substring(0, idx).trim(),
        value: part.substring(idx + 1).trim(),
      ));
    }
    return hasSiteLoginCookies(siteId, cookies);
  }

  /// 读取某站点 cookie 文件，拼成 HTTP `Cookie` 头。
  /// 没有文件或解析失败返回空字符串；插件直接发 HTTP 请求时用。
  static Future<String> loadCookieHeader(String siteId) async {
    try {
      final f = await cookieFile(siteId);
      if (!await f.exists()) return '';
      return cookieHeaderFromNetscape(await f.readAsString());
    } catch (_) {
      return '';
    }
  }

  /// 根据 URL 找内置站点配置（host 后缀匹配），没有返回 null。
  static SiteConfig? siteForUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    if (host.isEmpty) return null;
    for (final site in kLoginSites) {
      for (final domain in site.domains) {
        if (host == domain || host.endsWith('.$domain')) return site;
      }
    }
    return null;
  }

  /// 读取与 URL 匹配的 Cookie 头。
  ///
  /// 与 yt-dlp 走同一套过滤/合并规则：优先该站点自己的 cookie 文件，
  /// 没有时从其它文件中筛选该域名 Cookie；未知站点也能按域名匹配。
  static Future<String> loadCookieHeaderForUrl(String url) async {
    final paths = await allCookieFilePaths();
    if (paths.isEmpty) return '';
    final files = <String, String>{};
    for (final path in paths) {
      try {
        files[path] = await File(path).readAsString();
      } catch (_) {}
    }
    final merged = mergeNetscapeCookiesForUrl(url, files);
    if (merged.isEmpty) return '';
    return cookieHeaderFromNetscape(merged);
  }

  static int _ytdlpCookieSeq = 0;

  /// 把多个 Netscape cookie 文件过滤、合并成一份适用于 [url] 的 cookie 文本。
  ///
  /// yt-dlp 的 `--cookies` 实际只会读取最后一个参数对应的文件；之前把
  /// `cookies/` 下所有 `.txt` 依次传进去时，只有目录遍历顺序最后一个生效，
  /// 不同机器目录顺序不同会导致明明保存了 `youtube.txt`，yt-dlp 却用了
  /// `douyin.txt` 里的旧访客 Cookie，登录后重试仍然报 bot check。
  ///
  /// 这里只保留与目标站点域名匹配的 Cookie；目标站点有自己的 cookie 文件时
  /// 优先且只使用它，避免其他站点文件里混入的跨站旧 Cookie 污染登录态。
  @visibleForTesting
  static String mergeNetscapeCookiesForUrl(
    String url,
    Map<String, String> files,
  ) {
    final site = resolveSite(url);
    final allowed = <String>{
      for (final d in [...site.domains, ...site.allCookieDomains])
        (d.startsWith('.') ? d.substring(1) : d).toLowerCase(),
    };
    final preferredName = '${site.id}.txt'.toLowerCase();

    bool matchesDomain(String rawDomain) {
      final norm = rawDomain.toLowerCase().replaceFirst(RegExp(r'^\.'), '');
      if (norm.isEmpty) return false;
      return allowed.any(
        (target) =>
            norm == target ||
            norm.endsWith('.$target') ||
            target.endsWith('.$norm'),
      );
    }

    String? collect(Map<String, String> sourceFiles) {
      final merged = <String, String>{};
      final ordered = sourceFiles.entries.toList()
        ..sort((a, b) {
          final ap = p.basename(a.key).toLowerCase() == preferredName;
          final bp = p.basename(b.key).toLowerCase() == preferredName;
          if (ap != bp) return ap ? 1 : -1;
          return a.key.compareTo(b.key);
        });
      for (final entry in ordered) {
        for (final raw in entry.value.split('\n')) {
          final line = raw.endsWith('\r')
              ? raw.substring(0, raw.length - 1)
              : raw;
          if (line.trim().isEmpty) continue;
          final httpOnly = line.startsWith('#HttpOnly_');
          if (!httpOnly && line.startsWith('#')) continue;
          final fields = line.split('\t');
          if (fields.length < 7) continue;
          final domain = httpOnly
              ? fields[0].substring('#HttpOnly_'.length)
              : fields[0];
          if (!matchesDomain(domain)) continue;
          merged['$domain\t${fields[2]}\t${fields[5]}'] = line;
        }
      }
      if (merged.isEmpty) return null;
      return '${merged.values.join('\n')}\n';
    }

    final preferred = <String, String>{
      for (final entry in files.entries)
        if (p.basename(entry.key).toLowerCase() == preferredName)
          entry.key: entry.value,
    };
    if (preferred.isNotEmpty) {
      final only = collect(preferred);
      if (only != null) return only;
    }
    return collect(files) ?? '';
  }

  /// 为一次 yt-dlp 调用准备合并后的临时 cookie 文件；没有可用 cookie 返回 null。
  ///
  /// 持久 Cookie 始终只在 `cookies/*.txt`；这里写出的临时文件只是给
  /// yt-dlp 的 `--cookies` 参数用的快照，避免 yt-dlp 回写污染原文件，
  /// 也避免多站点文件互相覆盖。
  static Future<String?> prepareYtDlpCookieFile(
    String url, {
    List<String>? paths,
  }) async {
    final allPaths = paths ?? await allCookieFilePaths();
    if (allPaths.isEmpty) return null;
    final files = <String, String>{};
    for (final path in allPaths) {
      try {
        files[path] = await File(path).readAsString();
      } catch (_) {}
    }
    final merged = mergeNetscapeCookiesForUrl(url, files);
    if (merged.isEmpty) return null;
    try {
      final dir = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}downie6_ytdlp_cookies',
      );
      if (!await dir.exists()) await dir.create(recursive: true);
      // 顺手清理 24 小时前的临时 cookie 文件，避免长期运行堆积。
      try {
        final cutoff = DateTime.now().subtract(const Duration(hours: 24));
        await for (final entity in dir.list()) {
          if (entity is File) {
            final modified = (await entity.stat()).modified;
            if (modified.isBefore(cutoff)) {
              try {
                await entity.delete();
              } catch (_) {}
            }
          }
        }
      } catch (_) {}
      final seq = _ytdlpCookieSeq++;
      final file = File(
        '${dir.path}${Platform.pathSeparator}'
        'cookies_${pid}_${DateTime.now().microsecondsSinceEpoch}_$seq.txt',
      );
      await file.writeAsString('# Netscape HTTP Cookie File\n\n$merged');
      return file.path;
    } catch (_) {
      return null;
    }
  }

  /// 所有已登录站点的 cookie 文件路径（下载时全部 --cookies 传给 yt-dlp）
  static Future<List<String>> allCookieFilePaths() async {
    try {
      final dir = await _cookieDir();
      final files = await dir.list().toList();
      return files
          .whereType<File>()
          .where((f) => f.path.endsWith('.txt'))
          .map((f) => f.path)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}
