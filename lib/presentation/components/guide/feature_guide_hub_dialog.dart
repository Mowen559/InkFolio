import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/guide/feature_guide_models.dart';
import '../tv_focusable_card.dart';

/// 新手功能引导中心弹窗：支持一键开启全程交互漫游，或分专题点播体验
class FeatureGuideHubDialog extends StatelessWidget {
  final bool hasActiveRules;
  final VoidCallback onStartFullTour;
  final ValueChanged<GuideChapter> onStartChapter;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenBootstrapWizard;

  const FeatureGuideHubDialog({
    super.key,
    required this.hasActiveRules,
    required this.onStartFullTour,
    required this.onStartChapter,
    required this.onDismiss,
    this.onOpenBootstrapWizard,
  });

  static Future<void> show(
    BuildContext context, {
    required bool hasActiveRules,
    required VoidCallback onStartFullTour,
    required ValueChanged<GuideChapter> onStartChapter,
    VoidCallback? onDismiss,
    VoidCallback? onOpenBootstrapWizard,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => FeatureGuideHubDialog(
        hasActiveRules: hasActiveRules,
        onStartFullTour: () {
          Navigator.of(dialogCtx).pop();
          onStartFullTour();
        },
        onStartChapter: (chapter) {
          Navigator.of(dialogCtx).pop();
          onStartChapter(chapter);
        },
        onDismiss: () {
          Navigator.of(dialogCtx).pop();
          onDismiss?.call();
        },
        onOpenBootstrapWizard: onOpenBootstrapWizard == null
            ? null
            : () {
                Navigator.of(dialogCtx).pop();
                onOpenBootstrapWizard();
              },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final screen = MediaQuery.sizeOf(context);
    final isCompact = !isTv && (screen.width < 400 || screen.height < 700);
    final orderedChapters = hasActiveRules
        ? const [GuideChapter.usageGuide, GuideChapter.sidebarGuide, GuideChapter.importGuide]
        : const [GuideChapter.importGuide, GuideChapter.sidebarGuide, GuideChapter.usageGuide];

    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: isCompact ? 14 : 20, vertical: isCompact ? 16 : 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: isTv ? 540 : 440, maxHeight: screen.height * 0.86),
        child: SingleChildScrollView(
          padding: EdgeInsets.all(isTv ? 24 : (isCompact ? 16 : 20)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildHeader(theme, colors, isTv),
              SizedBox(height: isCompact ? 10 : 14),
              if (!hasActiveRules) _buildEmptyRuleHint(theme, colors, isDark),
              for (final chapter in orderedChapters) ...[
                _buildChapterCard(context, chapter, theme, colors, isDark, isTv),
                SizedBox(height: isCompact ? 8 : 10),
              ],
              SizedBox(height: isCompact ? 4 : 6),
              if (onOpenBootstrapWizard != null) ...[
                OutlinedButton.icon(
                  key: const ValueKey('guide_hub_bootstrap_btn'),
                  onPressed: onOpenBootstrapWizard,
                  icon: const Icon(Icons.layers_outlined, size: 17),
                  label: const Text('五域数据与环境初始化向导'),
                ),
                const SizedBox(height: 8),
              ],
              _buildPrimaryButton(colors, isTv),
              const SizedBox(height: 6),
              TvFocusable(
                key: const ValueKey('guide_hub_dismiss_btn'),
                onTap: onDismiss,
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    child: Text(
                      '暂不引导（后续可在「设置」中随时重看）',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: isTv ? 13 : 11.5, color: theme.hintColor),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, ColorScheme colors, bool isTv) {
    return Row(
      children: [
        Container(
          width: isTv ? 44 : 40,
          height: isTv ? 44 : 40,
          decoration: BoxDecoration(
            color: colors.primary.withOpacity(0.14),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(Icons.auto_awesome_outlined, color: colors.primary, size: isTv ? 24 : 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '墨海云笈 · 新手功能引导',
                style: TextStyle(
                  fontSize: isTv ? 19 : 17,
                  fontWeight: FontWeight.w700,
                  color: theme.textTheme.titleLarge?.color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '3 分钟掌握小程序导入、使用与侧边栏全部功能',
                style: TextStyle(fontSize: isTv ? 13 : 12, color: theme.hintColor),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyRuleHint(ThemeData theme, ColorScheme colors, bool isDark) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.primary.withOpacity(isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.primary.withOpacity(0.24)),
      ),
      child: Row(
        children: [
          Icon(Icons.lightbulb_outline_rounded, size: 18, color: colors.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '当前尚未导入任何小程序，建议先体验「小程序导入」或直接开启全程漫游。',
              style: TextStyle(fontSize: 12, height: 1.4, color: theme.textTheme.bodyMedium?.color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChapterCard(
    BuildContext context,
    GuideChapter chapter,
    ThemeData theme,
    ColorScheme colors,
    bool isDark,
    bool isTv,
  ) {
    return TvFocusable(
      key: ValueKey('guide_hub_chapter_${chapter.name}'),
      onTap: () => onStartChapter(chapter),
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: isTv ? 14 : 12),
        decoration: BoxDecoration(
          color: isDark ? Colors.white.withOpacity(0.04) : colors.surfaceContainerHighest.withOpacity(0.45),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.dividerColor.withOpacity(0.18)),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colors.primary.withOpacity(0.12),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(chapter.icon, size: 19, color: colors.primary),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    chapter.title,
                    style: TextStyle(fontSize: isTv ? 15.5 : 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    chapter.subtitle,
                    style: TextStyle(fontSize: isTv ? 12.5 : 11.5, color: theme.hintColor),
                  ),
                ],
              ),
            ),
            Icon(Icons.play_arrow_rounded, size: 22, color: colors.primary),
          ],
        ),
      ),
    );
  }

  Widget _buildPrimaryButton(ColorScheme colors, bool isTv) {
    return TvFocusable(
      key: const ValueKey('guide_hub_start_all_btn'),
      onTap: onStartFullTour,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: isTv ? 48 : 44,
        decoration: BoxDecoration(
          color: colors.primary,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.explore_outlined, size: 19, color: colors.onPrimary),
            const SizedBox(width: 8),
            Text(
              '开启全程交互引导',
              style: TextStyle(
                fontSize: isTv ? 15 : 14,
                fontWeight: FontWeight.w700,
                color: colors.onPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
