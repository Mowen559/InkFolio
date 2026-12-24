import 'package:flutter/material.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_primitives.dart';
import '../theme/deep_ui_tokens.dart';

/// 影视详情头部统一羽化遮罩：终点严格落到 `tokens.bg`，杜绝四季/水墨皮肤黑/白断层。
class DetailBackdropScrim extends StatelessWidget {
  final Color? bottomTargetColor;

  const DetailBackdropScrim({super.key, this.bottomTargetColor});

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final isDark = t.brightness == Brightness.dark;
    final base = bottomTargetColor ?? t.bg;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          stops: const [0.0, 0.34, 0.74, 1.0],
          colors: [
            base.withOpacity(isDark ? 0.18 : 0.12),
            base.withOpacity(isDark ? 0.46 : 0.42),
            base.withOpacity(isDark ? 0.86 : 0.84),
            base,
          ],
        ),
      ),
    );
  }
}

/// 跨原生详情页 / DSL 详情页 / 组件库复用的统一选集块（正播 / 续播 / 加载 / 普通四态）。
class SharedEpisodeTile extends StatelessWidget {
  final Key? focusKey;
  final String label;
  final bool isPlaying;
  final bool isResumed;
  final bool isHighlighted;
  final bool isOpening;
  final bool autoFocus;
  final VoidCallback? onTap;

  const SharedEpisodeTile({
    super.key,
    this.focusKey,
    required this.label,
    this.isPlaying = false,
    this.isResumed = false,
    this.isHighlighted = false,
    this.isOpening = false,
    this.autoFocus = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = DeepUiTokens.of(context);
    final isDark = t.brightness == Brightness.dark;
    final isSelected = isPlaying || isResumed;
    final active = isOpening || isSelected || isHighlighted;
    final fg = active ? DeepTypography.onColor(t.accent) : t.textPrimary;
    final radius = BorderRadius.circular(t.radiusMd.clamp(8.0, 14.0));

    return Semantics(
      label: '播放$label',
      button: true,
      excludeSemantics: true,
      child: TvFocusable(
        key: focusKey,
        autoFocus: autoFocus,
        borderRadius: radius,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: active
                ? t.accent
                : (isDark
                    ? t.surfaceSubtle.withOpacity(0.92)
                    : t.surfaceElevated),
            borderRadius: radius,
            border: Border.all(
              color: active ? t.accent : t.borderSubtle,
              width: (isOpening || isSelected) ? 1.4 : 0.9,
            ),
            boxShadow: (isOpening || isSelected)
                ? [
                    BoxShadow(
                      color: t.accent.withOpacity(isDark ? 0.36 : 0.24),
                      blurRadius: 10,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isOpening) ...[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                ),
                const SizedBox(width: 5),
              ] else if (isSelected) ...[
                Icon(
                  isPlaying ? Icons.equalizer_rounded : Icons.history_rounded,
                  size: 14,
                  color: fg,
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    fontFeatures: DeepTypography.tabular,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
