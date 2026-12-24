import 'dart:io';

/// 浏览器扩展支持平台。
enum BrowserExtensionPlatform {
  chrome(
    id: 'chrome',
    label: 'Chrome',
    packageName: 'Downie4-Chrome.zip',
    folderName: 'Downie Extension',
  ),
  edge(
    id: 'edge',
    label: 'Edge',
    packageName: 'Downie4-Edge.zip',
    folderName: 'Downie Extension Edge',
  ),
  firefox(
    id: 'firefox',
    label: 'Firefox',
    packageName: 'Downie4-Firefox.zip',
    folderName: 'Downie Extension Firefox',
  );

  final String id;
  final String label;
  final String packageName;
  final String folderName;

  const BrowserExtensionPlatform({
    required this.id,
    required this.label,
    required this.packageName,
    required this.folderName,
  });
}

/// 已检测到的浏览器及其扩展管理页地址。
class BrowserExtensionTarget {
  final String id;
  final String name;
  final String executablePath;
  final String extensionUrl;

  const BrowserExtensionTarget({
    required this.id,
    required this.name,
    required this.executablePath,
    required this.extensionUrl,
  });
}

/// 在系统里查找 Chromium 系 / Firefox 浏览器，并打开对应扩展页。
class BrowserExtensionInstaller {
  BrowserExtensionInstaller._();

  static List<BrowserExtensionTarget> chromiumTargets({
    String? operatingSystem,
    Map<String, String>? environment,
    bool Function(String path)? exists,
  }) {
    final os = operatingSystem ?? Platform.operatingSystem;
    final env = environment ?? Platform.environment;
    final check = exists ?? _defaultExists;
    final targets = <BrowserExtensionTarget>[];
    final seen = <String>{};

    void add(String id, String name, List<String> paths, String url) {
      for (final path in paths) {
        if (path.isEmpty) continue;
        if (!check(path)) continue;
        if (!seen.add(path)) continue;
        targets.add(
          BrowserExtensionTarget(
            id: id,
            name: name,
            executablePath: path,
            extensionUrl: url,
          ),
        );
        break;
      }
    }

    if (os == 'macos') {
      final home = env['HOME'] ?? '';
      final dirs = [
        '/Applications',
        if (home.isNotEmpty) '$home/Applications',
      ];
      List<String> apps(String name) => [
        for (final dir in dirs) '$dir/$name.app',
      ];
      add('chrome', 'Google Chrome', apps('Google Chrome'), 'chrome://extensions');
      add('edge', 'Microsoft Edge', apps('Microsoft Edge'), 'edge://extensions');
      add('chromium', 'Chromium', apps('Chromium'), 'chrome://extensions');
      add('brave', 'Brave', apps('Brave Browser'), 'brave://extensions');
      add('opera', 'Opera', apps('Opera'), 'opera://extensions');
      add('vivaldi', 'Vivaldi', apps('Vivaldi'), 'vivaldi://extensions');
      add('arc', 'Arc', apps('Arc'), 'chrome://extensions');
    } else if (os == 'windows') {
      final pf = _env(env, ['PROGRAMFILES', 'ProgramFiles']) ?? r'C:\Program Files';
      final pf86 =
          _env(env, ['PROGRAMFILES(X86)', 'ProgramFiles(x86)']) ??
          r'C:\Program Files (x86)';
      final local =
          _env(env, ['LOCALAPPDATA', 'LocalAppData']) ??
          '${env['USERPROFILE'] ?? ''}\\AppData\\Local';
      add('chrome', 'Google Chrome', [
        '$pf\\Google\\Chrome\\Application\\chrome.exe',
        '$pf86\\Google\\Chrome\\Application\\chrome.exe',
        '$local\\Google\\Chrome\\Application\\chrome.exe',
      ], 'chrome://extensions');
      add('edge', 'Microsoft Edge', [
        '$pf86\\Microsoft\\Edge\\Application\\msedge.exe',
        '$pf\\Microsoft\\Edge\\Application\\msedge.exe',
        '$local\\Microsoft\\Edge\\Application\\msedge.exe',
      ], 'edge://extensions');
      add('chromium', 'Chromium', [
        '$local\\Chromium\\Application\\chrome.exe',
      ], 'chrome://extensions');
      add('brave', 'Brave', [
        '$pf\\BraveSoftware\\Brave-Browser\\Application\\brave.exe',
        '$pf86\\BraveSoftware\\Brave-Browser\\Application\\brave.exe',
        '$local\\BraveSoftware\\Brave-Browser\\Application\\brave.exe',
      ], 'brave://extensions');
      add('opera', 'Opera', [
        '$local\\Programs\\Opera\\opera.exe',
        '$pf\\Opera\\opera.exe',
      ], 'opera://extensions');
      add('vivaldi', 'Vivaldi', [
        '$local\\Vivaldi\\Application\\vivaldi.exe',
        '$pf\\Vivaldi\\Application\\vivaldi.exe',
      ], 'vivaldi://extensions');
    }
    return targets;
  }

  /// 选择扩展安装对应的 Chromium 浏览器；preferredId 优先（chrome/edge）。
  static BrowserExtensionTarget? chromiumTarget({
    String? preferredId,
    String? operatingSystem,
    Map<String, String>? environment,
    bool Function(String path)? exists,
  }) {
    final targets = chromiumTargets(
      operatingSystem: operatingSystem,
      environment: environment,
      exists: exists,
    );
    if (targets.isEmpty) return null;
    if (preferredId != null && preferredId.isNotEmpty) {
      for (final target in targets) {
        if (target.id == preferredId) return target;
      }
      if (preferredId == 'edge') {
        // Edge 未安装时 Chrome 也可以打开 Chromium 扩展页。
        return targets.first;
      }
    }
    return targets.first;
  }

  static BrowserExtensionTarget? firefoxTarget({
    String? operatingSystem,
    Map<String, String>? environment,
    bool Function(String path)? exists,
  }) {
    final os = operatingSystem ?? Platform.operatingSystem;
    final env = environment ?? Platform.environment;
    final check = exists ?? _defaultExists;
    const url = 'about:debugging#/runtime/this-firefox';
    final candidates = <String>[];
    if (os == 'macos') {
      final home = env['HOME'] ?? '';
      candidates.addAll([
        '/Applications/Firefox.app',
        if (home.isNotEmpty) '$home/Applications/Firefox.app',
      ]);
    } else if (os == 'windows') {
      final pf = _env(env, ['PROGRAMFILES', 'ProgramFiles']) ?? r'C:\Program Files';
      final pf86 =
          _env(env, ['PROGRAMFILES(X86)', 'ProgramFiles(x86)']) ??
          r'C:\Program Files (x86)';
      candidates.addAll([
        '$pf\\Mozilla Firefox\\firefox.exe',
        '$pf86\\Mozilla Firefox\\firefox.exe',
      ]);
    }
    for (final path in candidates) {
      if (path.isEmpty || !check(path)) continue;
      return BrowserExtensionTarget(
        id: 'firefox',
        name: 'Firefox',
        executablePath: path,
        extensionUrl: url,
      );
    }
    return null;
  }

  static bool _defaultExists(String path) {
    return File(path).existsSync() || Directory(path).existsSync();
  }

  static String? _env(Map<String, String> env, List<String> names) {
    for (final name in names) {
      final value = env[name];
      if (value != null && value.isNotEmpty) return value;
    }
    for (final entry in env.entries) {
      for (final name in names) {
        if (entry.key.toLowerCase() == name.toLowerCase() &&
            entry.value.isNotEmpty) {
          return entry.value;
        }
      }
    }
    return null;
  }

  /// 打开浏览器的扩展页；失败返回 false，由界面显示手动步骤。
  static Future<bool> openInBrowser(BrowserExtensionTarget target) async {
    try {
      if (Platform.isMacOS) {
        final result = await Process.run('open', [
          '-a',
          target.executablePath,
          target.extensionUrl,
        ]);
        return result.exitCode == 0;
      }
      if (Platform.isWindows) {
        final args = target.id == 'firefox'
            ? ['-new-tab', target.extensionUrl]
            : [target.extensionUrl];
        await Process.start(
          target.executablePath,
          args,
          mode: ProcessStartMode.detached,
        );
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// 在访达/资源管理器中打开导出的扩展文件夹。
  static Future<void> revealFolder(String path) async {
    try {
      if (Platform.isMacOS) {
        await Process.run('open', [path]);
      } else if (Platform.isWindows) {
        await Process.start(
          'explorer.exe',
          [path],
          mode: ProcessStartMode.detached,
        );
      }
    } catch (_) {}
  }
}
