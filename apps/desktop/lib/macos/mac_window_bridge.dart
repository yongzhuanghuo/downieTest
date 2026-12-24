import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../features/downloads/web_capture_dialog.dart';

/// 主窗口与独立子窗口之间的桥（macOS / Windows 共用）。
///
/// 子窗口运行在单独的 Flutter 引擎里；结果通过原生层转发回主引擎，
/// 再调用主窗口里原本的入队/排队回调。
class MacWindowBridge {
  MacWindowBridge._();

  static final MacWindowBridge instance = MacWindowBridge._();
  static const _channel = MethodChannel('downie4/windows');
  static const _menuBarChannel = MethodChannel('downie4/menubar');

  /// 关闭菜单栏图标弹出的 NSPopover。
  Future<void> closeMenuBarPopover() async {
    try {
      await _menuBarChannel.invokeMethod<void>('closePopover');
    } catch (_) {}
  }

  final Map<String, _UgeSession> _sessions = {};
  final Map<String, Future<dynamic> Function(dynamic payload)> _handlers = {};
  bool _installed = false;
  bool _helpOpen = false;
  bool _preferencesOpen = false;
  bool _historyOpen = false;
  bool _supportOpen = false;
  int _nextId = 0;

  /// 主引擎注册给子窗口调用的处理器（帮助支持入口、菜单栏快照等）。
  void registerHandler(
    String name,
    Future<dynamic> Function(dynamic payload) handler,
  ) {
    _handlers[name] = handler;
    _install();
  }

  void unregisterHandler(String name) {
    _handlers.remove(name);
  }

  VoidCallback? onWindowsChanged;

  void _install() {
    if (_installed) return;
    _installed = true;
    _channel.setMethodCallHandler(_handleMainCall);
  }

  /// 打开一个独立的自定义提取窗口（1010×584），主窗口保持原样。
  Future<List<CapturedMedia>?> openUge({
    required String url,
    required bool auto,
    UgeEnqueue? onAdd,
    Future<void> Function(String url)? onQueuePage,
  }) async {
    _install();
    final sessionId =
        'uge-${DateTime.now().microsecondsSinceEpoch}-${_nextId++}';
    final session = _UgeSession(onAdd: onAdd, onQueuePage: onQueuePage);
    _sessions[sessionId] = session;
    try {
      await _channel.invokeMethod<String>('createWindow', {
        'sessionId': sessionId,
        'type': 'uge',
        'title': '用户自定义视频提取',
        'width': 1010.0,
        'height': 584.0,
        'url': url,
        'auto': auto,
        'payload': jsonEncode({
          'type': 'uge',
          'sessionId': sessionId,
          'url': url,
          'auto': auto,
        }),
      });
    } catch (e) {
      _sessions.remove(sessionId);
      debugPrint('[窗口] 创建自定义提取窗口失败: $e');
      return null;
    }
    return session.completer.future;
  }

  /// 打开独立的帮助窗口；已经打开时把它提到前面。
  ///
  /// [topic] 为帮助主题的稳定 id（如 `kUgeHelpTopicId`），传入后会直接
  /// 定位到该主题并滚动左侧列表。
  Future<void> openHelp({String? topic}) async {
    _install();
    final topicValue = (topic ?? '').trim();
    if (_helpOpen) {
      try {
        await _channel.invokeMethod('focusWindow', {
          'sessionId': 'help',
          if (topicValue.isNotEmpty) 'topic': topicValue,
        });
      } catch (_) {}
      return;
    }
    _helpOpen = true;
    try {
      await _channel.invokeMethod<String>('createWindow', {
        'sessionId': 'help',
        'type': 'help',
        'title': '帮助',
        'fullSize': false,
        'width': 920.0,
        'height': 620.0,
        if (topicValue.isNotEmpty) 'topic': topicValue,
        'payload': jsonEncode({
          'type': 'help',
          if (topicValue.isNotEmpty) 'topic': topicValue,
        }),
      });
    } catch (e) {
      _helpOpen = false;
      debugPrint('[窗口] 创建帮助窗口失败: $e');
    }
  }

  /// 打开独立的偏好设置窗口；已经打开时把它提到前面。
  Future<void> openPreferences() async {
    _install();
    if (_preferencesOpen) {
      try {
        await _channel.invokeMethod('focusWindow', {
          'sessionId': 'preferences',
        });
      } catch (_) {}
      return;
    }
    _preferencesOpen = true;
    try {
      await _channel.invokeMethod<String>('createWindow', {
        'sessionId': 'preferences',
        'type': 'preferences',
        'title': '偏好设置',
        'fullSize': false,
        'width': 940.0,
        'height': 630.0,
        'payload': jsonEncode({'type': 'preferences'}),
      });
    } catch (e) {
      _preferencesOpen = false;
      debugPrint('[窗口] 创建偏好设置窗口失败: $e');
    }
  }

  /// 打开独立的历史记录窗口；已经打开时把它提到前面。
  Future<void> openHistory() async {
    _install();
    if (_historyOpen) {
      try {
        await _channel.invokeMethod('focusWindow', {'sessionId': 'history'});
      } catch (_) {}
      return;
    }
    _historyOpen = true;
    try {
      await _channel.invokeMethod<String>('createWindow', {
        'sessionId': 'history',
        'type': 'history',
        'title': '历史记录',
        'fullSize': false,
        'width': 940.0,
        'height': 600.0,
        'payload': jsonEncode({'type': 'history'}),
      });
    } catch (e) {
      _historyOpen = false;
      debugPrint('[窗口] 创建历史记录窗口失败: $e');
    }
  }

  /// 打开独立的联系支持窗口；已经打开时把它提到前面。
  Future<void> openSupport({
    String reportUrl = '',
    String initialMessage = '',
    String account = '',
    String? taskId,
  }) async {
    _install();
    if (_supportOpen) {
      try {
        await _channel.invokeMethod('focusWindow', {'sessionId': 'support'});
      } catch (_) {}
      return;
    }
    _supportOpen = true;
    final safeTaskId = taskId?.trim() ?? '';
    try {
      await _channel.invokeMethod<String>('createWindow', {
        'sessionId': 'support',
        'type': 'support',
        'title': '联系支持',
        'fullSize': false,
        'width': 791.0,
        'height': 567.0,
        'payload': jsonEncode({
          'type': 'support',
          'reportUrl': reportUrl,
          'initialMessage': initialMessage,
          'account': account,
          if (safeTaskId.isNotEmpty) 'taskId': safeTaskId,
        }),
      });
    } catch (e) {
      _supportOpen = false;
      debugPrint('[窗口] 创建联系支持窗口失败: $e');
    }
  }

  Future<dynamic> _handleMainCall(MethodCall call) async {
    final args = call.arguments;
    if (args is! Map) return null;
    final sessionId = args['sessionId'] as String?;
    final session = sessionId == null ? null : _sessions[sessionId];

    switch (call.method) {
      case 'windowCall':
        final method = args['method'] as String?;
        final payload = args['payload'];
        // 已注册的处理器优先（包括 uge.help 等命名以 uge. 开头但属于
        // 主窗口功能的调用）；uge.add / uge.queuePage / uge.closed 没有
        // 注册处理器，会继续走下面的 UGE 会话逻辑。
        if (method != null) {
          final handler = _handlers[method];
          if (handler != null) return await handler(payload);
        }
        if (session == null) return null;
        if (method == 'uge.add' && payload is Map) {
          final media = parseUgeAddMediaPayload(payload);
          if (media == null) return '用户自定义视频提取地址为空';
          return await session.onAdd?.call(media);
        }
        if (method == 'uge.queuePage' && payload is Map) {
          final url = payload['url'] as String? ?? '';
          if (url.isNotEmpty) await session.onQueuePage?.call(url);
          return null;
        }
        if (method == 'uge.closed') {
          final pending = <CapturedMedia>[];
          final raw = payload is Map ? payload['pending'] : null;
          if (raw is List) {
            for (final item in raw) {
              if (item is Map) {
                pending.add(
                  CapturedMedia.fromJson(Map<String, dynamic>.from(item)),
                );
              }
            }
          }
          session.complete(pending);
          return null;
        }
        return null;
      case 'onWindowClosed':
        if (sessionId == 'help') _helpOpen = false;
        if (sessionId == 'preferences') _preferencesOpen = false;
        if (sessionId == 'history') _historyOpen = false;
        if (sessionId == 'support') _supportOpen = false;
        if (session != null) session.complete(const []);
        if (sessionId != null) _sessions.remove(sessionId);
        onWindowsChanged?.call();
        return null;
    }
    return null;
  }
}

class _UgeSession {
  final UgeEnqueue? onAdd;
  final Future<void> Function(String url)? onQueuePage;
  final Completer<List<CapturedMedia>?> completer = Completer();

  _UgeSession({this.onAdd, this.onQueuePage});

  void complete(List<CapturedMedia> pending) {
    if (!completer.isCompleted) completer.complete(pending);
  }
}

/// 解析子窗口 `uge.add` 的 payload。
///
/// 子窗口发来的是 `{'media': {...}}`；兼容旧版直接传媒体对象。
/// 空地址视为无效，返回 null。
CapturedMedia? parseUgeAddMediaPayload(Object? payload) {
  if (payload is! Map) return null;
  final map = Map<String, dynamic>.from(payload);
  final nested = map['media'];
  final mediaMap = nested is Map ? Map<String, dynamic>.from(nested) : map;
  final media = CapturedMedia.fromJson(mediaMap);
  return media.url.isEmpty ? null : media;
}

/// 子引擎（帮助、菜单栏浮层）调用主引擎和关闭自身用的通道。
class MacChildBridge {
  MacChildBridge._();

  static const _channel = MethodChannel('downie4/window_bridge');

  static Future<dynamic> callMain(String method, [dynamic payload]) {
    return _channel.invokeMethod('callMain', {
      'method': method,
      'payload': payload,
    });
  }

  static Future<void> closeSelf() => _channel.invokeMethod('closeSelf');
}
