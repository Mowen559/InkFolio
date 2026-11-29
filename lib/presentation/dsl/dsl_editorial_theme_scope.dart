import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';

/// 自由/编辑风主题域（跟随墨海原生四维外观配置与 `surfaceMode`）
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
          _ => switch (appearance.themeModePref) {
              AppThemeModePref.dark => true,
              AppThemeModePref.light => false,
              AppThemeModePref.auto => parent.brightness == Brightness.dark,
            },
        };
        final bg = wantsDark ? const Color(0xFF141519) : const Color(0xFFF5F4F0);
        final card = wantsDark ? const Color(0xFF1D1F26) : Colors.white;
        final fg = wantsDark ? const Color(0xFFF4F4F5) : const Color(0xFF18181B);
        final hint = wantsDark ? const Color(0xFF9CA3AF) : const Color(0xFF71717A);
        final base = wantsDark ? ThemeData.dark(useMaterial3: true) : ThemeData.light(useMaterial3: true);
        final scheme = (wantsDark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
          primary: appearance.accentColor,
          surface: bg,
          onSurface: fg,
          surfaceContainerHighest: wantsDark ? const Color(0xFF262933) : const Color(0xFFECEAE4),
        );
        final themed = base.copyWith(
          scaffoldBackgroundColor: bg,
          cardColor: card,
          dividerColor: wantsDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
          hintColor: hint,
          colorScheme: scheme,
        );
        return Theme(data: themed, child: ColoredBox(color: bg, child: child));
      },
    );
  }
}
