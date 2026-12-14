import 'package:flutter/material.dart';
import '../../core/market/market_service.dart';
import '../components/compact_filter_dropdown.dart';

/// 规则仓库顶部单行搜索与纯分类筛选栏（搜索框 + 纯分类名下拉）
class MarketTopFilterBar extends StatelessWidget {
  final bool embedded;
  final String selectedCategory;
  final List<String> categories;
  final List<MarketRuleItem> allRules;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<String> onSelectCategory;

  const MarketTopFilterBar({
    super.key,
    required this.embedded,
    required this.selectedCategory,
    required this.categories,
    required this.allRules,
    required this.onSearchChanged,
    required this.onSelectCategory,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.fromLTRB(embedded ? 10 : 16, embedded ? 6 : 10, embedded ? 10 : 16, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final tight = constraints.maxWidth < 280;
          return Row(
            children: [
              Expanded(
                child: Container(
                  height: 36,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.44 : 0.68),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.07),
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      Icon(Icons.search_rounded, size: 16, color: theme.hintColor),
                      const SizedBox(width: 6),
                      Expanded(
                        child: TextField(
                          textAlignVertical: TextAlignVertical.center,
                          style: const TextStyle(fontSize: 12.5),
                          decoration: InputDecoration(
                            hintText: '搜索精选小程序、规则作者...',
                            hintStyle: TextStyle(fontSize: 11.5, color: theme.hintColor),
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(vertical: 8),
                          ),
                          onChanged: (val) => onSearchChanged(val.trim()),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: tight ? 92 : 126),
                child: CompactFilterDropdown<String>(
                  buttonKey: const ValueKey('market_category_dropdown'),
                  selectedValue: selectedCategory,
                  options: [
                    for (final cat in categories)
                      (
                        value: cat,
                        label: cat,
                        count: cat == '全部' ? allRules.length : allRules.where((r) => r.category.trim() == cat).length,
                        icon: cat == '全部' ? Icons.apps_rounded : Icons.category_outlined,
                      ),
                  ],
                  prefix: '',
                  showPrefix: false,
                  showCount: false,
                  height: 36,
                  icon: Icons.category_outlined,
                  tooltip: '切换规则分类',
                  onSelected: onSelectCategory,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
