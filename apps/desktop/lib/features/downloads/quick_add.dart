import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/automation_request.dart';
import '../../core/sites/format_selector.dart';
import '../../core/sites/plugins/generic_web_plugin.dart';
import '../../core/storage/adult_filter.dart';
import '../../data/models/download_task.dart';
import '../../data/models/format_option.dart';
import '../../data/models/video_info.dart';
import '../help/support_dialog.dart';
import '../home/home_provider.dart';
import '../license/license_actions.dart';
import '../license/license_provider.dart';
import '../settings/settings_provider.dart';
import 'add_urls_panel.dart';
import 'download_provider.dart';
import 'duplicate_prompt.dart';
import 'quality_picker_dialog.dart';
import 'site_login_prompt.dart';
import 'subtitle_selection_dialog.dart';
import 'unsupported_link_dialog.dart';
import 'web_capture_dialog.dart';

enum QuickAddResult { added, needsInput, failed, trialEnded }

/// 自动化请求带来的覆盖项（标题/目录/后处理）。
class QuickAddOptions {
  final String? title;
  final String? destinationDir;
  final PostprocessingMode? postprocessing;

  const QuickAddOptions({this.title, this.destinationDir, this.postprocessing});
}

/// 点击底部 +：优先直接解析剪贴板里的链接，不弹添加窗口。
Future<QuickAddResult> quickAddFromClipboard(
  BuildContext context,
  WidgetRef ref,
) async {
  final data = await Clipboard.getData('text/plain');
  final text = data?.text?.trim() ?? '';
  if (text.isEmpty) {
    if (context.mounted) await AddUrlsPanel.show(context, ref: ref);
    return QuickAddResult.needsInput;
  }
  return quickAddText(context, ref, text);
}

/// 处理 URL scheme / `open -a` 转发来的自动化请求。
Future<QuickAddResult> quickAddAutomation(
  BuildContext context,
  WidgetRef ref,
  AutomationRequest request,
) async {
  final options = QuickAddOptions(
    title: request.title.isEmpty ? null : request.title,
    // 空串表示「显式不询问保存位置」，用全局下载目录。
    destinationDir: request.destination,
    postprocessing: request.openInUge ? null : request.postprocessing,
  );
  if (request.openInUge) {
    var added = false;
    await WebCaptureDialog.show(
      context,
      request.url,
      onAdd: (media) async {
        final error = await enqueueCapturedMediaFromUge(
          context,
          ref,
          media,
          options: options,
        );
        if (error == null) added = true;
        return error;
      },
      onQueuePage: (url) async {
        await quickAddText(context, ref, url, options: options);
      },
    );
    return added ? QuickAddResult.added : QuickAddResult.failed;
  }
  return quickAddText(context, ref, request.url, options: options);
}

/// 解析一段文本里的第一个视频链接并直接入队。
Future<QuickAddResult> quickAddText(
  BuildContext context,
  WidgetRef ref,
  String text, {
  QuickAddOptions? options,
  VoidCallback? onParseFailed,
  VoidCallback? onPrompt,
}) async {
  final target = wholeHttpUrl(text) ?? firstVideoUrl(text);
  if (target == null) {
    if (context.mounted) {
      await AddUrlsPanel.show(context, ref: ref, initialText: text);
    }
    return QuickAddResult.needsInput;
  }
  if (ref.read(settingsProvider).blockAdultSites && isAdultUrl(target)) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('已按家长控制设置阻止该站点')));
    return QuickAddResult.failed;
  }

  final downloads = ref.read(downloadListProvider.notifier);
  final placeholderId = await downloads.addPlaceholder(
    target,
    title: placeholderTitleForUrl(target),
  );

  try {
    // Downie：先在队列里显示「加载中」，随后切「准备中…」
    final parseFuture = ref.read(parseProvider.notifier).parse(target);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (context.mounted) {
      await downloads.setPlaceholderStatus(
        placeholderId,
        DownloadStatus.preparing,
      );
    }
    await parseFuture;
    if (!context.mounted) {
      await downloads.remove(placeholderId);
      return QuickAddResult.failed;
    }

    final parse = ref.read(parseProvider);
    final info = parse.videoInfo;
    if (parse.isError || info == null) {
      final error = parse.error ?? '无法解析该链接';
      await downloads.setPlaceholderStatus(
        placeholderId,
        DownloadStatus.failed,
        error: error,
      );
      onParseFailed?.call();
      // 登录/风控失败不是「不支持的链接」：尤其 YouTube，进了自定义提取
      // 也下载不了，只会陷入「登录 → 失败 → 自定义提取」的循环。
      // 已知站点（YouTube）超时也通常是网络/代理问题；但小众站点的
      // yt-dlp 通用提取超时，按 Downie 的语义就是「识别不了这个链接」，
      // 应直接弹不支持链接提示去自定义提取，而不是报成网络故障。
      final timeout = isParseTimeoutError(error);
      if (isCookieError(error) ||
          parse.loginAttempted ||
          (timeout && isYouTubeUrl(target))) {
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)
              ?.showSnackBar(SnackBar(content: Text(error)));
        }
        return QuickAddResult.failed;
      }
      // 与 Downie 一样：不打开「添加链接」，直接给不支持的链接提示；
      // 选自定义提取时移除失败行，其余情况保留在队列里供「报告链接…」。
      return handleUnsupportedLink(
        context,
        ref,
        target,
        placeholderId: placeholderId,
      );
    }
    final result = await _enqueueInfo(
      context,
      ref,
      info,
      options: options,
      placeholderId: placeholderId,
      onPrompt: onPrompt,
    );
    if (result != QuickAddResult.added) {
      await downloads.remove(placeholderId);
    }
    return result;
  } catch (e) {
    await downloads.setPlaceholderStatus(
      placeholderId,
      DownloadStatus.failed,
      error: e.toString(),
    );
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text('添加失败：$e')));
    }
    return QuickAddResult.failed;
  }
}

/// 占位行标题：YouTube 用视频 ID，其他站点优先取路径里的 ID/文件名。
String placeholderTitleForUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  final host = uri.host;
  final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  final v = uri.queryParameters['v'];
  if (v != null && v.isNotEmpty) return v;
  if (host == 'youtu.be' && segments.isNotEmpty) return segments.first;
  for (final segment in segments) {
    if (segment.startsWith('BV') || segment.startsWith('av')) return segment;
  }
  if (segments.isNotEmpty) return segments.last;
  return host.isEmpty ? url : host;
}

Future<QuickAddResult> handleUnsupportedLink(
  BuildContext context,
  WidgetRef ref,
  String target, {
  String? placeholderId,
  bool? downloadSubtitles,
  bool? downloadCover,
}) async {
  final settings = ref.read(settingsProvider);
  UnsupportedResult? result;
  if (settings.autoUgeUnsupported) {
    result = const UnsupportedResult(UnsupportedAction.extract, true);
  } else {
    result = await UnsupportedLinkDialog.show(context);
  }
  if (result == null || !context.mounted) return QuickAddResult.failed;

  if (result.autoUge != settings.autoUgeUnsupported) {
    await ref
        .read(settingsProvider.notifier)
        .setAutoUgeUnsupported(result.autoUge);
  }

  switch (result.action) {
    case UnsupportedAction.extract:
      // Downie 进入用户自定义提取后会移除原始链接的失败卡片，
      // 避免错误行一直留在队列里。
      if (placeholderId != null) {
        await ref.read(downloadListProvider.notifier).remove(placeholderId);
      }
      var added = false;
      await WebCaptureDialog.show(
        context,
        target,
        auto: settings.autoUgeUnsupported,
        onAdd: (media) async {
          final error = await enqueueCapturedMediaFromUge(
            context,
            ref,
            media,
            downloadSubtitles: downloadSubtitles,
            downloadCover: downloadCover,
          );
          if (error == null) added = true;
          return error;
        },
        onQueuePage: (url) async {
          await quickAddText(context, ref, url);
        },
      );
      return added ? QuickAddResult.added : QuickAddResult.failed;
    case UnsupportedAction.support:
      await SupportDialog.show(
        context,
        reportUrl: target,
        initialMessage: '请添加对该链接/站点的支持。\n',
      );
      return QuickAddResult.failed;
    case UnsupportedAction.ignore:
      return QuickAddResult.failed;
  }
  return QuickAddResult.failed;
}

/// UGE 行内「+」入队：成功返回 null，失败返回给用户看的错误。
Future<String?> enqueueCapturedMediaFromUge(
  BuildContext context,
  WidgetRef ref,
  CapturedMedia media, {
  QuickAddOptions? options,
  bool? downloadSubtitles,
  bool? downloadCover,
}) async {
  final result = await enqueueCapturedMedia(
    context,
    ref,
    media,
    options: options,
    downloadSubtitles: downloadSubtitles,
    downloadCover: downloadCover,
  );
  switch (result) {
    case QuickAddResult.added:
      return null;
    case QuickAddResult.trialEnded:
      return '14 天试用已结束';
    case QuickAddResult.needsInput:
      return '需要先输入链接';
    case QuickAddResult.failed:
      return '未能加入下载队列';
  }
  return '未能加入下载队列';
}

Future<QuickAddResult> enqueueCapturedMedia(
  BuildContext context,
  WidgetRef ref,
  CapturedMedia media, {
  QuickAddOptions? options,
  bool? downloadSubtitles,
  bool? downloadCover,
}) async {
  final pageHost = Uri.tryParse(media.pageUrl)?.host ?? '';
  final mediaHost = Uri.tryParse(media.url)?.host ?? pageHost;
  final info = VideoInfo(
    // 任务 URL 用直链本身，而不是页面 URL：同一页面里的多个直链
    // 才不会被重复检测误判成同一个任务。
    url: media.url,
    title: media.title.isEmpty ? pageHost : media.title,
    duration: 0,
    uploader: mediaHost,
    thumbnail: '',
    extractor: 'GenericWeb',
    videoId: media.url.hashCode.abs().toString(),
    formats: [
      FormatOption(
        formatId: jsonEncode({
          'url': media.url,
          'kind': media.kind,
          'pageUrl': media.pageUrl,
          'referer': media.referer,
          'cookie': media.cookie,
          'userAgent': media.userAgent,
        }),
        label: '用户自定义提取 ${media.kind.toUpperCase()}',
        height: 0,
        ext: mediaExtensionForUrl(media.url, media.kind),
      ),
    ],
  );
  return _enqueueInfo(
    context,
    ref,
    info,
    options: options,
    downloadSubtitles: downloadSubtitles,
    downloadCover: downloadCover,
  );
}

Future<QuickAddResult> _enqueueInfo(
  BuildContext context,
  WidgetRef ref,
  VideoInfo info, {
  QuickAddOptions? options,
  String? placeholderId,
  bool? downloadSubtitles,
  bool? downloadCover,
  VoidCallback? onPrompt,
}) async {
  if (!ref.read(canDownloadProvider)) {
    await showLicenseFlow(context);
    return QuickAddResult.trialEnded;
  }
  final settings = ref.read(settingsProvider);
  if (!await confirmDuplicateDownload(context, ref, info)) {
    return QuickAddResult.failed;
  }
  if (!context.mounted) return QuickAddResult.failed;

  FormatOption? format;
  final siteQuality = settings.effectiveQualityPreferenceFor(info.url);
  final videoFormats = info.formats
      .where((f) => !f.audioOnly)
      .toList(growable: false);
  if (!settings.automatedMode &&
      siteQuality == 1 &&
      videoFormats.length > 1) {
    onPrompt?.call();
    format = await QualityPickerDialog.show(context, info);
  } else {
    format = selectFormatForDownload(
      info,
      qualityPreference: siteQuality,
      preferMp4: settings.preferMp4,
      forceMp4: settings.forceMp4,
    );
  }
  if (format == null) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('没有可用格式')));
    return QuickAddResult.failed;
  }
  if (!context.mounted) return QuickAddResult.failed;
  final subtitleChoice = await chooseSubtitlesForVideo(
    context,
    ref,
    info,
    requestedSubtitles: downloadSubtitles,
    onWillPrompt: onPrompt,
  );
  if (!context.mounted) return QuickAddResult.failed;
  final added = await ref
      .read(downloadListProvider.notifier)
      .startDownload(
        videoInfo: info,
        format: format,
        placeholderId: placeholderId,
        downloadSubtitles: subtitleChoice.downloadSubtitles,
        subtitleLangs: subtitleChoice.subtitleLangs,
        downloadCover: downloadCover ?? settings.defaultDownloadCover,
        titleOverride: options?.title,
        destinationDir: options?.destinationDir,
        postprocessing: options?.postprocessing,
      );
  if (!added) {
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(const SnackBar(content: Text('已取消选择保存位置')));
    return QuickAddResult.failed;
  }
  return QuickAddResult.added;
}
