import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Downie 4 支持网站条目（由设置页列表还原）。
class SiteCatalogEntry {
  final String name;
  final String host;
  final bool adult;

  const SiteCatalogEntry({
    required this.name,
    required this.host,
    this.adult = false,
  });

  factory SiteCatalogEntry.fromJson(Map<String, dynamic> json) {
    return SiteCatalogEntry(
      name: json['name']?.toString() ?? '',
      host: json['host']?.toString() ?? '',
      adult: json['adult'] == true,
    );
  }

  /// 设置页按「名称 + 域名」保存站点覆盖项；同名域名可以不同。
  String get key => '${name.toLowerCase()}|${host.toLowerCase()}';

  bool get isValidHost {
    final h = host.trim().toLowerCase();
    return h.isNotEmpty &&
        h != 'any' &&
        h != '(none)' &&
        h.contains('.') &&
        !h.contains(' ');
  }

  bool matchesUrl(String url) {
    if (!isValidHost) return false;
    final uri = Uri.tryParse(url);
    final urlHost = uri?.host.toLowerCase() ?? '';
    if (urlHost.isEmpty) return false;
    var h = host.trim().toLowerCase();
    if (h.startsWith('www.')) h = h.substring(4);
    final normalizedUrl =
        urlHost.startsWith('www.') ? urlHost.substring(4) : urlHost;
    return normalizedUrl == h || normalizedUrl.endsWith('.$h');
  }

  bool matchesQuery(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return name.toLowerCase().contains(q) || host.toLowerCase().contains(q);
  }
}

/// 单个站点的下载选项覆盖。null 表示沿用全局设置。
class SiteDownloadOptions {
  final bool? downloadSubtitles;
  final bool? includeGeneratedSubtitles;
  final bool? forceHlsReencode;
  final bool? useNativeHls;
  final bool? chunkedDownloads;
  final int? maxConcurrent;
  final int? qualityPreference;

  const SiteDownloadOptions({
    this.downloadSubtitles,
    this.includeGeneratedSubtitles,
    this.forceHlsReencode,
    this.useNativeHls,
    this.chunkedDownloads,
    this.maxConcurrent,
    this.qualityPreference,
  });

  bool get isEmpty =>
      downloadSubtitles == null &&
      includeGeneratedSubtitles == null &&
      forceHlsReencode == null &&
      useNativeHls == null &&
      chunkedDownloads == null &&
      maxConcurrent == null &&
      qualityPreference == null;

  factory SiteDownloadOptions.fromMap(Map<String, dynamic> map) {
    bool? asBool(String key) => map[key] is bool ? map[key] as bool : null;
    int? asInt(String key) => (map[key] as num?)?.toInt();
    return SiteDownloadOptions(
      downloadSubtitles: asBool('downloadSubtitles'),
      includeGeneratedSubtitles: asBool('includeGeneratedSubtitles'),
      forceHlsReencode: asBool('forceHlsReencode'),
      useNativeHls: asBool('useNativeHls'),
      chunkedDownloads: asBool('chunkedDownloads'),
      maxConcurrent: asInt('maxConcurrent'),
      qualityPreference: asInt('qualityPreference'),
    );
  }

  Map<String, dynamic> toMap() => {
    if (downloadSubtitles != null) 'downloadSubtitles': downloadSubtitles,
    if (includeGeneratedSubtitles != null)
      'includeGeneratedSubtitles': includeGeneratedSubtitles,
    if (forceHlsReencode != null) 'forceHlsReencode': forceHlsReencode,
    if (useNativeHls != null) 'useNativeHls': useNativeHls,
    if (chunkedDownloads != null) 'chunkedDownloads': chunkedDownloads,
    if (maxConcurrent != null) 'maxConcurrent': maxConcurrent,
    if (qualityPreference != null) 'qualityPreference': qualityPreference,
  };

  SiteDownloadOptions copyWith({
    bool? downloadSubtitles,
    bool? includeGeneratedSubtitles,
    bool? forceHlsReencode,
    bool? useNativeHls,
    bool? chunkedDownloads,
    int? maxConcurrent,
    int? qualityPreference,
  }) {
    return SiteDownloadOptions(
      downloadSubtitles: downloadSubtitles ?? this.downloadSubtitles,
      includeGeneratedSubtitles:
          includeGeneratedSubtitles ?? this.includeGeneratedSubtitles,
      forceHlsReencode: forceHlsReencode ?? this.forceHlsReencode,
      useNativeHls: useNativeHls ?? this.useNativeHls,
      chunkedDownloads: chunkedDownloads ?? this.chunkedDownloads,
      maxConcurrent: maxConcurrent ?? this.maxConcurrent,
      qualityPreference: qualityPreference ?? this.qualityPreference,
    );
  }
}

class SiteCatalogData {
  final int total;
  final List<SiteCatalogEntry> sites;

  const SiteCatalogData({required this.total, required this.sites});

  factory SiteCatalogData.fromJson(Map<String, dynamic> json) {
    final sites = (json['sites'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (e) => SiteCatalogEntry.fromJson(Map<String, dynamic>.from(e)),
        )
        .where((e) => e.name.isNotEmpty)
        .toList(growable: false);
    return SiteCatalogData(
      total: (json['total'] as num?)?.toInt() ?? sites.length,
      sites: sites,
    );
  }

  /// 找 URL 对应的站点条目（优先匹配最长域名）。
  SiteCatalogEntry? findForUrl(String url) {
    SiteCatalogEntry? best;
    var bestLen = 0;
    for (final site in sites) {
      if (!site.isValidHost || !site.matchesUrl(url)) continue;
      if (site.host.length > bestLen) {
        best = site;
        bestLen = site.host.length;
      }
    }
    return best;
  }

  List<SiteCatalogEntry> filter(String query, {bool showAdult = false}) {
    final q = query.trim();
    return [
      for (final site in sites)
        if ((showAdult || !site.adult) && site.matchesQuery(q)) site,
    ];
  }
}

final siteCatalogProvider = FutureProvider<SiteCatalogData>((ref) async {
  final raw = await rootBundle.loadString('assets/site_catalog.json');
  final decoded = jsonDecode(raw);
  if (decoded is! Map) {
    throw const FormatException('site_catalog.json 格式错误');
  }
  return SiteCatalogData.fromJson(Map<String, dynamic>.from(decoded));
});

/// 同步查询缓存：启动/设置页加载后可用；未加载时返回 null。
class SiteCatalogCache {
  SiteCatalogCache._();
  static SiteCatalogData? data;

  static Future<void> load() async {
    try {
      final raw = await rootBundle.loadString('assets/site_catalog.json');
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        data = SiteCatalogData.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // 启动早期 rootBundle 不可用时由设置页 provider 再加载。
    }
  }
}
