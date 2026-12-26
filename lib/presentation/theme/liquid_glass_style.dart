import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'deep_ui_tokens.dart';

/// 统一液态玻璃（Liquid Glass）视觉体系设计令牌与表面构建器
///
/// 消费 `DeepUiTokens` 作为唯一语义事实源，保障高通透磨砂折射层次与深浅色对比度可读性。
class LiquidGlassStyle {
  LiquidGlassStyle._();

  static const double panelBlurSigma = 24.0;
  static const double barBlurSigma = 24.0;
  static const double pillBlurSigma = 28.0;

  /// 页面环境氛围光洗底渐变（直接基于上下文 `DeepUiTokens` 双极柔和渐变构建）。
  static BoxDecoration ambientBackdropFromTokens(
    DeepUiTokens tokens, {
    Color? baseColor,
  }) {
    final isDark = tokens.brightness == Brightness.dark;
    final resolvedBase = baseColor ?? tokens.bg;
    final primaryGlow = tokens.liquidGlass
        ? tokens.accent.withOpacity(isDark ? 0.20 : 0.13)
        : tokens.ambientGradientStart;
    final secondaryGlow = tokens.liquidGlass
        ? tokens.secondaryAccent.withOpacity(isDark ? 0.15 : 0.10)
        : tokens.ambientGradientEnd;
    return BoxDecoration(
      color: resolvedBase,
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color.lerp(resolvedBase, primaryGlow, isDark ? 0.90 : 0.85)!,
          resolvedBase,
          Color.lerp(resolvedBase, secondaryGlow, isDark ? 0.85 : 0.80)!,
        ],
        stops: const [0.0, 0.52, 1.0],
      ),
    );
  }

  /// 兼容旧签名的氛围光洗底入口。
  static BoxDecoration ambientBackdropDecoration({
    required Brightness brightness,
    required Color accent,
    required bool liquidGlass,
    Color? baseColor,
  }) {
    return ambientBackdropFromTokens(
      DeepUiTokens.fromAppearance(
        brightness: brightness,
        accent: accent,
        liquidGlass: liquidGlass,
      ),
      baseColor: baseColor,
    );
  }

  /// 基于 `DeepUiTokens` 构建卡片 / 面板 / 悬浮弹窗表面装饰。
  static BoxDecoration surfaceFromTokens(
    DeepUiTokens tokens, {
    BorderRadius? borderRadius,
    Color? fallbackColor,
    bool elevated = false,
    double borderWidth = 0.9,
  }) {
    final radius = borderRadius ?? BorderRadius.circular(tokens.radiusCard);
    final isDark = tokens.brightness == Brightness.dark;
    if (!tokens.liquidGlass) {
      return BoxDecoration(
        color: fallbackColor ?? (elevated ? tokens.surfaceElevated : tokens.surface),
        borderRadius: radius,
        border: Border.all(color: tokens.borderSubtle, width: 0.75),
        boxShadow: [
          BoxShadow(
            color: tokens.shadowColor,
            blurRadius: elevated ? tokens.shadowElevatedBlur : tokens.shadowCardBlur,
            offset: const Offset(0, 4),
          ),
        ],
      );
    }

    final baseAlpha = tokens.glassOpacity;
    final topColor = (elevated ? tokens.surfaceElevated : tokens.surface)
        .withOpacity((baseAlpha + (elevated ? 0.10 : 0.0)).clamp(0.42, 0.92));
    final bottomColor = tokens.surface
        .withOpacity((baseAlpha - (elevated ? 0.0 : 0.08)).clamp(0.38, 0.88));

    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [topColor, bottomColor],
      ),
      borderRadius: radius,
      border: Border.all(
        color: isDark
            ? Colors.white.withOpacity(elevated ? 0.18 : 0.12)
            : Color.lerp(Colors.white, tokens.borderSubtle, 0.35)!.withOpacity(elevated ? 0.95 : 0.88),
        width: borderWidth,
      ),
      boxShadow: [
        BoxShadow(
          color: tokens.shadowColor,
          blurRadius: elevated ? tokens.shadowElevatedBlur : tokens.shadowCardBlur,
          offset: const Offset(0, 6),
        ),
      ],
    );
  }

  /// 兼容旧签名的卡片 / 面板表面装饰入口。
  static BoxDecoration surfaceDecoration({
    required Brightness brightness,
    required Color accent,
    required BorderRadius borderRadius,
    required Color fallbackColor,
    required Color fallbackBorderColor,
    bool liquidGlass = false,
    bool elevated = false,
    double borderWidth = 0.9,
  }) {
    final tokens = DeepUiTokens.fromAppearance(
      brightness: brightness,
      accent: accent,
      liquidGlass: liquidGlass,
    );
    return surfaceFromTokens(
      tokens,
      borderRadius: borderRadius,
      fallbackColor: fallbackColor,
      elevated: elevated,
      borderWidth: borderWidth,
    );
  }

  /// 底部悬浮胶囊 / 顶栏 / 侧栏的纯净磨砂玻璃装饰。
  static BoxDecoration chromeDecoration({
    required Brightness brightness,
    required Color accent,
    BorderRadius? borderRadius,
    Border? fallbackBorder,
    required Color fallbackColor,
    required bool liquidGlass,
    double opacityScale = 1.0,
  }) {
    final tokens = DeepUiTokens.fromAppearance(
      brightness: brightness,
      accent: accent,
      liquidGlass: liquidGlass,
    );
    final isDark = brightness == Brightness.dark;
    if (!liquidGlass) {
      return BoxDecoration(
        color: fallbackColor,
        borderRadius: borderRadius,
        border: fallbackBorder ?? Border.all(color: tokens.borderSubtle, width: 0.8),
      );
    }
    final topColor = tokens.surfaceElevated
        .withOpacity((tokens.glassOpacity * 0.94 * opacityScale).clamp(0.32, 0.92));
    final bottomColor = tokens.surface
        .withOpacity((tokens.glassOpacity * 0.80 * opacityScale).clamp(0.28, 0.88));
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [topColor, bottomColor],
      ),
      borderRadius: borderRadius,
      border: fallbackBorder ??
          Border.all(
            color: isDark ? Colors.white.withOpacity(0.20) : Colors.white.withOpacity(0.90),
            width: 0.95,
          ),
      boxShadow: borderRadius != null
          ? [
              BoxShadow(
                color: tokens.shadowColor,
                blurRadius: tokens.shadowElevatedBlur,
                offset: const Offset(0, 6),
              ),
            ]
          : null,
    );
  }

  /// 将子组件包裹在圆角液态毛玻璃镜面高光容器中。
  static Widget wrapFrosted({
    required bool enabled,
    required BorderRadius borderRadius,
    required BoxDecoration decoration,
    double sigma = panelBlurSigma,
    bool reduced = false,
    EdgeInsetsGeometry? padding,
    double? width,
    double? height,
    AlignmentGeometry? alignment,
    required Widget child,
  }) {
    final container = Container(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      decoration: decoration,
      child: child,
    );
    if (!enabled) return container;
    final effectiveSigma = (reduced && sigma > 10.0) ? 10.0 : sigma;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: effectiveSigma, sigmaY: effectiveSigma),
        child: container,
      ),
    );
  }
}
