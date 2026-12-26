import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';
import 'deep_ui_tokens.dart';
import 'liquid_glass_style.dart';
import 'seasonal_fx_overlay.dart';

/// 全局与自由壳共享的自定义壁纸 + 自适应读写保护氛围透纱衬底
class AppWallpaperBackdrop extends StatelessWidget {
  final Widget child;
  final Brightness? brightnessOverride;
  final Color? fallbackBgColor;

  const AppWallpaperBackdrop({
    super.key,
    required this.child,
    this.brightnessOverride,
    this.fallbackBgColor,
  });

  static Widget wrapIfActive({required bool active, required Widget child}) =>
      active ? AppWallpaperBackdrop(child: child) : child;

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceConfigService.instance;
    return AnimatedBuilder(
      animation: appearance,
      builder: (context, _) {
        final theme = Theme.of(context);
        final brightness = brightnessOverride ?? theme.brightness;
        final isDark = brightness == Brightness.dark;
        final glass = appearance.liquidGlassEnabled;
        final hasWallpaper = appearance.hasCustomBackground;
        final tokens = DeepUiTokens.of(context);
        final activeFx = appearance.effectiveEffectType;
        final fxConfig = activeFx == 'none' ? null : appearance.activeFxConfig;
        final showMountainSilhouette = !hasWallpaper && appearance.skinId == 'ink-wash';

        if (!hasWallpaper) {
          return DecoratedBox(
            decoration: LiquidGlassStyle.ambientBackdropFromTokens(
              tokens,
              baseColor: fallbackBgColor,
            ),
            child: (activeFx == 'none' && fxConfig == null && !showMountainSilhouette)
                ? child
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      if (showMountainSilhouette)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _InkMountainPainter(
                                color: tokens.accent.withOpacity(isDark ? 0.11 : 0.08),
                                secondary: tokens.secondaryAccent.withOpacity(isDark ? 0.08 : 0.06),
                              ),
                            ),
                          ),
                        ),
                      child,
                      if (activeFx != 'none' || fxConfig != null)
                        Positioned.fill(
                          child: SeasonalFxOverlay(
                            effectType: activeFx,
                            fxConfig: fxConfig,
                          ),
                        ),
                    ],
                  ),
          );
        }

        final file = File(appearance.customBackgroundPath.trim());
        final blurWallpaper = appearance.customBackgroundBlur;

        final blurSigma = tokens.disableHeavyEffects ? 6.0 : 12.0;

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: RepaintBoundary(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.file(
                      file,
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => DecoratedBox(
                        decoration: LiquidGlassStyle.ambientBackdropDecoration(
                          brightness: brightness,
                          accent: theme.colorScheme.primary,
                          liquidGlass: glass,
                          baseColor: fallbackBgColor,
                        ),
                      ),
                    ),
                    if (blurWallpaper)
                      BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                        child: const SizedBox.expand(),
                      ),
                  ],
                ),
              ),
            ),
            // 自适应柔和氛围透纱：按本地壁纸暗度调节，保持文字清晰可读
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [
                            const Color(0xFF0A0F1A).withOpacity((0.36 + appearance.wallpaperDim * 0.65).clamp(0.18, 0.90)),
                            const Color(0xFF0D1422).withOpacity((0.24 + appearance.wallpaperDim * 0.62).clamp(0.12, 0.86)),
                            const Color(0xFF0A0F1A).withOpacity((0.40 + appearance.wallpaperDim * 0.65).clamp(0.20, 0.92)),
                          ]
                        : [
                            Colors.white.withOpacity((0.38 + appearance.wallpaperDim * 0.50).clamp(0.20, 0.88)),
                            Colors.white.withOpacity((0.22 + appearance.wallpaperDim * 0.45).clamp(0.12, 0.80)),
                            Colors.white.withOpacity((0.36 + appearance.wallpaperDim * 0.50).clamp(0.20, 0.88)),
                          ],
                    stops: const [0.0, 0.48, 1.0],
                  ),
                ),
              ),
            ),
            child,
            if (activeFx != 'none' || fxConfig != null)
              Positioned.fill(
                child: SeasonalFxOverlay(
                  effectType: activeFx,
                  fxConfig: fxConfig,
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 古风水墨远山留白剪影（仅在 `ink-wash` 无壁纸态轻绘，零性能压力）。
class _InkMountainPainter extends CustomPainter {
  final Color color;
  final Color secondary;

  const _InkMountainPainter({required this.color, required this.secondary});

  @override
  void paint(Canvas canvas, Size size) {
    final h = size.height;
    final w = size.width;
    final far = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * 0.80)
      ..quadraticBezierTo(w * 0.22, h * 0.68, w * 0.44, h * 0.78)
      ..quadraticBezierTo(w * 0.72, h * 0.88, w, h * 0.72)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(far, Paint()..color = secondary);

    final near = Path()
      ..moveTo(0, h)
      ..lineTo(0, h * 0.88)
      ..quadraticBezierTo(w * 0.30, h * 0.78, w * 0.56, h * 0.86)
      ..quadraticBezierTo(w * 0.80, h * 0.92, w, h * 0.82)
      ..lineTo(w, h)
      ..close();
    canvas.drawPath(near, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _InkMountainPainter old) =>
      old.color != color || old.secondary != secondary;
}
