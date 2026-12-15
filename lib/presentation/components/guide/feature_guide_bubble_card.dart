import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/guide/feature_guide_models.dart';
import '../tv_focusable_card.dart';

/// 聚光灯交互引导气泡卡片（固定顶底控制栏 + 中间可滚动正文，保障极小屏下操作按钮永不裁切溢出）
class FeatureGuideBubbleCard extends StatelessWidget {
  final FeatureGuideStep step;
  final int currentIndex;
  final int totalCount;
  final double? maxCardHeight;
  final VoidCallback? onPrevious;
  final VoidCallback onNext;
  final VoidCallback onSkip;
  final VoidCallback? onQuickAction;

  const FeatureGuideBubbleCard({
    super.key,
    required this.step,
    required this.currentIndex,
    required this.totalCount,
    this.maxCardHeight,
    this.onPrevious,
    required this.onNext,
    required this.onSkip,
    this.onQuickAction,
  });

  bool get isFirst => currentIndex == 0;
  bool get isLast => currentIndex >= totalCount - 1;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final screen = MediaQuery.sizeOf(context);
    final isCompact = !isTv && (screen.width < 400 || screen.height < 700);
    final pad = isTv ? 20.0 : (isCompact ? 13.0 : 16.0);
    final resolvedMaxH = maxCardHeight ?? (screen.height * 0.58);

    return Material(
      color: Colors.transparent,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: isTv ? 420 : (screen.width < 380 ? screen.width - 20 : 348),
          maxHeight: resolvedMaxH.clamp(150.0, screen.height * 0.85),
        ),
        child: Container(
          padding: EdgeInsets.all(pad),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1A202C) : colors.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: colors.primary.withOpacity(0.32), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.48 : 0.22),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(colors, isTv, isCompact),
              SizedBox(height: isCompact ? 8 : 10),
              Flexible(
                fit: FlexFit.loose,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTitleRow(theme, colors, isTv, isCompact),
                      SizedBox(height: isCompact ? 6 : 8),
                      Text(
                        step.description,
                        style: TextStyle(
                          fontSize: isTv ? 15 : (isCompact ? 12.5 : 13.5),
                          height: 1.45,
                          color: theme.textTheme.bodyMedium?.color?.withOpacity(0.9),
                        ),
                      ),
                      if (step.tips.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        _buildTipsBox(theme, colors, isDark, isTv, isCompact),
                      ],
                      if (step.actionLabel != null && onQuickAction != null) ...[
                        const SizedBox(height: 10),
                        _buildQuickActionBtn(colors, isTv, isCompact),
                      ],
                    ],
                  ),
                ),
              ),
              SizedBox(height: isCompact ? 10 : 12),
              _buildFooterControls(theme, colors, isTv, isCompact),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ColorScheme colors, bool isTv, bool isCompact) {
    return Row(
      children: [
        Container(
          padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 9, vertical: 3),
          decoration: BoxDecoration(
            color: colors.primaryContainer.withOpacity(0.72),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(step.chapter.icon, size: 12.5, color: colors.primary),
              const SizedBox(width: 4),
              Text(
                step.chapter.title,
                style: TextStyle(
                  fontSize: isTv ? 12.5 : 11,
                  fontWeight: FontWeight.w700,
                  color: colors.primary,
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        Text(
          '${currentIndex + 1} / $totalCount',
          style: TextStyle(
            fontSize: isTv ? 13 : 11.5,
            fontWeight: FontWeight.w600,
            color: colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _buildTitleRow(ThemeData theme, ColorScheme colors, bool isTv, bool isCompact) {
    final boxSize = isTv ? 36.0 : (isCompact ? 28.0 : 32.0);
    return Row(
      children: [
        Container(
          width: boxSize,
          height: boxSize,
          decoration: BoxDecoration(
            color: colors.primary.withOpacity(0.12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(step.icon, size: isTv ? 20 : (isCompact ? 16 : 18), color: colors.primary),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Text(
            step.title,
            style: TextStyle(
              fontSize: isTv ? 17 : (isCompact ? 14 : 15.5),
              fontWeight: FontWeight.w700,
              color: theme.textTheme.titleMedium?.color,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTipsBox(ThemeData theme, ColorScheme colors, bool isDark, bool isTv, bool isCompact) {
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: 10, vertical: isCompact ? 7 : 9),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withOpacity(0.05)
            : colors.surfaceContainerHighest.withOpacity(0.55),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < step.tips.length; i++) ...[
            if (i > 0) const SizedBox(height: 4),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Container(
                    width: 4.5,
                    height: 4.5,
                    decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    step.tips[i],
                    style: TextStyle(
                      fontSize: isTv ? 13 : (isCompact ? 11.5 : 12),
                      height: 1.38,
                      color: theme.hintColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQuickActionBtn(ColorScheme colors, bool isTv, bool isCompact) {
    return TvFocusable(
      key: const ValueKey('guide_quick_action_btn'),
      onTap: onQuickAction,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: 10, vertical: isTv ? 10 : (isCompact ? 7 : 8)),
        decoration: BoxDecoration(
          color: colors.primary.withOpacity(0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.primary.withOpacity(0.28)),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.touch_app_outlined, size: 15, color: colors.primary),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                step.actionLabel!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: isTv ? 13.5 : (isCompact ? 12 : 12.5),
                  fontWeight: FontWeight.w600,
                  color: colors.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterControls(ThemeData theme, ColorScheme colors, bool isTv, bool isCompact) {
    final btnFont = isTv ? 13.5 : (isCompact ? 12.0 : 12.5);
    return Row(
      children: [
        TvFocusable(
          key: const ValueKey('guide_skip_btn'),
          onTap: onSkip,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isCompact ? 4 : 8, vertical: 6),
            child: Text(
              '跳过引导',
              style: TextStyle(fontSize: btnFont, color: theme.hintColor),
            ),
          ),
        ),
        const Spacer(),
        if (!isFirst && onPrevious != null) ...[
          TvFocusable(
            key: const ValueKey('guide_prev_btn'),
            onTap: onPrevious,
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: EdgeInsets.symmetric(horizontal: isTv ? 14 : (isCompact ? 9 : 11), vertical: isTv ? 9 : 6.5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: theme.dividerColor.withOpacity(0.35)),
              ),
              child: Text('上一步', style: TextStyle(fontSize: btnFont, fontWeight: FontWeight.w500)),
            ),
          ),
          SizedBox(width: isCompact ? 6 : 8),
        ],
        TvFocusable(
          key: const ValueKey('guide_next_btn'),
          onTap: onNext,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: EdgeInsets.symmetric(horizontal: isTv ? 18 : (isCompact ? 12 : 14), vertical: isTv ? 9 : 6.5),
            decoration: BoxDecoration(color: colors.primary, borderRadius: BorderRadius.circular(10)),
            child: Text(
              isLast ? '完成引导' : '下一步',
              style: TextStyle(fontSize: btnFont, fontWeight: FontWeight.w700, color: colors.onPrimary),
            ),
          ),
        ),
      ],
    );
  }
}
