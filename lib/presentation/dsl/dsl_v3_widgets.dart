import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../components/tv_focusable_card.dart';

part 'dsl_v3_input_widgets_part.dart';

Widget buildDslSectionHeaderWidget(
  BuildContext context,
  Map<String, dynamic> props, {
  String variant = 'default',
  Widget? trailingWidget,
  VoidCallback? onTrailingTap,
}) {
  final theme = Theme.of(context);
  final isDark = theme.brightness == Brightness.dark;
  final title = props['title']?.toString() ?? '';
  final subtitle = props['subtitle']?.toString() ?? '';
  final trailingText = props['trailingText']?.toString() ?? '';
  if (title.isEmpty && trailingWidget == null && trailingText.isEmpty)
    return const SizedBox.shrink();
  final isCategoryMoreRow = variant == 'category-more-row';
  return Padding(
    padding: EdgeInsets.only(
        top: isCategoryMoreRow ? 14 : 10, bottom: isCategoryMoreRow ? 12 : 14),
    child: Row(
      crossAxisAlignment: isCategoryMoreRow
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (title.isNotEmpty)
                Text(title,
                    style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: theme.colorScheme.onSurface,
                        letterSpacing: 0.2)),
              if (subtitle.isNotEmpty) ...[
                if (title.isNotEmpty) const SizedBox(height: 4),
                Text(subtitle,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
              ],
            ],
          ),
        ),
        if (trailingWidget != null) ...[
          const SizedBox(width: 10),
          trailingWidget,
        ] else if (trailingText.isNotEmpty && isCategoryMoreRow) ...[
          const SizedBox(width: 10),
          TvFocusable(
            scaleMultiplier: 1.04,
            borderRadius: BorderRadius.circular(999),
            onTap: onTrailingTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withOpacity(0.10)
                    : Colors.black.withOpacity(0.05),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.12)
                      : Colors.black.withOpacity(0.07),
                  width: 0.8,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    trailingText.replaceAll('>', '').trim(),
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: theme.colorScheme.onSurface.withOpacity(0.82)),
                  ),
                  const SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded,
                      size: 15,
                      color: theme.colorScheme.onSurface.withOpacity(0.72)),
                ],
              ),
            ),
          ),
        ] else if (trailingText.isNotEmpty) ...[
          const SizedBox(width: 10),
          TvFocusable(
            scaleMultiplier: 1.04,
            borderRadius: BorderRadius.circular(8),
            onTap: onTrailingTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Text(trailingText,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: theme.hintColor)),
            ),
          ),
        ],
      ],
    ),
  );
}

class DslV3NavBar extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final String activeKey;
  final bool isBottom;
  final void Function(String key, String label) onSelect;
  final Widget? body;
  final bool expandBody;
  final String presentation;

  const DslV3NavBar({
    super.key,
    required this.items,
    required this.activeKey,
    required this.isBottom,
    required this.onSelect,
    this.body,
    this.expandBody = false,
    this.presentation = '',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final iconLabel = isBottom && presentation == 'icon-label';
    final bar = iconLabel
        ? Row(
            children: [
              for (final it in items)
                Expanded(
                  child: Material(
                    color: '${it['key'] ?? ''}' == activeKey
                        ? theme.colorScheme.surfaceContainerHighest
                            .withOpacity(0.68)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(26),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(26),
                      onTap: () => onSelect('${it['key'] ?? ''}',
                          '${it['label'] ?? it['key'] ?? ''}'),
                      child: SizedBox(
                        height: 52,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (_navIcon('${it['icon'] ?? ''}') != null)
                              Icon(_navIcon('${it['icon'] ?? ''}')!,
                                  size: 19,
                                  color: '${it['key'] ?? ''}' == activeKey
                                      ? theme.colorScheme.onSurface
                                      : theme.colorScheme.onSurfaceVariant),
                            if (_navIcon('${it['icon'] ?? ''}') != null)
                              const SizedBox(height: 2),
                            Text('${it['label'] ?? it['key'] ?? ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: 11,
                                    fontWeight:
                                        '${it['key'] ?? ''}' == activeKey
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                    color: '${it['key'] ?? ''}' == activeKey
                                        ? theme.colorScheme.onSurface
                                        : theme.colorScheme.onSurfaceVariant,
                                    height: 1.1)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          )
        : SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final it in items) ...[
                  Builder(builder: (_) {
                    final key = '${it['key'] ?? ''}';
                    final label = '${it['label'] ?? key}';
                    final active = key == activeKey;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: active,
                        onSelected: (_) => onSelect(key, label),
                      ),
                    );
                  }),
                ],
              ],
            ),
          );
    final styledBar = isBottom
        ? Container(
            padding: EdgeInsets.symmetric(
                horizontal: iconLabel ? 6 : 10, vertical: iconLabel ? 5 : 6),
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: BorderRadius.circular(iconLabel ? 32 : 14),
              border: Border.all(
                  color: theme.dividerColor.withOpacity(iconLabel ? 0.28 : 0.5),
                  width: 0.8),
              boxShadow: iconLabel
                  ? [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.08),
                          blurRadius: 20,
                          offset: const Offset(0, 6))
                    ]
                  : null,
            ),
            child: bar,
          )
        : Container(
            padding: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: theme.dividerColor.withOpacity(0.4)))),
            child: bar,
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: expandBody ? MainAxisSize.max : MainAxisSize.min,
      children: [
        if (!isBottom) styledBar,
        if (!isBottom && body != null) const SizedBox(height: 12),
        if (body != null) (expandBody ? Expanded(child: body!) : body!),
        if (isBottom && body != null) const SizedBox(height: 12),
        if (isBottom) styledBar,
      ],
    );
  }

  static IconData? _navIcon(String name) => switch (name) {
        'home' => Icons.home_outlined,
        'search' => Icons.search_rounded,
        'library' => Icons.library_books_outlined,
        'history' => Icons.history_rounded,
        'discover' => Icons.explore_outlined,
        'profile' => Icons.person_outline_rounded,
        'video' => Icons.video_library_outlined,
        _ => null,
      };
}

class DslV3BottomSheet extends StatelessWidget {
  final Widget child;
  final Widget? footer;
  final bool expanded;
  final double peekHeight;
  final double expandedHeight;
  final bool showHandle;
  final VoidCallback? onDismiss;
  final VoidCallback? onToggle;

  const DslV3BottomSheet({
    super.key,
    required this.child,
    required this.expanded,
    required this.peekHeight,
    required this.expandedHeight,
    required this.showHandle,
    this.footer,
    this.onDismiss,
    this.onToggle,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          final availableHeight =
              constraints.maxHeight.isFinite && constraints.maxHeight > 0
                  ? constraints.maxHeight
                  : MediaQuery.sizeOf(context).height;
          final fraction =
              (expanded ? expandedHeight : peekHeight).clamp(20.0, 96.0) / 100;
          final theme = Theme.of(context);
          return SizedBox(
            width: double.infinity,
            height: availableHeight,
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  key: const ValueKey('dsl-bottom-sheet-backdrop'),
                  behavior: HitTestBehavior.opaque,
                  onTap: onDismiss,
                  child: ColoredBox(color: Colors.black.withOpacity(0.38)),
                ),
                Align(
                  alignment: Alignment.bottomCenter,
                  child: AnimatedContainer(
                    key: ValueKey(expanded
                        ? 'dsl-bottom-sheet-expanded'
                        : 'dsl-bottom-sheet-peek'),
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    width: double.infinity,
                    height: availableHeight * fraction,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surface,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(28)),
                      border: Border.all(
                          color: theme.dividerColor.withOpacity(0.35),
                          width: 0.8),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withOpacity(0.14),
                            blurRadius: 28,
                            offset: const Offset(0, -8))
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (showHandle)
                          GestureDetector(
                            onVerticalDragEnd: (details) {
                              final velocity = details.primaryVelocity ?? 0;
                              if (velocity < -100 && !expanded)
                                onToggle?.call();
                              if (velocity > 100 && expanded) onToggle?.call();
                              if (velocity > 100 && !expanded)
                                onDismiss?.call();
                            },
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: const ValueKey('dsl-bottom-sheet-handle'),
                                onTap: onToggle,
                                child: SizedBox(
                                    height: 27,
                                    child: Center(
                                        child: Container(
                                            width: 38,
                                            height: 4,
                                            decoration: BoxDecoration(
                                                color: theme
                                                    .colorScheme.outlineVariant,
                                                borderRadius:
                                                    BorderRadius.circular(
                                                        99))))),
                              ),
                            ),
                          ),
                        Expanded(
                            child: SingleChildScrollView(
                                physics: const ClampingScrollPhysics(),
                                child: child)),
                        if (footer != null)
                          SafeArea(
                            top: false,
                            child: Container(
                              decoration: BoxDecoration(
                                  border: Border(
                                      top: BorderSide(
                                          color: theme.dividerColor
                                              .withOpacity(0.7)))),
                              child: footer,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );
}

class DslV3ProgressWidget extends StatelessWidget {
  final double value;
  final double max;
  final bool ring;
  final String label;

  const DslV3ProgressWidget(
      {super.key,
      required this.value,
      required this.max,
      required this.ring,
      required this.label});

  @override
  Widget build(BuildContext context) {
    final ratio = max > 0 ? (value / max).clamp(0.0, 1.0) : 0.0;
    final pct = (ratio * 100).round();
    if (ring) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
              width: 40,
              height: 40,
              child: CircularProgressIndicator(value: ratio, strokeWidth: 4)),
          const SizedBox(width: 10),
          Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (label.isNotEmpty)
                  Text(label,
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600)),
                Text('$pct%',
                    style: TextStyle(
                        fontSize: 11.5, color: Theme.of(context).hintColor)),
              ]),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label.isNotEmpty ? label : '进度',
              style:
                  const TextStyle(fontSize: 12, fontWeight: FontWeight.w500)),
          Text('$pct%',
              style:
                  TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        ]),
        const SizedBox(height: 6),
        ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(value: ratio, minHeight: 7)),
      ],
    );
  }
}
