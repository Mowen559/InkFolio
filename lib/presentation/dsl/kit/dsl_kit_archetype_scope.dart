import 'package:flutter/material.dart';
import '../../../core/theme/dcskin_models.dart';
import '../../../core/theme/deep_skin_palettes.dart';
import '../../theme/app_theme.dart';
import '../../theme/deep_ui_tokens.dart';
import '../../theme/liquid_glass_style.dart';

/// 独立主题预览沙箱：强制覆写局部 [ThemeData] 与 [DeepUiTokens]，
/// 完全隔离宿主当前明暗与皮肤，让四套风格家族的材质、色阶与圆角差异一眼可见。
class DslKitArchetypeScope extends StatelessWidget {
  final String archetype;
  final Widget child;

  const DslKitArchetypeScope({
    super.key,
    required this.archetype,
    required this.child,
  });

  static const List<({String id, String label, String desc})> presets = [
    (id: 'bento', label: '灵动模块', desc: '现代极简 · 明亮阶差'),
    (id: 'glass', label: '琉璃透镜', desc: '深海磨砂 · 镜面高光'),
    (id: 'cyber', label: '零号终端', desc: '曜石线框 · 电光青'),
    (id: 'ink', label: '砚墨宣纸', desc: '暖白留白 · 朱砂印'),
  ];

  static (ThemeData theme, DeepUiTokens tokens, BoxDecoration canvas) resolveRealSkin({
    required BuildContext context,
    required String skinId,
    required Brightness brightness,
    DcSkinPackage? customPkg,
  }) {
    final hostTheme = Theme.of(context);
    final hostTokens = DeepUiTokens.of(context);
    if (skinId == 'host' && customPkg == null) {
      return (
        hostTheme,
        hostTokens,
        LiquidGlassStyle.ambientBackdropFromTokens(hostTokens),
      );
    }
    final curated = DeepSkinPalettes.findCurated(skinId);
    final toneOverride = customPkg?.palettes?.toneFor(brightness);
    final accent = customPkg?.primaryColor ??
        curated?.toneFor(brightness).primary ??
        hostTokens.accent;
    final surfaceMode = customPkg?.surfaceMode ?? curated?.recommendedSurface ?? 'glass';
    final opacity = customPkg?.surfaceOpacity ?? curated?.recommendedOpacity ?? 0.82;
    final control = customPkg?.controlStyle ?? curated?.recommendedControl ?? 'flat';
    final theme = brightness == Brightness.dark
        ? AppTheme.buildDarkTheme(accent, surfaceMode != 'solid', false, null, hostTokens.styleProfile, surfaceMode, opacity, null, control, 0.0, curated?.id ?? customPkg?.skinId ?? skinId, null, toneOverride)
        : AppTheme.buildLightTheme(accent, surfaceMode != 'solid', false, null, hostTokens.styleProfile, surfaceMode, opacity, null, control, 0.0, curated?.id ?? customPkg?.skinId ?? skinId, null, toneOverride);
    final tokens = theme.extension<DeepUiTokens>()!;
    return (theme, tokens, LiquidGlassStyle.ambientBackdropFromTokens(tokens));
  }

  static (ThemeData theme, DeepUiTokens tokens, BoxDecoration canvas) resolve(String id) {
    switch (id) {
      case 'glass':
        const accent = Color(0xFF38BDF8);
        final base = ThemeData.dark(useMaterial3: true);
        final tokens = DeepUiTokens.fromAppearance(
          brightness: Brightness.dark,
          accent: accent,
          liquidGlass: true,
          surfaceMode: 'glass',
          surfaceOpacity: 0.44,
        ).copyWith(
          bg: const Color(0xFF091120),
          surface: const Color(0xFF14223B).withOpacity(0.56),
          surfaceElevated: const Color(0xFF1C2F52).withOpacity(0.64),
          surfaceSubtle: const Color(0xFF1E3256).withOpacity(0.42),
          borderSubtle: Colors.white.withOpacity(0.22),
          accent: accent,
          accentSoft: accent.withOpacity(0.22),
          radiusSm: 8,
          radiusMd: 14,
          radiusLg: 20,
          radiusCard: 18,
          shadowCardBlur: 22,
          shadowElevatedBlur: 32,
        );
        final theme = base.copyWith(
          colorScheme: base.colorScheme.copyWith(
            primary: accent,
            secondary: const Color(0xFF22D3EE),
            tertiary: const Color(0xFFFBBF24),
            error: const Color(0xFFFB7185),
            surface: tokens.surface,
          ),
          scaffoldBackgroundColor: Colors.transparent,
          extensions: [tokens],
        );
        const canvas = BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF091120), Color(0xFF122347), Color(0xFF0E1B33)],
          ),
        );
        return (theme, tokens, canvas);

      case 'cyber':
        const accent = Color(0xFF06D6E8);
        final base = ThemeData.dark(useMaterial3: true);
        final tokens = DeepUiTokens.fromAppearance(
          brightness: Brightness.dark,
          accent: accent,
          surfaceMode: 'solid',
        ).copyWith(
          bg: const Color(0xFF060A10),
          surface: const Color(0xFF0C141F),
          surfaceElevated: const Color(0xFF101B29),
          surfaceSubtle: const Color(0xFF0A111A),
          borderSubtle: const Color(0xFF1F384D),
          borderStrong: accent,
          accent: accent,
          accentSoft: accent.withOpacity(0.18),
          textPrimary: const Color(0xFFE0F2FE),
          textSecondary: const Color(0xFF94A3B8),
          textMuted: const Color(0xFF64748B),
          radiusSm: 2,
          radiusMd: 4,
          radiusLg: 6,
          radiusCard: 4,
          shadowCardBlur: 10,
          shadowElevatedBlur: 18,
        );
        final theme = base.copyWith(
          colorScheme: base.colorScheme.copyWith(
            primary: accent,
            secondary: const Color(0xFF10B981),
            tertiary: const Color(0xFFF59E0B),
            error: const Color(0xFFF43F5E),
            surface: tokens.surface,
          ),
          scaffoldBackgroundColor: tokens.bg,
          extensions: [tokens],
        );
        final canvas = BoxDecoration(color: tokens.bg);
        return (theme, tokens, canvas);

      case 'ink':
        const accent = Color(0xFFB83B2E);
        final base = ThemeData.light(useMaterial3: true);
        final tokens = DeepUiTokens.fromAppearance(
          brightness: Brightness.light,
          accent: accent,
          surfaceMode: 'solid',
        ).copyWith(
          bg: const Color(0xFFF4EFE2),
          surface: const Color(0xFFFAF6EC),
          surfaceElevated: const Color(0xFFFDFAF2),
          surfaceSubtle: const Color(0xFFECE5D5),
          borderSubtle: const Color(0xFFD5CCB8),
          borderStrong: accent,
          accent: accent,
          accentSoft: accent.withOpacity(0.11),
          textPrimary: const Color(0xFF1F211E),
          textSecondary: const Color(0xFF4F5752),
          textMuted: const Color(0xFF757D76),
          radiusSm: 2,
          radiusMd: 3,
          radiusLg: 4,
          radiusCard: 3,
          shadowColor: const Color(0xFF3E3A30).withOpacity(0.06),
          shadowCardBlur: 6,
          shadowElevatedBlur: 10,
        );
        final theme = base.copyWith(
          colorScheme: base.colorScheme.copyWith(
            primary: accent,
            secondary: const Color(0xFF3E6268),
            tertiary: const Color(0xFF9E6B24),
            error: accent,
            surface: tokens.surface,
          ),
          scaffoldBackgroundColor: tokens.bg,
          extensions: [tokens],
        );
        final canvas = BoxDecoration(color: tokens.bg);
        return (theme, tokens, canvas);

      case 'bento':
      default:
        const accent = Color(0xFF4F46E5);
        final base = ThemeData.light(useMaterial3: true);
        final tokens = DeepUiTokens.fromAppearance(
          brightness: Brightness.light,
          accent: accent,
          surfaceMode: 'solid',
        ).copyWith(
          bg: const Color(0xFFF5F7FB),
          surface: Colors.white,
          surfaceElevated: Colors.white,
          surfaceSubtle: const Color(0xFFEEF2F8),
          borderSubtle: const Color(0xFFE2E8F0),
          accent: accent,
          accentSoft: accent.withOpacity(0.11),
          radiusSm: 8,
          radiusMd: 12,
          radiusLg: 16,
          radiusCard: 14,
        );
        final theme = base.copyWith(
          colorScheme: base.colorScheme.copyWith(
            primary: accent,
            secondary: const Color(0xFF059669),
            tertiary: const Color(0xFFD97706),
            error: const Color(0xFFE11D48),
            surface: tokens.surface,
          ),
          scaffoldBackgroundColor: tokens.bg,
          extensions: [tokens],
        );
        final canvas = BoxDecoration(color: tokens.bg);
        return (theme, tokens, canvas);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (theme, _, canvas) = resolve(archetype);
    return Theme(
      data: theme,
      child: DecoratedBox(
        decoration: canvas,
        child: child,
      ),
    );
  }
}
