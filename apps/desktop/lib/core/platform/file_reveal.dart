import 'dart:io';

/// 在系统文件管理器里定位/打开文件。
///
/// Windows 不能用 `explorer /select,<path>`（`/select,` 和路径被拼成一个
/// 参数，路径带空格或中文时 Explorer 会忽略开关，退回到「文档」目录），
/// 所以统一改为打开父目录。
Future<void> revealInFileManager(String path) async {
  if (Platform.isMacOS) {
    await Process.run('open', ['-R', path]);
    return;
  }
  if (Platform.isWindows) {
    final dir = File(path).parent.path;
    await Process.run('explorer', [dir]);
  }
}
