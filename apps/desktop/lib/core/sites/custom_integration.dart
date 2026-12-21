import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/models/format_option.dart';
import '../../data/models/video_info.dart';
import '../storage/settings_storage.dart';
import 'plugins/generic_web_plugin.dart';

/// 用户自定义集成：URL 正则 + 在页面上下文执行的 JS。
///
/// 对标 Downie 的 Custom Integrations：解析命中时在 WebView 里加载页面，
/// 注入 [js]；脚本通过 `window.downie.reportDownload({url,title,preview})`
/// 上报媒体地址，再调用 `reportDone()` 结束。脚本只能访问页面和网络，
/// 不能读写本机文件。
@immutable
class CustomIntegration {
  final String id;
  final String name;
  final String urlRegex;
  final String userAgent;
  final int postLoadDelayMs;
  final String js;
  final bool enabled;
  final int updatedAt;

  const CustomIntegration({
    required this.id,
    required this.name,
    required this.urlRegex,
    this.userAgent = '',
    this.postLoadDelayMs = 0,
    required this.js,
    this.enabled = true,
    this.updatedAt = 0,
  });

  bool matches(String url) {
    if (!enabled || urlRegex.trim().isEmpty) return false;
    try {
      return RegExp(urlRegex, caseSensitive: false).hasMatch(url);
    } catch (_) {
      return false;
    }
  }

  bool get hasValidRegex {
    try {
      RegExp(urlRegex);
      return urlRegex.trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  CustomIntegration copyWith({
    String? id,
    String? name,
    String? urlRegex,
    String? userAgent,
    int? postLoadDelayMs,
    String? js,
    bool? enabled,
    int? updatedAt,
  }) {
    return CustomIntegration(
      id: id ?? this.id,
      name: name ?? this.name,
      urlRegex: urlRegex ?? this.urlRegex,
      userAgent: userAgent ?? this.userAgent,
      postLoadDelayMs: postLoadDelayMs ?? this.postLoadDelayMs,
      js: js ?? this.js,
      enabled: enabled ?? this.enabled,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'urlRegex': urlRegex,
    'userAgent': userAgent,
    'postLoadDelayMs': postLoadDelayMs,
    'js': js,
    'enabled': enabled,
    'updatedAt': updatedAt,
  };

  factory CustomIntegration.fromJson(Map<String, dynamic> json) {
    return CustomIntegration(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '未命名集成',
      urlRegex: json['urlRegex']?.toString() ?? '',
      userAgent: json['userAgent']?.toString() ?? '',
      postLoadDelayMs: (json['postLoadDelayMs'] as num?)?.toInt() ?? 0,
      js: json['js']?.toString() ?? '',
      enabled: json['enabled'] as bool? ?? true,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 集成脚本上报的一条媒体。
class CustomIntegrationReport {
  final String url;
  final String title;
  final String preview;

  const CustomIntegrationReport({
    required this.url,
    this.title = '',
    this.preview = '',
  });

  static CustomIntegrationReport? fromJson(Object? raw, {String? baseUrl}) {
    Map<String, dynamic> map;
    if (raw is Map) {
      map = Map<String, dynamic>.from(raw);
    } else if (raw is String) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) return null;
        map = Map<String, dynamic>.from(decoded);
      } catch (_) {
        return null;
      }
    } else {
      return null;
    }
    var url = map['url']?.toString().trim() ?? '';
    if (url.isEmpty) return null;
    var uri = Uri.tryParse(url);
    if (uri == null) return null;
    // 允许脚本上报相对地址（按当前页面解析）。
    if (!uri.hasScheme) {
      final base = Uri.tryParse(baseUrl ?? '');
      if (base == null || !base.hasScheme) return null;
      uri = base.resolveUri(uri);
      url = uri.toString();
    }
    if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    return CustomIntegrationReport(
      url: url,
      title: map['title']?.toString().trim() ?? '',
      preview: map['preview']?.toString().trim() ?? '',
    );
  }
}

/// 上报结果 → VideoInfo（不含网络请求，便于单测）。
///
/// 多个上报只取第一个可识别的媒体；同一次解析只入队一个任务，
/// 其余地址记录日志，后续需要时可扩展成播放列表。
VideoInfo? videoInfoFromIntegration({
  required String pageUrl,
  required String pageTitle,
  required List<CustomIntegrationReport> reports,
  required String userAgent,
  required String cookie,
  required String extractor,
}) {
  for (final report in reports) {
    final kind = detectMediaKind(report.url);
    if (kind == null) {
      debugPrint('[自定义集成] 跳过不支持的上报地址: ${report.url}');
      continue;
    }
    final uri = Uri.tryParse(pageUrl);
    final title = report.title.isNotEmpty
        ? report.title
        : (pageTitle.isNotEmpty ? pageTitle : (uri?.host ?? '视频'));
    final formatId = jsonEncode({
      'url': report.url,
      'kind': kind,
      'referer': pageUrl,
      'cookie': cookie,
      'userAgent': userAgent,
    });
    return VideoInfo(
      url: pageUrl,
      title: title,
      duration: 0,
      uploader: uri?.host ?? '',
      thumbnail: report.preview,
      extractor: extractor,
      videoId: report.url.hashCode.abs().toString(),
      formats: [
        FormatOption(
          formatId: formatId,
          label: '自定义集成 ${kind.toUpperCase()}',
          height: 0,
          ext: mediaExtensionForUrl(report.url, kind),
        ),
      ],
    );
  }
  return null;
}

/// 本地 JSON 存储：应用数据目录 `custom_integrations.json`。
///
/// 单例在 app 启动时 [load]，解析和设置页共用；写入是整文件覆盖，
/// 数据量小（用户手写集成），不需要数据库。
class CustomIntegrationsStore {
  CustomIntegrationsStore._();

  static final CustomIntegrationsStore instance = CustomIntegrationsStore._();

  static const String fileName = 'custom_integrations.json';

  List<CustomIntegration> _items = const [];
  bool _loaded = false;

  List<CustomIntegration> get items => List.unmodifiable(_items);
  bool get isLoaded => _loaded;

  /// 标记缓存失效；下次 [CustomIntegrationsProvider] 构建时重新读盘。
  void markStale() {
    _loaded = false;
  }

  Future<void> load() async {
    try {
      final dir = await SettingsStorage.getStorageDir();
      final file = File('${dir.path}/$fileName');
      if (await file.exists()) {
        final raw = await file.readAsString();
        _items = decodeItems(raw);
      } else {
        _items = const [];
      }
    } catch (e) {
      debugPrint('[自定义集成] 读取失败: $e');
      _items = const [];
    }
    _loaded = true;
  }

  Future<void> save(List<CustomIntegration> items) async {
    _items = List.unmodifiable(items);
    try {
      final dir = await SettingsStorage.getStorageDir();
      final file = File('${dir.path}/$fileName');
      await file.writeAsString(encodeItems(_items), flush: true);
    } catch (e) {
      debugPrint('[自定义集成] 保存失败: $e');
    }
  }

  CustomIntegration? match(String url) {
    for (final item in _items) {
      if (item.matches(url)) return item;
    }
    return null;
  }

  static List<CustomIntegration> decodeItems(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final item in decoded)
          if (item is Map)
            CustomIntegration.fromJson(Map<String, dynamic>.from(item)),
      ].where((item) => item.id.isNotEmpty).toList(growable: false);
    } catch (_) {
      return const [];
    }
  }

  static String encodeItems(List<CustomIntegration> items) {
    return const JsonEncoder.withIndent('  ')
        .convert(items.map((item) => item.toJson()).toList());
  }
}
