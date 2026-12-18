import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';

/// 统一液态玻璃（Liquid Glass）视觉体系设计令牌与表面构建器
///
/// 兼顾 Apple iOS 26 / macOS Tahoe 风格的高通透磨砂折射层次、镜面高光渐变描边与深浅色对比度可读性。
class LiquidGlassStyle {
  LiquidGlassStyle._();

  static const double panelBlurSigma = 24.0;
  static const double barBlurSigma = 24.0;
  static const double pillBlurSigma = 28.0;

  /// 页面环境氛围光洗底渐变（克制干净的极浅底色与顶部微光，避免浑浊脏色）
  static BoxDecoration ambientBackdropDecoration({
    required Brightness brightness,
    required Color accent,
    required bool liquidGlass,
    Color? baseColor,
  }) {
    final isDark = brightness == Brightness.dark;
    final resolvedBase = baseColor ?? (isDark ? const Color(0xFF0B0F19) : const Color(0xFFF4F6FA));
    if (!liquidGlass) {
      return BoxDecoration(
        color: baseColor,
        gradient: RadialGradient(
          center: const Alignment(-0.82, -0.88),
          radius: 1.45,
          colors: [
            accent.withOpacity(isDark ? 0.12 : 0.08),
            Colors.transparent,
          ],
          stops: const [0.0, 0.72],
        ),
      );
    }
    return BoxDecoration(
      color: resolvedBase,
      gradient: RadialGradient(
        center: const Alignment(-0.78, -0.92),
        radius: 1.55,
        colors: [
          accent.withOpacity(isDark ? 0.18 : 0.12),
          Color.lerp(resolvedBase, accent, isDark ? 0.05 : 0.025)!,
          resolvedBase,
        ],
        stops: const [0.0, 0.45, 1.0],
      ),
    );
  }

  /// 卡片 / 面板 / 悬浮弹窗的纯净 iOS 风格液态玻璃装饰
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
    final isDark = brightness == Brightness.dark;
    if (!liquidGlass) {
      return BoxDecoration(
        color: fallbackColor,
        borderRadius: borderRadius,
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.10) : Colors.black.withOpacity(0.05),
          width: 0.75,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDark ? 0.24 : 0.045),
            blurRadius: elevated ? 18 : 12,
            offset: const Offset(0, 4),
          ),
        ],
      );
    }

    // 洁净乳白 / 深石板磨砂面：取消浑浊彩色渐变，靠高光细边与轻柔漫射阴影凸显精致感
    final topTint = isDark
        ? const Color(0xFF1A2233).withOpacity(elevated ? 0.66 : 0.56)
        : Colors.white.withOpacity(elevated ? 0.76 : 0.66);
    final bottomTint = isDark
        ? const Color(0xFF121826).withOpacity(elevated ? 0.58 : 0.46)
        : Colors.white.withOpacity(elevated ? 0.64 : 0.54);

    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [topTint, bottomTint],
      ),
      borderRadius: borderRadius,
      border: Border.all(
        color: isDark
            ? Colors.white.withOpacity(elevated ? 0.18 : 0.14)
            : Colors.white.withOpacity(elevated ? 0.92 : 0.86),
        width: borderWidth,
      ),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withOpacity(isDark ? 0.30 : 0.055),
          blurRadius: elevated ? 24 : 18,
          offset: const Offset(0, 6),
        ),
      ],
    );
  }

  /// 底部悬浮胶囊 / 顶栏 / 侧栏的纯净磨砂玻璃装饰
  static BoxDecoration chromeDecoration({
    required Brightness brightness,
    required Color accent,
    BorderRadius? borderRadius,
    Border? fallbackBorder,
    required Color fallbackColor,
    required bool liquidGlass,
    double opacityScale = 1.0,
  }) {
    final isDark = brightness == Brightness.dark;
    if (!liquidGlass) {
      return BoxDecoration(
        color: fallbackColor,
        borderRadius: borderRadius,
        border: fallbackBorder,
      );
    }
    final topColor = (isDark ? const Color(0xFF1E2638) : Colors.white)
        .withOpacity((isDark ? 0.54 : 0.60) * opacityScale);
    final bottomColor = (isDark ? const Color(0xFF141B29) : Colors.white)
        .withOpacity((isDark ? 0.46 : 0.48) * opacityScale);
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
                color: Colors.black.withOpacity(isDark ? 0.36 : 0.08),
                blurRadius: 24,
                offset: const Offset(0, 6),
              ),
            ]
          : null,
    );
  }

  /// 将子组件包裹在圆角液态毛玻璃镜面高光容器中
  static Widget wrapFrosted({
    required bool enabled,
    required BorderRadius borderRadius,
    required BoxDecoration decoration,
    double sigma = panelBlurSigma,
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
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: container,
      ),
    );
  }
}
