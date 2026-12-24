import 'package:flutter/material.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import '../../core/device/device_style_profile.dart';
import '../../core/theme/deep_skin_palettes.dart';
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
    final primaryFg = tokens.accent.computeLuminance() > 0.50
        ? const Color(0xFF0B1117)
        : Colors.white;
    final scheme = isDark
        ? ShadZincColorScheme.dark(
            background: tokens.bg,
            foreground: tokens.textPrimary,
            card: tokens.surface,
            cardForeground: tokens.textPrimary,
            popover: tokens.surfaceElevated,
            popoverForeground: tokens.textPrimary,
            primary: tokens.accent,
            primaryForeground: primaryFg,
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
            primaryForeground: primaryFg,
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
    String? skinId,
    String? effectType,
    DeepSkinToneSet? customToneOverride,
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
      skinId: skinId,
      effectType: effectType,
      customToneOverride: customToneOverride,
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
    String? skinId,
    String? effectType,
    DeepSkinToneSet? customToneOverride,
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
      skinId: skinId,
      effectType: effectType,
      customToneOverride: customToneOverride,
    ).mergeTokenMap(tokenOverrides);
    return _buildTheme(tokens);
  }

  static ThemeData _buildTheme(DeepUiTokens tokens) {
    final isDark = tokens.brightness == Brightness.dark;
    final transparentBg = tokens.hasWallpaper;
    final primaryFg = tokens.accent.computeLuminance() > 0.50
        ? const Color(0xFF0B1117)
        : Colors.white;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: tokens.accent,
      brightness: tokens.brightness,
      primary: tokens.accent,
      onPrimary: primaryFg,
      secondary: tokens.secondaryAccent,
      surface: tokens.surface,
      surfaceContainerHighest: tokens.surfaceSubtle,
      outlineVariant: tokens.borderSubtle,
      onSurface: tokens.textPrimary,
      onSurfaceVariant: tokens.textSecondary,
    );

    final navBg = tokens.liquidGlass
        ? tokens.surfaceElevated.withOpacity((tokens.glassOpacity * 0.90).clamp(0.45, 0.94))
        : tokens.surfaceElevated;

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
          foregroundColor: primaryFg,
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
      textTheme: TextTheme(
        displaySmall: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, letterSpacing: -0.5, height: 1.18, color: tokens.textPrimary),
        headlineSmall: TextStyle(fontSize: 21, fontWeight: FontWeight.w700, letterSpacing: -0.3, height: 1.25, color: tokens.textPrimary),
        titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2, height: 1.3, color: tokens.textPrimary),
        titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.35, color: tokens.textPrimary),
        bodyLarge: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w400, height: 1.5, color: tokens.textPrimary),
        bodyMedium: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w400, height: 1.5, color: tokens.textSecondary),
        bodySmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, height: 1.4, color: tokens.textMuted),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: tokens.borderSubtle,
        dragHandleSize: const Size(38, 4),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(tokens.radiusLg + 4)),
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: tokens.accent,
        inactiveTrackColor: tokens.borderSubtle,
        thumbColor: tokens.accent,
        overlayColor: tokens.accent.withOpacity(0.14),
        trackHeight: 4.0,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: tokens.accent,
        linearTrackColor: tokens.surfaceSubtle,
        circularTrackColor: tokens.surfaceSubtle,
      ),
      chipTheme: ChipThemeData(
        backgroundColor: tokens.surfaceSubtle,
        selectedColor: tokens.accentSoft,
        side: BorderSide(color: tokens.borderSubtle, width: 0.8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
        labelStyle: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tokens.textPrimary),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? primaryFg : tokens.textMuted),
        trackColor: WidgetStateProperty.resolveWith((states) =>
            states.contains(WidgetState.selected) ? tokens.accent : tokens.surfaceSubtle),
        trackOutlineColor: WidgetStateProperty.all(tokens.borderSubtle),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: tokens.textSecondary,
        textColor: tokens.textPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(tokens.radiusMd)),
      ),
    );
  }
}
