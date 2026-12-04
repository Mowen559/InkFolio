import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/tv_focusable_card.dart';
import 'search_scope.dart';

/// 搜索结果规则过滤标签栏 (SearchRuleFilterBar)
///
/// 专职负责：
/// 1. 聚合总览与各规则独立切换胶囊；
/// 2. 各规则结果数统计气泡徽章；
/// 3. 长按规则快捷设为单源独占搜索。
class SearchRuleFilterBar extends StatelessWidget {
  final SearchScope currentScope;
  final List<HikerRule> scopeRules;
  final HikerRule? activeViewingRule;
  final Map<String, List<RuleItem>> ruleResultsMap;
  final VoidCallback onSelectAll;
  final ValueChanged<HikerRule> onSelectRule;
  final ValueChanged<HikerRule>? onLongPressRule;

  const SearchRuleFilterBar({
    super.key,
    required this.currentScope,
    required this.scopeRules,
    required this.activeViewingRule,
    required this.ruleResultsMap,
    required this.onSelectAll,
    required this.onSelectRule,
    this.onLongPressRule,
  });

  @override
  Widget build(BuildContext context) {
    if (currentScope.type == SearchScopeType.single) {
      return const SizedBox.shrink();
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final aggregateCount = ruleResultsMap['aggregate']?.length ?? 0;
    String aggregateLabel;
    switch (currentScope.type) {
      case SearchScopeType.all:
        aggregateLabel = '全网聚合 ($aggregateCount)';
        break;
      case SearchScopeType.group:
        aggregateLabel = '${currentScope.groupName}组聚合 ($aggregateCount)';
        break;
      case SearchScopeType.single:
        aggregateLabel = '';
        break;
      case SearchScopeType.custom:
        aggregateLabel = '${currentScope.label} ($aggregateCount)';
        break;
    }

    return Container(
      height: 46,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          _buildRuleChip(
            label: aggregateLabel,
            isSelected: activeViewingRule == null,
            onTap: onSelectAll,
            theme: theme,
            isDark: isDark,
          ),
          const SizedBox(width: 8),
          ...scopeRules.map((r) {
            final count = ruleResultsMap[r.id]?.length ?? 0;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildRuleChip(
                label: '${r.title}${count > 0 ? ' ($count)' : ''}',
                isSelected: activeViewingRule?.id == r.id,
                onTap: () => onSelectRule(r),
                onLongPress: onLongPressRule != null ? () => onLongPressRule!(r) : null,
                theme: theme,
                isDark: isDark,
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildRuleChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    required ThemeData theme,
    required bool isDark,
  }) {
    return TvFocusable(
      borderRadius: BorderRadius.circular(18),
      scaleMultiplier: 1.04,
      showFocusBorder: false,
      onTap: onTap,
      onLongPress: onLongPress,
      builder: (_, isFocused) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary
              : (isFocused
                  ? theme.colorScheme.primary.withOpacity(isDark ? 0.25 : 0.14)
                  : (isDark
                      ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35)
                      : theme.colorScheme.surfaceContainerHighest.withOpacity(0.6))),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isFocused
                ? (isSelected ? Colors.white : theme.colorScheme.primary)
                : (isSelected
                    ? theme.colorScheme.primary
                    : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06))),
            width: isFocused ? 1.6 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: (isSelected || isFocused) ? FontWeight.bold : FontWeight.w500,
            color: isSelected
                ? theme.colorScheme.onPrimary
                : theme.textTheme.bodyMedium?.color?.withOpacity(0.85),
          ),
        ),
      ),
    );
  }
}
