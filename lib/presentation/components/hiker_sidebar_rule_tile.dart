import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import 'hiker_rule_avatar.dart';
import 'tv_focusable_card.dart';

/// 规则单项 Tile (包含单字头像/网络图标、规则名、作者、高亮选中态)
Widget buildHikerSidebarRuleTile(BuildContext context, HikerRule rule,
    bool isSelected, ValueChanged<HikerRule> onSelectRule) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;

  return TvFocusable(
    onTap: () => onSelectRule(rule),
    borderRadius: BorderRadius.circular(10),
    scaleMultiplier: 1.02,
    child: Container(
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: isSelected
            ? (isDark
                ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.4)
                : theme.colorScheme.surfaceContainerHighest.withOpacity(0.65))
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: isSelected
            ? Border.all(
                color: isDark
                    ? Colors.white.withOpacity(0.12)
                    : Colors.black.withOpacity(0.08),
                width: 0.8,
              )
            : null,
      ),
      child: Row(
        children: [
          // 小程序图标（加载中/无图时自动回退至单字彩质头像）
          HikerRuleAvatar(rule: rule, size: 32, borderRadius: 8),
          const SizedBox(width: 10),

          // 规则名 + 作者
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  rule.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    color: isSelected
                        ? theme.textTheme.titleMedium?.color
                        : theme.textTheme.bodyMedium?.color?.withOpacity(0.9),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  rule.author.isNotEmpty ? rule.author : '官方内置',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.hintColor.withOpacity(0.85),
                  ),
                ),
              ],
            ),
          ),

          // 当前选中的指示小圆点或对勾
          if (isSelected)
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.primary,
              ),
            ),
        ],
      ),
    ),
  );
}
