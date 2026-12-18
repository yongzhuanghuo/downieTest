import 'package:flutter/material.dart';

/// macOS 专用外观基准，按 Downie 4.13.8 主窗口测量。
///
/// macOS / Windows 共用；Windows 缺失的字体自动回退到系统字体。
class MacMetrics {
  MacMetrics._();

  static const double titleBarHeight = 28;
  static const double titleInset = 84;
  static const double statusBarHeight = 30;
  static const double statusBarMargin = 12;
  static const double statusBarBottom = 8;
  static const double statusIconSize = 17;
  static const double emptyLogoSize = 132;
  static const double rowHeight = 64;
}

class MacPalette {
  final bool dark;

  const MacPalette._(this.dark);

  factory MacPalette.forBrightness(Brightness brightness) {
    return MacPalette._(brightness == Brightness.dark);
  }

  factory MacPalette.of(BuildContext context) {
    return MacPalette.forBrightness(Theme.of(context).brightness);
  }

  Color get accent =>
      dark ? const Color(0xFFA78BFA) : const Color(0xFF8B5CF6);

  Color get accentPressed =>
      dark ? const Color(0xFFC4B5FD) : const Color(0xFF6D42D9);

  Color get windowTop =>
      dark ? const Color(0xFF2D2D30) : const Color(0xFFCFCFD2);

  Color get windowBottom =>
      dark ? const Color(0xFF242426) : const Color(0xFFC4C4C7);

  Color get textPrimary =>
      dark ? const Color(0xFFF5F5F7) : const Color(0xFF1D1D1F);

  Color get textSecondary =>
      dark ? const Color(0xFFA1A1A6) : const Color(0xFF6E6E73);

  Color get textTertiary =>
      dark ? const Color(0xFF7C7C82) : const Color(0xFF8E8E93);

  Color get divider =>
      dark ? const Color(0x24FFFFFF) : const Color(0x18000000);

  Color get hover =>
      dark ? const Color(0x14FFFFFF) : const Color(0x0D000000);

  Color get pressed =>
      dark ? const Color(0x24FFFFFF) : const Color(0x17000000);

  Color get selected =>
      dark ? const Color(0x33A78BFA) : const Color(0x268B5CF6);

  Color get statusBar =>
      dark ? const Color(0xE62A2A2D) : const Color(0xE6F7F7F8);

  Color get statusBorder =>
      dark ? const Color(0x1FFFFFFF) : const Color(0xB3FFFFFF);

  Color get panel =>
      dark ? const Color(0xFF2C2C2F) : const Color(0xFFF7F7F8);

  Color get panelBorder =>
      dark ? const Color(0x1FFFFFFF) : const Color(0x1A000000);

  Color get rowBackground =>
      dark ? const Color(0x14FFFFFF) : const Color(0xCCFFFFFF);

  Color get error =>
      dark ? const Color(0xFFFF6961) : const Color(0xFFFF3B30);

  Color get success =>
      dark ? const Color(0xFF4CD964) : const Color(0xFF28A745);

  Color get shadow => dark
      ? const Color(0x33000000)
      : const Color(0x1A000000);
}

class MacText {
  MacText._();

  static const String _font = '.SF Pro Text';
  static const List<String> _fallback = [
    'PingFang SC',
    'Helvetica Neue',
    'Microsoft YaHei UI',
    'Segoe UI',
  ];

  static TextStyle style({
    required double size,
    FontWeight weight = FontWeight.w400,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: _font,
      fontFamilyFallback: _fallback,
      fontSize: size,
      fontWeight: weight,
      color: color,
      height: height,
      letterSpacing: letterSpacing,
    );
  }

  static TextStyle windowTitle(Color color) =>
      style(size: 13, weight: FontWeight.w600, color: color);

  static TextStyle statusBar(Color color) =>
      style(size: 13, weight: FontWeight.w500, color: color);

  static TextStyle rowTitle(Color color) =>
      style(size: 13, weight: FontWeight.w600, color: color, height: 1.25);

  static TextStyle rowMeta(Color color) =>
      style(size: 11, color: color, height: 1.25);

  static TextStyle heading(Color color) =>
      style(size: 13, weight: FontWeight.w600, color: color);

  static TextStyle body(Color color) => style(size: 13, color: color);

  static TextStyle small(Color color) => style(size: 11, color: color);
}

/// macOS 端的 Material 主题：只统一系统控件（菜单、输入框、开关）的观感，
/// 页面布局由 `lib/macos/` 里的专用组件决定。
class MacThemeData {
  MacThemeData._();

  static ThemeData forBrightness(Brightness brightness) {
    final p = MacPalette.forBrightness(brightness);
    final scheme = ColorScheme.fromSeed(
      seedColor: p.accent,
      brightness: brightness,
    ).copyWith(
      primary: p.accent,
      surface: p.panel,
      onSurface: p.textPrimary,
      error: p.error,
    );
    return ThemeData(
      brightness: brightness,
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: '.SF Pro Text',
      fontFamilyFallback: const [
        'PingFang SC',
        'Helvetica Neue',
        'Microsoft YaHei UI',
        'Segoe UI',
      ],
      scaffoldBackgroundColor: Colors.transparent,
      canvasColor: p.panel,
      cardColor: p.panel,
      dividerColor: p.divider,
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      // Downie 的弹出操作菜单是深色半透明底 + 白字，不跟浅色主题变白。
      popupMenuTheme: PopupMenuThemeData(
        color: const Color(0xE62C2C2E),
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0x1FFFFFFF), width: 0.7),
        ),
        textStyle: MacText.body(const Color(0xFFF5F5F7)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: p.accent,
        inactiveTrackColor: p.textTertiary.withValues(alpha: 0.25),
        thumbColor: Colors.white,
        overlayColor: p.accent.withValues(alpha: 0.12),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accent,
          textStyle: MacText.body(p.accent),
        ),
      ),
      iconTheme: IconThemeData(color: p.textSecondary, size: 16),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: brightness == Brightness.dark
              ? const Color(0xF02C2C2E)
              : const Color(0xF0F7F7F8),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: p.panelBorder),
        ),
        textStyle: MacText.small(p.textPrimary),
        waitDuration: const Duration(milliseconds: 500),
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: brightness == Brightness.dark
            ? const Color(0x14FFFFFF)
            : const Color(0xFFFFFFFF),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: 7,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: p.panelBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: p.panelBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(6),
          borderSide: BorderSide(color: p.accent, width: 1.5),
        ),
      ),
    );
  }
}
