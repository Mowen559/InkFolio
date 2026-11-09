import 'package:flutter/material.dart';
import 'tv_focusable_card.dart';

/// 筛选选项
class FilterOption {
  final String label;
  final String value;

  const FilterOption({
    required this.label,
    required this.value,
  });
}

/// 移动端与 TV 动态多维分类筛选胶囊栏 (FilterBar)
class FilterBar extends StatelessWidget {
  final List<FilterOption> options;
  final String selectedValue;
  final ValueChanged<FilterOption> onSelected;

  const FilterBar({
    super.key,
    required this.options,
    required this.selectedValue,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    if (options.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);

    return Container(
      height: 44,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        scrollDirection: Axis.horizontal,
        itemCount: options.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (ctx, idx) {
          final opt = options[idx];
          final isSelected = opt.value == selectedValue;

          return TvFocusable(
            onTap: () => onSelected(opt),
            scaleMultiplier: 1.05,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => onSelected(opt),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: isSelected
                      ? LinearGradient(
                          colors: [
                            theme.colorScheme.primary,
                            theme.colorScheme.primary.withOpacity(0.85),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        )
                      : null,
                  color: isSelected
                      ? null
                      : theme.colorScheme.surfaceVariant.withOpacity(0.6),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: isSelected
                      ? [
                          BoxShadow(
                            color: theme.colorScheme.primary.withOpacity(0.25),
                            blurRadius: 8,
                            offset: const Offset(0, 2),
                          )
                        ]
                      : null,
                  border: Border.all(
                    color: isSelected
                        ? Colors.transparent
                        : theme.dividerColor.withOpacity(0.1),
                    width: 0.8,
                  ),
                ),
                child: Text(
                  opt.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight:
                        isSelected ? FontWeight.bold : FontWeight.w500,
                    color: isSelected
                        ? Colors.white
                        : theme.textTheme.bodyMedium?.color,
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 分类多级维度模型
class FilterDimension {
  final String key;
  final String label;
  final List<FilterOption> options;

  const FilterDimension({
    required this.key,
    required this.label,
    required this.options,
  });
}

/// 复合多层分类筛选组件
class DynamicFilterBar extends StatefulWidget {
  final List<FilterDimension> dimensions;
  final Map<String, String> initialValues;
  final ValueChanged<Map<String, String>> onFilterChanged;

  const DynamicFilterBar({
    super.key,
    required this.dimensions,
    required this.initialValues,
    required this.onFilterChanged,
  });

  @override
  State<DynamicFilterBar> createState() => _DynamicFilterBarState();
}

class _DynamicFilterBarState extends State<DynamicFilterBar> {
  late Map<String, String> _selected;

  @override
  void initState() {
    super.initState();
    _selected = Map.from(widget.initialValues);
    for (final dim in widget.dimensions) {
      if (!_selected.containsKey(dim.key) && dim.options.isNotEmpty) {
        _selected[dim.key] = dim.options.first.value;
      }
    }
  }

  void _onOptionSelected(String dimKey, String optionVal) {
    if (_selected[dimKey] == optionVal) return;
    setState(() {
      _selected[dimKey] = optionVal;
    });
    widget.onFilterChanged(Map.unmodifiable(_selected));
  }

  @override
  Widget build(BuildContext context) {
    if (widget.dimensions.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.2),
        borderRadius: BorderRadius.circular(14),
      ),
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: widget.dimensions.map((dim) {
          final currentVal = _selected[dim.key] ??
              (dim.options.isNotEmpty ? dim.options.first.value : '');

          return SizedBox(
            height: 38,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              scrollDirection: Axis.horizontal,
              itemCount: dim.options.length,
              separatorBuilder: (_, __) => const SizedBox(width: 6),
              itemBuilder: (ctx, idx) {
                final opt = dim.options[idx];
                final isSelected = opt.value == currentVal;

                return TvFocusable(
                  onTap: () => _onOptionSelected(dim.key, opt.value),
                  scaleMultiplier: 1.05,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _onOptionSelected(dim.key, opt.value),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: isSelected
                            ? theme.colorScheme.primary
                            : theme.colorScheme.surfaceVariant.withOpacity(0.5),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? theme.colorScheme.primary
                              : Colors.transparent,
                        ),
                      ),
                      child: Text(
                        opt.label,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight:
                              isSelected ? FontWeight.bold : FontWeight.normal,
                          color: isSelected
                              ? Colors.white
                              : theme.textTheme.bodyMedium?.color,
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          );
        }).toList(),
      ),
    );
  }
}
