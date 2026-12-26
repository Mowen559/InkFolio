part of 'native_workshop_tile.dart';

class _FloatingCategoriesBar extends StatelessWidget {
  final Map<String, dynamic> spec;
  final void Function(String url, String title)? onOpenUrl;

  const _FloatingCategoriesBar({required this.spec, this.onOpenUrl});

  @override
  Widget build(BuildContext context) {
    final rawGroups = spec['groups'];
    if (rawGroups is! List) return const SizedBox.shrink();
    final groups = <Map<String, dynamic>>[];
    for (final g in rawGroups) {
      if (g is Map) {
        final m = Map<String, dynamic>.from(g);
        final items = m['items'];
        if (items is List && items.isNotEmpty) groups.add(m);
      }
    }
    if (groups.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final rowHeight =
        (spec['rowHeight'] is num ? (spec['rowHeight'] as num).toDouble() : 44.0).clamp(32.0, 64.0);
    final maxHeight =
        (spec['maxHeight'] is num ? (spec['maxHeight'] as num).toDouble() : 220.0).clamp(rowHeight, 400.0);
    final isBottom = spec['position']?.toString() == 'bottom';
    return Padding(
      padding: EdgeInsets.only(top: isBottom ? 0 : 4, bottom: isBottom ? 4 : 0),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final group in groups) _buildGroup(context, theme, group, rowHeight),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGroup(
    BuildContext context,
    ThemeData theme,
    Map<String, dynamic> group,
    double rowHeight,
  ) {
    final title = group['title']?.toString().trim() ?? '';
    final selected = group['selected']?.toString() ?? '';
    final rawItems = group['items'];
    if (rawItems is! List) return const SizedBox.shrink();
    final items = <Map<String, dynamic>>[];
    for (final it in rawItems) {
      if (it is Map) items.add(Map<String, dynamic>.from(it));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    final isDark = theme.brightness == Brightness.dark;
    return SizedBox(
      height: rowHeight,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (title.isNotEmpty)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 88),
              child: Padding(
                padding: const EdgeInsets.only(left: 12, right: 4),
                child: Text(
                  title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.only(left: title.isEmpty ? 12 : 2, right: 12),
              itemCount: items.length,
              itemBuilder: (ctx, i) {
                final item = items[i];
                final id = item['id']?.toString() ?? '';
                final label = item['title']?.toString().trim() ?? '';
                if (label.isEmpty) return const SizedBox.shrink();
                final isSelected = id == selected;
                final url = (item['actionUrl'] ?? item['url'] ?? '').toString().trim();
                return Padding(
                  padding: const EdgeInsets.only(right: 8, top: 3, bottom: 3),
                  child: TvFocusable(
                    onTap: () {
                      if (isSelected || url.isEmpty || url == 'hiker://empty') return;
                      onOpenUrl?.call(url, label);
                    },
                    borderRadius: BorderRadius.circular(16),
                    scaleMultiplier: 1.03,
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 180),
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? theme.colorScheme.primary
                            : (isDark
                                ? theme.colorScheme.surfaceContainerHigh.withAlpha(150)
                                : theme.colorScheme.surfaceContainerHighest.withAlpha(170)),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isSelected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.outlineVariant.withAlpha(isDark ? 70 : 120),
                        ),
                      ),
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                          color: isSelected ? theme.colorScheme.onPrimary : theme.colorScheme.onSurfaceVariant,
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
    );
  }
}
