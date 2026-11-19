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
        // 分类过滤条 (规则自身未声明 scroll_button 时渲染)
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
