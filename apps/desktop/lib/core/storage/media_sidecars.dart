import 'dart:io';

import 'package:path/path.dart' as p;

/// yt-dlp 可能写出的字幕扩展名。
const Set<String> kSubtitleSidecarExtensions = {
  'srt',
  'vtt',
  'ass',
  'ssa',
  'lrc',
  'ttml',
  'json3',
  'srv1',
  'srv2',
  'srv3',
};

/// 封面缩略图扩展名（yt-dlp --convert-thumbnails jpg 后通常是 jpg）。
const Set<String> kCoverSidecarExtensions = {
  'jpg',
  'jpeg',
  'png',
  'webp',
  'avif',
};

/// 一条字幕旁车文件：`<视频名>.<语言>.<扩展名>` 或 `<视频名>.<扩展名>`。
class SubtitleSidecarFile {
  final String path;

  /// 字幕语言代码；已经是 `<视频名>.<扩展名>` 时为空串。
  final String language;
  final String extension;

  const SubtitleSidecarFile({
    required this.path,
    required this.language,
    required this.extension,
  });
}

/// 一次旁车文件重命名动作。
class SidecarMove {
  final String from;
  final String to;

  const SidecarMove({required this.from, required this.to});
}

/// 下载完成后的旁车统一命名结果。
class SidecarNormalizeResult {
  /// 主字幕（已改成 `<视频名>.<扩展名>`）；没有字幕时为空。
  final String? primarySubtitle;
  final List<String> subtitles;
  final List<String> covers;

  const SidecarNormalizeResult({
    this.primarySubtitle,
    this.subtitles = const [],
    this.covers = const [],
  });
}

/// 路径比较：Windows / macOS 默认不区分大小写。
bool sameFilePath(String a, String b) {
  final na = p.normalize(p.absolute(a));
  final nb = p.normalize(p.absolute(b));
  if (Platform.isWindows || Platform.isMacOS) {
    return na.toLowerCase() == nb.toLowerCase();
  }
  return na == nb;
}

String _pathKey(String path) {
  final value = p.normalize(p.absolute(path));
  return Platform.isWindows || Platform.isMacOS
      ? value.toLowerCase()
      : value;
}

String _extLower(String path) {
  final ext = p.extension(path);
  return ext.isEmpty ? '' : ext.substring(1).toLowerCase();
}

/// 找出目录中属于 [stem] 的字幕文件。
///
/// 同时兼容 yt-dlp 原始命名 `Title.zh-Hans.srt` 和统一后的 `Title.srt`。
List<SubtitleSidecarFile> findSubtitleSidecars(String dirPath, String stem) {
  if (stem.isEmpty) return const [];
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return const [];
  final prefix = '$stem.';
  final result = <SubtitleSidecarFile>[];
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.startsWith(prefix)) continue;
      if (name.endsWith('.part') || name.endsWith('.ytdl')) continue;
      final rest = name.substring(prefix.length);
      final lowerRest = rest.toLowerCase();
      if (kSubtitleSidecarExtensions.contains(lowerRest)) {
        result.add(
          SubtitleSidecarFile(
            path: entity.path,
            language: '',
            extension: lowerRest,
          ),
        );
        continue;
      }
      final dot = rest.lastIndexOf('.');
      if (dot <= 0) continue;
      final ext = rest.substring(dot + 1).toLowerCase();
      if (!kSubtitleSidecarExtensions.contains(ext)) continue;
      final lang = rest.substring(0, dot);
      if (lang.isEmpty) continue;
      result.add(
        SubtitleSidecarFile(
          path: entity.path,
          language: lang,
          extension: ext,
        ),
      );
    }
  } catch (_) {
    return const [];
  }
  result.sort((a, b) => a.path.compareTo(b.path));
  return result;
}

/// 找出目录中属于 [stem] 的封面文件。
List<String> findCoverSidecars(String dirPath, String stem) {
  if (stem.isEmpty) return const [];
  final dir = Directory(dirPath);
  if (!dir.existsSync()) return const [];
  final result = <String>[];
  try {
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      final dot = name.lastIndexOf('.');
      if (dot <= 0) continue;
      if (name.substring(0, dot) != stem) continue;
      final ext = name.substring(dot + 1).toLowerCase();
      if (!kCoverSidecarExtensions.contains(ext)) continue;
      result.add(entity.path);
    }
  } catch (_) {
    return const [];
  }
  result.sort();
  return result;
}

/// 从多语言字幕里选一条作为主字幕。
///
/// 优先匹配任务选定的语言（[preferredLangs] 按顺序），其次已统一命名的文件，
/// 再次中文、英文，最后按文件名排序取第一条。
SubtitleSidecarFile? choosePrimarySubtitleSidecar(
  List<SubtitleSidecarFile> files,
  String preferredLangs,
) {
  if (files.isEmpty) return null;
  final prefs = preferredLangs
      .split(',')
      .map((e) => e.trim().toLowerCase())
      .where((e) => e.isNotEmpty)
      .toList();
  for (final pref in prefs) {
    for (final file in files) {
      if (file.language.toLowerCase() == pref) return file;
    }
    for (final file in files) {
      final lang = file.language.toLowerCase();
      if (lang.isEmpty) continue;
      if (lang.startsWith('$pref-') || pref.startsWith('$lang-')) return file;
    }
  }
  if (files.length == 1) return files.first;
  for (final file in files) {
    if (file.language.isEmpty) return file;
  }
  for (final preferred in const [
    'zh-hans',
    'zh-cn',
    'zh',
    'zh-hant',
    'zh-tw',
    'en',
  ]) {
    for (final file in files) {
      if (file.language.toLowerCase() == preferred) return file;
    }
  }
  return files.first;
}

/// 下载完成后把字幕/封面统一改名成与视频同名的文件：
/// `Title.mp4` + `Title.zh-Hans.srt` + `Title.jpg` -> `Title.mp4` + `Title.srt` + `Title.jpg`。
///
/// 多语言字幕只把主语言改成 `Title.srt`，其余保留为 `Title.en.srt`。
/// 只处理本次确实下载了的项（[downloadSubtitles] / [downloadCover] 为 true）。
Future<SidecarNormalizeResult> normalizeDownloadedSidecars({
  required String videoPath,
  String? sourceVideoPath,
  bool downloadSubtitles = false,
  bool downloadCover = false,
  String preferredSubtitleLangs = '',
}) async {
  final targetDir = p.dirname(videoPath);
  final targetStem = p.basenameWithoutExtension(videoPath);
  if (targetStem.isEmpty) {
    return const SidecarNormalizeResult();
  }
  final sourceStems = <String>{
    targetStem,
    if (sourceVideoPath != null && sourceVideoPath.trim().isNotEmpty)
      p.basenameWithoutExtension(sourceVideoPath),
  }.where((s) => s.isNotEmpty).toList();
  final sourceDirs = <String>{
    targetDir,
    if (sourceVideoPath != null && sourceVideoPath.trim().isNotEmpty)
      p.dirname(sourceVideoPath),
  };

  final subtitleByPath = <String, SubtitleSidecarFile>{};
  final coverByPath = <String, String>{};
  for (final dir in sourceDirs) {
    for (final stem in sourceStems) {
      for (final sub in findSubtitleSidecars(dir, stem)) {
        subtitleByPath[_pathKey(sub.path)] = sub;
      }
      for (final cover in findCoverSidecars(dir, stem)) {
        coverByPath[_pathKey(cover)] = cover;
      }
    }
  }

  String? primarySubtitle;
  final finalSubtitles = <String>[];
  if (downloadSubtitles && subtitleByPath.isNotEmpty) {
    final subs = subtitleByPath.values.toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    final primary = choosePrimarySubtitleSidecar(
      subs,
      preferredSubtitleLangs,
    );
    final moves = <SidecarMove>[];
    final usedTargets = <String>{};
    if (primary != null) {
      final target = p.join(targetDir, '$targetStem.${primary.extension}');
      moves.add(SidecarMove(from: primary.path, to: target));
      usedTargets.add(_pathKey(target));
      primarySubtitle = target;
      finalSubtitles.add(target);
    }
    for (final sub in subs) {
      if (primary != null && sameFilePath(sub.path, primary.path)) continue;
      final name = sub.language.isEmpty
          ? '$targetStem.${sub.extension}'
          : '$targetStem.${sub.language}.${sub.extension}';
      final target = p.join(targetDir, name);
      if (!usedTargets.add(_pathKey(target))) continue;
      moves.add(SidecarMove(from: sub.path, to: target));
      finalSubtitles.add(target);
    }
    await applySidecarMoves(moves);
    // 只有实际存在的文件才返回，避免把缺失文件当作结果。
    finalSubtitles.removeWhere((path) => !File(path).existsSync());
    if (primarySubtitle != null && !File(primarySubtitle).existsSync()) {
      primarySubtitle = null;
    }
  }

  final finalCovers = <String>[];
  if (downloadCover && coverByPath.isNotEmpty) {
    final moves = <SidecarMove>[];
    final usedTargets = <String>{};
    for (final cover in coverByPath.values.toList()..sort()) {
      final ext = _extLower(cover);
      if (ext.isEmpty) continue;
      final target = p.join(targetDir, '$targetStem.$ext');
      if (!usedTargets.add(_pathKey(target))) continue;
      moves.add(SidecarMove(from: cover, to: target));
      finalCovers.add(target);
    }
    await applySidecarMoves(moves);
    finalCovers.removeWhere((path) => !File(path).existsSync());
  }

  return SidecarNormalizeResult(
    primarySubtitle: primarySubtitle,
    subtitles: finalSubtitles,
    covers: finalCovers,
  );
}

/// 规划把视频旁车文件名从旧视频名改到新视频名。
List<SidecarMove> planSidecarRename({
  required String oldVideoPath,
  required String newVideoPath,
  required bool downloadSubtitles,
  required bool downloadCover,
  String preferredSubtitleLangs = '',
}) {
  final oldDir = p.dirname(oldVideoPath);
  final oldStem = p.basenameWithoutExtension(oldVideoPath);
  final newDir = p.dirname(newVideoPath);
  final newStem = p.basenameWithoutExtension(newVideoPath);
  if (oldStem.isEmpty || newStem.isEmpty) return const [];
  final moves = <SidecarMove>[];
  final usedTargets = <String>{};

  if (downloadSubtitles) {
    final subs = findSubtitleSidecars(oldDir, oldStem);
    final primary = choosePrimarySubtitleSidecar(
      subs,
      preferredSubtitleLangs,
    );
    if (primary != null) {
      final target = p.join(newDir, '$newStem.${primary.extension}');
      moves.add(SidecarMove(from: primary.path, to: target));
      usedTargets.add(_pathKey(target));
    }
    for (final sub in subs) {
      if (primary != null && sameFilePath(sub.path, primary.path)) continue;
      final name = sub.language.isEmpty
          ? '$newStem.${sub.extension}'
          : '$newStem.${sub.language}.${sub.extension}';
      final target = p.join(newDir, name);
      if (!usedTargets.add(_pathKey(target))) continue;
      moves.add(SidecarMove(from: sub.path, to: target));
    }
  }

  if (downloadCover) {
    final covers = findCoverSidecars(oldDir, oldStem);
    for (final cover in covers) {
      final ext = _extLower(cover);
      if (ext.isEmpty) continue;
      final target = p.join(newDir, '$newStem.$ext');
      if (!usedTargets.add(_pathKey(target))) continue;
      moves.add(SidecarMove(from: cover, to: target));
    }
  }
  return moves;
}

/// 执行旁车重命名。任何目标位置已有别的文件时，先把旧文件挪到 `(2)` 备份，
/// 保证最终文件名仍与视频严格一致，同时不覆盖用户已有文件。
Future<void> applySidecarMoves(List<SidecarMove> moves) async {
  final active = moves
      .where((m) => !sameFilePath(m.from, m.to))
      .toList(growable: false);
  if (active.isEmpty) return;

  final staged = <_StagedMove>[];
  try {
    // 第一阶段：全部挪到临时名，避免 a→b、b→a 这类循环冲突。
    for (final move in active) {
      final source = File(move.from);
      if (!await source.exists()) continue;
      final temp = await _uniqueTempPath(move.from);
      await source.rename(temp);
      staged.add(_StagedMove(from: move.from, temp: temp, to: move.to));
    }
    // 第二阶段：落到目标名；目标若被其他文件占用先备份。
    for (final item in staged) {
      final target = File(item.to);
      if (await target.exists()) {
        final backup = await _uniqueFilePath(item.to);
        await target.rename(backup);
      }
      await Directory(p.dirname(item.to)).create(recursive: true);
      await File(item.temp).rename(item.to);
    }
  } catch (_) {
    // 尽力把还停在临时名的文件还原，避免留下垃圾文件。
    for (final item in staged) {
      try {
        final temp = File(item.temp);
        if (await temp.exists() && !await File(item.from).exists()) {
          await temp.rename(item.from);
        }
      } catch (_) {}
    }
    rethrow;
  }
}

class _StagedMove {
  final String from;
  final String temp;
  final String to;

  const _StagedMove({
    required this.from,
    required this.temp,
    required this.to,
  });
}

Future<String> _uniqueTempPath(String sourcePath) async {
  final dir = p.dirname(sourcePath);
  final stamp = DateTime.now().microsecondsSinceEpoch;
  for (var i = 0; i < 1000; i++) {
    final candidate = p.join(dir, '.d6tmp_${stamp}_$i');
    if (!await File(candidate).exists()) return candidate;
  }
  return p.join(dir, '.d6tmp_${stamp}_x');
}

Future<String> _uniqueFilePath(String path) async {
  if (!await File(path).exists()) return path;
  final dir = p.dirname(path);
  final base = p.basenameWithoutExtension(path);
  final ext = p.extension(path);
  for (var i = 2; i < 100; i++) {
    final candidate = p.join(dir, '$base ($i)$ext');
    if (!await File(candidate).exists()) return candidate;
  }
  return p.join(
    dir,
    '$base (${DateTime.now().millisecondsSinceEpoch})$ext',
  );
}
