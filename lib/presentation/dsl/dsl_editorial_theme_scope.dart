import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';
import '../theme/app_wallpaper_backdrop.dart';
import '../theme/liquid_glass_style.dart';

/// 自由/编辑风主题域（完全接入墨海全局主题、强调色与液态玻璃能力，不再孤立硬编码底色）
class DslEditorialThemeScope extends StatelessWidget {
  final String surfaceMode;
  final bool enabled;
  final Widget child;

  const DslEditorialThemeScope({
    super.key,
    required this.surfaceMode,
    required this.enabled,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final appearance = AppearanceConfigService.instance;
    return AnimatedBuilder(
      animation: appearance,
      builder: (context, _) {
        final parent = Theme.of(context);
        final wantsDark = switch (surfaceMode) {
          'dark' => true,
          'light' => false,
          _ => parent.brightness == Brightness.dark,
        };
        final glass = appearance.liquidGlassEnabled;
        final accent = parent.colorScheme.primary;
        final needsPolarityOverride = (wantsDark ? Brightness.dark : Brightness.light) != parent.brightness;
        final base = needsPolarityOverride
            ? (wantsDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true))
            : parent;

        final hasWallpaper = appearance.hasCustomBackground;
        final bg = needsPolarityOverride
            ? (wantsDark ? const Color(0xFF0B0F19) : const Color(0xFFF4F6FA))
            : parent.scaffoldBackgroundColor;
        final card = (glass || hasWallpaper)
            ? (wantsDark ? const Color(0xFF1A2233).withOpacity(glass ? 0.56 : 0.72) : Colors.white.withOpacity(glass ? 0.64 : 0.80))
            : (needsPolarityOverride ? (wantsDark ? const Color(0xFF151D2F) : Colors.white) : parent.cardColor);
        final divider = (glass || hasWallpaper)
            ? (wantsDark ? Colors.white.withOpacity(0.16) : Colors.black.withOpacity(0.06))
            : (wantsDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06));
        final scheme = base.colorScheme.copyWith(
          primary: accent,
          surface: bg,
          surfaceContainerHighest: wantsDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        );
        final themed = base.copyWith(
          scaffoldBackgroundColor: (glass || hasWallpaper) ? Colors.transparent : bg,
          cardColor: card,
          dividerColor: divider,
          colorScheme: scheme,
        );

        final ambient = AppWallpaperBackdrop(
          brightnessOverride: wantsDark ? Brightness.dark : Brightness.light,
          fallbackBgColor: glass ? null : bg,
          child: child,
        );

        return Theme(
          data: themed,
          child: (glass || hasWallpaper) ? ambient : ColoredBox(color: bg, child: ambient),
        );
      },
    );
  }
}

/// 统一液态透明玻璃表面容器（自动跟随全局 `liquidGlassEnabled` 开关，未开启时降级为精致卡片）
class DslGlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double? height;
  final double? width;
  final AlignmentGeometry? alignment;
  final Color? tintColor;
  final Color? borderColor;
  final double borderWidth;
  final double blurSigma;
  final bool forceGlass;
  final List<BoxShadow>? boxShadow;

  const DslGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(16)),
    this.padding,
    this.height,
    this.width,
    this.alignment,
    this.tintColor,
    this.borderColor,
    this.borderWidth = 1.0,
    this.blurSigma = LiquidGlassStyle.panelBlurSigma,
    this.forceGlass = false,
    this.boxShadow,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final glass = forceGlass || AppearanceConfigService.instance.liquidGlassEnabled;
    final decoration = tintColor == null && borderColor == null
        ? LiquidGlassStyle.surfaceDecoration(
            brightness: theme.brightness,
            accent: accent,
            borderRadius: borderRadius,
            fallbackColor: theme.cardColor,
            fallbackBorderColor: theme.dividerColor,
            liquidGlass: glass,
            borderWidth: glass ? borderWidth : 0.8,
          )
        : BoxDecoration(
            color: tintColor ??
                (glass
                    ? (isDark ? const Color(0xFF1A2236).withOpacity(0.42) : Colors.white.withOpacity(0.46))
                    : theme.cardColor),
            borderRadius: borderRadius,
            border: Border.all(
              color: borderColor ??
                  (glass
                      ? (isDark ? Colors.white.withOpacity(0.22) : Colors.white.withOpacity(0.84))
                      : theme.dividerColor),
              width: borderWidth,
            ),
            gradient: glass
                ? LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      (tintColor ?? (isDark ? const Color(0xFF1D2842) : Colors.white))
                          .withOpacity(isDark ? 0.50 : 0.56),
                      (tintColor ?? (isDark ? const Color(0xFF101729) : Colors.white))
                          .withOpacity(isDark ? 0.34 : 0.32),
                    ],
                  )
                : null,
            boxShadow: boxShadow ??
                [
                  BoxShadow(
                    color: Colors.black.withOpacity(isDark ? 0.30 : (glass ? 0.08 : 0.04)),
                    blurRadius: glass ? 22 : 12,
                    offset: const Offset(0, 6),
                  ),
                ],
          );

    final box = Container(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      decoration: boxShadow != null && tintColor == null && borderColor == null
          ? decoration.copyWith(boxShadow: boxShadow)
          : decoration,
      child: child,
    );

    if (!glass) {
      return ClipRRect(borderRadius: borderRadius, child: box);
    }
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: box,
      ),
    );
  }
}
