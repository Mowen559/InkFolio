import 'package:flutter/material.dart';

/// DeepCloud 移动端与大屏现代化设计系统 (Design System Tokens)
class AppTheme {
  // 品牌核心主色系 (现代科技蓝紫 - Indigo/Violet Gradient)
  static const Color primaryColor = Color(0xFF4F46E5); // Indigo 600
  static const Color primaryLight = Color(0xFF6366F1); // Indigo 500
  static const Color primaryDark = Color(0xFF4338CA);  // Indigo 700
  
  static const Color secondaryColor = Color(0xFF06B6D4); // Cyan 500
  static const Color accentColor = Color(0xFF8B5CF6);    // Violet 500

  // 浅色模式背景与表面色阶 (柔和高雅灰白，告别死白板)
  static const Color lightScaffoldBg = Color(0xFFF8FAFC); // Slate 50
  static const Color lightSurface = Colors.white;
  static const Color lightSurfaceVariant = Color(0xFFF1F5F9); // Slate 100
  static const Color lightCardBg = Colors.white;
  static const Color lightBorder = Color(0xFFE2E8F0); // Slate 200

  // 深色模式背景与表面色阶 (极夜深蓝灰，深邃护眼)
  static const Color darkScaffoldBg = Color(0xFF0B0F19); // Deep Slate
  static const Color darkSurface = Color(0xFF151D2F);
  static const Color darkSurfaceVariant = Color(0xFF1E293B); // Slate 800
  static const Color darkCardBg = Color(0xFF151D2F);
  static const Color darkBorder = Color(0xFF26334D);

  /// 浅色主题（使用默认强调色）
  static ThemeData get lightTheme => buildLightTheme();

  /// 构建指定强调色的浅色主题
  static ThemeData buildLightTheme([Color accent = primaryColor, bool liquidGlass = false, bool hasWallpaper = false]) {
    final transparentBg = hasWallpaper;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.light,
      primary: accent,
      secondary: secondaryColor,
      surface: lightSurface,
      surfaceVariant: lightSurfaceVariant,
      background: lightScaffoldBg,
      outlineVariant: lightBorder,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: transparentBg ? Colors.transparent : lightScaffoldBg,
      fontFamilyFallback: const [
        'Microsoft YaHei',
        'PingFang SC',
        'Segoe UI Symbol',
        'Segoe UI Emoji',
        'Noto Sans CJK SC',
      ],
      
      // 顶部导航栏主题
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: true,
        backgroundColor: transparentBg ? Colors.transparent : lightScaffoldBg,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(
          color: Color(0xFF0F172A),
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        iconTheme: const IconThemeData(color: Color(0xFF334155)),
      ),

      // 现代化卡片主题 (圆角 20dp + 极轻柔边框 / 液态玻璃通透表面)
      cardTheme: CardTheme(
        color: (liquidGlass || hasWallpaper) ? Colors.white.withOpacity(liquidGlass ? 0.64 : 0.78) : lightCardBg,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: (liquidGlass || hasWallpaper) ? Colors.white.withOpacity(0.86) : lightBorder,
            width: 0.9,
          ),
        ),
        margin: EdgeInsets.zero,
      ),

      // 底部导航栏主题
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: liquidGlass ? Colors.white.withOpacity(0.54) : Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        indicatorColor: accent.withOpacity(liquidGlass ? 0.18 : 0.12),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        labelTextStyle: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.selected)) {
            return TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: accent,
            );
          }
          return const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Color(0xFF64748B),
          );
        }),
        iconTheme: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.selected)) {
            return IconThemeData(color: accent, size: 24);
          }
          return const IconThemeData(color: Color(0xFF64748B), size: 24);
        }),
      ),

      // 按钮主题
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          side: const BorderSide(color: Color(0xFFCBD5E1), width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),

      // 输入框主题
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: lightSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
      ),

      // 对话框主题
      dialogTheme: DialogTheme(
        backgroundColor: liquidGlass ? Colors.white.withOpacity(0.76) : Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: liquidGlass ? Colors.white.withOpacity(0.86) : lightBorder,
            width: liquidGlass ? 1.0 : 0.8,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: const DividerThemeData(
        color: lightBorder,
        thickness: 0.8,
        space: 1,
      ),
    );
  }

  /// 深色主题（使用默认强调色）
  static ThemeData get darkTheme => buildDarkTheme();

  /// 构建指定强调色的深色主题
  static ThemeData buildDarkTheme([Color accent = primaryLight, bool liquidGlass = false, bool hasWallpaper = false]) {
    final transparentBg = hasWallpaper;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
      primary: accent,
      secondary: secondaryColor,
      surface: darkSurface,
      surfaceVariant: darkSurfaceVariant,
      background: darkScaffoldBg,
      outlineVariant: darkBorder,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: transparentBg ? Colors.transparent : darkScaffoldBg,
      fontFamilyFallback: const [
        'Microsoft YaHei',
        'PingFang SC',
        'Segoe UI Symbol',
        'Segoe UI Emoji',
        'Noto Sans CJK SC',
      ],

      // 顶部导航栏主题
      appBarTheme: AppBarTheme(
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: true,
        backgroundColor: transparentBg ? Colors.transparent : darkScaffoldBg,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: const TextStyle(
          color: Color(0xFFF1F5F9),
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        iconTheme: const IconThemeData(color: Color(0xFFCBD5E1)),
      ),

      // 现代化卡片主题
      cardTheme: CardTheme(
        color: (liquidGlass || hasWallpaper) ? darkCardBg.withOpacity(liquidGlass ? 0.56 : 0.72) : darkCardBg,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: (liquidGlass || hasWallpaper) ? Colors.white.withOpacity(0.16) : darkBorder,
            width: 0.9,
          ),
        ),
        margin: EdgeInsets.zero,
      ),

      // 底部导航栏主题
      navigationBarTheme: NavigationBarThemeData(
        height: 64,
        backgroundColor: liquidGlass ? darkSurface.withOpacity(0.48) : darkSurface,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        indicatorColor: accent.withOpacity(liquidGlass ? 0.30 : 0.24),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
        ),
        labelTextStyle: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.selected)) {
            return const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            );
          }
          return const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: Color(0xFF94A3B8),
          );
        }),
        iconTheme: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.selected)) {
            return const IconThemeData(color: Colors.white, size: 24);
          }
          return const IconThemeData(color: Color(0xFF94A3B8), size: 24);
        }),
      ),

      // 按钮主题
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          side: const BorderSide(color: darkBorder, width: 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),

      // 输入框主题
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: darkSurfaceVariant,
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: accent, width: 1.5),
        ),
        hintStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 14),
      ),

      // 对话框主题
      dialogTheme: DialogTheme(
        backgroundColor: liquidGlass ? darkSurface.withOpacity(0.72) : darkSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(
            color: liquidGlass ? Colors.white.withOpacity(0.22) : darkBorder,
            width: liquidGlass ? 1.0 : 0.8,
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      dividerTheme: const DividerThemeData(
        color: darkBorder,
        thickness: 0.8,
        space: 1,
      ),
    );
  }
}
