import 'package:flutter/material.dart';
import '../../components/filter_bar.dart';
import '../../../core/device/device_profile.dart';

/// 主页多维分类与全局检索条 (HomeCategoryFilterBar)
///
/// 专职负责：
/// 1. 顶部规则内联搜索框与负一屏呼出快捷入口；
/// 2. 多维分类流式过滤条 (DynamicFilterBar) 与单一分类胶囊栏 (FilterBar)；
/// 3. 与规则内自带 input / scroll_button 控件的智能互斥排重。
class HomeCategoryFilterBar extends StatelessWidget {
  final bool isHomeEntry;
  final bool hideRuleSearch;
  final bool hasCustomInput;
  final bool hasCustomButtons;
  final String? ruleTitle;
  final TextEditingController searchController;
  final VoidCallback onOpenMinusOne;
  final ValueChanged<String> onSearchSubmitted;
  final VoidCallback onSearchChanged;
  final List<FilterDimension> filterDimensions;
  final Map<String, String> selectedFilterMap;
  final void Function(Map<String, String>) onMultiFilterChanged;
  final List<FilterOption> filterOptions;
  final String? selectedFilterValue;
  final ValueChanged<FilterOption> onFilterSelected;

  const HomeCategoryFilterBar({
    super.key,
    required this.isHomeEntry,
    required this.hideRuleSearch,
    required this.hasCustomInput,
    required this.hasCustomButtons,
    required this.ruleTitle,
    required this.searchController,
    required this.onOpenMinusOne,
    required this.onSearchSubmitted,
    required this.onSearchChanged,
    required this.filterDimensions,
    required this.selectedFilterMap,
    required this.onMultiFilterChanged,
    required this.filterOptions,
    required this.selectedFilterValue,
    required this.onFilterSelected,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. 规则内联搜索框
        if (!hideRuleSearch && isHomeEntry && !hasCustomInput)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 8, 14, 6),
            height: 42,
            decoration: BoxDecoration(
              color: isDark
                  ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35)
                  : theme.colorScheme.surfaceContainerHighest.withOpacity(0.55),
              borderRadius: BorderRadius.circular(21),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
              ),
            ),
            padding: EdgeInsets.only(
              left: !DeviceProfile.isTv(context) ? 8 : 16,
              right: 3,
            ),
            child: Row(
              children: [
                if (!DeviceProfile.isTv(context)) ...[
                  IconButton(
                    icon: Icon(
                      Icons.dashboard_customize_rounded,
                      size: 19,
                      color: theme.colorScheme.primary,
                    ),
                    tooltip: '负一屏 · 小程序/规则列表',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    onPressed: onOpenMinusOne,
                  ),
                  const SizedBox(width: 2),
                ],
                Expanded(
                  child: TextField(
                    controller: searchController,
                    style: const TextStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      hintText: '在「${ruleTitle ?? "当前规则"}」中搜索...',
                      hintStyle: TextStyle(fontSize: 13, color: theme.hintColor),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                    ),
                    onChanged: (_) => onSearchChanged(),
                    onSubmitted: onSearchSubmitted,
                  ),
                ),
                if (searchController.text.isNotEmpty)
                  IconButton(
                    icon: Icon(Icons.close_rounded, size: 17, color: theme.hintColor),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                    padding: EdgeInsets.zero,
                    tooltip: '清空',
                    onPressed: () {
                      searchController.clear();
                      onSearchChanged();
                    },
                  ),
                Material(
                  color: isDark ? Colors.white.withOpacity(0.92) : const Color(0xFF1E293B),
                  shape: const CircleBorder(),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => onSearchSubmitted(searchController.text),
                    child: SizedBox(
                      width: 36,
                      height: 36,
                      child: Icon(
                        Icons.search_rounded,
                        size: 20,
                        color: isDark ? Colors.black87 : Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

        // 2. 多维与单一分类过滤条
        if (isHomeEntry && !hasCustomButtons && filterDimensions.length > 1)
          DynamicFilterBar(
            dimensions: filterDimensions,
            initialValues: selectedFilterMap,
            onFilterChanged: onMultiFilterChanged,
          )
        else if (isHomeEntry && !hasCustomButtons && filterOptions.isNotEmpty)
          FilterBar(
            options: filterOptions,
            selectedValue: selectedFilterValue ?? '',
            onSelected: onFilterSelected,
          ),
      ],
    );
  }
}
