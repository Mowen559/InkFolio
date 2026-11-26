import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';
import 'scroll_button_bar.dart';

/// 动作按钮与胶囊流式组件群 (ActionButtonGroup)
///
/// 专职负责：
/// 1. WCAG 2.1 自适应对比度色彩决策 (`getContrastingTextColor`)；
/// 2. `scroll_button` 横向平滑滚动胶囊栏（委派给 `ScrollButtonBar`）；
/// 3. `flex_button` 弹性 Wrap 流式按钮组；
/// 4. 单个按钮降级独立渲染。
class ActionButtonGroup {
  /// WCAG 2.1 自适应前景文本颜色决策
  static Color getContrastingTextColor({
    required Color backgroundColor,
    required bool isDark,
    Color? preferredDarkText,
    Color? preferredLightText,
  }) {
    if (backgroundColor.computeLuminance() > 0.45) {
      return preferredDarkText ?? (isDark ? const Color(0xFF0F172A) : const Color(0xFF1E293B));
    }
    return preferredLightText ?? Colors.white;
  }

  /// 构建横向平滑滚动胶囊栏 (scroll_button 聚合)
  static Widget buildScrollButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    return ScrollButtonBar(group: group, onItemTap: onItemTap);
  }

  /// 构建自适应弹性流式按钮组 (flex_button 聚合，移动端保障最小触控高度与宽度上限，防堆积挤压)
  static Widget buildFlexButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap, {
    String? activePlaybackUrl,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanActiveUrl = activePlaybackUrl?.trim() ?? '';

    return LayoutBuilder(
      builder: (ctx, constraints) {
        final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(ctx).width;
        final maxPillWidth = (availW - 4).clamp(112.0, 320.0);
        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 4),
          alignment: Alignment.centerLeft,
          child: Wrap(
            spacing: 8,
            runSpacing: 10,
            children: group.map((it) {
              final cleanItUrl = (it.url ?? '').trim();
              final isPlayingMatch = cleanActiveUrl.isNotEmpty && cleanItUrl.isNotEmpty && cleanItUrl == cleanActiveUrl;
              final isSelected = isPlayingMatch || HikerRichText.isHighlighted(it.title);
              final btnBgColor = isSelected
                  ? theme.colorScheme.primary.withOpacity(0.14)
                  : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9));
              final borderColor = isSelected
                  ? theme.colorScheme.primary
                  : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0));
              final textColor = isSelected
                  ? theme.colorScheme.primary
                  : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155));

              return TvFocusable(
                onTap: () => onItemTap(it),
                borderRadius: BorderRadius.circular(12),
                scaleMultiplier: 1.04,
                child: Container(
                  constraints: BoxConstraints(minHeight: 38, maxWidth: maxPillWidth),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: btnBgColor,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderColor, width: isSelected ? 1.4 : 0.8),
                  ),
                  child: HikerRichText(
                    text: it.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      color: textColor,
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        );
      },
    );
  }

  /// 单个按钮独立渲染降级
  static Widget buildSingleActionButton(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isSelected = HikerRichText.isHighlighted(item.title);

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.05,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withOpacity(0.15)
              : theme.colorScheme.primaryContainer.withOpacity(0.3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : theme.colorScheme.primary.withOpacity(0.2),
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: HikerRichText(
            text: item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }
}
