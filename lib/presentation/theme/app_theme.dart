import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../../core/device/device_style_profile.dart';
import 'deep_ui_tokens.dart';

/// DeepCloud 移动端与大屏现代化设计系统 (Design System Tokens)
class AppTheme {
  // 品牌核心主色系 (现代科技蓝紫 - Indigo/Violet Gradient)
  static const Color primaryColor = Color(0xFF4F46E5); // Indigo 600
  static const Color primaryLight = Color(0xFF6366F1); // Indigo 500
  static const Color primaryDark = Color(0xFF4338CA); // Indigo 700

  static const Color secondaryColor = Color(0xFF06B6D4); // Cyan 500
  static const Color accentColor = Color(0xFF8B5CF6); // Violet 500

  // 浅色模式背景与表面色阶
  static const Color lightScaffoldBg = Color(0xFFF6F7FB);
  static const Color lightSurface = Colors.white;
  static const Color lightSurfaceVariant = Color(0xFFF1F3F8);
  static const Color lightCardBg = Colors.white;
  static const Color lightBorder = Color(0xFFE4E6EE);

  // 深色模式背景与表面色阶 (OLED 炭黑分层美学)
  static const Color darkScaffoldBg = Color(0xFF09090B);
  static const Color darkSurface = Color(0xFF121217);
  static const Color darkSurfaceVariant = Color(0xFF1C1C24);
  static const Color darkCardBg = Color(0xFF121217);
  static const Color darkBorder = Color(0xFF272730);

  static const List<String> _fontFallback = [
    'Microsoft YaHei',
    'PingFang SC',
    'Segoe UI Symbol',
    'Segoe UI Emoji',
    'Noto Sans CJK SC',
  ];

  /// 构建与 `DeepUiTokens` 同步的 `shadcn_ui` 主题，供全局组件直接消费。
  static ShadThemeData buildShadTheme(DeepUiTokens tokens) {
    final isDark = tokens.brightness == Brightness.dark;
    final scheme = isDark
        ? ShadZincColorScheme.dark(
            background: tokens.bg,
            foreground: tokens.textPrimary,
            card: tokens.surface,
            cardForeground: tokens.textPrimary,
            popover: tokens.surfaceElevated,
            popoverForeground: tokens.textPrimary,
            primary: tokens.accent,
            primaryForeground: Colors.white,
            secondary: tokens.surfaceSubtle,
            secondaryForeground: tokens.textPrimary,
            muted: tokens.surfaceSubtle,
            mutedForeground: tokens.textMuted,
            accent: tokens.accentSoft,
            accentForeground: tokens.textPrimary,
            border: tokens.borderSubtle,
            input: tokens.borderSubtle,
            ring: tokens.accent,
          )
        : ShadZincColorScheme.light(
            background: tokens.bg,
            foreground: tokens.textPrimary,
            card: tokens.surface,
            cardForeground: tokens.textPrimary,
            popover: tokens.surfaceElevated,
            popoverForeground: tokens.textPrimary,
            primary: tokens.accent,
            primaryForeground: Colors.white,
            secondary: tokens.surfaceSubtle,
            secondaryForeground: tokens.textPrimary,
            muted: tokens.surfaceSubtle,
            mutedForeground: tokens.textMuted,
            accent: tokens.accentSoft,
            accentForeground: tokens.textPrimary,
            border: tokens.borderSubtle,
            input: tokens.borderSubtle,
            ring: tokens.accent,
          );
    return ShadThemeData(
      colorScheme: scheme,
      brightness: tokens.brightness,
      radius: BorderRadius.circular(tokens.radiusMd),
    );
  }

  /// 将与 `DeepUiTokens` 同步的 `ShadTheme` 注入子树。
  static Widget wrapWithShadTheme(BuildContext context, Widget child) {
    return ShadTheme(
      data: buildShadTheme(DeepUiTokens.of(context)),
      child: child,
    );
  }

  /// 浅色主题（使用默认强调色）
  static ThemeData get lightTheme => buildLightTheme();

  /// 构建指定强调色的浅色主题
  static ThemeData buildLightTheme([
    Color accent = primaryColor,
    bool liquidGlass = false,
    bool hasWallpaper = false,
    Map<String, dynamic>? tokenOverrides,
    DeviceStyleProfile styleProfile = DeviceStyleProfile.mobilePhone,
    String? surfaceMode,
    double? surfaceOpacity,
    String? density,
    String? controlStyle,
    double wallpaperDim = 0.0,
  ]) {
    final tokens = DeepUiTokens.fromAppearance(
      brightness: Brightness.light,
      accent: accent,
      liquidGlass: liquidGlass,
      hasWallpaper: hasWallpaper,
      styleProfile: styleProfile,
      surfaceMode: surfaceMode,
      surfaceOpacity: surfaceOpacity,
      density: density,
      controlStyle: controlStyle,
      wallpaperDim: wallpaperDim,
    ).mergeTokenMap(tokenOverrides);
    return _buildTheme(tokens);
  }

  /// 深色主题（使用默认强调色）
  static ThemeData get darkTheme => buildDarkTheme();

  /// 构建指定强调色的深色主题
  static ThemeData buildDarkTheme([
    Color accent = primaryLight,
    bool liquidGlass = false,
    bool hasWallpaper = false,
    Map<String, dynamic>? tokenOverrides,
    DeviceStyleProfile styleProfile = DeviceStyleProfile.mobilePhone,
    String? surfaceMode,
    double? surfaceOpacity,
    String? density,
    String? controlStyle,
    double wallpaperDim = 0.0,
  ]) {
    final tokens = DeepUiTokens.fromAppearance(
      brightness: Brightness.dark,
      accent: accent,
      liquidGlass: liquidGlass,
      hasWallpaper: hasWallpaper,
      styleProfile: styleProfile,
      surfaceMode: surfaceMode,
      surfaceOpacity: surfaceOpacity,
      density: density,
      controlStyle: controlStyle,
      wallpaperDim: wallpaperDim,
    ).mergeTokenMap(tokenOverrides);
    return _buildTheme(tokens);
  }

  static ThemeData _buildTheme(DeepUiTokens tokens) {
    final isDark = tokens.brightness == Brightness.dark;
    final transparentBg = tokens.hasWallpaper;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: tokens.accent,
      brightness: tokens.brightness,
      primary: tokens.accent,
      secondary: secondaryColor,
      surface: isDark ? darkSurface : lightSurface,
      surfaceContainerHighest: isDark ? darkSurfaceVariant : lightSurfaceVariant,
      outlineVariant: tokens.borderSubtle,
    );

    final navBg = tokens.liquidGlass
        ? (isDark ? darkSurface : Colors.white).withOpacity(tokens.glassOpacity * 0.88)
        : (isDark ? darkSurface : Colors.white);

    return ThemeData(
      useMaterial3: true,
      brightness: tokens.brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: transparentBg ? Colors.transparent : tokens.bg,
      fontFamilyFallback: _fontFallback,
      extensions: [tokens],
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: true,
        backgroundColor: transparentBg ? Colors.transparent : tokens.bg,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: TextStyle(
          color: tokens.textPrimary,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        iconTheme: IconThemeData(color: tokens.textSecondary),
      ),
      cardTheme: CardTheme(
        color: tokens.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          side: BorderSide(color: tokens.borderSubtle, width: 0.9),
        ),
        margin: EdgeInsets.zero,
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: navBg,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        indicatorColor: tokens.accent.withOpacity(tokens.liquidGlass ? 0.24 : 0.16),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? (isDark ? Colors.white : tokens.accent) : tokens.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? (isDark ? Colors.white : tokens.accent) : tokens.textMuted,
            size: 24,
          );
        }),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tokens.accent,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusCard),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceLg + 4,
            vertical: tokens.spaceMd,
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.accent,
          side: BorderSide(color: tokens.borderSubtle, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(tokens.radiusCard),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: tokens.spaceLg + 2,
            vertical: tokens.spaceMd,
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.surfaceSubtle,
        contentPadding: EdgeInsets.symmetric(
          horizontal: tokens.spaceLg,
          vertical: tokens.spaceMd,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          borderSide: BorderSide(color: tokens.accent, width: 1.5),
        ),
        hintStyle: TextStyle(color: tokens.textMuted, fontSize: 14),
      ),
      dialogTheme: DialogTheme(
        backgroundColor: tokens.surfaceElevated,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusLg),
          side: BorderSide(
            color: tokens.borderSubtle,
            width: tokens.liquidGlass ? 1.0 : 0.8,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(tokens.radiusMd),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.borderSubtle,
        thickness: 0.8,
        space: 1,
      ),
    );
  }
}
