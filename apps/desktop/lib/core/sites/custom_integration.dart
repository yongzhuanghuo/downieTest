import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../data/models/format_option.dart';
import '../../data/models/video_info.dart';
import '../storage/settings_storage.dart';
import 'plugins/generic_web_plugin.dart';

/// 自定义集成执行方式。
enum IntegrationExecutionType {
  javaScript('javaScript', 'JavaScript'),
  resourceDetection('resourceDetection', '资源检测');

  final String id;
  final String label;

  const IntegrationExecutionType(this.id, this.label);

  static IntegrationExecutionType fromRaw(Object? raw) {
    return raw?.toString() == 'resourceDetection'
        ? resourceDetection
        : javaScript;
  }
}

/// 资源检测匹配范围。
enum ResourceDetectionScope {
  fullURL('fullURL', '完整 URL'),
  lastPathComponent('lastPathComponent', '最后一个路径部分');

  final String id;
  final String label;

  const ResourceDetectionScope(this.id, this.label);

  static ResourceDetectionScope fromRaw(Object? raw) {
    return raw?.toString() == 'lastPathComponent'
        ? lastPathComponent
        : fullURL;
  }
}

/// 资源检测匹配方式。
enum ResourceDetectionMatching {
  literal('literal', '字面文本'),
  regex('regex', 'Regex');

  final String id;
  final String label;

  const ResourceDetectionMatching(this.id, this.label);

  static ResourceDetectionMatching fromRaw(Object? raw) {
    return raw?.toString() == 'regex' ? regex : literal;
  }
}

/// Downie 使用 Python 风格的命名分组 `(?P<ID>...)`，Dart RegExp 使用 `(?<ID>...)`。
String normalizeIntegrationRegex(String pattern) {
  return pattern.replaceAll('(?P<', '(?<');
}

/// 从资源 URL 取最后路径段（忽略查询参数和 fragment）。
String resourceLastPathComponent(String url) {
  try {
    final uri = Uri.parse(url);
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.isNotEmpty) return segments.last;
  } catch (_) {}
  final path = url.split('?').first.split('#').first;
  final parts = path.split('/').where((s) => s.isNotEmpty).toList();
  return parts.isEmpty ? url : parts.last;
}

Map<String, String> _stringMap(Object? raw) {
  if (raw is! Map) return const {};
  final out = <String, String>{};
  raw.forEach((key, value) {
    final k = key?.toString().trim() ?? '';
    if (k.isEmpty || value == null) return;
    out[k] = value.toString();
  });
  return out;
}

String? _httpUrl(String? raw, {String? baseUrl}) {
  var value = raw?.trim() ?? '';
  if (value.isEmpty) return null;
  var uri = Uri.tryParse(value);
  if (uri == null) return null;
  if (!uri.hasScheme) {
    final base = Uri.tryParse(baseUrl ?? '');
    if (base == null || !base.hasScheme) return null;
    uri = base.resolveUri(uri);
  }
  if ((uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
    return null;
  }
  return uri.toString();
}

bool? _boolOrString(Object? raw) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  final value = raw?.toString().trim().toLowerCase() ?? '';
  if (value == 'true' || value == '1') return true;
  if (value == 'false' || value == '0') return false;
  return null;
}

/// 用户自定义集成（插件）：URL 正则 + JavaScript 或资源检测。
///
/// 兼容 Downie 自定义集成的数据模型，支持在页面上下文执行 JS，通过
/// `window.downie.reportDownload(...)` 上报媒体，或使用资源检测模式匹配
/// 页面加载的单个媒体资源。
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
  final IntegrationExecutionType executionType;
  final ResourceDetectionScope resourceDetectionScope;
  final ResourceDetectionMatching resourceDetectionMatching;
  final String resourceDetectionMatch;
  final int? matchedResourceConnectionLimit;
  final String version;
  final bool isFromOnlineRegistry;

  const CustomIntegration({
    required this.id,
    required this.name,
    required this.urlRegex,
    this.userAgent = '',
    this.postLoadDelayMs = 0,
    required this.js,
    this.enabled = true,
    this.updatedAt = 0,
    this.executionType = IntegrationExecutionType.javaScript,
    this.resourceDetectionScope = ResourceDetectionScope.fullURL,
    this.resourceDetectionMatching = ResourceDetectionMatching.literal,
    this.resourceDetectionMatch = '',
    this.matchedResourceConnectionLimit,
    this.version = '1.0.0',
    this.isFromOnlineRegistry = false,
  });

  bool matches(String url) {
    if (!enabled || urlRegex.trim().isEmpty) return false;
    try {
      return RegExp(
        normalizeIntegrationRegex(urlRegex),
        caseSensitive: false,
      ).hasMatch(url);
    } catch (_) {
      return false;
    }
  }

  /// 是否匹配页面加载到的资源 URL（资源检测模式）。
  bool matchesResource(String resourceUrl) {
    if (!enabled || executionType != IntegrationExecutionType.resourceDetection) {
      return false;
    }
    final match = resourceDetectionMatch.trim();
    if (match.isEmpty) return false;
    final target = resourceDetectionScope == ResourceDetectionScope.fullURL
        ? resourceUrl
        : resourceLastPathComponent(resourceUrl);
    if (resourceDetectionMatching == ResourceDetectionMatching.literal) {
      return target.toLowerCase().contains(match.toLowerCase());
    }
    try {
      return RegExp(match, caseSensitive: false).hasMatch(target);
    } catch (_) {
      return false;
    }
  }

  /// URL 正则里命名捕获组 ID 的值（用于重复链接识别）。
  String? captureId(String url) {
    if (!enabled || urlRegex.trim().isEmpty) return null;
    try {
      final match = RegExp(
        normalizeIntegrationRegex(urlRegex),
        caseSensitive: false,
      ).firstMatch(url);
      final value = match?.namedGroup('ID')?.trim() ?? '';
      return value.isEmpty ? null : value;
    } catch (_) {
      return null;
    }
  }

  bool get hasValidRegex {
    if (urlRegex.trim().isEmpty) return false;
    try {
      RegExp(normalizeIntegrationRegex(urlRegex));
      return true;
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
    IntegrationExecutionType? executionType,
    ResourceDetectionScope? resourceDetectionScope,
    ResourceDetectionMatching? resourceDetectionMatching,
    String? resourceDetectionMatch,
    int? matchedResourceConnectionLimit,
    String? version,
    bool? isFromOnlineRegistry,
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
      executionType: executionType ?? this.executionType,
      resourceDetectionScope:
          resourceDetectionScope ?? this.resourceDetectionScope,
      resourceDetectionMatching:
          resourceDetectionMatching ?? this.resourceDetectionMatching,
      resourceDetectionMatch:
          resourceDetectionMatch ?? this.resourceDetectionMatch,
      matchedResourceConnectionLimit:
          matchedResourceConnectionLimit ??
          this.matchedResourceConnectionLimit,
      version: version ?? this.version,
      isFromOnlineRegistry:
          isFromOnlineRegistry ?? this.isFromOnlineRegistry,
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
    'executionType': executionType.id,
    'resourceDetectionScope': resourceDetectionScope.id,
    'resourceDetectionMatching': resourceDetectionMatching.id,
    'resourceDetectionMatch': resourceDetectionMatch,
    if (matchedResourceConnectionLimit != null)
      'matchedResourceConnectionLimit': matchedResourceConnectionLimit,
    'version': version,
    'isFromOnlineRegistry': isFromOnlineRegistry,
  };

  factory CustomIntegration.fromJson(Map<String, dynamic> json) {
    return CustomIntegration(
      id: (json['id'] ?? json['identifier'])?.toString() ?? '',
      name: json['name']?.toString() ?? '未命名集成',
      urlRegex: json['urlRegex']?.toString() ?? '',
      userAgent: json['userAgent']?.toString() ?? '',
      postLoadDelayMs:
          (json['postLoadDelayMs'] as num?)?.toInt() ??
          (((json['postLoadDelay'] as num?)?.toInt() ?? 0) * 1000),
      js: (json['js'] ?? json['code'])?.toString() ?? '',
      enabled: json['enabled'] as bool? ?? true,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      executionType: IntegrationExecutionType.fromRaw(json['executionType']),
      resourceDetectionScope: ResourceDetectionScope.fromRaw(
        json['resourceDetectionScope'],
      ),
      resourceDetectionMatching: ResourceDetectionMatching.fromRaw(
        json['resourceDetectionMatching'],
      ),
      resourceDetectionMatch:
          json['resourceDetectionMatch']?.toString() ?? '',
      matchedResourceConnectionLimit:
          (json['matchedResourceConnectionLimit'] as num?)?.toInt(),
      version: json['version']?.toString() ?? '1.0.0',
      isFromOnlineRegistry:
          json['isFromOnlineRegistry'] as bool? ?? false,
    );
  }
}

/// 一个可下载画质（qualities 数组元素）。
@immutable
class CustomIntegrationQuality {
  final String url;
  final int? width;
  final int? height;
  final Map<String, String> headers;
  final Map<String, String> encryptionKeyHeaderFields;
  final bool disableChunkedDownloads;
  final CustomIntegrationAudioQuality? audioQuality;

  const CustomIntegrationQuality({
    required this.url,
    this.width,
    this.height,
    this.headers = const {},
    this.encryptionKeyHeaderFields = const {},
    this.disableChunkedDownloads = false,
    this.audioQuality,
  });

  static CustomIntegrationQuality? fromJson(
    Object? raw, {
    String? baseUrl,
  }) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final url = _httpUrl(map['url']?.toString(), baseUrl: baseUrl);
    if (url == null) return null;
    return CustomIntegrationQuality(
      url: url,
      width: (map['width'] as num?)?.toInt(),
      height: (map['height'] as num?)?.toInt(),
      headers: _stringMap(map['headers']),
      encryptionKeyHeaderFields: _stringMap(
        map['encryptionKeyHeaderFields'],
      ),
      disableChunkedDownloads:
          _boolOrString(map['disableChunkedDownloads']) ?? false,
      audioQuality: CustomIntegrationAudioQuality.fromJson(
        map['audioQuality'],
        baseUrl: baseUrl,
      ),
    );
  }
}

/// 独立音轨信息。
@immutable
class CustomIntegrationAudioQuality {
  final String url;
  final int? bitrate;
  final Map<String, String> headers;
  final bool disableChunkedDownloads;

  const CustomIntegrationAudioQuality({
    required this.url,
    this.bitrate,
    this.headers = const {},
    this.disableChunkedDownloads = false,
  });

  static CustomIntegrationAudioQuality? fromJson(
    Object? raw, {
    String? baseUrl,
  }) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final url = _httpUrl(map['url']?.toString(), baseUrl: baseUrl);
    if (url == null) return null;
    return CustomIntegrationAudioQuality(
      url: url,
      bitrate: (map['bitrate'] as num?)?.toInt(),
      headers: _stringMap(map['headers']),
      disableChunkedDownloads:
          _boolOrString(map['disableChunkedDownloads']) ?? false,
    );
  }
}

/// 字幕条目。
@immutable
class CustomIntegrationSubtitle {
  final String url;
  final String title;

  const CustomIntegrationSubtitle({required this.url, required this.title});

  static CustomIntegrationSubtitle? fromJson(
    Object? raw, {
    String? baseUrl,
  }) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final url = _httpUrl(map['url']?.toString(), baseUrl: baseUrl);
    if (url == null) return null;
    final title = map['title']?.toString().trim() ?? '';
    if (title.isEmpty) return null;
    return CustomIntegrationSubtitle(url: url, title: title);
  }
}

/// 集成脚本上报的一条媒体或内嵌页面。
class CustomIntegrationReport {
  final String url;
  final String title;
  final String preview;
  final String description;
  final List<CustomIntegrationQuality> qualities;
  final List<CustomIntegrationSubtitle> subtitles;
  final String playlistName;
  final String showName;
  final int? playlistIndex;
  final int? playlistCount;
  final List<String> authors;
  final Map<String, String> context;
  final bool embedded;

  const CustomIntegrationReport({
    required this.url,
    this.title = '',
    this.preview = '',
    this.description = '',
    this.qualities = const [],
    this.subtitles = const [],
    this.playlistName = '',
    this.showName = '',
    this.playlistIndex,
    this.playlistCount,
    this.authors = const [],
    this.context = const {},
    this.embedded = false,
  });

  static CustomIntegrationReport? fromJson(
    Object? raw, {
    String? baseUrl,
    bool embedded = false,
  }) {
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

    final qualities = <CustomIntegrationQuality>[];
    final rawQualities = map['qualities'];
    if (rawQualities is List) {
      for (final item in rawQualities) {
        final quality = CustomIntegrationQuality.fromJson(
          item,
          baseUrl: baseUrl,
        );
        if (quality != null &&
            !qualities.any((q) => q.url == quality.url)) {
          qualities.add(quality);
        }
      }
    }

    var url = _httpUrl(map['url']?.toString(), baseUrl: baseUrl);
    if (url == null && !embedded && qualities.isNotEmpty) {
      url = qualities.first.url;
    }
    if (url == null) return null;
    if (!embedded && qualities.isEmpty) {
      // 旧格式只上报 url，后续由 videoInfoFromIntegration 统一判断媒体类型。
      // 这里已经完成了 http(s) 校验。
    }

    final subtitles = <CustomIntegrationSubtitle>[];
    final rawSubtitles = map['subtitles'];
    if (rawSubtitles is List) {
      for (final item in rawSubtitles) {
        final subtitle = CustomIntegrationSubtitle.fromJson(
          item,
          baseUrl: baseUrl,
        );
        if (subtitle != null) subtitles.add(subtitle);
      }
    }

    final authors = <String>[];
    final rawAuthors = map['authors'];
    if (rawAuthors is List) {
      for (final item in rawAuthors) {
        final value = item?.toString().trim() ?? '';
        if (value.isNotEmpty) authors.add(value);
      }
    }

    return CustomIntegrationReport(
      url: url,
      title: map['title']?.toString().trim() ?? '',
      preview: _httpUrl(map['preview']?.toString(), baseUrl: baseUrl) ??
          map['preview']?.toString().trim() ??
          '',
      description: map['description']?.toString().trim() ?? '',
      qualities: List.unmodifiable(qualities),
      subtitles: List.unmodifiable(subtitles),
      playlistName: map['playlistName']?.toString().trim() ?? '',
      showName: map['showName']?.toString().trim() ?? '',
      playlistIndex: (map['playlistIndex'] as num?)?.toInt(),
      playlistCount: (map['playlistCount'] as num?)?.toInt(),
      authors: List.unmodifiable(authors),
      context: _stringMap(map['context']),
      embedded: embedded,
    );
  }
}

/// 上报结果 → VideoInfo（不含网络请求，便于单测）。
///
/// 支持 Downie 的 qualities 数组：所有可识别画质都会成为格式选项；
/// 如果某个上报没有可用媒体，会继续尝试下一条上报。
VideoInfo? videoInfoFromIntegration({
  required String pageUrl,
  required String pageTitle,
  required List<CustomIntegrationReport> reports,
  required String userAgent,
  required String cookie,
  required String extractor,
  int? connectionLimit,
}) {
  for (final report in reports) {
    if (report.embedded) continue;
    final qualityList = report.qualities.isNotEmpty
        ? report.qualities
        : [CustomIntegrationQuality(url: report.url)];
    final formats = <FormatOption>[];
    final seen = <String>{};
    for (final quality in qualityList) {
      if (!seen.add(quality.url)) continue;
      final kind = detectMediaKind(quality.url);
      if (kind == null) {
        debugPrint('[自定义集成] 跳过不支持的上报地址: ${quality.url}');
        continue;
      }
      final spec = <String, dynamic>{
        'url': quality.url,
        'kind': kind,
        'referer': pageUrl,
        'cookie': cookie,
        'userAgent': userAgent,
        if (quality.headers.isNotEmpty) 'headers': quality.headers,
        if (quality.encryptionKeyHeaderFields.isNotEmpty)
          'encryptionKeyHeaderFields': quality.encryptionKeyHeaderFields,
        if (quality.disableChunkedDownloads)
          'disableChunkedDownloads': true,
        if (connectionLimit != null && connectionLimit > 0)
          'connections': connectionLimit,
      };
      final height = quality.height ?? 0;
      final label = height > 0
          ? '${height}p ${kind.toUpperCase()}'
          : '自定义集成 ${kind.toUpperCase()}';
      formats.add(
        FormatOption(
          formatId: jsonEncode(spec),
          label: label,
          height: height,
          ext: mediaExtensionForUrl(quality.url, kind),
          audioOnly: kind == 'audio',
          abr: quality.audioQuality?.bitrate,
        ),
      );
    }
    if (formats.isEmpty) continue;

    formats.sort((a, b) => b.height.compareTo(a.height));
    final uri = Uri.tryParse(pageUrl);
    final title = report.title.isNotEmpty
        ? report.title
        : (pageTitle.isNotEmpty ? pageTitle : (uri?.host ?? '视频'));
    final uploader = report.authors.isNotEmpty
        ? report.authors.first
        : (uri?.host ?? '');
    final playlistTitle = report.playlistName.isNotEmpty
        ? report.playlistName
        : report.showName;
    return VideoInfo(
      url: pageUrl,
      title: title,
      duration: 0,
      uploader: uploader,
      thumbnail: report.preview,
      extractor: extractor,
      videoId: report.url.hashCode.abs().toString(),
      formats: formats,
      playlistTitle: playlistTitle,
      rawJson: {
        if (report.description.isNotEmpty) 'description': report.description,
        if (report.playlistIndex != null)
          'playlistIndex': report.playlistIndex,
        if (report.playlistCount != null)
          'playlistCount': report.playlistCount,
        if (report.subtitles.isNotEmpty)
          'subtitles': [
            for (final s in report.subtitles) {'url': s.url, 'title': s.title},
          ],
        if (report.context.isNotEmpty) 'context': report.context,
      },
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

/// 插件运行日志（用于设置页控制台排查脚本）。
class CustomIntegrationLog {
  CustomIntegrationLog._();

  static const String fileName = 'custom_integration.log';
  static const int _maxLines = 400;

  static Future<File> _file() async {
    final dir = await SettingsStorage.getStorageDir();
    final logs = Directory('${dir.path}/logs');
    await logs.create(recursive: true);
    return File('${logs.path}/$fileName');
  }

  static Future<void> add(String message) async {
    final text = '[${DateTime.now().toIso8601String()}] $message';
    debugPrint('[自定义集成] $message');
    try {
      final file = await _file();
      await file.writeAsString('$text\n', mode: FileMode.append, flush: true);
      final lines = await file.readAsLines();
      if (lines.length > _maxLines) {
        await file.writeAsString(
          '${lines.sublist(lines.length - _maxLines).join('\n')}\n',
          flush: true,
        );
      }
    } catch (_) {}
  }

  static Future<String> readTail({int maxLines = 200}) async {
    try {
      final file = await _file();
      if (!await file.exists()) return '';
      final lines = await file.readAsLines();
      final start = lines.length > maxLines ? lines.length - maxLines : 0;
      return lines.sublist(start).join('\n');
    } catch (_) {
      return '';
    }
  }

  static Future<void> clear() async {
    try {
      final file = await _file();
      if (await file.exists()) await file.writeAsString('', flush: true);
    } catch (_) {}
  }
}
