import 'package:flutter/foundation.dart';

import '../../core/storage/site_cookies.dart';
import '../../core/storage/site_registry.dart';
import '../../shared/routes/navigator_key.dart';
import 'site_login_dialog.dart';

/// 是否为 YouTube 链接。
bool isYouTubeUrl(String url) {
  final lower = url.toLowerCase();
  return lower.contains('youtube.com') || lower.contains('youtu.be');
}

/// 登录/风控失败时给用户看的提示。
///
/// YouTube 的 `Sign in to confirm you're not a bot` 不是普通站点登录，
/// 而是反爬验证；提示用户用登录浏览器或浏览器 Cookie，而不是误以为站点不支持。
String loginRequiredMessage(String url) {
  final lower = url.toLowerCase();
  if (lower.contains('tiktok.com/shortdrama/')) {
    return 'TikTok 短剧需要登录后观看：请在登录窗口登录 TikTok，再重试解析';
  }
  if (lower.contains('xiaohongshu.com') || lower.contains('xhslink.')) {
    return '小红书需要登录后才能解析：请在登录窗口登录小红书，再重试';
  }
  if (isYouTubeUrl(url)) {
    return 'YouTube 风控要求登录/验证：请用登录浏览器登录 YouTube，'
        '或在设置→高级选择已登录 YouTube 的浏览器 Cookie';
  }
  return '该网站需要登录后才能解析';
}

/// 是否为「需要登录/cookie」类错误
bool isCookieError(String message) {
  final m = message.toLowerCase();
  const kws = [
    'cookie',
    'login',
    'sign in',
    'sign-in',
    'bot',
    'authentication',
    'registered',
    '登录',
    '验证',
    '需要登录',
  ];
  return kws.any(m.contains);
}

/// 是否为解析超时。YouTube 等已知站点的超时通常是网络/代理问题；
/// 小众站点的超时由调用方按 Downie 语义引导到用户自定义提取。
bool isParseTimeoutError(String message) {
  final m = message.toLowerCase();
  return m.contains('解析超时') || m.contains('timed out') || m.contains('timeout');
}

/// 是否为明确的「被登出 / 会话失效 / 账号失效」类错误。
///
/// 这类错误说明旧 Cookie 已经不可用，登录前应先清掉旧 Cookie；
/// 单纯的 `Sign in to confirm you're not a bot` 可能是 IP 风控，
/// 不能仅凭它就无条件清掉仍可能有效的 Cookie。
@visibleForTesting
bool isYouTubeSignedOutError(String message) {
  final m = message.toLowerCase();
  const kws = [
    'signed out',
    'signed-out',
    'logged out',
    'you have been logged out',
    'has been signed out',
    'account has been terminated',
    'account was terminated',
    'account terminated',
    'session has expired',
    'session expired',
    'login_required',
    'cookies are no longer valid',
    'no longer logged in',
  ];
  return kws.any(m.contains);
}

/// 弹「需要登录」提示并引导登录对应站点；返回 true 表示登录成功。
/// 解析失败和下载失败都会调用。
Future<bool> promptSiteLogin(String url, {String? error}) async {
  final ctx = rootNavigatorKey.currentContext;
  if (ctx == null) return false;
  final site = resolveSite(url);
  if (site.id == 'youtube') {
    final state = await SiteCookies.youTubeCookieState();
    final signedOut = isYouTubeSignedOutError(error ?? '');
    if (signedOut || !state.hasLogin) {
      if (state.fingerprint.isNotEmpty) {
        final fp = state.fingerprint.substring(0, 12);
        final reason = signedOut ? '已登出/会话失效' : '缺少登录 Cookie';
        debugPrint('[登录] YouTube $reason，清除旧 Cookie（指纹 $fp）');
      } else if (signedOut) {
        debugPrint('[登录] YouTube 已登出，清除旧 Cookie');
      }
      await SiteCookies.clearCookies('youtube');
    } else {
      final fp = state.fingerprint.substring(0, 12);
      debugPrint('[登录] YouTube 现有 Cookie 指纹 $fp，登录后刷新');
    }
  }
  // Downie 是直接弹出登录浏览器窗口，不再多一层「去登录」确认。
  // 优先打开真正需要登录的页面（如抖音视频页），而不是站点首页。
  return SiteLoginDialog.show(ctx, site, initialUrl: url);
}
