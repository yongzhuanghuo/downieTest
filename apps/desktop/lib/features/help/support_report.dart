import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/api/api_base.dart';
import '../../core/storage/downloads_dao.dart';
import '../../core/storage/settings_storage.dart';
import '../../data/models/download_task.dart';
import '../../shared/branding/app_brand.dart';

/// 支持报告内容。与 Downie 的 Support 窗口字段对齐：
/// 邮箱、相关链接、需要账户（站点）、消息、诊断信息。
class SupportReport {
  final String email;
  final String url;
  final String account;
  final String message;
  final String diagnostics;

  const SupportReport({
    required this.email,
    required this.url,
    required this.account,
    required this.message,
    required this.diagnostics,
  });

  String get subject => url.isEmpty
      ? '[${AppBrand.name}] 反馈'
      : '[${AppBrand.name}] 报告链接';

  String get body {
    final buffer = StringBuffer();
    buffer.writeln('联系邮箱：$email');
    if (url.isNotEmpty) buffer.writeln('链接：$url');
    if (account.isNotEmpty) buffer.writeln('需要账户：$account');
    buffer.writeln();
    buffer.writeln('问题描述：');
    buffer.writeln(message.trim().isEmpty ? '（未填写）' : message.trim());
    if (diagnostics.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('--- 诊断信息 ---');
      buffer.writeln(diagnostics.trim());
    }
    return buffer.toString();
  }

  /// 复制给用户粘贴到任意邮箱的完整文本。
  String get clipboardText => '收件人：${AppBrand.supportEmail}\n'
      '主题：$subject\n\n$body';

  Uri get mailtoUri => Uri(
        scheme: 'mailto',
        path: AppBrand.supportEmail,
        queryParameters: {'subject': subject, 'body': body},
      );

  /// 服务端 `/api/support/report` 的请求体。
  Map<String, dynamic> toJson() => {
        'email': email,
        'url': url,
        'account': account,
        'message': message,
        'diagnostics': diagnostics,
      };
}

class SupportSendResult {
  final bool ok;
  final String message;

  const SupportSendResult({required this.ok, required this.message});
}

/// 通过我们的服务端提交（Downie 同款方式）：不依赖用户本机邮件客户端。
/// 服务端转发到支持邮箱；未配置 SMTP 时返回明确错误，由界面回退到复制/邮件。
Future<SupportSendResult> sendSupportReport(
  SupportReport report, {
  http.Client? client,
}) async {
  final uri = Uri.parse('$kApiBase/api/support/report');
  final sender = client ?? http.Client();
  try {
    final clientFields = await _supportClientFields();
    final response = await sender
        .post(
          uri,
          headers: const {'Content-Type': 'application/json; charset=utf-8'},
          body: jsonEncode({
            ...report.toJson(),
            'platform': Platform.operatingSystem,
            ...clientFields,
          }),
        )
        .timeout(const Duration(seconds: 25));
    Map<String, dynamic> data = const {};
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) data = decoded;
    } catch (_) {}
    final message = data['message']?.toString();
    if (response.statusCode == 200 && data['ok'] == true) {
      return SupportSendResult(ok: true, message: message ?? '已发送');
    }
    return SupportSendResult(
      ok: false,
      message: message ?? '发送失败（HTTP ${response.statusCode}）',
    );
  } catch (_) {
    return const SupportSendResult(
      ok: false,
      message: '无法连接服务器，请检查网络后重试',
    );
  } finally {
    if (client == null) sender.close();
  }
}

/// 返回 null 表示合法；否则返回中文错误提示。
String? validateSupportEmail(String value) {
  final email = value.trim();
  if (email.isEmpty) return '请输入邮箱地址';
  if (email.length > 255) return '邮箱地址过长';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
    return '邮箱格式不正确';
  }
  return null;
}

SupportReport buildSupportReport({
  required String email,
  String url = '',
  String account = '',
  String message = '',
  String diagnostics = '',
}) {
  return SupportReport(
    email: email.trim(),
    url: url.trim(),
    account: account.trim(),
    message: message,
    diagnostics: diagnostics,
  );
}

/// 客户端版本（缓存一次，供 payload 与诊断信息复用）。
String? _cachedAppVersion;

Future<String> _appVersionText() async {
  final cached = _cachedAppVersion;
  if (cached != null) return cached;
  try {
    final info = await PackageInfo.fromPlatform();
    final value = '${info.version} (${info.buildNumber})';
    _cachedAppVersion = value;
    return value;
  } catch (_) {
    return '未知';
  }
}

Future<Map<String, String>> _supportClientFields() async {
  final version = await _appVersionText();
  if (version == '未知') return const {};
  return {'version': version};
}

/// 从报告里移除敏感字段，避免 Cookie/Token/签名参数进入支持邮箱。
///
/// 原则：保留能排查问题的错误码、URL 主机/路径、格式 ID、状态；
/// 只把认证类的值替换为 `***`，日志仍保持可读。
String sanitizeSupportDiagnosticLine(String line) {
  var s = line;
  // 先做长度保护，避免整页 HTML/JSON 被 debugPrint 后拖慢正则。
  if (s.length > 4000) s = '${s.substring(0, 4000)}…';

  // JSON/Map 形式的字段先只替换值，保留 json 结构便于排查。
  s = s.replaceAllMapped(
    RegExp(
      r'''(["'](?:Cookie|Set-Cookie|Authorization|Proxy-Authorization|X-Csrf-Token)["']\s*:\s*["'])([^"']*)(["'])''',
      caseSensitive: false,
    ),
    (m) => '${m[1]}***${m[3]}',
  );

  // 请求/响应头里的认证信息（Cookie、Set-Cookie、Authorization 等）。
  // 要求行首或空白前导，避免再次匹配上面已经脱敏的 JSON 字段；
  // `[解析] cookie:` 只是本地 cookie 文件路径/“无”，保留原文便于排查。
  if (!s.contains('[解析] cookie:')) {
    s = s.replaceAllMapped(
      RegExp(
        r'(^|\s)(Cookie|Set-Cookie|Authorization|Proxy-Authorization|X-Csrf-Token)\s*:\s*[^\n]+',
        caseSensitive: false,
      ),
      (m) => '${m[1]}${m[2]}: ***',
    );
  }

  // 常见的 key=value / cookie 片段（抖音、B 站、YouTube、小红书等）。
  s = s.replaceAllMapped(
    RegExp(
      r'((?:SESSDATA|msToken|sessionid(?:_ss)?|passToken|pass_token|bili_jct|'
      r'DedeUserID(?:__ckMd5)?|LOGIN_INFO|auth_token|web_session|SAPISID|HSID|SSID|'
      r'APISID|csrf_token|access_token|refresh_token|sid_tt|sid_guard|uid_tt|'
      r'VISITOR_INFO1_LIVE|__Secure-[0-9A-Za-z_-]+|__Host-[0-9A-Za-z_-]+)'
      r'\s*[=:]\s*)([^;&\s,]+)',
      caseSensitive: false,
    ),
    (m) => '${m[1]}***',
  );

  // 较短的 YouTube/Google Cookie 名（区分大小写，避免误伤普通单词）。
  s = s.replaceAllMapped(
    RegExp(r'\b(SID|SIDCC|HSID|SSID|APISID|SAPISID|PREF)\s*=\s*([^;&\s,]+)'),
    (m) => '${m[1]}=***',
  );

  // URL 查询参数里的签名/令牌（yt-dlp 调试输出里经常带完整直链）。
  s = s.replaceAllMapped(
    RegExp(
      r'''([?&](?:sig|lsig|signature|token|key|expire|expires|vkey|authkey|auth_key|access_token|st|e|deadline|n|pot|ei|nonce)=)([^&\s"'<>#]+)''',
      caseSensitive: false,
    ),
    (m) => '${m[1]}***',
  );

  const maxLineLength = 1800;
  if (s.length > maxLineLength) {
    s = '${s.substring(0, maxLineLength)}…';
  }
  return s;
}

bool _isNoisyLogLine(String line) {
  // 站点登录调试行只有 cookie 名称/数量，对排查报错没有帮助。
  return line.contains('[解析]   名字:') ||
      line.contains('[登录]   cookie:') ||
      line.contains('cookieNames=');
}

bool _isProgressLine(String line) {
  return RegExp(r'^\[download\]\s+\d+(?:\.\d+)?%\s+of\s').hasMatch(line);
}

/// 清洗并压缩一段日志，供诊断信息使用。
///
/// - 去掉 cookie 名称噪声行
/// - 屏蔽 Cookie/Token/签名值
/// - yt-dlp 进度行按连续段折叠，只保留最后 3 条
/// - 保留尾部 [maxLines] 行；超长时保留最新的尾部内容
String formatSupportDiagnosticLogs(
  Iterable<String> rawLines, {
  int maxLines = 200,
  int maxChars = 20000,
  bool collapseProgress = false,
  int maxProgressLines = 3,
}) {
  final out = <String>[];
  final progressRun = <String>[];

  void flushProgress() {
    if (progressRun.isEmpty) return;
    if (progressRun.length <= maxProgressLines) {
      out.addAll(progressRun);
    } else {
      out.add(
        '[download] ...（省略 ${progressRun.length - maxProgressLines} 条进度输出）',
      );
      out.addAll(progressRun.sublist(progressRun.length - maxProgressLines));
    }
    progressRun.clear();
  }

  for (final raw in rawLines) {
    final line = sanitizeSupportDiagnosticLine(raw);
    if (_isNoisyLogLine(line)) continue;
    if (collapseProgress && _isProgressLine(line)) {
      progressRun.add(line);
      continue;
    }
    flushProgress();
    out.add(line);
  }
  flushProgress();

  final start = out.length > maxLines ? out.length - maxLines : 0;
  final text = out.sublist(start).join('\n');
  if (text.length <= maxChars) return text;
  const marker = '...(较早日志已截断)';
  final keep = maxChars - marker.length - 1;
  if (keep <= 0) return text.substring(text.length - maxChars);
  return '$marker\n${text.substring(text.length - keep)}';
}

/// 收集会随报告发送的诊断信息：环境摘要、最近应用日志、任务日志。
/// 不包含下载视频内容；日志中的 Cookie/Token/签名值会自动屏蔽。
Future<String> collectSupportDiagnostics({String? taskId}) async {
  final buffer = StringBuffer();
  final version = await _appVersionText();
  buffer.writeln('=== 诊断信息 ===');
  buffer.writeln('应用版本：$version');
  buffer.writeln(
    '系统：${Platform.operatingSystem} '
    '${Platform.operatingSystemVersion}',
  );
  buffer.writeln('时间：${DateTime.now().toIso8601String()}');
  if (taskId != null && taskId.isNotEmpty) {
    buffer.writeln('任务 ID：$taskId');
    try {
      final task = await DownloadsDao.instance.findById(taskId);
      if (task != null) {
        _writeTaskSummary(buffer, task);
      }
    } catch (_) {
      // 数据库未初始化或任务已清理不影响报告其余部分。
    }
  }

  try {
    final s = SettingsStorage.instance.current;
    const qualityLabels = [
      '自动最佳',
      '每次询问',
      '360P',
      '480P',
      '720P',
      '1080P',
      '4K',
    ];
    final quality =
        s.qualityPreference >= 0 && s.qualityPreference < qualityLabels.length
        ? qualityLabels[s.qualityPreference]
        : '${s.qualityPreference}';
    String yesNo(bool v) => v ? '是' : '否';
    final proxyScheme = Uri.tryParse(s.proxy.trim())?.scheme ?? '';
    buffer.writeln(
      '代理：${s.proxy.trim().isEmpty ? '未配置' : '已配置${proxyScheme.isEmpty ? '' : '（$proxyScheme）'}'}',
    );
    buffer.writeln(
      '浏览器 Cookie 读取：${s.cookiesFromBrowser.trim().isEmpty ? '未启用' : s.cookiesFromBrowser.trim()}',
    );
    buffer.writeln(
      '下载：并发=${s.maxConcurrent}，每任务连接=${s.connectionsPerDownload}，'
      '分块=${s.chunkSizeMb <= 0 ? '关闭' : '${s.chunkSizeMb} MB'}',
    );
    buffer.writeln(
      '画质：$quality，优先 MP4=${yesNo(s.preferMp4)}，强制 MP4=${yesNo(s.forceMp4)}',
    );
    buffer.writeln(
      '引擎：强制 HLS 重编码=${yesNo(s.forceReencode)}，'
      '原生 HLS=${yesNo(s.nativeHlsEngine)}，'
      '禁用登录对话框=${yesNo(s.disableLoginDialogs)}，'
      '自动提取不支持的链接=${yesNo(s.autoUgeUnsupported)}',
    );
  } catch (_) {
    buffer.writeln('设置：读取失败');
  }
  buffer.writeln('说明：日志中的 Cookie、Token、签名参数已自动屏蔽。');

  try {
    final dir = await SettingsStorage.getStorageDir();
    final logDir = Directory('${dir.path}/logs');
    if (await logDir.exists()) {
      final files = await logDir
          .list()
          .where((e) => e is File && e.path.endsWith('.log'))
          .cast<File>()
          .toList();
      final appFiles = files
          .where((f) => _baseName(f.path).startsWith('app_'))
          .toList();
      appFiles.sort(
        (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
      );
      if (appFiles.isNotEmpty) {
        final appLog = appFiles.first;
        final tail = await _readDiagnosticTail(
          appLog,
          maxLines: 200,
          maxChars: 18000,
          collapseProgress: false,
        );
        buffer.writeln();
        buffer.writeln('--- 最近应用日志（${_baseName(appLog.path)}）---');
        buffer.writeln(tail.isEmpty ? '（空）' : tail);
      } else {
        buffer.writeln();
        buffer.writeln('--- 最近应用日志（未找到）---');
      }

      if (taskId != null && taskId.isNotEmpty) {
        final taskLog = File('${logDir.path}/task_$taskId.log');
        buffer.writeln();
        buffer.writeln('--- 任务日志（task_$taskId.log）---');
        if (await taskLog.exists()) {
          final tail = await _readDiagnosticTail(
            taskLog,
            maxLines: 300,
            maxChars: 28000,
            collapseProgress: true,
          );
          buffer.writeln(tail.isEmpty ? '（空）' : tail);
        } else {
          buffer.writeln('（该任务没有生成下载日志，可能失败在解析阶段）');
        }
      }
    } else {
      buffer.writeln();
      buffer.writeln('--- 日志 ---');
      buffer.writeln('（日志目录不存在）');
    }
  } catch (e) {
    buffer.writeln();
    buffer.writeln('--- 日志 ---');
    buffer.writeln('（读取失败：$e）');
  }

  final text = buffer.toString();
  const maxChars = 56000;
  if (text.length <= maxChars) return text;
  return '${text.substring(0, maxChars)}\n...(诊断信息已截断)';
}

void _writeTaskSummary(StringBuffer buffer, DownloadTask task) {
  String safe(String value) => sanitizeSupportDiagnosticLine(value);
  buffer.writeln('任务标题：${safe(task.title.isEmpty ? '（空）' : task.title)}');
  buffer.writeln('任务链接：${safe(task.url)}');
  buffer.writeln(
    '任务站点：${task.extractor.isEmpty ? '未知' : task.extractor}，'
    '状态：${task.status.name}，重试：${task.retryCount}',
  );
  buffer.writeln(
    '任务格式：${task.formatLabel.isEmpty ? '未知' : task.formatLabel}'
    '（id=${safe(task.formatId.isEmpty ? '空' : task.formatId)}，'
    '高度=${task.height}，扩展名=${task.ext}，纯音频=${task.audioOnly ? '是' : '否'}）',
  );
  if (task.error != null && task.error!.trim().isNotEmpty) {
    buffer.writeln('任务错误：${safe(task.error!.trim())}');
  }
}

String _baseName(String path) {
  final index = path.lastIndexOf(Platform.pathSeparator);
  final slash = path.lastIndexOf('/');
  final cut = index > slash ? index : slash;
  return cut < 0 ? path : path.substring(cut + 1);
}

Future<String> _readDiagnosticTail(
  File file, {
  required int maxLines,
  required int maxChars,
  required bool collapseProgress,
}) async {
  try {
    final lines = await file.readAsLines();
    return formatSupportDiagnosticLogs(
      lines,
      maxLines: maxLines,
      maxChars: maxChars,
      collapseProgress: collapseProgress,
    );
  } catch (_) {
    return '';
  }
}
