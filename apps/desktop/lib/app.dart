import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'features/settings/settings_provider.dart';
import 'macos/theme/mac_theme.dart';
import 'shared/branding/app_brand.dart';
import 'shared/routes/app_routes.dart';
import 'shared/widgets/app_menu_bar.dart';

/// 应用根 Widget
class DownloApp extends ConsumerWidget {
  const DownloApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(goRouterProvider);
    final themeMode = ref.watch(themeModeProvider);
    return AppMenuBar(
      child: MaterialApp.router(
        title: AppBrand.name,
        debugShowCheckedModeBanner: false,
        // Windows 与 macOS 使用同一套页面视觉；Windows 仅在标题栏补系统窗口按钮。
        theme: MacThemeData.forBrightness(Brightness.light),
        darkTheme: MacThemeData.forBrightness(Brightness.dark),
        themeMode: themeMode,
        routerConfig: router,
      ),
    );
  }
}
