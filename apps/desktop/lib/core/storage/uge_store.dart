import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'settings_storage.dart';

/// 用户自定义提取的书签。
@immutable
class UgeBookmark {
  final String name;
  final String url;
  final String pageTitle;

  const UgeBookmark({
    required this.name,
    required this.url,
    this.pageTitle = '',
  });

  UgeBookmark copyWith({String? name, String? url, String? pageTitle}) =>
      UgeBookmark(
        name: name ?? this.name,
        url: url ?? this.url,
        pageTitle: pageTitle ?? this.pageTitle,
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        'url': url,
        'pageTitle': pageTitle,
      };

  factory UgeBookmark.fromJson(Map<String, dynamic> json) => UgeBookmark(
        name: (json['name'] as String?) ?? '',
        url: (json['url'] as String?) ?? '',
        pageTitle: (json['pageTitle'] as String?) ?? '',
      );
}

/// 地址栏历史记录（对应 Downie 的 UGEHistory）。
@immutable
class UgeHistoryEntry {
  final String url;
  final String title;
  final String host;
  final DateTime lastAccess;

  const UgeHistoryEntry({
    required this.url,
    required this.title,
    required this.host,
    required this.lastAccess,
  });

  UgeHistoryEntry copyWith({String? title, DateTime? lastAccess}) =>
      UgeHistoryEntry(
        url: url,
        title: title ?? this.title,
        host: host,
        lastAccess: lastAccess ?? this.lastAccess,
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        'title': title,
        'host': host,
        'lastAccess': lastAccess.millisecondsSinceEpoch,
      };

  factory UgeHistoryEntry.fromJson(Map<String, dynamic> json) =>
      UgeHistoryEntry(
        url: (json['url'] as String?) ?? '',
        title: (json['title'] as String?) ?? '',
        host: (json['host'] as String?) ?? '',
        lastAccess: DateTime.fromMillisecondsSinceEpoch(
          (json['lastAccess'] as num?)?.toInt() ?? 0,
        ),
      );
}

/// UGE 持久化选项（对应 Downie UGECore.Options + 图片/关闭相关偏好）。
@immutable
class UgePreferences {
  /// 浏览器 UA：macos / ios / custom / chrome（Windows 默认 chrome）。
  final String userAgentMode;

  /// 自定义 User-Agent（userAgentMode == custom 时生效）。
  final String customUserAgent;

  final bool popupsEnabled;
  final bool compatibilityLayer;
  final bool mergeHlsStreams;
  final bool muted;
  final bool sidebarVisible;
  final bool warnOnClose;

  /// 图片自动清理：0=任意导航时清理（默认），1=仅跨站导航时清理，2=从不清理。
  final int imageClearingMode;

  /// 图片排序：0=发现顺序，1=面积从大到小。
  final int imageSortingMode;

  const UgePreferences({
    this.userAgentMode = '',
    this.customUserAgent = '',
    this.popupsEnabled = false,
    this.compatibilityLayer = true,
    this.mergeHlsStreams = true,
    this.muted = false,
    this.sidebarVisible = true,
    this.warnOnClose = true,
    this.imageClearingMode = 0,
    this.imageSortingMode = 0,
  });

  UgePreferences copyWith({
    String? userAgentMode,
    String? customUserAgent,
    bool? popupsEnabled,
    bool? compatibilityLayer,
    bool? mergeHlsStreams,
    bool? muted,
    bool? sidebarVisible,
    bool? warnOnClose,
    int? imageClearingMode,
    int? imageSortingMode,
  }) =>
      UgePreferences(
        userAgentMode: userAgentMode ?? this.userAgentMode,
        customUserAgent: customUserAgent ?? this.customUserAgent,
        popupsEnabled: popupsEnabled ?? this.popupsEnabled,
        compatibilityLayer: compatibilityLayer ?? this.compatibilityLayer,
        mergeHlsStreams: mergeHlsStreams ?? this.mergeHlsStreams,
        muted: muted ?? this.muted,
        sidebarVisible: sidebarVisible ?? this.sidebarVisible,
        warnOnClose: warnOnClose ?? this.warnOnClose,
        imageClearingMode: imageClearingMode ?? this.imageClearingMode,
        imageSortingMode: imageSortingMode ?? this.imageSortingMode,
      );

  Map<String, dynamic> toJson() => {
        'userAgentMode': userAgentMode,
        'customUserAgent': customUserAgent,
        'popupsEnabled': popupsEnabled,
        'compatibilityLayer': compatibilityLayer,
        'mergeHlsStreams': mergeHlsStreams,
        'muted': muted,
        'sidebarVisible': sidebarVisible,
        'warnOnClose': warnOnClose,
        'imageClearingMode': imageClearingMode,
        'imageSortingMode': imageSortingMode,
      };

  factory UgePreferences.fromJson(Map<String, dynamic> json) =>
      UgePreferences(
        userAgentMode: (json['userAgentMode'] as String?) ?? '',
        customUserAgent: (json['customUserAgent'] as String?) ?? '',
        popupsEnabled: (json['popupsEnabled'] as bool?) ?? false,
        compatibilityLayer: (json['compatibilityLayer'] as bool?) ?? true,
        mergeHlsStreams: (json['mergeHlsStreams'] as bool?) ?? true,
        muted: (json['muted'] as bool?) ?? false,
        sidebarVisible: (json['sidebarVisible'] as bool?) ?? true,
        warnOnClose: (json['warnOnClose'] as bool?) ?? true,
        imageClearingMode: (json['imageClearingMode'] as num?)?.toInt() ?? 0,
        imageSortingMode: (json['imageSortingMode'] as num?)?.toInt() ?? 0,
      );
}

@immutable
class UgePersistedState {
  final List<UgeBookmark> bookmarks;
  final List<UgeHistoryEntry> history;
  final UgePreferences preferences;

  const UgePersistedState({
    this.bookmarks = const [],
    this.history = const [],
    this.preferences = const UgePreferences(),
  });

  Map<String, dynamic> toJson() => {
        'bookmarks': bookmarks.map((b) => b.toJson()).toList(),
        'history': history.map((h) => h.toJson()).toList(),
        'preferences': preferences.toJson(),
      };

  factory UgePersistedState.fromJson(Map<String, dynamic> json) {
    final bookmarks = <UgeBookmark>[];
    final rawBookmarks = json['bookmarks'];
    if (rawBookmarks is List) {
      for (final item in rawBookmarks) {
        if (item is Map) {
          final bookmark =
              UgeBookmark.fromJson(Map<String, dynamic>.from(item));
          if (bookmark.url.isNotEmpty) bookmarks.add(bookmark);
        }
      }
    }
    final history = <UgeHistoryEntry>[];
    final rawHistory = json['history'];
    if (rawHistory is List) {
      for (final item in rawHistory) {
        if (item is Map) {
          final entry = UgeHistoryEntry.fromJson(Map<String, dynamic>.from(item));
          if (entry.url.isNotEmpty) history.add(entry);
        }
      }
    }
    final rawPrefs = json['preferences'];
    return UgePersistedState(
      bookmarks: bookmarks,
      history: history,
      preferences: rawPrefs is Map
          ? UgePreferences.fromJson(Map<String, dynamic>.from(rawPrefs))
          : const UgePreferences(),
    );
  }
}

/// 读写 UGE 状态文件（书签、地址历史、选项）。
///
/// 不依赖 Hive，独立成文件，避免把 UGE 的大量可变状态塞进 AppSettings；
/// 文件损坏/不可写时退化为内存模式，不影响提取功能。
class UgeStore {
  UgeStore._();

  static final UgeStore instance = UgeStore._();
  static const _fileName = 'uge_state.json';
  static const int maxHistory = 200;

  UgePersistedState _state = const UgePersistedState();
  bool _loaded = false;
  File? _overrideFile;
  Future<void>? _loading;
  Future<void> _saving = Future<void>.value();

  UgePersistedState get state => _state;
  bool get loaded => _loaded;

  /// 测试时指定文件路径；传入 null 恢复默认路径。
  void debugUseFile(File? file) {
    _overrideFile = file;
    _loaded = false;
    _state = const UgePersistedState();
    _loading = null;
  }

  Future<File> _resolveFile() async {
    if (_overrideFile != null) return _overrideFile!;
    final dir = await SettingsStorage.getStorageDir();
    return File('${dir.path}/$_fileName');
  }

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final file = await _resolveFile();
      if (await file.exists()) {
        final text = await file.readAsString();
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          _state = UgePersistedState.fromJson(
            Map<String, dynamic>.from(decoded),
          );
        }
      }
    } catch (e) {
      debugPrint('[UGE] 读取状态失败，使用默认值: $e');
    } finally {
      _loaded = true;
    }
  }

  Future<void> _persist() {
    final snapshot = _state;
    _saving = _saving.then((_) async {
      try {
        final file = await _resolveFile();
        final parent = file.parent;
        if (!await parent.exists()) await parent.create(recursive: true);
        final tmp = File('${file.path}.tmp');
        await tmp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
        await tmp.rename(file.path);
      } catch (e) {
        debugPrint('[UGE] 保存状态失败: $e');
      }
    });
    return _saving;
  }

  Future<void> setPreferences(UgePreferences preferences) async {
    await ensureLoaded();
    _state = UgePersistedState(
      bookmarks: _state.bookmarks,
      history: _state.history,
      preferences: preferences,
    );
    await _persist();
  }

  Future<void> saveBookmarks(List<UgeBookmark> bookmarks) async {
    await ensureLoaded();
    _state = UgePersistedState(
      bookmarks: List<UgeBookmark>.unmodifiable(bookmarks),
      history: _state.history,
      preferences: _state.preferences,
    );
    await _persist();
  }

  /// 记录一次页面访问；同 URL 会更新时间/标题并移到最前。
  Future<void> recordHistory({
    required String url,
    required String title,
    required String host,
    DateTime? now,
  }) async {
    if (url.isEmpty || url == 'about:blank') return;
    if (!url.startsWith('http://') && !url.startsWith('https://')) return;
    await ensureLoaded();
    final time = now ?? DateTime.now();
    final list = List<UgeHistoryEntry>.of(_state.history)
      ..removeWhere(
        (e) => _sameHistoryUrl(e.url, url),
      );
    list.insert(
      0,
      UgeHistoryEntry(
        url: url,
        title: title.trim().isEmpty ? host : title.trim(),
        host: host,
        lastAccess: time,
      ),
    );
    if (list.length > maxHistory) list.removeRange(maxHistory, list.length);
    _state = UgePersistedState(
      bookmarks: _state.bookmarks,
      history: List<UgeHistoryEntry>.unmodifiable(list),
      preferences: _state.preferences,
    );
    await _persist();
  }

  Future<void> updateHistoryTitle({
    required String url,
    required String title,
  }) async {
    if (url.isEmpty || title.trim().isEmpty) return;
    await ensureLoaded();
    final index =
        _state.history.indexWhere((e) => _sameHistoryUrl(e.url, url));
    if (index < 0) return;
    final entry = _state.history[index];
    if (entry.title == title.trim()) return;
    final list = List<UgeHistoryEntry>.of(_state.history);
    list[index] = entry.copyWith(title: title.trim());
    _state = UgePersistedState(
      bookmarks: _state.bookmarks,
      history: List<UgeHistoryEntry>.unmodifiable(list),
      preferences: _state.preferences,
    );
    await _persist();
  }

  Future<void> clearHistory() async {
    await ensureLoaded();
    _state = UgePersistedState(
      bookmarks: _state.bookmarks,
      history: const [],
      preferences: _state.preferences,
    );
    await _persist();
  }

  static bool _sameHistoryUrl(String a, String b) {
    if (a == b) return true;
    String norm(String v) {
      final uri = Uri.tryParse(v);
      if (uri == null) return v;
      final path = uri.path.endsWith('/') && uri.path.length > 1
          ? uri.path.substring(0, uri.path.length - 1)
          : uri.path;
      return '${uri.scheme}://${uri.host.toLowerCase()}$path${uri.hasQuery ? '?${uri.query}' : ''}';
    }

    return norm(a) == norm(b);
  }

  /// 地址栏输入时的历史/书签联想。
  List<UgeHistoryEntry> searchHistory(String query, {int limit = 8}) {
    final q = query.trim().toLowerCase();
    Iterable<UgeHistoryEntry> items = _state.history;
    if (q.isNotEmpty) {
      items = items.where((e) =>
          e.url.toLowerCase().contains(q) ||
          e.title.toLowerCase().contains(q) ||
          e.host.toLowerCase().contains(q));
    }
    return items.take(limit).toList(growable: false);
  }
}
