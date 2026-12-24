import 'package:flutter/material.dart';
import '../theme/deep_ui_tokens.dart';

/// 全局统一排印工具（含 `tabularFigures` 等宽数字，消除评分/集数/时长抖动）。
class DeepTypography {
  DeepTypography._();

  static const List<FontFeature> tabular = [FontFeature.tabularFigures()];

  static TextStyle display(DeepUiTokens t, {double size = 24, Color? color}) =>
      TextStyle(
        fontSize: size * t.textScale,
        fontWeight: FontWeight.w800,
        height: 1.2,
        letterSpacing: -0.45,
        color: color ?? t.textPrimary,
      );

  static TextStyle title(DeepUiTokens t, {double size = 17, Color? color}) =>
      TextStyle(
        fontSize: size * t.textScale,
        fontWeight: FontWeight.w700,
        height: 1.3,
        letterSpacing: -0.2,
        color: color ?? t.textPrimary,
      );

  static TextStyle body(DeepUiTokens t, {double size = 13.5, Color? color}) =>
      TextStyle(
        fontSize: size * t.textScale,
        fontWeight: FontWeight.w400,
        height: 1.5,
        color: color ?? t.textSecondary,
      );

  static TextStyle caption(DeepUiTokens t, {double size = 11.5, Color? color}) =>
      TextStyle(
        fontSize: size * t.textScale,
        fontWeight: FontWeight.w500,
        height: 1.35,
        color: color ?? t.textMuted,
      );

  static TextStyle numeric(DeepUiTokens t,
          {double size = 12.5,
          FontWeight weight = FontWeight.w600,
          Color? color}) =>
      TextStyle(
        fontSize: size * t.textScale,
        fontWeight: weight,
        fontFeatures: tabular,
        color: color ?? t.textPrimary,
      );

  static Color onColor(Color bg) =>
      bg.computeLuminance() > 0.50 ? const Color(0xFF0B1117) : Colors.white;
}

/// 跟肤 `controlStyle`（flat / glass / glow）自适应主/次按钮。
class DeepActionButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool primary;
  final bool danger;
  final bool loading;
  final double height;

  const DeepActionButton({
    super.key,
    required this.label,
    this.icon,
    required this.onPressed,
    this.primary = true,
    this.danger = false,
    this.loading = false,
    this.height = 42,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final isDark = t.brightness == Brightness.dark;
    final baseColor = danger ? const Color(0xFFDC2626) : t.accent;
    final fg = primary
        ? DeepTypography.onColor(baseColor)
        : (danger ? baseColor : t.textPrimary);
    final isGlass = t.controlStyle == 'glass' && !primary;
    final isGlow = t.controlStyle == 'glow' && primary;
    final radius = BorderRadius.circular(t.radiusCard);

    final bg = primary
        ? baseColor
        : (isGlass
            ? t.surfaceElevated.withOpacity(isDark ? 0.55 : 0.72)
            : t.surfaceSubtle);
    final border = primary
        ? Border.all(
            color: isGlow ? baseColor.withOpacity(0.85) : Colors.transparent,
            width: isGlow ? 1.2 : 0,
          )
        : Border.all(color: t.borderSubtle, width: 0.9);

    return Opacity(
      opacity: onPressed == null ? 0.5 : 1.0,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: radius,
          onTap: loading ? null : onPressed,
          child: Ink(
            height: height,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: border,
              boxShadow: isGlow
                  ? [
                      BoxShadow(
                        color: baseColor.withOpacity(isDark ? 0.40 : 0.28),
                        blurRadius: 14,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (loading) ...[
                  SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: fg,
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else if (icon != null) ...[
                  Icon(icon, size: 18, color: fg),
                  const SizedBox(width: 7),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 统一语义微标签 / 状态胶囊（多线、评分、追更、适用端等）。
class SharedStatusPill extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color? color;
  final bool filled;
  final VoidCallback? onTap;

  const SharedStatusPill({
    super.key,
    required this.label,
    this.icon,
    this.color,
    this.filled = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final tone = color ?? t.accent;
    final fg = filled ? DeepTypography.onColor(tone) : tone;
    final pill = Container(
      constraints: const BoxConstraints(minHeight: 26),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: filled ? tone : tone.withOpacity(t.brightness == Brightness.dark ? 0.18 : 0.11),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: tone.withOpacity(filled ? 0.0 : 0.28),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              fontFeatures: DeepTypography.tabular,
              color: fg,
            ),
          ),
        ],
      ),
    );
    if (onTap == null) return pill;
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: pill,
    );
  }
}
