import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import '../../core/device/device_style_profile.dart';
import '../../core/theme/deep_skin_palettes.dart';

/// DeepCloud 客户端统一语义设计令牌（唯一视觉事实源）。
///
/// 结合设备指纹画像（`DeviceStyleProfile`）与 4+3 本地皮肤维度输出色阶、材质、
/// 圆角、间距、字阶缩放、阴影与交互参数。
@immutable
class DeepUiTokens extends ThemeExtension<DeepUiTokens> {
  static const Map<String, Color> brandAccentSeeds = {
    'neutral': Color(0xFF475569),
    'rose': Color(0xFFE11D48),
    'crimson': Color(0xFFDC2626),
    'indigo': Color(0xFF4F46E5),
    'ocean': Color(0xFF0284C7),
    'emerald': Color(0xFF059669),
    'amber': Color(0xFFD97706),
    'violet': Color(0xFF7C3AED),
  };

  final Brightness brightness;
  final DeviceStyleProfile styleProfile;
  final String skinId;
  final String effectType;
  final String surfaceMode;
  final String controlStyle;
  final double textScale;
  final double wallpaperDim;
  final bool pureTextGuard;
  final bool enableHoverFeedback;
  final bool disableHeavyEffects;

  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSubtle;
  final Color borderSubtle;
  final Color borderStrong;
  final Color specularHighlight;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color accent;
  final Color secondaryAccent;
  final Color ambientGradientStart;
  final Color ambientGradientEnd;
  final Color accentSoft;

  final bool liquidGlass;
  final bool hasWallpaper;
  final double glassOpacity;
  final double glassBlurSigma;
  final double wallpaperVeilOpacity;

  final double radiusSm;
  final double radiusMd;
  final double radiusLg;
  final double radiusCard;

  final double spaceXs;
  final double spaceSm;
  final double spaceMd;
  final double spaceLg;
  final double spaceXl;

  final Color shadowColor;
  final double shadowCardBlur;
  final double shadowElevatedBlur;

  const DeepUiTokens({
    required this.brightness,
    required this.styleProfile,
    this.skinId = 'tokyonight',
    this.effectType = 'none',
    required this.surfaceMode,
    required this.controlStyle,
    required this.textScale,
    required this.wallpaperDim,
    required this.pureTextGuard,
    required this.enableHoverFeedback,
    required this.disableHeavyEffects,
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSubtle,
    required this.borderSubtle,
    required this.borderStrong,
    required this.specularHighlight,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.secondaryAccent,
    required this.ambientGradientStart,
    required this.ambientGradientEnd,
    required this.accentSoft,
    required this.liquidGlass,
    required this.hasWallpaper,
    required this.glassOpacity,
    required this.glassBlurSigma,
    required this.wallpaperVeilOpacity,
    required this.radiusSm,
    required this.radiusMd,
    required this.radiusLg,
    required this.radiusCard,
    required this.spaceXs,
    required this.spaceSm,
    required this.spaceMd,
    required this.spaceLg,
    required this.spaceXl,
    required this.shadowColor,
    required this.shadowCardBlur,
    required this.shadowElevatedBlur,
  });

  /// 从外观配置与设备指纹画像生成基线语义令牌。
  factory DeepUiTokens.fromAppearance({
    required Brightness brightness,
    required Color accent,
    bool liquidGlass = false,
    bool hasWallpaper = false,
    DeviceStyleProfile styleProfile = DeviceStyleProfile.mobilePhone,
    String? surfaceMode,
    double? surfaceOpacity,
    String? density,
    String? controlStyle,
    double wallpaperDim = 0.0,
    String? skinId,
    String? effectType,
    DeepSkinToneSet? customToneOverride,
  }) {
    final isDark = brightness == Brightness.dark;
    final resolvedSkinId = (skinId == null || skinId.isEmpty) ? 'tokyonight' : skinId;
    final tone = customToneOverride ??
        DeepSkinPalettes.resolve(
          skinId: resolvedSkinId,
          brightness: brightness,
          accent: accent,
        );
    final resolvedAccent = (customToneOverride != null || DeepSkinPalettes.findCurated(resolvedSkinId) != null)
        ? tone.primary
        : accent;
    final resolvedSurfaceMode = surfaceMode ?? (liquidGlass ? 'glass' : 'solid');
    final isGlass = resolvedSurfaceMode == 'glass' || liquidGlass;
    final isTransparent = resolvedSurfaceMode == 'transparent';
    final defaultAlpha = isTransparent ? 0.28 : (isDark ? 0.58 : 0.68);
    final resolvedOpacity = (surfaceOpacity ?? defaultAlpha).clamp(0.20, 1.0);
    final pureTextGuard = resolvedOpacity <= 0.20 && (isGlass || isTransparent || hasWallpaper);

    final densityKey = (density == null || density == 'auto') ? styleProfile.defaultDensity : density;
    final densityScale = _parseDensityScale(densityKey);
    final isTv = styleProfile == DeviceStyleProfile.tv;
    final isMac = styleProfile == DeviceStyleProfile.macosDesktop;
    final resolvedControlStyle = (controlStyle == null || controlStyle.isEmpty)
        ? styleProfile.defaultControlStyle
        : controlStyle;

    final effectiveGlassAlpha = isGlass
        ? resolvedOpacity
        : (isTransparent ? resolvedOpacity.clamp(0.20, 0.45) : (hasWallpaper ? (isDark ? 0.72 : 0.80) : 1.0));

    final baseSurface = tone.surface;
    final baseElevated = tone.surfaceElevated;
    final baseSubtle = tone.surfaceSubtle;
    final radiusDelta = isTv ? 2.0 : 0.0;
    final resolvedFx = effectType ?? (DeepSkinPalettes.findCurated(resolvedSkinId)?.fxType ?? 'none');

    return DeepUiTokens(
      brightness: brightness,
      styleProfile: styleProfile,
      skinId: resolvedSkinId,
      effectType: resolvedFx,
      surfaceMode: resolvedSurfaceMode,
      controlStyle: resolvedControlStyle,
      textScale: isTv ? 1.12 : 1.0,
      wallpaperDim: wallpaperDim.clamp(0.0, 0.75),
      pureTextGuard: pureTextGuard,
      enableHoverFeedback: styleProfile.isDesktop,
      disableHeavyEffects: isTv || styleProfile == DeviceStyleProfile.mobilePhone,
      bg: isTv && isDark ? Color.lerp(tone.bg, Colors.black, 0.28)! : tone.bg,
      surface: effectiveGlassAlpha < 1.0 ? baseSurface.withOpacity(effectiveGlassAlpha) : baseSurface,
      surfaceElevated: isGlass
          ? baseElevated.withOpacity((effectiveGlassAlpha + 0.14).clamp(0.45, 0.94))
          : (hasWallpaper ? baseElevated.withOpacity(0.88) : baseElevated),
      surfaceSubtle: hasWallpaper || isGlass || isTransparent
          ? baseSubtle.withOpacity(isDark ? 0.68 : 0.82)
          : baseSubtle,
      borderSubtle: isGlass || hasWallpaper
          ? (isDark ? Colors.white.withOpacity(0.14) : tone.borderSubtle.withOpacity(0.90))
          : tone.borderSubtle,
      borderStrong: resolvedAccent.withOpacity(isDark ? 0.82 : 0.64),
      specularHighlight: Colors.white.withOpacity(isDark ? 0.14 : 0.82),
      textPrimary: tone.textPrimary,
      textSecondary: tone.textSecondary,
      textMuted: tone.textMuted,
      accent: resolvedAccent,
      secondaryAccent: tone.secondary,
      ambientGradientStart: resolvedAccent.withOpacity(isDark ? 0.18 : 0.11),
      ambientGradientEnd: tone.secondary.withOpacity(isDark ? 0.13 : 0.09),
      accentSoft: resolvedAccent.withOpacity(isDark ? 0.20 : 0.11),
      liquidGlass: isGlass,
      hasWallpaper: hasWallpaper,
      glassOpacity: resolvedOpacity,
      glassBlurSigma: isGlass ? (isTv ? 12.0 : (isMac ? 28.0 : 24.0)) : 0.0,
      wallpaperVeilOpacity: hasWallpaper ? (wallpaperDim > 0 ? wallpaperDim : (isDark ? 0.48 : 0.36)) : 0.0,
      radiusSm: 6.0,
      radiusMd: 12.0 + radiusDelta,
      radiusLg: 20.0 + radiusDelta,
      radiusCard: 14.0 + radiusDelta,
      spaceXs: 4.0 * densityScale,
      spaceSm: 8.0 * densityScale,
      spaceMd: 12.0 * densityScale,
      spaceLg: 16.0 * densityScale,
      spaceXl: 24.0 * densityScale,
      shadowColor: Colors.black.withOpacity(isDark ? 0.42 : 0.06),
      shadowCardBlur: isDark ? 18.0 : 12.0,
      shadowElevatedBlur: isDark ? 28.0 : 20.0,
    );
  }

  /// 安全读取当前上下文令牌，未注入时自动依据 `ThemeData` 推导兜底。
  static DeepUiTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<DeepUiTokens>() ??
        DeepUiTokens.fromAppearance(
          brightness: theme.brightness,
          accent: theme.colorScheme.primary,
        );
  }

  /// 应用 L1 白名单皮肤令牌覆写（禁止裸色值破坏对比度）。
  DeepUiTokens mergeTokenMap(Map<String, dynamic>? raw) {
    if (raw == null || raw.isEmpty) return this;
    var next = this;

    final brandKey = '${raw['brandAccent'] ?? ''}'.trim();
    final seed = brandAccentSeeds[brandKey];
    if (seed != null) {
      next = DeepUiTokens.fromAppearance(
        brightness: brightness,
        accent: seed,
        liquidGlass: liquidGlass,
        hasWallpaper: hasWallpaper,
        styleProfile: styleProfile,
        surfaceMode: surfaceMode,
        surfaceOpacity: glassOpacity,
        controlStyle: controlStyle,
        wallpaperDim: wallpaperDim,
        skinId: skinId,
        effectType: effectType,
      );
    }

    final radius = _parseRadiusToken(raw['radiusCard'] ?? raw['radius']);
    final densityScale = raw['density'] != null ? _parseDensityScale(raw['density']) : 1.0;
    final glassRaw = double.tryParse('${raw['glassOpacity'] ?? ''}');
    final clampedGlass = glassRaw != null ? glassRaw.clamp(0.42, 0.92) : next.glassOpacity;
    final elevationScale = _parseElevationScale(raw['elevation']);

    return next.copyWith(
      bg: bg,
      radiusCard: radius ?? next.radiusCard,
      radiusMd: radius != null ? (radius * 0.85).clamp(4.0, 22.0) : next.radiusMd,
      spaceXs: next.spaceXs * densityScale,
      spaceSm: next.spaceSm * densityScale,
      spaceMd: next.spaceMd * densityScale,
      spaceLg: next.spaceLg * densityScale,
      spaceXl: next.spaceXl * densityScale,
      glassOpacity: clampedGlass,
      shadowCardBlur: next.shadowCardBlur * elevationScale,
      shadowElevatedBlur: next.shadowElevatedBlur * elevationScale,
    );
  }

  static double? _parseRadiusToken(dynamic raw) {
    if (raw == null) return null;
    if (raw is num) return raw.toDouble().clamp(0.0, 28.0);
    switch ('$raw'.trim()) {
      case 'none':
        return 0.0;
      case 'sm':
        return 8.0;
      case 'md':
        return 12.0;
      case 'lg':
        return 18.0;
      case 'xl':
        return 24.0;
      default:
        return double.tryParse('$raw')?.clamp(0.0, 28.0);
    }
  }

  static double _parseDensityScale(dynamic raw) {
    switch ('${raw ?? ''}'.trim()) {
      case 'compact':
        return 0.85;
      case 'comfortable':
        return 1.18;
      default:
        return 1.0;
    }
  }

  static double _parseElevationScale(dynamic raw) {
    switch ('${raw ?? ''}'.trim()) {
      case 'flat':
        return 0.0;
      case 'elevated':
        return 1.35;
      default:
        return 1.0;
    }
  }

  @override
  DeepUiTokens copyWith({
    Brightness? brightness,
    DeviceStyleProfile? styleProfile,
    String? skinId,
    String? effectType,
    String? surfaceMode,
    String? controlStyle,
    double? textScale,
    double? wallpaperDim,
    bool? pureTextGuard,
    bool? enableHoverFeedback,
    bool? disableHeavyEffects,
    Color? bg,
    Color? surface,
    Color? surfaceElevated,
    Color? surfaceSubtle,
    Color? borderSubtle,
    Color? borderStrong,
    Color? specularHighlight,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? secondaryAccent,
    Color? ambientGradientStart,
    Color? ambientGradientEnd,
    Color? accentSoft,
    bool? liquidGlass,
    bool? hasWallpaper,
    double? glassOpacity,
    double? glassBlurSigma,
    double? wallpaperVeilOpacity,
    double? radiusSm,
    double? radiusMd,
    double? radiusLg,
    double? radiusCard,
    double? spaceXs,
    double? spaceSm,
    double? spaceMd,
    double? spaceLg,
    double? spaceXl,
    Color? shadowColor,
    double? shadowCardBlur,
    double? shadowElevatedBlur,
  }) {
    return DeepUiTokens(
      brightness: brightness ?? this.brightness,
      styleProfile: styleProfile ?? this.styleProfile,
      skinId: skinId ?? this.skinId,
      effectType: effectType ?? this.effectType,
      surfaceMode: surfaceMode ?? this.surfaceMode,
      controlStyle: controlStyle ?? this.controlStyle,
      textScale: textScale ?? this.textScale,
      wallpaperDim: wallpaperDim ?? this.wallpaperDim,
      pureTextGuard: pureTextGuard ?? this.pureTextGuard,
      enableHoverFeedback: enableHoverFeedback ?? this.enableHoverFeedback,
      disableHeavyEffects: disableHeavyEffects ?? this.disableHeavyEffects,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderStrong: borderStrong ?? this.borderStrong,
      specularHighlight: specularHighlight ?? this.specularHighlight,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      secondaryAccent: secondaryAccent ?? this.secondaryAccent,
      ambientGradientStart: ambientGradientStart ?? this.ambientGradientStart,
      ambientGradientEnd: ambientGradientEnd ?? this.ambientGradientEnd,
      accentSoft: accentSoft ?? this.accentSoft,
      liquidGlass: liquidGlass ?? this.liquidGlass,
      hasWallpaper: hasWallpaper ?? this.hasWallpaper,
      glassOpacity: glassOpacity ?? this.glassOpacity,
      glassBlurSigma: glassBlurSigma ?? this.glassBlurSigma,
      wallpaperVeilOpacity: wallpaperVeilOpacity ?? this.wallpaperVeilOpacity,
      radiusSm: radiusSm ?? this.radiusSm,
      radiusMd: radiusMd ?? this.radiusMd,
      radiusLg: radiusLg ?? this.radiusLg,
      radiusCard: radiusCard ?? this.radiusCard,
      spaceXs: spaceXs ?? this.spaceXs,
      spaceSm: spaceSm ?? this.spaceSm,
      spaceMd: spaceMd ?? this.spaceMd,
      spaceLg: spaceLg ?? this.spaceLg,
      spaceXl: spaceXl ?? this.spaceXl,
      shadowColor: shadowColor ?? this.shadowColor,
      shadowCardBlur: shadowCardBlur ?? this.shadowCardBlur,
      shadowElevatedBlur: shadowElevatedBlur ?? this.shadowElevatedBlur,
    );
  }

  @override
  DeepUiTokens lerp(ThemeExtension<DeepUiTokens>? other, double t) {
    if (other is! DeepUiTokens) return this;
    return DeepUiTokens(
      brightness: t < 0.5 ? brightness : other.brightness,
      styleProfile: t < 0.5 ? styleProfile : other.styleProfile,
      skinId: t < 0.5 ? skinId : other.skinId,
      effectType: t < 0.5 ? effectType : other.effectType,
      surfaceMode: t < 0.5 ? surfaceMode : other.surfaceMode,
      controlStyle: t < 0.5 ? controlStyle : other.controlStyle,
      textScale: lerpDouble(textScale, other.textScale, t)!,
      wallpaperDim: lerpDouble(wallpaperDim, other.wallpaperDim, t)!,
      pureTextGuard: t < 0.5 ? pureTextGuard : other.pureTextGuard,
      enableHoverFeedback: t < 0.5 ? enableHoverFeedback : other.enableHoverFeedback,
      disableHeavyEffects: t < 0.5 ? disableHeavyEffects : other.disableHeavyEffects,
      bg: Color.lerp(bg, other.bg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      specularHighlight: Color.lerp(specularHighlight, other.specularHighlight, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      secondaryAccent: Color.lerp(secondaryAccent, other.secondaryAccent, t)!,
      ambientGradientStart: Color.lerp(ambientGradientStart, other.ambientGradientStart, t)!,
      ambientGradientEnd: Color.lerp(ambientGradientEnd, other.ambientGradientEnd, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      liquidGlass: t < 0.5 ? liquidGlass : other.liquidGlass,
      hasWallpaper: t < 0.5 ? hasWallpaper : other.hasWallpaper,
      glassOpacity: lerpDouble(glassOpacity, other.glassOpacity, t)!,
      glassBlurSigma: lerpDouble(glassBlurSigma, other.glassBlurSigma, t)!,
      wallpaperVeilOpacity: lerpDouble(wallpaperVeilOpacity, other.wallpaperVeilOpacity, t)!,
      radiusSm: lerpDouble(radiusSm, other.radiusSm, t)!,
      radiusMd: lerpDouble(radiusMd, other.radiusMd, t)!,
      radiusLg: lerpDouble(radiusLg, other.radiusLg, t)!,
      radiusCard: lerpDouble(radiusCard, other.radiusCard, t)!,
      spaceXs: lerpDouble(spaceXs, other.spaceXs, t)!,
      spaceSm: lerpDouble(spaceSm, other.spaceSm, t)!,
      spaceMd: lerpDouble(spaceMd, other.spaceMd, t)!,
      spaceLg: lerpDouble(spaceLg, other.spaceLg, t)!,
      spaceXl: lerpDouble(spaceXl, other.spaceXl, t)!,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t)!,
      shadowCardBlur: lerpDouble(shadowCardBlur, other.shadowCardBlur, t)!,
      shadowElevatedBlur: lerpDouble(shadowElevatedBlur, other.shadowElevatedBlur, t)!,
    );
  }
}
