import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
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
    final isTv = DeviceProfile.isTv(context);

    return Container(
      height: isTv ? 48 : 44,
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int idx = 0; idx < options.length; idx++) ...[
              if (idx > 0) SizedBox(width: isTv ? 10 : 8),
              _buildOptionChip(context, options[idx], isDark, theme, isTv),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildOptionChip(
    BuildContext context,
    FilterOption opt,
    bool isDark,
    ThemeData theme,
    bool isTv,
  ) {
    final isSelected = opt.value == selectedValue;

    return TvFocusable(
      onTap: () => onSelected(opt),
      scaleMultiplier: isTv ? 1.08 : 1.05,
      borderRadius: BorderRadius.circular(isTv ? 22 : 20),
      builder: (ctx, isFocused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 18 : 14,
            vertical: isTv ? 8 : 6,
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
                : (isFocused
                    ? theme.colorScheme.primary.withOpacity(isDark ? 0.25 : 0.15)
                    : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))),
            borderRadius: BorderRadius.circular(isTv ? 22 : 20),
            border: Border.all(
              color: isFocused
                  ? (isSelected ? Colors.white : theme.colorScheme.primary)
                  : (isSelected
                      ? Colors.transparent
                      : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))),
              width: isFocused ? (isTv ? 2.4 : 1.6) : 0.8,
            ),
            boxShadow: (isFocused || isSelected)
                ? [
                    BoxShadow(
                      color: theme.colorScheme.primary.withOpacity(isFocused ? 0.45 : 0.25),
                      blurRadius: isFocused ? (isTv ? 14 : 10) : 8,
                      offset: const Offset(0, 2),
                    )
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isSelected && isTv) ...[
                const Icon(
                  Icons.check_rounded,
                  size: 14,
                  color: Colors.white,
                ),
                const SizedBox(width: 4),
              ],
              Text(
                opt.label,
                style: TextStyle(
                  fontSize: isTv ? 14 : 13,
                  fontWeight: (isSelected || isFocused) ? FontWeight.bold : FontWeight.w500,
                  color: isSelected
                      ? Colors.white
                      : (isFocused
                          ? (isDark ? Colors.white : theme.colorScheme.primary)
                          : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155))),
                ),
              ),
            ],
          ),
        );
      },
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

  /// 解析传统海阔四维筛选规范 (class/area/year/sort 各自绑定标准宏键)
  static List<FilterDimension> parseClassicDimensions({
    required String classNames,
    required String classUrls,
    String? areaNames,
    String? areaUrls,
    String? yearNames,
    String? yearUrls,
    String? sortNames,
    String? sortUrls,
  }) {
    final specs = <(String, String, String?, String?)>[
      ('fyclass', '分类', classNames, classUrls),
      ('fyarea', '地区', areaNames, areaUrls),
      ('fyyear', '年份', yearNames, yearUrls),
      ('fysort', '排序', sortNames, sortUrls),
    ];
    final result = <FilterDimension>[];
    for (final (key, label, rawN, rawU) in specs) {
      final n = rawN?.trim() ?? '';
      final u = rawU?.trim() ?? '';
      if (n.isEmpty || u.isEmpty) continue;
      final names = n.split('&');
      final urls = u.split('&');
      final count = names.length < urls.length ? names.length : urls.length;
      if (count == 0) continue;
      result.add(FilterDimension(
        key: key,
        label: label,
        options: List.generate(
          count,
          (i) => FilterOption(label: names[i].trim(), value: urls[i].trim()),
        ),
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
  bool? _isExpandedManual;
  final Map<String, List<FocusNode>> _focusNodes = {};
  FocusNode? _expandBtnFocusNode;

  @override
  void initState() {
    super.initState();
    _selected = Map.from(widget.initialValues);
    _ensureDefaults();
    _initFocusNodes();
  }

  void _ensureDefaults() {
    for (final dim in widget.dimensions) {
      if (!_selected.containsKey(dim.key) && dim.options.isNotEmpty) {
        _selected[dim.key] = dim.options.first.value;
      }
    }
  }

  void _initFocusNodes() {
    _disposeFocusNodes();
    _expandBtnFocusNode = FocusNode(debugLabel: 'DynamicFilterBar_ExpandBtn');
    for (final dim in widget.dimensions) {
      _focusNodes[dim.key] = List.generate(
        dim.options.length,
        (idx) => FocusNode(debugLabel: 'Filter_${dim.key}_$idx'),
      );
    }
  }

  void _disposeFocusNodes() {
    _expandBtnFocusNode?.dispose();
    _expandBtnFocusNode = null;
    for (final nodes in _focusNodes.values) {
      for (final n in nodes) {
        n.dispose();
      }
    }
    _focusNodes.clear();
  }

  bool _mapEquals(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

  bool _dimsChanged(List<FilterDimension> a, List<FilterDimension> b) {
    if (a.length != b.length) return true;
    for (int i = 0; i < a.length; i++) {
      if (a[i].key != b[i].key || a[i].options.length != b[i].options.length) {
        return true;
      }
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant DynamicFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final dimsChanged = _dimsChanged(oldWidget.dimensions, widget.dimensions);
    if (dimsChanged || !_mapEquals(oldWidget.initialValues, widget.initialValues)) {
      _selected = Map.from(widget.initialValues);
    }
    _ensureDefaults();
    if (dimsChanged) {
      _initFocusNodes();
    }
  }

  @override
  void dispose() {
    _disposeFocusNodes();
    super.dispose();
  }

  void _onOptionSelected(String dimKey, String optionVal) {
    if (_selected[dimKey] == optionVal) return;
    setState(() {
      _selected[dimKey] = optionVal;
    });
    widget.onFilterChanged(Map.unmodifiable(_selected));
  }

  KeyEventResult _handleDimensionKeyEvent({
    required int dimIndex,
    required int optIndex,
    required List<FilterDimension> visibleDimensions,
    required FocusNode node,
    required KeyEvent event,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    // 1. 遥控器方向键【下】：平滑跃迁至下一级维度的当前生效选中项 (防射线脱靶)
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (dimIndex < visibleDimensions.length - 1) {
        final nextDim = visibleDimensions[dimIndex + 1];
        final currentSelectedVal = _selected[nextDim.key];
        int targetIdx = nextDim.options.indexWhere((o) => o.value == currentSelectedVal);
        if (targetIdx < 0) {
          targetIdx = optIndex.clamp(0, nextDim.options.length - 1);
        }
        final targetNodes = _focusNodes[nextDim.key];
        if (targetNodes != null && targetIdx < targetNodes.length) {
          targetNodes[targetIdx].requestFocus();
          return KeyEventResult.handled;
        }
      } else if (widget.dimensions.length > 1 && _expandBtnFocusNode != null) {
        _expandBtnFocusNode!.requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // 2. 遥控器方向键【上】：平滑跃迁至上一级维度的当前生效选中项
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (dimIndex > 0) {
        final prevDim = visibleDimensions[dimIndex - 1];
        final currentSelectedVal = _selected[prevDim.key];
        int targetIdx = prevDim.options.indexWhere((o) => o.value == currentSelectedVal);
        if (targetIdx < 0) {
          targetIdx = optIndex.clamp(0, prevDim.options.length - 1);
        }
        final targetNodes = _focusNodes[prevDim.key];
        if (targetNodes != null && targetIdx < targetNodes.length) {
          targetNodes[targetIdx].requestFocus();
          return KeyEventResult.handled;
        }
      }
      // 首行继续往上，放行交由 Flutter 原生定向过渡到顶栏搜索框或返回键
      return KeyEventResult.ignored;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.dimensions.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    // TV 大屏或桌面展开窗口默认全量展示所有分级维度；手机竖屏紧凑窗口遵循折叠手势
    final bool isExpanded = _isExpandedManual ?? (isTv || widget.dimensions.length <= 1);
    final visibleDimensions = isExpanded || widget.dimensions.length <= 1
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
      padding: EdgeInsets.symmetric(vertical: isTv ? 8 : 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int d = 0; d < visibleDimensions.length; d++)
            _buildDimensionRow(
              dimIndex: d,
              dim: visibleDimensions[d],
              visibleDimensions: visibleDimensions,
              theme: theme,
              isDark: isDark,
              isTv: isTv,
            ),
          if (widget.dimensions.length > 1)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              child: Center(
                child: TvFocusable(
                  focusNode: _expandBtnFocusNode,
                  onTap: () => setState(() => _isExpandedManual = !isExpanded),
                  borderRadius: BorderRadius.circular(12),
                  scaleMultiplier: 1.04,
                  onCustomKeyEvent: (node, event) {
                    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      final lastDim = visibleDimensions.last;
                      final val = _selected[lastDim.key];
                      int idx = lastDim.options.indexWhere((o) => o.value == val);
                      if (idx < 0) idx = 0;
                      final targetNodes = _focusNodes[lastDim.key];
                      if (targetNodes != null && idx < targetNodes.length) {
                        targetNodes[idx].requestFocus();
                        return KeyEventResult.handled;
                      }
                    }
                    return KeyEventResult.ignored;
                  },
                  builder: (ctx, isFocused) {
                    return Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isTv ? 20 : 14,
                        vertical: isTv ? 6 : 4,
                      ),
                      decoration: BoxDecoration(
                        color: isFocused
                            ? theme.colorScheme.primary.withOpacity(isDark ? 0.30 : 0.15)
                            : (isDark ? Colors.white.withOpacity(0.04) : Colors.black.withOpacity(0.03)),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isFocused
                              ? theme.colorScheme.primary
                              : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                          width: isFocused ? (isTv ? 2.0 : 1.4) : 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isExpanded ? '收起更多分级菜单' : '展开多级分级菜单 (${widget.dimensions.length}个维度)',
                            style: TextStyle(
                              fontSize: isTv ? 13 : 11,
                              fontWeight: isFocused ? FontWeight.bold : FontWeight.normal,
                              color: isFocused ? (isDark ? Colors.white : theme.colorScheme.primary) : theme.hintColor,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            isExpanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                            size: isTv ? 18 : 16,
                            color: isFocused ? (isDark ? Colors.white : theme.colorScheme.primary) : theme.hintColor,
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDimensionRow({
    required int dimIndex,
    required FilterDimension dim,
    required List<FilterDimension> visibleDimensions,
    required ThemeData theme,
    required bool isDark,
    required bool isTv,
  }) {
    final currentVal = _selected[dim.key] ??
        (dim.options.isNotEmpty ? dim.options.first.value : '');
    final nodes = _focusNodes[dim.key];

    return Padding(
      padding: EdgeInsets.symmetric(vertical: isTv ? 3 : 2),
      child: SizedBox(
        height: isTv ? 44 : 36,
        child: Row(
          children: [
            if (dim.label.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(left: 10, right: 6),
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: isTv ? 8 : 6, vertical: 3),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withOpacity(isDark ? 0.20 : 0.10),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    dim.label,
                    style: TextStyle(
                      fontSize: isTv ? 12.5 : 11.5,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int optIdx = 0; optIdx < dim.options.length; optIdx++) ...[
                      if (optIdx > 0) SizedBox(width: isTv ? 8 : 6),
                      _buildDimensionOption(
                        dimIndex: dimIndex,
                        optIndex: optIdx,
                        dim: dim,
                        opt: dim.options[optIdx],
                        currentVal: currentVal,
                        visibleDimensions: visibleDimensions,
                        focusNode: (nodes != null && optIdx < nodes.length) ? nodes[optIdx] : null,
                        theme: theme,
                        isDark: isDark,
                        isTv: isTv,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDimensionOption({
    required int dimIndex,
    required int optIndex,
    required FilterDimension dim,
    required FilterOption opt,
    required String currentVal,
    required List<FilterDimension> visibleDimensions,
    required FocusNode? focusNode,
    required ThemeData theme,
    required bool isDark,
    required bool isTv,
  }) {
    final isSelected = opt.value == currentVal;

    return TvFocusable(
      focusNode: focusNode,
      onTap: () => _onOptionSelected(dim.key, opt.value),
      scaleMultiplier: isTv ? 1.08 : 1.05,
      borderRadius: BorderRadius.circular(isTv ? 20 : 16),
      onCustomKeyEvent: (node, event) => _handleDimensionKeyEvent(
        dimIndex: dimIndex,
        optIndex: optIndex,
        visibleDimensions: visibleDimensions,
        node: node,
        event: event,
      ),
      builder: (ctx, isFocused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 16 : 11,
            vertical: isTv ? 7 : 4,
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
                : (isFocused
                    ? theme.colorScheme.primary.withOpacity(isDark ? 0.28 : 0.16)
                    : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))),
            borderRadius: BorderRadius.circular(isTv ? 20 : 16),
            border: Border.all(
              color: isFocused
                  ? (isSelected ? Colors.white : theme.colorScheme.primary)
                  : (isSelected
                      ? theme.colorScheme.primary
                      : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))),
              width: isFocused ? (isTv ? 2.4 : 1.8) : (isSelected ? 1.2 : 0.8),
            ),
            boxShadow: (isFocused || isSelected)
                ? [
                    BoxShadow(
                      color: theme.colorScheme.primary.withOpacity(isFocused ? 0.45 : 0.25),
                      blurRadius: isFocused ? (isTv ? 12 : 8) : 6,
                      offset: const Offset(0, 1.5),
                    )
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (isSelected && isTv) ...[
                const Icon(
                  Icons.check_rounded,
                  size: 13,
                  color: Colors.white,
                ),
                const SizedBox(width: 3),
              ],
              Text(
                opt.label,
                style: TextStyle(
                  fontSize: isTv ? 13.5 : 12,
                  fontWeight: (isSelected || isFocused) ? FontWeight.bold : FontWeight.w500,
                  color: isSelected
                      ? Colors.white
                      : (isFocused
                          ? (isDark ? Colors.white : theme.colorScheme.primary)
                          : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155))),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
