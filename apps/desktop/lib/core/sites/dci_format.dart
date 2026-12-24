import 'dart:convert';

import 'custom_integration.dart';

/// Downie 自定义集成文件格式 `.dci` 使用 XML property list。
///
/// 这里实现一个只覆盖 `.dci` 所需类型的轻量读写器，避免为单个文件格式
/// 增加额外依赖。支持 dict/string/integer/real/bool/array 与 CDATA。
Map<String, Object> parseDciPlist(String xml) {
  final dictMatch = RegExp(
    r'<dict>([\s\S]*)</dict>',
    caseSensitive: false,
  ).firstMatch(xml);
  if (dictMatch == null) return const {};
  return _parseDict(dictMatch.group(1)!);
}

Map<String, Object> _parseDict(String body) {
  final result = <String, Object>{};
  final re = RegExp(
    r'<key>([\s\S]*?)</key>\s*'
    r'(<string>([\s\S]*?)</string>'
    r'|<integer>([\s\S]*?)</integer>'
    r'|<real>([\s\S]*?)</real>'
    r'|<true\s*/>'
    r'|<false\s*/>'
    r'|<array>([\s\S]*?)</array>)',
    caseSensitive: false,
  );
  for (final m in re.allMatches(body)) {
    final key = _xmlText(m.group(1)!).trim();
    if (key.isEmpty) continue;
    if (m.group(3) != null) {
      result[key] = _xmlText(m.group(3)!);
    } else if (m.group(4) != null) {
      result[key] = int.tryParse(m.group(4)!.trim()) ?? 0;
    } else if (m.group(5) != null) {
      result[key] = double.tryParse(m.group(5)!.trim()) ?? 0;
    } else if (m.group(6) != null) {
      final arrayBody = m.group(6)!;
      result[key] = [
        for (final item in RegExp(
          r'<string>([\s\S]*?)</string>',
          caseSensitive: false,
        ).allMatches(arrayBody))
          _xmlText(item.group(1)!),
      ];
    } else if (m.group(0)!.toLowerCase().contains('<false')) {
      result[key] = false;
    } else {
      result[key] = true;
    }
  }
  return result;
}

String _xmlText(String raw) {
  final cdata = RegExp(
    r'^\s*<!\[CDATA\[([\s\S]*?)\]\]>\s*$',
  ).firstMatch(raw);
  if (cdata != null) return cdata.group(1)!;
  return raw.replaceAllMapped(
    RegExp(r'&(#x[0-9a-fA-F]+|#\d+|lt|gt|amp|quot|apos);'),
    (m) {
      final entity = m.group(1)!;
      if (entity.startsWith('#x')) {
        final code = int.tryParse(entity.substring(2), radix: 16);
        return code == null ? m.group(0)! : String.fromCharCode(code);
      }
      if (entity.startsWith('#')) {
        final code = int.tryParse(entity.substring(1));
        return code == null ? m.group(0)! : String.fromCharCode(code);
      }
      return switch (entity) {
        'lt' => '<',
        'gt' => '>',
        'amp' => '&',
        'quot' => '"',
        'apos' => "'",
        _ => m.group(0)!,
      };
    },
  );
}

String _xmlEscape(String value) {
  return value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

/// 解析 Downie `.dci` 文件为自定义集成。
CustomIntegration? customIntegrationFromDci(String xml, {int? now}) {
  final map = parseDciPlist(xml);
  final id = map['identifier']?.toString().trim() ?? '';
  if (id.isEmpty) return null;
  final name = map['name']?.toString().trim() ?? '';
  final urlRegex = map['urlRegex']?.toString() ?? '';
  if (urlRegex.trim().isEmpty) return null;
  final postLoadSeconds = map['postLoadDelay'];
  final delaySeconds = postLoadSeconds is int
      ? postLoadSeconds
      : int.tryParse(postLoadSeconds?.toString() ?? '') ?? 0;
  final connectionLimit = map['matchedResourceConnectionLimit'];
  final isRegistry =
      map['isFromOnlineRegistry'] == true ||
      map['isFromOnlineRegistry']?.toString().toLowerCase() == 'true';
  return CustomIntegration(
    id: id,
    name: name.isEmpty ? id : name,
    urlRegex: urlRegex,
    userAgent: map['userAgent']?.toString() ?? '',
    postLoadDelayMs: (delaySeconds < 0 ? 0 : delaySeconds) * 1000,
    js: map['code']?.toString() ?? '',
    enabled: true,
    updatedAt: now ?? DateTime.now().millisecondsSinceEpoch,
    executionType: IntegrationExecutionType.fromRaw(map['executionType']),
    resourceDetectionScope: ResourceDetectionScope.fromRaw(
      map['resourceDetectionScope'],
    ),
    resourceDetectionMatching: ResourceDetectionMatching.fromRaw(
      map['resourceDetectionMatching'],
    ),
    resourceDetectionMatch:
        map['resourceDetectionMatch']?.toString() ?? '',
    matchedResourceConnectionLimit: connectionLimit is int
        ? connectionLimit
        : int.tryParse(connectionLimit?.toString() ?? ''),
    version: map['version']?.toString() ?? '1.0.0',
    isFromOnlineRegistry: isRegistry,
  );
}

/// 导出为 Downie 兼容的 `.dci` XML plist。
String customIntegrationToDci(CustomIntegration item) {
  final buffer = StringBuffer()
    ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
    ..writeln(
      '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" '
      '"http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    )
    ..writeln('<plist version="1.0">')
    ..writeln('<dict>');

  void stringEntry(String key, String value) {
    buffer
      ..writeln('\t<key>$key</key>')
      ..writeln('\t<string>${_xmlEscape(value)}</string>');
  }

  stringEntry('code', item.js);
  stringEntry('executionType', item.executionType.id);
  stringEntry('identifier', item.id);
  buffer.writeln('\t<key>isFromOnlineRegistry</key>');
  buffer.writeln(item.isFromOnlineRegistry ? '\t<true/>' : '\t<false/>');
  if (item.matchedResourceConnectionLimit != null) {
    buffer
      ..writeln('\t<key>matchedResourceConnectionLimit</key>')
      ..writeln(
        '\t<integer>${item.matchedResourceConnectionLimit}</integer>',
      );
  }
  stringEntry('name', item.name);
  buffer
    ..writeln('\t<key>postLoadDelay</key>')
    ..writeln('\t<integer>${(item.postLoadDelayMs / 1000).round()}</integer>');
  if (item.executionType == IntegrationExecutionType.resourceDetection) {
    stringEntry('resourceDetectionMatch', item.resourceDetectionMatch);
    stringEntry('resourceDetectionMatching', item.resourceDetectionMatching.id);
    stringEntry('resourceDetectionScope', item.resourceDetectionScope.id);
  }
  stringEntry('urlRegex', item.urlRegex);
  stringEntry('userAgent', item.userAgent);
  stringEntry('version', item.version);
  buffer
    ..writeln('</dict>')
    ..writeln('</plist>');
  return buffer.toString();
}

/// 解析剪贴板/文件导入内容：支持本地 JSON（单条/数组）和 Downie `.dci`。
List<CustomIntegration> parseIntegrationImport(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return const [];
  if (text.startsWith('<')) {
    final item = customIntegrationFromDci(text);
    return item == null ? const [] : [item];
  }
  try {
    final decoded = jsonDecode(text);
    if (decoded is List) {
      return CustomIntegrationsStore.decodeItems(text);
    }
    if (decoded is Map) {
      final item = CustomIntegration.fromJson(
        Map<String, dynamic>.from(decoded),
      );
      return item.id.isEmpty ? const [] : [item];
    }
  } catch (_) {}
  return const [];
}
