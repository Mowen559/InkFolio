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
    final isDark = theme.brightness == Brightness.dark;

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
                      : (isDark
                          ? const Color(0xFF1E293B)
                          : const Color(0xFFF1F5F9)),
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
                        : (isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0)),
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
                        : (isDark
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFF334155)),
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

  /// 解析海阔 @@ 多维度分类规范
  /// 例如:
  /// names: "全部&电影&电视剧@@全部&内地&欧美@@全部&2024&2023"
  /// urls:  "&movie&tv@@&mainland&us@@&2024&2023"
  static List<FilterDimension> parseHikerDimensions(String? rawNames, String? rawUrls) {
    if (rawNames == null || rawUrls == null) return [];
    final n = rawNames.trim();
    final u = rawUrls.trim();
    if (n.isEmpty || u.isEmpty) return [];

    final nameDims = n.split('@@');
    final urlDims = u.split('@@');
    final dimCount = nameDims.length < urlDims.length ? nameDims.length : urlDims.length;
    if (dimCount == 0) return [];

    final List<FilterDimension> result = [];
    for (int d = 0; d < dimCount; d++) {
      final names = nameDims[d].split('&');
      final urls = urlDims[d].split('&');
      final optCount = names.length < urls.length ? names.length : urls.length;
      if (optCount == 0) continue;

      final List<FilterOption> options = [];
      for (int i = 0; i < optCount; i++) {
        options.add(FilterOption(
          label: names[i].trim(),
          value: urls[i].trim(),
        ));
      }

      result.add(FilterDimension(
        key: 'dim_$d',
        label: '',
        options: options,
      ));
    }
    return result;
  }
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
  bool _isExpanded = false;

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

  @override
  void didUpdateWidget(covariant DynamicFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    final isDark = theme.brightness == Brightness.dark;

    // 当有多于 1 个维度时，支持折叠仅展示第 1 行
    final visibleDimensions = _isExpanded || widget.dimensions.length <= 1
        ? widget.dimensions
        : [widget.dimensions.first];

    return Container(
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceVariant.withOpacity(0.18)
            : theme.colorScheme.surfaceVariant.withOpacity(0.4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.04),
        ),
      ),
      margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ...visibleDimensions.map((dim) {
            final currentVal = _selected[dim.key] ??
                (dim.options.isNotEmpty ? dim.options.first.value : '');

            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: SizedBox(
                height: 36,
                child: Row(
                  children: [
                    if (dim.label.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(left: 10, right: 4),
                        child: Text(
                          dim.label,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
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
                                  horizontal: 11,
                                  vertical: 4,
                                ),
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: isSelected
                                      ? theme.colorScheme.primary
                                      : (isDark
                                          ? const Color(0xFF1E293B)
                                          : const Color(0xFFF1F5F9)),
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(
                                    color: isSelected
                                        ? theme.colorScheme.primary
                                        : (isDark
                                            ? const Color(0xFF334155)
                                            : const Color(0xFFE2E8F0)),
                                    width: isSelected ? 1.2 : 0.8,
                                  ),
                                  boxShadow: isSelected
                                      ? [
                                          BoxShadow(
                                            color: theme.colorScheme.primary.withOpacity(0.25),
                                            blurRadius: 6,
                                            offset: const Offset(0, 1.5),
                                          )
                                        ]
                                      : null,
                                ),
                                child: Text(
                                  opt.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                    color: isSelected
                                        ? Colors.white
                                        : (isDark
                                            ? const Color(0xFFCBD5E1)
                                            : const Color(0xFF334155)),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
          if (widget.dimensions.length > 1)
            InkWell(
              onTap: () => setState(() => _isExpanded = !_isExpanded),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _isExpanded ? '收起更多筛选' : '展开多级筛选 (${widget.dimensions.length}个维度)',
                      style: TextStyle(fontSize: 11, color: theme.hintColor),
                    ),
                    Icon(
                      _isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: theme.hintColor,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
