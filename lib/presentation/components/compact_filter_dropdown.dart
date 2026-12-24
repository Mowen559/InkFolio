import 'package:flutter/material.dart';

typedef CompactFilterOption<T> = ({T value, String label, int? count, IconData? icon});

/// 跨模块通用的紧凑型下拉筛选选择器（取代小屏下需横向滚动的胶囊条）。
class CompactFilterDropdown<T> extends StatelessWidget {
  final Key? buttonKey;
  final T selectedValue;
  final List<CompactFilterOption<T>> options;
  final String prefix;
  final bool showPrefix;
  final bool showCount;
  final bool borderless;
  final double height;
  final IconData icon;
  final String tooltip;
  final ValueChanged<T> onSelected;
  final VoidCallback? onReset;
  final Widget? trailing;
  final EdgeInsetsGeometry padding;

  const CompactFilterDropdown({
    super.key,
    this.buttonKey,
    required this.selectedValue,
    required this.options,
    required this.prefix,
    this.showPrefix = true,
    this.showCount = true,
    this.borderless = false,
    this.height = 31,
    this.icon = Icons.folder_open_rounded,
    this.tooltip = '切换筛选选项',
    required this.onSelected,
    this.onReset,
    this.trailing,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final active = options.firstWhere(
      (o) => o.value == selectedValue,
      orElse: () => options.isNotEmpty
          ? options.first
          : (value: selectedValue, label: '全部', count: null, icon: null),
    );
    final labelPart = (showPrefix && prefix.trim().isNotEmpty)
        ? '$prefix: ${active.label}'
        : active.label;
    final displayText = (showCount && active.count != null)
        ? '$labelPart (${active.count})'
        : labelPart;

    return Padding(
      padding: padding,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: PopupMenuButton<T>(
              key: buttonKey,
              initialValue: selectedValue,
              onSelected: onSelected,
              tooltip: tooltip,
              itemBuilder: (_) => [
                for (final opt in options)
                  PopupMenuItem<T>(
                    value: opt.value,
                    height: 38,
                    child: Row(
                      children: [
                        Icon(
                          opt.value == selectedValue ? Icons.check_rounded : (opt.icon ?? icon),
                          size: 16,
                          color: opt.value == selectedValue ? colors.primary : theme.hintColor,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            opt.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: opt.value == selectedValue ? FontWeight.w700 : FontWeight.w500,
                            ),
                          ),
                        ),
                        if (opt.count != null)
                          Text('${opt.count}', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                      ],
                    ),
                  ),
              ],
              child: Container(
                height: height,
                padding: EdgeInsets.symmetric(horizontal: borderless ? 6 : 8),
                decoration: borderless
                    ? null
                    : BoxDecoration(
                        color: colors.surfaceContainerHighest.withOpacity(isDark ? 0.36 : 0.56),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                        ),
                      ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: colors.primary),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        displayText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(Icons.arrow_drop_down_rounded, size: 18, color: theme.hintColor),
                  ],
                ),
              ),
            ),
          ),
          if (onReset != null) ...[
            const SizedBox(width: 4),
            InkWell(
              onTap: onReset,
              borderRadius: BorderRadius.circular(6),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text('重置', style: TextStyle(fontSize: 11, color: colors.primary)),
              ),
            ),
          ],
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
        ],
      ),
    );
  }
}
