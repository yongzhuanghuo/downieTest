import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../shared/branding/app_brand.dart';

typedef PurchaseUrlLauncher = Future<bool> Function(Uri uri);

/// 打开官网购买页的方式。测试时覆盖成记录用假实现。
final purchaseUrlLauncherProvider = Provider<PurchaseUrlLauncher>((ref) {
  return (uri) => launchUrl(uri, mode: LaunchMode.externalApplication);
});

/// 在系统浏览器打开官网购买页；失败时提示用户手动访问，避免按钮看似无反应。
Future<void> openPurchasePage(BuildContext context, WidgetRef ref) async {
  final raw = AppBrand.purchaseUrl.trim();
  final uri = Uri.tryParse(raw);
  if (uri == null || !uri.hasScheme) {
    debugPrint('[购买] 购买页地址无效: $raw');
    return;
  }
  var opened = false;
  try {
    opened = await ref.read(purchaseUrlLauncherProvider)(uri);
  } catch (e) {
    debugPrint('[购买] 打开购买页失败: $e');
  }
  if (opened || !context.mounted) return;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text('无法打开浏览器，请访问 $raw')));
}
