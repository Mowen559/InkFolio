import 'package:flutter/material.dart';
import '../../../core/config/appearance_config_service.dart';
import '../../../core/theme/deep_skin_palettes.dart';
import '../../components/tv_focusable_card.dart';
import '../../theme/deep_ui_tokens.dart';
import '../../theme/seasonal_fx_overlay.dart';

/// 四季高定典藏 2×2 场景预览卡与氛围微特效选择器。
class AppearanceSeasonalShowcase extends StatelessWidget {
  final AppearanceConfigService service;

  const AppearanceSeasonalShowcase({super.key, required this.service});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = DeepUiTokens.of(context);
    final brightness = theme.brightness;
    final seasons = DeepSkinPalettes.seasonalPalettes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text(
              '典藏高定主题',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: theme.hintColor,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: tokens.accentSoft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '一键套用材质与氛围',
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: tokens.accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        LayoutBuilder(
          builder: (context, constraints) {
            const gap = 10.0;
            final cardWidth = (constraints.maxWidth - gap) / 2;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (final palette in seasons)
                  SizedBox(
                    width: cardWidth,
                    child: _SeasonalPreviewCard(
                      palette: palette,
                      brightness: brightness,
                      selected: service.skinId == palette.id,
                      onTap: () => service.applySeasonalSuite(palette.id),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        Text(
          '氛围微特效',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: theme.hintColor,
          ),
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 36,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: kSeasonalFxOptions.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final opt = kSeasonalFxOptions[index];
              final selected = service.effectType == opt.id;
              return TvFocusable(
                borderRadius: BorderRadius.circular(999),
                scaleMultiplier: 1.03,
                onTap: () => service.setEffectType(opt.id),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? tokens.accentSoft : theme.cardColor,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: selected ? tokens.accent : tokens.borderSubtle,
                      width: selected ? 1.4 : 0.8,
                    ),
                  ),
                  child: Text(
                    opt.label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? tokens.accent : tokens.textSecondary,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _SeasonalPreviewCard extends StatelessWidget {
  final DeepSkinPalette palette;
  final Brightness brightness;
  final bool selected;
  final VoidCallback onTap;

  const _SeasonalPreviewCard({
    required this.palette,
    required this.brightness,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tone = palette.toneFor(brightness);
    final isDark = brightness == Brightness.dark;
    final radius = BorderRadius.circular(16);

    return TvFocusable(
      borderRadius: radius,
      scaleMultiplier: 1.02,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(tone.bg, tone.primary, isDark ? 0.24 : 0.14)!,
              tone.surface,
              Color.lerp(tone.surface, tone.secondary, isDark ? 0.22 : 0.18)!,
            ],
            stops: const [0.0, 0.56, 1.0],
          ),
            border: Border.all(
              color: selected ? tone.primary : tone.borderSubtle,
              width: selected ? 1.6 : 0.9,
            ),
            boxShadow: [
              BoxShadow(
                color: (selected ? tone.primary : Colors.black)
                    .withOpacity(selected ? (isDark ? 0.28 : 0.18) : (isDark ? 0.24 : 0.05)),
                blurRadius: selected ? 14 : 8,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Stack(
            children: [
              if (palette.id == 'ink-wash')
                Positioned(
                  right: -6,
                  bottom: -6,
                  child: Icon(
                    Icons.landscape_rounded,
                    size: 46,
                    color: tone.primary.withOpacity(isDark ? 0.16 : 0.10),
                  ),
                ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _ColorOrb(color: tone.primary, borderColor: tone.surfaceElevated),
                      Transform.translate(
                        offset: const Offset(-5, 0),
                        child: _ColorOrb(color: tone.secondary, borderColor: tone.surfaceElevated),
                      ),
                      if (palette.badgeColor != null)
                        Transform.translate(
                          offset: const Offset(-9, 0),
                          child: _ColorOrb(color: palette.badgeColor!, borderColor: tone.surfaceElevated),
                        ),
                      const Spacer(),
                      if (selected)
                        Container(
                          width: 18,
                          height: 18,
                          decoration: BoxDecoration(
                            color: palette.badgeColor ?? tone.primary,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.check_rounded,
                            size: 12,
                            color: (palette.badgeColor ?? tone.primary).computeLuminance() > 0.50
                                ? tone.bg
                                : Colors.white,
                          ),
                        )
                      else
                        Icon(
                          _fxIcon(palette.fxType),
                          size: 15,
                          color: tone.primary.withOpacity(0.85),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    palette.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: tone.textPrimary,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    palette.tagline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: tone.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
      ),
    );
  }

  static IconData _fxIcon(String fx) => switch (fx) {
        'sakura' => Icons.local_florist_outlined,
        'sunbeam' => Icons.wb_sunny_outlined,
        'maple' => Icons.eco_outlined,
        'snow' => Icons.ac_unit_rounded,
        'ink-wash' => Icons.landscape_outlined,
        _ => Icons.auto_awesome_outlined,
      };
}

class _ColorOrb extends StatelessWidget {
  final Color color;
  final Color borderColor;

  const _ColorOrb({required this.color, required this.borderColor});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: 1.5),
      ),
    );
  }
}
