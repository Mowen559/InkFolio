import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';
import 'package:deepcloud_mobile/presentation/theme/deep_ui_tokens.dart';
import 'package:deepcloud_mobile/presentation/theme/liquid_glass_style.dart';

void main() {
  group('DeepUiTokens', () {
    test('generates distinct semantic tokens for light, dark, and liquidGlass', () {
      final light = DeepUiTokens.fromAppearance(
        brightness: Brightness.light,
        accent: const Color(0xFF4F46E5),
      );
      final dark = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFF4F46E5),
      );
      final glass = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFFE11D48),
        liquidGlass: true,
        hasWallpaper: true,
      );

      expect(light.bg, isNot(equals(dark.bg)));
      expect(light.textPrimary, isNot(equals(dark.textPrimary)));
      expect(light.surface.opacity, 1.0);
      expect(glass.liquidGlass, isTrue);
      expect(glass.hasWallpaper, isTrue);
      expect(glass.glassBlurSigma, greaterThan(0));
      expect(glass.surface.opacity, lessThan(1.0));
      expect(glass.wallpaperVeilOpacity, greaterThan(0));
    });

    test('mergeTokenMap applies allowlisted overrides and clamps extremes', () {
      final base = DeepUiTokens.fromAppearance(
        brightness: Brightness.light,
        accent: const Color(0xFF4F46E5),
        liquidGlass: true,
      );

      final merged = base.mergeTokenMap({
        'brandAccent': 'emerald',
        'radiusCard': 999,
        'density': 'compact',
        'glassOpacity': 0.05,
        'elevation': 'flat',
        'bg': '#FF00AA', // 裸色值不得生效
      });

      expect(merged.accent, DeepUiTokens.brandAccentSeeds['emerald']);
      expect(merged.radiusCard, 28.0);
      expect(merged.spaceMd, closeTo(base.spaceMd * 0.85, 0.001));
      expect(merged.glassOpacity, 0.42);
      expect(merged.shadowCardBlur, 0.0);
      expect(merged.bg, base.bg);
    });

    test('lerp interpolates smoothly across brightness and radius', () {
      final a = DeepUiTokens.fromAppearance(
        brightness: Brightness.light,
        accent: const Color(0xFF4F46E5),
      );
      final b = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFFE11D48),
        liquidGlass: true,
      ).copyWith(radiusCard: 22.0);

      final mid = a.lerp(b, 0.5);
      expect(mid.radiusCard, closeTo(18.0, 0.001));
      expect(mid.glassBlurSigma, closeTo(12.0, 0.001));
    });

    testWidgets('of(context) reads ThemeExtension when registered', (tester) async {
      final custom = DeepUiTokens.fromAppearance(
        brightness: Brightness.dark,
        accent: const Color(0xFF059669),
      ).copyWith(radiusCard: 21.0);

      late DeepUiTokens resolved;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [custom]),
          home: Builder(
            builder: (context) {
              resolved = DeepUiTokens.of(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      expect(resolved.radiusCard, 21.0);
      expect(resolved.accent, const Color(0xFF059669));
    });

    testWidgets('AppTheme injects DeepUiTokens and updates LiquidGlassStyle reactively', (tester) async {
      var isDark = false;
      var liquidGlass = false;
      var hasWallpaper = false;
      late StateSetter setHostState;
      late DeepUiTokens activeTokens;
      late BoxDecoration activeDeco;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            setHostState = setState;
            final theme = isDark
                ? AppTheme.buildDarkTheme(const Color(0xFFE11D48), liquidGlass, hasWallpaper)
                : AppTheme.buildLightTheme(const Color(0xFF4F46E5), liquidGlass, hasWallpaper);
            return MaterialApp(
              theme: theme,
              home: Builder(
                builder: (ctx) {
                  activeTokens = DeepUiTokens.of(ctx);
                  activeDeco = LiquidGlassStyle.surfaceFromTokens(activeTokens);
                  return Container(decoration: activeDeco);
                },
              ),
            );
          },
        ),
      );

      expect(activeTokens.brightness, Brightness.light);
      expect(activeTokens.liquidGlass, isFalse);
      expect(activeDeco.color, isNotNull);

      setHostState(() {
        isDark = true;
        liquidGlass = true;
        hasWallpaper = true;
      });
      await tester.pumpAndSettle();

      expect(activeTokens.brightness, Brightness.dark);
      expect(activeTokens.liquidGlass, isTrue);
      expect(activeTokens.hasWallpaper, isTrue);
      expect(activeTokens.accent, const Color(0xFFE11D48));
      expect(activeDeco.gradient, isA<LinearGradient>());
    });
  });
}
