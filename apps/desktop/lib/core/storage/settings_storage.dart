import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:path_provider/path_provider.dart';

import '../sites/site_catalog.dart';
import 'proxy_config.dart';

/// 应用设置（不可变值对象）
///
/// 所有字段都有默认值，首次启动时使用默认值并写入 Hive。
/// 修改时通过 copyWith 生成新实例，再调用 [SettingsStorage.save] 持久化。
@immutable
class AppSettings {
  /// 下载目录（空=系统默认 Downloads）
  final String downloadDir;

  /// 并行下载数（1-10）
  final int maxConcurrent;

  /// 主题模式：0=跟随系统, 1=浅色, 2=深色
  final int themeMode;

  /// 开机自启动
  final bool autoStart;

  /// 下载完成后自动打开文件夹
  final bool autoOpenFolder;

  /// 代理服务器地址（空=不使用）；由下方结构化代理配置自动生成。
  final String proxy;

  /// 是否启用代理服务器
  final bool proxyEnabled;

  /// 代理类型：https（HTTP/HTTPS 代理）或 socks（SOCKS5 代理）
  final String proxyType;

  final String proxyHost;
  final String proxyPort;
  final String proxyUsername;
  final String proxyPassword;

  /// 新任务默认后处理：0=无, 1=MP4, 2=仅音频
  final int defaultPostprocessing;

  /// 新任务默认下载字幕
  final bool defaultDownloadSubtitles;

  /// 新任务默认下载封面
  final bool defaultDownloadCover;

  /// 历史记录保留天数（0=永久）
  final int historyDays;

  /// 用户自定义视频提取地址栏的搜索引擎（0=Google, 1=Bing, 2=百度, 3=DuckDuckGo）
  final int searchEngine;

  /// 在「搜索引擎」设置页中关闭的站点搜索引擎 id。
  final List<String> disabledSearchEngines;

  /// 按站点保存的下载选项覆盖（key = SiteCatalogEntry.key）。
  final Map<String, SiteDownloadOptions> siteOptions;

  /// 从哪个本机浏览器读取登录 cookie（空=不读取）
  final String cookiesFromBrowser;

  /// 是否开启本机浏览器接收端口（书签/扩展把当前页面发到应用）
  final bool browserBridgeEnabled;

  /// 浏览器接收端口的鉴权 token
  final String browserBridgeToken;


  /// 下载完成后发送系统通知
  final bool notifyOnComplete;

  /// 字幕语言（逗号分隔，如 zh,en；空=全部）
  final String subtitleLangs;

  /// 文件名模板，支持 {title}/{extractor}/{id}/{date}
  final String filenameTemplate;

  /// 是否按来源站点建子文件夹
  final bool subfolderBySite;

  /// 按播放列表/番剧分文件夹
  final bool subfolderByPlaylist;

  /// 每次添加下载时询问保存目录
  final bool askForDestination;

  /// 不支持的链接始终用「用户自定义视频提取」打开
  final bool autoUgeUnsupported;

  /// 多画质选择：0=自动最佳, 1=每次询问, 2=360p, 3=480p, 4=720p, 5=1080p, 6=4K
  final int qualityPreference;

  /// 同分辨率时优先 MP4
  final bool preferMp4;

  /// 强制只用 MP4（忽略更高分辨率但非 MP4 的格式）
  final bool forceMp4;

  /// 重复链接是否询问
  final bool duplicatePrompt;

  /// 队列排序：0=添加时间, 1=名称, 2=站点, 3=优先级
  final int queueSort;

  /// 队列排序降序
  final bool queueSortDesc;

  /// 全部下载结束后退出应用
  final bool quitWhenDone;

  /// yt-dlp 每个下载的分片并发数（1-16）
  final int connectionsPerDownload;

  /// HTTP 分块大小（MB，0=不分块）
  final int chunkSizeMb;

  /// 启用分块下载（可被站点单独覆盖）
  final bool chunkedDownloads;

  /// yt-dlp 全局限速（kB/s，0=不限）
  final int throttleKbps;

  /// 下载完成后保存元数据 JSON
  final bool saveMetadataJson;

  /// 下载完成/失败播放系统提示音
  final bool playSounds;

  /// 添加链接后自动开始下载（关闭后任务停在等待中）
  final bool autoStartDownloads;

  /// 下载行显示缩略图
  final bool showThumbnails;

  /// 启动时清理文件已不存在的历史记录
  final bool clearMissingHistory;

  /// 转换完成后删除原始下载文件
  final bool deleteOriginalAfterConversion;

  /// 自定义后处理脚本路径（PostprocessingMode.custom）
  final String postprocessingScript;

  /// 下载完成后添加到 macOS Music/TV
  final bool addToAppleMedia;

  /// 媒体类型：0=自动, 1=Music, 2=TV
  final int appleMediaKind;

  /// 下载自动生成的字幕
  final bool includeAutoSubtitles;

  /// 字幕模式：0=全部匹配，1=只取第一个匹配
  final int subtitleMode;

  /// 记住「跳过字幕」：不再询问字幕语言，也不下载字幕
  final bool skipSubtitlePrompt;

  /// 保留字幕原始格式（关闭时统一转成 SRT，与 Downie 默认一致）
  final bool keepSubtitleFormat;

  /// 首选音轨（语言/名称，逗号分隔；空=自动选最佳）
  final String preferredAudioTrack;

  /// HLS/DASH 强制重新编码
  final bool forceReencode;

  /// 使用 yt-dlp 原生 HLS 下载器
  final bool nativeHlsEngine;

  /// 在菜单栏 / 系统托盘显示图标
  final bool showInMenuBar;

  /// 启动时自动检查应用更新
  final bool autoCheckUpdates;

  /// 禁用站点登录对话框（解析失败时直接报错）
  final bool disableLoginDialogs;

  /// 自动化模式：抑制登录/画质/重复确认等阻塞对话框
  final bool automatedMode;

  /// 家长控制：禁止下载成人站点
  final bool blockAdultSites;

  /// 失败后保留未完成文件（.part/.ytdl）
  final bool keepFailedFiles;

  /// 在授权窗口隐藏授权码（Downie 的 CMHideLicenseCodeFromUI）
  final bool hideLicenseCode;

  /// 纯音频下载格式（yt-dlp 任务）：mp3/m4a/opus
  final String preferredAudioFormat;

  const AppSettings({
    required this.downloadDir,
    required this.maxConcurrent,
    required this.themeMode,
    required this.autoStart,
    required this.autoOpenFolder,
    this.proxy = '',
    this.proxyEnabled = false,
    this.proxyType = 'https',
    this.proxyHost = '',
    this.proxyPort = '',
    this.proxyUsername = '',
    this.proxyPassword = '',
    this.defaultPostprocessing = 0,
    this.defaultDownloadSubtitles = false,
    this.defaultDownloadCover = false,
    this.historyDays = 0,
    this.searchEngine = 1,
    this.disabledSearchEngines = const [],
    this.siteOptions = const {},
    this.cookiesFromBrowser = '',
    this.browserBridgeEnabled = false,
    this.browserBridgeToken = '',
    this.notifyOnComplete = true,
    this.subtitleLangs = '',
    this.filenameTemplate = '{title}',
    this.subfolderBySite = false,
    this.subfolderByPlaylist = false,
    this.askForDestination = false,
    this.autoUgeUnsupported = false,
    this.qualityPreference = 0,
    this.preferMp4 = true,
    this.forceMp4 = false,
    this.duplicatePrompt = true,
    this.queueSort = 0,
    this.queueSortDesc = false,
    this.quitWhenDone = false,
    this.connectionsPerDownload = 4,
    this.chunkSizeMb = 0,
    this.chunkedDownloads = true,
    this.throttleKbps = 0,
    this.saveMetadataJson = false,
    this.playSounds = true,
    this.autoStartDownloads = true,
    this.showThumbnails = true,
    this.clearMissingHistory = false,
    this.deleteOriginalAfterConversion = false,
    this.postprocessingScript = '',
    this.addToAppleMedia = false,
    this.appleMediaKind = 0,
    this.includeAutoSubtitles = true,
    this.subtitleMode = 0,
    this.skipSubtitlePrompt = false,
    this.keepSubtitleFormat = false,
    this.preferredAudioTrack = '',
    this.forceReencode = false,
    this.nativeHlsEngine = false,
    this.showInMenuBar = true,
    this.autoCheckUpdates = true,
    this.disableLoginDialogs = false,
    this.automatedMode = false,
    this.blockAdultSites = false,
    this.keepFailedFiles = true,
    this.hideLicenseCode = false,
    this.preferredAudioFormat = 'mp3',
  });

  static const defaults = AppSettings(
    downloadDir: '', // 空=系统默认
    maxConcurrent: 3,
    themeMode: 0, // 跟随系统（Downie 默认行为）
    autoStart: false,
    autoOpenFolder: false,
    proxy: '',
    proxyEnabled: false,
    proxyType: 'https',
    proxyHost: '',
    proxyPort: '',
    proxyUsername: '',
    proxyPassword: '',
    defaultPostprocessing: 0,
    defaultDownloadSubtitles: false,
    defaultDownloadCover: false,
    historyDays: 0,
    searchEngine: 1,
    disabledSearchEngines: [],
    siteOptions: {},
    cookiesFromBrowser: '',
    browserBridgeEnabled: false,
    browserBridgeToken: '',
    notifyOnComplete: true,
    subtitleLangs: '',
    filenameTemplate: '{title}',
    subfolderBySite: false,
    subfolderByPlaylist: false,
    askForDestination: false,
    autoUgeUnsupported: false,
    qualityPreference: 0,
    preferMp4: true,
    forceMp4: false,
    duplicatePrompt: true,
    queueSort: 0,
    queueSortDesc: false,
    quitWhenDone: false,
    connectionsPerDownload: 4,
    chunkSizeMb: 0,
    chunkedDownloads: true,
    throttleKbps: 0,
    saveMetadataJson: false,
    playSounds: true,
    autoStartDownloads: true,
    showThumbnails: true,
    clearMissingHistory: false,
    deleteOriginalAfterConversion: false,
    postprocessingScript: '',
    addToAppleMedia: false,
    appleMediaKind: 0,
    includeAutoSubtitles: true,
    subtitleMode: 0,
    skipSubtitlePrompt: false,
    keepSubtitleFormat: false,
    preferredAudioTrack: '',
    forceReencode: false,
    nativeHlsEngine: false,
    showInMenuBar: true,
    autoCheckUpdates: true,
    disableLoginDialogs: false,
    automatedMode: false,
    blockAdultSites: false,
    keepFailedFiles: true,
    hideLicenseCode: false,
    preferredAudioFormat: 'mp3',
  );

  AppSettings copyWith({
    String? downloadDir,
    int? maxConcurrent,
    int? themeMode,
    bool? autoStart,
    bool? autoOpenFolder,
    String? proxy,
    bool? proxyEnabled,
    String? proxyType,
    String? proxyHost,
    String? proxyPort,
    String? proxyUsername,
    String? proxyPassword,
    int? defaultPostprocessing,
    bool? defaultDownloadSubtitles,
    bool? defaultDownloadCover,
    int? historyDays,
    int? searchEngine,
    List<String>? disabledSearchEngines,
    Map<String, SiteDownloadOptions>? siteOptions,
    String? cookiesFromBrowser,
    bool? browserBridgeEnabled,
    String? browserBridgeToken,
    bool? notifyOnComplete,
    String? subtitleLangs,
    String? filenameTemplate,
    bool? subfolderBySite,
    bool? subfolderByPlaylist,
    bool? askForDestination,
    bool? autoUgeUnsupported,
    int? qualityPreference,
    bool? preferMp4,
    bool? forceMp4,
    bool? duplicatePrompt,
    int? queueSort,
    bool? queueSortDesc,
    bool? quitWhenDone,
    int? connectionsPerDownload,
    int? chunkSizeMb,
    bool? chunkedDownloads,
    int? throttleKbps,
    bool? saveMetadataJson,
    bool? playSounds,
    bool? autoStartDownloads,
    bool? showThumbnails,
    bool? clearMissingHistory,
    bool? deleteOriginalAfterConversion,
    String? postprocessingScript,
    bool? addToAppleMedia,
    int? appleMediaKind,
    bool? includeAutoSubtitles,
    int? subtitleMode,
    bool? skipSubtitlePrompt,
    bool? keepSubtitleFormat,
    String? preferredAudioTrack,
    bool? forceReencode,
    bool? nativeHlsEngine,
    bool? showInMenuBar,
    bool? autoCheckUpdates,
    bool? disableLoginDialogs,
    bool? automatedMode,
    bool? blockAdultSites,
    bool? keepFailedFiles,
    bool? hideLicenseCode,
    String? preferredAudioFormat,
  }) {
    final structuredProxyChanged =
        proxyEnabled != null ||
        proxyType != null ||
        proxyHost != null ||
        proxyPort != null ||
        proxyUsername != null ||
        proxyPassword != null;
    final parsedLegacy = (proxy != null && !structuredProxyChanged)
        ? parseProxyUrl(proxy)
        : null;
    final nextProxyEnabled =
        proxyEnabled ?? parsedLegacy?.enabled ?? this.proxyEnabled;
    final nextProxyType =
        proxyType ?? parsedLegacy?.type ?? this.proxyType;
    final nextProxyHost = proxyHost ?? parsedLegacy?.host ?? this.proxyHost;
    final nextProxyPort = proxyPort ?? parsedLegacy?.port ?? this.proxyPort;
    final nextProxyUsername =
        proxyUsername ?? parsedLegacy?.username ?? this.proxyUsername;
    final nextProxyPassword =
        proxyPassword ?? parsedLegacy?.password ?? this.proxyPassword;
    final String nextProxy;
    if (proxy != null && !structuredProxyChanged) {
      nextProxy = proxy;
    } else if (structuredProxyChanged) {
      nextProxy = buildProxyUrl(
        enabled: nextProxyEnabled,
        type: nextProxyType,
        host: nextProxyHost,
        port: nextProxyPort,
        username: nextProxyUsername,
        password: nextProxyPassword,
      );
    } else {
      nextProxy = this.proxy;
    }
    return AppSettings(
      downloadDir: downloadDir ?? this.downloadDir,
      maxConcurrent: maxConcurrent ?? this.maxConcurrent,
      themeMode: themeMode ?? this.themeMode,
      autoStart: autoStart ?? this.autoStart,
      autoOpenFolder: autoOpenFolder ?? this.autoOpenFolder,
      proxy: nextProxy,
      proxyEnabled: nextProxyEnabled,
      proxyType: nextProxyType,
      proxyHost: nextProxyHost,
      proxyPort: nextProxyPort,
      proxyUsername: nextProxyUsername,
      proxyPassword: nextProxyPassword,
      defaultPostprocessing:
          defaultPostprocessing ?? this.defaultPostprocessing,
      defaultDownloadSubtitles:
          defaultDownloadSubtitles ?? this.defaultDownloadSubtitles,
      defaultDownloadCover: defaultDownloadCover ?? this.defaultDownloadCover,
      historyDays: historyDays ?? this.historyDays,
      searchEngine: searchEngine ?? this.searchEngine,
      disabledSearchEngines: List.unmodifiable(
        disabledSearchEngines ?? this.disabledSearchEngines,
      ),
      siteOptions: Map.unmodifiable(siteOptions ?? this.siteOptions),
      cookiesFromBrowser: cookiesFromBrowser ?? this.cookiesFromBrowser,
      browserBridgeEnabled: browserBridgeEnabled ?? this.browserBridgeEnabled,
      browserBridgeToken: browserBridgeToken ?? this.browserBridgeToken,
      notifyOnComplete: notifyOnComplete ?? this.notifyOnComplete,
      subtitleLangs: subtitleLangs ?? this.subtitleLangs,
      filenameTemplate: filenameTemplate ?? this.filenameTemplate,
      subfolderBySite: subfolderBySite ?? this.subfolderBySite,
      subfolderByPlaylist: subfolderByPlaylist ?? this.subfolderByPlaylist,
      askForDestination: askForDestination ?? this.askForDestination,
      autoUgeUnsupported: autoUgeUnsupported ?? this.autoUgeUnsupported,
      qualityPreference: qualityPreference ?? this.qualityPreference,
      preferMp4: preferMp4 ?? this.preferMp4,
      forceMp4: forceMp4 ?? this.forceMp4,
      duplicatePrompt: duplicatePrompt ?? this.duplicatePrompt,
      queueSort: queueSort ?? this.queueSort,
      queueSortDesc: queueSortDesc ?? this.queueSortDesc,
      quitWhenDone: quitWhenDone ?? this.quitWhenDone,
      connectionsPerDownload:
          connectionsPerDownload ?? this.connectionsPerDownload,
      chunkSizeMb: chunkSizeMb ?? this.chunkSizeMb,
      chunkedDownloads: chunkedDownloads ?? this.chunkedDownloads,
      throttleKbps: throttleKbps ?? this.throttleKbps,
      saveMetadataJson: saveMetadataJson ?? this.saveMetadataJson,
      playSounds: playSounds ?? this.playSounds,
      autoStartDownloads: autoStartDownloads ?? this.autoStartDownloads,
      showThumbnails: showThumbnails ?? this.showThumbnails,
      clearMissingHistory: clearMissingHistory ?? this.clearMissingHistory,
      deleteOriginalAfterConversion:
          deleteOriginalAfterConversion ?? this.deleteOriginalAfterConversion,
      postprocessingScript: postprocessingScript ?? this.postprocessingScript,
      addToAppleMedia: addToAppleMedia ?? this.addToAppleMedia,
      appleMediaKind: appleMediaKind ?? this.appleMediaKind,
      includeAutoSubtitles: includeAutoSubtitles ?? this.includeAutoSubtitles,
      subtitleMode: subtitleMode ?? this.subtitleMode,
      skipSubtitlePrompt: skipSubtitlePrompt ?? this.skipSubtitlePrompt,
      keepSubtitleFormat: keepSubtitleFormat ?? this.keepSubtitleFormat,
      preferredAudioTrack: preferredAudioTrack ?? this.preferredAudioTrack,
      forceReencode: forceReencode ?? this.forceReencode,
      nativeHlsEngine: nativeHlsEngine ?? this.nativeHlsEngine,
      showInMenuBar: showInMenuBar ?? this.showInMenuBar,
      autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
      disableLoginDialogs: disableLoginDialogs ?? this.disableLoginDialogs,
      automatedMode: automatedMode ?? this.automatedMode,
      blockAdultSites: blockAdultSites ?? this.blockAdultSites,
      keepFailedFiles: keepFailedFiles ?? this.keepFailedFiles,
      hideLicenseCode: hideLicenseCode ?? this.hideLicenseCode,
      preferredAudioFormat: preferredAudioFormat ?? this.preferredAudioFormat,
    );
  }

  factory AppSettings.fromMap(Map<String, dynamic> raw) {
    // 旧版本默认关闭提示音并会把 false 写入存档；升级后默认开启一次，
    // 之后用户如果主动关闭，会带着 playSoundsConfigured 一起保存并生效。
    final playSounds = raw['playSoundsConfigured'] == true
        ? ((raw['playSounds'] as bool?) ?? true)
        : true;
    final rawProxy = (raw['proxy'] as String?) ?? '';
    final hasStructuredProxy = raw.containsKey('proxyHost');
    final legacyProxy = hasStructuredProxy ? null : parseProxyUrl(rawProxy);
    final proxyEnabled = hasStructuredProxy
        ? (raw['proxyEnabled'] as bool?) ?? false
        : (legacyProxy?.enabled ?? false);
    final proxyType = hasStructuredProxy
        ? ((raw['proxyType'] as String?) ?? 'https')
        : (legacyProxy?.type ?? 'https');
    final proxyHost = hasStructuredProxy
        ? ((raw['proxyHost'] as String?) ?? '')
        : (legacyProxy?.host ?? '');
    final proxyPort = hasStructuredProxy
        ? ((raw['proxyPort'] as String?) ?? '')
        : (legacyProxy?.port ?? '');
    final proxyUsername = hasStructuredProxy
        ? ((raw['proxyUsername'] as String?) ?? '')
        : (legacyProxy?.username ?? '');
    final proxyPassword = hasStructuredProxy
        ? ((raw['proxyPassword'] as String?) ?? '')
        : (legacyProxy?.password ?? '');
    final parsedProxy = hasStructuredProxy
        ? buildProxyUrl(
            enabled: proxyEnabled,
            type: proxyType,
            host: proxyHost,
            port: proxyPort,
            username: proxyUsername,
            password: proxyPassword,
          )
        : rawProxy;
    final disabledSearchEngines = <String>[];
    final rawDisabled = raw['disabledSearchEngines'];
    if (rawDisabled is List) {
      for (final id in rawDisabled) {
        final value = id?.toString().trim() ?? '';
        if (value.isNotEmpty) disabledSearchEngines.add(value);
      }
    }
    final siteOptions = <String, SiteDownloadOptions>{};
    final rawSiteOptions = raw['siteOptions'];
    if (rawSiteOptions is Map) {
      rawSiteOptions.forEach((key, value) {
        if (key is! String || key.isEmpty) return;
        if (value is Map) {
          final parsed = SiteDownloadOptions.fromMap(
            Map<String, dynamic>.from(value),
          );
          if (!parsed.isEmpty) siteOptions[key] = parsed;
        }
      });
    }
    return AppSettings(
      downloadDir: (raw['downloadDir'] as String?) ?? '',
      maxConcurrent: (raw['maxConcurrent'] as num?)?.toInt() ?? 3,
      themeMode: (raw['themeMode'] as num?)?.toInt() ?? 0,
      autoStart: (raw['autoStart'] as bool?) ?? false,
      autoOpenFolder: (raw['autoOpenFolder'] as bool?) ?? false,
      proxy: parsedProxy,
      proxyEnabled: proxyEnabled,
      proxyType: proxyType,
      proxyHost: proxyHost,
      proxyPort: proxyPort,
      proxyUsername: proxyUsername,
      proxyPassword: proxyPassword,
      defaultPostprocessing:
          (raw['defaultPostprocessing'] as num?)?.toInt() ?? 0,
      defaultDownloadSubtitles:
          (raw['defaultDownloadSubtitles'] as bool?) ?? false,
      defaultDownloadCover: (raw['defaultDownloadCover'] as bool?) ?? false,
      historyDays: (raw['historyDays'] as num?)?.toInt() ?? 0,
      searchEngine: (raw['searchEngine'] as num?)?.toInt() ?? 1,
      disabledSearchEngines: List.unmodifiable(disabledSearchEngines),
      siteOptions: Map.unmodifiable(siteOptions),
      cookiesFromBrowser: (raw['cookiesFromBrowser'] as String?) ?? '',
      browserBridgeEnabled: (raw['browserBridgeEnabled'] as bool?) ?? false,
      browserBridgeToken: (raw['browserBridgeToken'] as String?) ?? '',
      notifyOnComplete: (raw['notifyOnComplete'] as bool?) ?? true,
      subtitleLangs: (raw['subtitleLangs'] as String?) ?? '',
      filenameTemplate: (raw['filenameTemplate'] as String?) ?? '{title}',
      subfolderBySite: (raw['subfolderBySite'] as bool?) ?? false,
      subfolderByPlaylist: (raw['subfolderByPlaylist'] as bool?) ?? false,
      askForDestination: (raw['askForDestination'] as bool?) ?? false,
      autoUgeUnsupported: (raw['autoUgeUnsupported'] as bool?) ?? false,
      qualityPreference: (raw['qualityPreference'] as num?)?.toInt() ?? 0,
      preferMp4: (raw['preferMp4'] as bool?) ?? true,
      forceMp4: (raw['forceMp4'] as bool?) ?? false,
      duplicatePrompt: (raw['duplicatePrompt'] as bool?) ?? true,
      queueSort: (raw['queueSort'] as num?)?.toInt() ?? 0,
      queueSortDesc: (raw['queueSortDesc'] as bool?) ?? false,
      quitWhenDone: (raw['quitWhenDone'] as bool?) ?? false,
      connectionsPerDownload:
          (raw['connectionsPerDownload'] as num?)?.toInt() ?? 4,
      chunkSizeMb: (raw['chunkSizeMb'] as num?)?.toInt() ?? 0,
      chunkedDownloads: (raw['chunkedDownloads'] as bool?) ?? true,
      throttleKbps: (raw['throttleKbps'] as num?)?.toInt() ?? 0,
      saveMetadataJson: (raw['saveMetadataJson'] as bool?) ?? false,
      playSounds: playSounds,
      autoStartDownloads: (raw['autoStartDownloads'] as bool?) ?? true,
      showThumbnails: (raw['showThumbnails'] as bool?) ?? true,
      clearMissingHistory: (raw['clearMissingHistory'] as bool?) ?? false,
      deleteOriginalAfterConversion:
          (raw['deleteOriginalAfterConversion'] as bool?) ?? false,
      postprocessingScript: (raw['postprocessingScript'] as String?) ?? '',
      addToAppleMedia: (raw['addToAppleMedia'] as bool?) ?? false,
      appleMediaKind: (raw['appleMediaKind'] as num?)?.toInt() ?? 0,
      includeAutoSubtitles: (raw['includeAutoSubtitles'] as bool?) ?? true,
      subtitleMode: (raw['subtitleMode'] as num?)?.toInt() ?? 0,
      skipSubtitlePrompt: (raw['skipSubtitlePrompt'] as bool?) ?? false,
      keepSubtitleFormat: (raw['keepSubtitleFormat'] as bool?) ?? false,
      preferredAudioTrack: (raw['preferredAudioTrack'] as String?) ?? '',
      forceReencode: (raw['forceReencode'] as bool?) ?? false,
      nativeHlsEngine: (raw['nativeHlsEngine'] as bool?) ?? false,
      showInMenuBar: (raw['showInMenuBar'] as bool?) ?? true,
      autoCheckUpdates: (raw['autoCheckUpdates'] as bool?) ?? true,
      disableLoginDialogs: (raw['disableLoginDialogs'] as bool?) ?? false,
      automatedMode: (raw['automatedMode'] as bool?) ?? false,
      blockAdultSites: (raw['blockAdultSites'] as bool?) ?? false,
      keepFailedFiles: (raw['keepFailedFiles'] as bool?) ?? true,
      hideLicenseCode: (raw['hideLicenseCode'] as bool?) ?? false,
      preferredAudioFormat: (raw['preferredAudioFormat'] as String?) ?? 'mp3',
    );
  }

  Map<String, dynamic> toMap() => {
    'downloadDir': downloadDir,
    'maxConcurrent': maxConcurrent,
    'themeMode': themeMode,
    'autoStart': autoStart,
    'autoOpenFolder': autoOpenFolder,
    'proxy': proxy,
    'proxyEnabled': proxyEnabled,
    'proxyType': proxyType,
    'proxyHost': proxyHost,
    'proxyPort': proxyPort,
    'proxyUsername': proxyUsername,
    'proxyPassword': proxyPassword,
    'defaultPostprocessing': defaultPostprocessing,
    'defaultDownloadSubtitles': defaultDownloadSubtitles,
    'defaultDownloadCover': defaultDownloadCover,
    'historyDays': historyDays,
    'searchEngine': searchEngine,
    'disabledSearchEngines': disabledSearchEngines,
    'siteOptions': {
      for (final entry in siteOptions.entries) entry.key: entry.value.toMap(),
    },
    'cookiesFromBrowser': cookiesFromBrowser,
    'browserBridgeEnabled': browserBridgeEnabled,
    'browserBridgeToken': browserBridgeToken,
    'notifyOnComplete': notifyOnComplete,
    'subtitleLangs': subtitleLangs,
    'filenameTemplate': filenameTemplate,
    'subfolderBySite': subfolderBySite,
    'subfolderByPlaylist': subfolderByPlaylist,
    'askForDestination': askForDestination,
    'autoUgeUnsupported': autoUgeUnsupported,
    'qualityPreference': qualityPreference,
    'preferMp4': preferMp4,
    'forceMp4': forceMp4,
    'duplicatePrompt': duplicatePrompt,
    'queueSort': queueSort,
    'queueSortDesc': queueSortDesc,
    'quitWhenDone': quitWhenDone,
    'connectionsPerDownload': connectionsPerDownload,
    'chunkSizeMb': chunkSizeMb,
    'chunkedDownloads': chunkedDownloads,
    'throttleKbps': throttleKbps,
    'saveMetadataJson': saveMetadataJson,
    'playSounds': playSounds,
    'playSoundsConfigured': true,
    'autoStartDownloads': autoStartDownloads,
    'showThumbnails': showThumbnails,
    'clearMissingHistory': clearMissingHistory,
    'deleteOriginalAfterConversion': deleteOriginalAfterConversion,
    'postprocessingScript': postprocessingScript,
    'addToAppleMedia': addToAppleMedia,
    'appleMediaKind': appleMediaKind,
    'includeAutoSubtitles': includeAutoSubtitles,
    'subtitleMode': subtitleMode,
    'skipSubtitlePrompt': skipSubtitlePrompt,
    'keepSubtitleFormat': keepSubtitleFormat,
    'preferredAudioTrack': preferredAudioTrack,
    'forceReencode': forceReencode,
    'nativeHlsEngine': nativeHlsEngine,
    'showInMenuBar': showInMenuBar,
    'autoCheckUpdates': autoCheckUpdates,
    'disableLoginDialogs': disableLoginDialogs,
    'automatedMode': automatedMode,
    'blockAdultSites': blockAdultSites,
    'keepFailedFiles': keepFailedFiles,
    'hideLicenseCode': hideLicenseCode,
    'preferredAudioFormat': preferredAudioFormat,
  };

  /// 代理配置（从结构化字段生成；兼容旧版 [proxy] 地址）。
  ProxyConfig get proxyConfig => ProxyConfig(
    enabled: proxyEnabled,
    type: proxyType,
    host: proxyHost,
    port: proxyPort,
    username: proxyUsername,
    password: proxyPassword,
  );

  /// 某个 URL 对应的站点覆盖项。
  SiteDownloadOptions? siteOptionsForUrl(String url) {
    final catalog = SiteCatalogCache.data;
    if (catalog == null) return null;
    final site = catalog.findForUrl(url);
    if (site == null) return null;
    return siteOptions[site.key];
  }

  bool effectiveDownloadSubtitlesFor(String url) =>
      siteOptionsForUrl(url)?.downloadSubtitles ?? defaultDownloadSubtitles;

  bool effectiveIncludeGeneratedSubtitlesFor(String url) =>
      siteOptionsForUrl(url)?.includeGeneratedSubtitles ??
      includeAutoSubtitles;

  bool effectiveForceHlsReencodeFor(String url) =>
      siteOptionsForUrl(url)?.forceHlsReencode ?? forceReencode;

  bool effectiveUseNativeHlsFor(String url) =>
      siteOptionsForUrl(url)?.useNativeHls ?? nativeHlsEngine;

  bool effectiveChunkedDownloadsFor(String url) =>
      siteOptionsForUrl(url)?.chunkedDownloads ?? chunkedDownloads;

  int effectiveMaxConcurrentFor(String url) =>
      siteOptionsForUrl(url)?.maxConcurrent ?? maxConcurrent;

  int effectiveQualityPreferenceFor(String url) =>
      siteOptionsForUrl(url)?.qualityPreference ?? qualityPreference;

  /// 实际生效的下载目录（空则取系统默认）
  Future<String> resolveDownloadDir() async {
    if (downloadDir.isNotEmpty) return downloadDir;
    try {
      final dir = await getDownloadsDirectory();
      return dir?.path ?? '.';
    } catch (_) {
      return '.';
    }
  }

  /// 显示用的下载目录文本
  String get downloadDirLabel =>
      downloadDir.isEmpty ? '~/Downloads（系统默认）' : downloadDir;

  @override
  String toString() =>
      'AppSettings(dir=$downloadDir, concurrent=$maxConcurrent, theme=$themeMode)';
}

/// Hive KV 设置存储
///
/// 桌面端把 Hive box 文件放在应用支持目录下，
/// 所有设置项存在单个 box 的 'settings' key 下（JSON-like Map）。
class SettingsStorage {
  SettingsStorage._();
  static final instance = SettingsStorage._();

  static const _boxName = 'downlo_settings';
  static const _key = 'settings';

  Box? _box;
  AppSettings _cache = AppSettings.defaults;
  bool _initialized = false;
  bool _remoteMode = false;
  Future<void> Function(AppSettings settings)? _remoteSave;

  /// 子窗口引擎（偏好设置）不直接读写 Hive：设置变更交给主引擎落盘并广播。
  bool get isRemote => _remoteMode;

  void configureRemote({
    required Future<void> Function(AppSettings settings) onSave,
  }) {
    _remoteMode = true;
    _remoteSave = onSave;
    _initialized = true;
  }

  /// 用主引擎返回的快照更新子窗口缓存（不触发保存）。
  void primeRemote(AppSettings settings) {
    _cache = settings;
  }

  /// 初始化（main 中调用一次）
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;

    try {
      final dir = await getStorageDir();
      Hive.init('${dir.path}/hive');
      _box = await Hive.openBox(_boxName);
    } catch (e) {
      debugPrint('[Settings] 存储初始化失败，退化到内存模式: $e');
    }

    final raw = _box?.get(_key);
    if (raw is Map) {
      _cache = AppSettings.fromMap(Map<String, dynamic>.from(raw));
    }
    debugPrint('[Settings] loaded: $_cache');
  }

  AppSettings get current => _cache;

  /// 进程内解析结果缓存：避免并发调用拿到不同目录（如许可证在 A、日志在 B）。
  static Future<Directory>? _storageDir;

  /// 获取可写的存储目录
  /// 优先使用系统 Application Support，失败则回退到 ~/.downie_test
  static Future<Directory> getStorageDir() =>
      _storageDir ??= _resolveStorageDir();

  static Future<Directory> _resolveStorageDir() async {
    try {
      final dir = await getApplicationSupportDirectory();
      // 探测文件必须按进程唯一：固定文件名在多实例同时启动时会互相删除，
      // 被删的一方 delete() 抛 ENOENT，被误判为不可写后静默切到回退目录，
      // 表现为「明明激活过却显示未激活/试用结束」。
      final testFile = File(
        '${dir.path}/.write_test_${pid}_${DateTime.now().microsecondsSinceEpoch}',
      );
      await testFile.writeAsString('test');
      try {
        await testFile.delete();
      } catch (_) {
        // 写入成功已证明可写，删除失败（如被外部清理）不影响判断。
      }
      return dir;
    } catch (e) {
      debugPrint('[Storage] Application Support 不可用，回退到 ~/.downie_test: $e');
      // 回退到用户主目录（Windows 没有 HOME 环境变量，用 USERPROFILE）
      final home =
          Platform.environment['HOME'] ??
          (Platform.isWindows ? Platform.environment['USERPROFILE'] : null) ??
          '.';
      final fallback = Directory('$home/.downie_test');
      if (!await fallback.exists()) {
        await fallback.create(recursive: true);
      }
      return fallback;
    }
  }

  /// 保存（覆盖）
  Future<void> save(AppSettings settings) async {
    _cache = settings;
    if (_remoteMode) {
      final handler = _remoteSave;
      if (handler != null) {
        // 不阻塞子窗口 UI（滑块/文本连续修改）；主引擎按消息顺序串行落盘。
        unawaited(
          handler(settings).catchError((Object e) {
            debugPrint('[Settings] 同步主引擎失败: $e');
          }),
        );
      }
      return;
    }
    await _box?.put(_key, settings.toMap());
    debugPrint('[Settings] saved: $settings');
  }
}
