import 'dart:io';
import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';
import 'liquid_glass_style.dart';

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

        if (!hasWallpaper) {
          return DecoratedBox(
            decoration: LiquidGlassStyle.ambientBackdropDecoration(
              brightness: brightness,
              accent: theme.colorScheme.primary,
              liquidGlass: glass,
              baseColor: fallbackBgColor,
            ),
            child: child,
          );
        }

        final file = File(appearance.customBackgroundPath.trim());
        final blurWallpaper = appearance.customBackgroundBlur;

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: Image.file(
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
            ),
            if (blurWallpaper)
              Positioned.fill(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: const SizedBox.expand(),
                ),
              ),
            // 自适应柔和氛围透纱：保持顶部导航、列表卡片与底部胶囊清晰对比可读，同时让壁纸自然呼吸渗透
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [
                            const Color(0xFF0A0F1A).withOpacity(0.60),
                            const Color(0xFF0D1422).withOpacity(0.46),
                            const Color(0xFF0A0F1A).withOpacity(0.64),
                          ]
                        : [
                            Colors.white.withOpacity(0.56),
                            Colors.white.withOpacity(0.36),
                            Colors.white.withOpacity(0.54),
                          ],
                    stops: const [0.0, 0.48, 1.0],
                  ),
                ),
              ),
            ),
            child,
          ],
        );
      },
    );
  }
}
