import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';

/// 动作按钮与胶囊流式组件群 (ActionButtonGroup)
///
/// 专职负责：
/// 1. scroll_button 横向平滑滚动胶囊组（支持高阶状态判定、智能反色与 TV 焦点流）；
/// 2. flex_button 自适应弹性流式换行按钮组；
/// 3. 单体操作型胶囊按钮构建。
class ActionButtonGroup {
  /// 计算背景色对比度高可读性文字颜色
  static Color getContrastingTextColor({
    required Color backgroundColor,
    required bool isDark,
    Color? preferredDarkText,
    Color? preferredLightText,
  }) {
    final double luminance = backgroundColor.computeLuminance();
    if (luminance > 0.45) {
      return preferredDarkText ?? (isDark ? const Color(0xFF0F172A) : const Color(0xFF1E293B));
    } else {
      return preferredLightText ?? Colors.white;
    }
  }

  /// 构建横向平滑滚动胶囊组 (scroll_button 聚合)
  static Widget buildScrollButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: group.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (ctx, idx) {
          final it = group[idx];
          final rawTitle = HikerRichText.getPlainText(it.title).trim();
          final bool hasOriginalCheck = it.title.contains('✓') || it.title.contains('✔');
          final bool isTagOnly = (rawTitle == '线路' || rawTitle == '选集') &&
              (it.url == null || it.url == 'hiker://empty');

          final customBg = HikerRichText.parseColor(
            (it.extra['backgroundColor'] ?? it.extra['bgColor'])?.toString(),
          );
          final customTextColor = HikerRichText.parseColor(
            (it.extra['textColor'] ?? it.extra['color'])?.toString(),
          );

          final int? bgArgb = customBg?.value;
          final bool isGreenActive = bgArgb != null &&
              (bgArgb == 0xFF4CAF50 ||
                  bgArgb == 0xFF22D59C ||
                  bgArgb == 0xFF00C853 ||
                  bgArgb == 0xFF43A047 ||
                  (customBg!.green > 140 && customBg.red < 110 && customBg.blue < 130));

          final bool isSelected = !isTagOnly &&
              (it.extra['isSelected'] == true ||
                  hasOriginalCheck ||
                  isGreenActive ||
                  (customBg == null && HikerRichText.isHighlighted(it.title)));

          final Color btnBgColor;
          final Color borderColor;
          final Color textColor;
          List<BoxShadow>? shadows;

          if (isTagOnly) {
            btnBgColor = theme.colorScheme.primary.withOpacity(isDark ? 0.20 : 0.10);
            borderColor = theme.colorScheme.primary.withOpacity(isDark ? 0.40 : 0.25);
            textColor = theme.colorScheme.primary;
          } else if (isSelected) {
            btnBgColor = (customBg != null && bgArgb != 0xFFE91E63) ? customBg : theme.colorScheme.primary;
            borderColor = btnBgColor;
            textColor = customTextColor ??
                getContrastingTextColor(
                  backgroundColor: btnBgColor,
                  isDark: isDark,
                  preferredDarkText: const Color(0xFF0F172A),
                  preferredLightText: Colors.white,
                );
            shadows = [
              BoxShadow(
                color: btnBgColor.withOpacity(isDark ? 0.40 : 0.28),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ];
          } else {
            final bool isCustomBgTooLight = customBg != null && customBg.computeLuminance() > 0.85;
            if (customBg != null && !isCustomBgTooLight) {
              btnBgColor = customBg.withOpacity(isDark ? 0.22 : 0.12);
              borderColor = customBg.withOpacity(isDark ? 0.45 : 0.35);
              textColor = customTextColor ??
                  (isDark
                      ? Colors.white.withOpacity(0.9)
                      : (customBg.computeLuminance() < 0.4 ? customBg : const Color(0xFF334155)));
            } else {
              btnBgColor = isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9);
              borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
              textColor = customTextColor ?? (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155));
            }
          }

          final bool isSortBtn = rawTitle.contains('正序') || rawTitle.contains('倒序');

          return TvFocusable(
            onTap: isTagOnly ? () {} : () => onItemTap(it),
            borderRadius: BorderRadius.circular(20),
            scaleMultiplier: isTagOnly ? 1.0 : 1.05,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: btnBgColor,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: borderColor,
                  width: isSelected ? 1.5 : 0.8,
                ),
                boxShadow: shadows,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isTagOnly) ...[
                    Icon(
                      rawTitle == '线路' ? Icons.alt_route_rounded : Icons.view_list_rounded,
                      size: 14,
                      color: textColor,
                    ),
                    const SizedBox(width: 4),
                  ] else if (isSortBtn) ...[
                    Icon(Icons.sort_rounded, size: 14, color: textColor),
                    const SizedBox(width: 4),
                  ] else if (hasOriginalCheck) ...[
                    Icon(Icons.check_rounded, size: 14, color: textColor),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    rawTitle.replaceAll(RegExp(r'^[✓✔]\s*'), ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: (isSelected || isTagOnly) ? FontWeight.bold : FontWeight.w500,
                      color: textColor,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  /// 构建自适应弹性流式按钮组 (flex_button 聚合)
  static Widget buildFlexButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: group.map((it) {
          final isSelected = HikerRichText.isHighlighted(it.title);
          final Color btnBgColor = isSelected
              ? theme.colorScheme.primary.withOpacity(0.14)
              : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9));
          final Color borderColor = isSelected
              ? theme.colorScheme.primary
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0));
          final Color textColor = isSelected
              ? theme.colorScheme.primary
              : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155));

          return TvFocusable(
            onTap: () => onItemTap(it),
            borderRadius: BorderRadius.circular(12),
            scaleMultiplier: 1.05,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: btnBgColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: borderColor,
                  width: isSelected ? 1.4 : 0.8,
                ),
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
  }

  /// 构建单体操作型胶囊按钮
  static Widget buildSingleActionButton(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap,
  ) {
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
