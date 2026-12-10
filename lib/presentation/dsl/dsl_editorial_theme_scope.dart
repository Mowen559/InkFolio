import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';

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

        final bg = needsPolarityOverride
            ? (wantsDark ? const Color(0xFF0B0F19) : const Color(0xFFF8FAFC))
            : parent.scaffoldBackgroundColor;
        final card = glass
            ? (wantsDark ? const Color(0xFF151D2F).withOpacity(0.56) : Colors.white.withOpacity(0.68))
            : (needsPolarityOverride ? (wantsDark ? const Color(0xFF151D2F) : Colors.white) : parent.cardColor);
        final divider = glass
            ? (wantsDark ? Colors.white.withOpacity(0.14) : Colors.white.withOpacity(0.72))
            : (wantsDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.07));
        final scheme = base.colorScheme.copyWith(
          primary: accent,
          surface: bg,
          surfaceContainerHighest: wantsDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        );
        final themed = base.copyWith(
          scaffoldBackgroundColor: glass ? Colors.transparent : bg,
          cardColor: card,
          dividerColor: divider,
          colorScheme: scheme,
        );

        final ambient = DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.85, -0.9),
              radius: 1.35,
              colors: [
                accent.withOpacity(wantsDark ? (glass ? 0.14 : 0.08) : (glass ? 0.10 : 0.05)),
                glass ? Colors.transparent : bg,
              ],
            ),
          ),
          child: child,
        );

        return Theme(
          data: themed,
          child: glass ? ambient : ColoredBox(color: bg, child: ambient),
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
    this.borderWidth = 0.9,
    this.blurSigma = 18,
    this.forceGlass = false,
    this.boxShadow,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glass = forceGlass || AppearanceConfigService.instance.liquidGlassEnabled;
    final fill = tintColor ??
        (glass
            ? (isDark ? const Color(0xFF1A2236).withOpacity(0.54) : Colors.white.withOpacity(0.64))
            : theme.cardColor);
    final edge = borderColor ??
        (glass
            ? (isDark ? Colors.white.withOpacity(0.16) : Colors.white.withOpacity(0.78))
            : theme.dividerColor);

    final box = Container(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: borderRadius,
        border: Border.all(color: edge, width: borderWidth),
        gradient: glass
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  (isDark ? Colors.white : Colors.white).withOpacity(isDark ? 0.08 : 0.42),
                  fill.withOpacity(0.25),
                ],
              )
            : null,
        boxShadow: boxShadow ??
            [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.24 : (glass ? 0.06 : 0.04)),
                blurRadius: glass ? 20 : 12,
                offset: const Offset(0, 4),
              ),
            ],
      ),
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
