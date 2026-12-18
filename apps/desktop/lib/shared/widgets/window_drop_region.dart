import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../features/home/home_provider.dart';

/// 整个主窗口的链接/文本拖放区。
///
/// 只负责读取拖入内容并提取链接；悬停时的视觉由 [builder] 决定。
class WindowDropRegion extends StatefulWidget {
  final Widget Function(BuildContext context, bool hovering) builder;
  final Future<void> Function(List<String> urls) onUrls;

  const WindowDropRegion({
    super.key,
    required this.builder,
    required this.onUrls,
  });

  @override
  State<WindowDropRegion> createState() => _WindowDropRegionState();
}

class _WindowDropRegionState extends State<WindowDropRegion> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    return DropRegion(
      formats: const [Formats.uri, Formats.plainText, Formats.plainTextFile],
      hitTestBehavior: HitTestBehavior.opaque,
      onDropOver: _onDropOver,
      onDropEnter: (_) => setState(() => _hover = true),
      onDropLeave: (_) => setState(() => _hover = false),
      onDropEnded: (_) => setState(() => _hover = false),
      onPerformDrop: _onPerformDrop,
      child: widget.builder(context, _hover),
    );
  }

  DropOperation _onDropOver(DropOverEvent event) {
    for (final item in event.session.items) {
      if (item.canProvide(Formats.uri) ||
          item.canProvide(Formats.plainText) ||
          item.canProvide(Formats.plainTextFile)) {
        return DropOperation.copy;
      }
    }
    return DropOperation.none;
  }

  Future<void> _onPerformDrop(PerformDropEvent event) async {
    final urls = <String>[];
    for (final item in event.session.items) {
      final text = await _readDropText(item);
      if (text == null || text.trim().isEmpty) continue;
      final whole = wholeHttpUrl(text);
      if (whole != null) {
        urls.add(whole);
      } else {
        urls.addAll(extractUrls(text));
      }
    }
    if (!mounted) return;
    setState(() => _hover = false);
    final unique = urls.toSet().toList();
    if (unique.isEmpty) {
      ScaffoldMessenger.maybeOf(
        context,
      )?.showSnackBar(const SnackBar(content: Text('没有识别到可下载的链接')));
      return;
    }
    await widget.onUrls(unique);
  }

  Future<String?> _readDropText(DropItem item) async {
    final reader = item.dataReader;
    if (reader == null) return null;

    if (reader.canProvide(Formats.uri)) {
      final completer = Completer<NamedUri?>();
      final progress = reader.getValue<NamedUri>(
        Formats.uri,
        (value) {
          if (!completer.isCompleted) completer.complete(value);
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress != null) {
        final value = await completer.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
        if (value != null) return value.uri.toString();
      }
    }

    if (reader.canProvide(Formats.plainText)) {
      final completer = Completer<String?>();
      final progress = reader.getValue<String>(
        Formats.plainText,
        (value) {
          if (!completer.isCompleted) completer.complete(value);
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress != null) {
        final value = await completer.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
        if (value != null) return value;
      }
    }

    if (reader.canProvide(Formats.plainTextFile)) {
      final completer = Completer<String?>();
      final progress = reader.getFile(
        Formats.plainTextFile,
        (file) async {
          try {
            if ((file.fileSize ?? 0) > 1024 * 1024) {
              if (!completer.isCompleted) completer.complete(null);
              return;
            }
            final bytes = await file.readAll();
            if (!completer.isCompleted) {
              completer.complete(utf8.decode(bytes, allowMalformed: true));
            }
          } catch (_) {
            if (!completer.isCompleted) completer.complete(null);
          }
        },
        onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        },
      );
      if (progress != null) {
        return completer.future.timeout(
          const Duration(seconds: 5),
          onTimeout: () => null,
        );
      }
    }
    return null;
  }
}
