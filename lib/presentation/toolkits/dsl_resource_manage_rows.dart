import 'package:flutter/material.dart';
import '../../core/toolkits/toolkit_models.dart';
import '../../core/toolkits/unified_source_domain.dart';
import '../components/tv_focusable_card.dart';

/// 墨海本体源与能力中枢：媒介域筛选栏与单条源控制行（启停开关 / 优先级上下移 / 来源徽章）
class DslResourceDomainBar extends StatelessWidget {
  final List<ToolkitResourceEntry> entries;
  final String activeDomain;
  final ValueChanged<String> onSelectDomain;

  const DslResourceDomainBar({
    super.key,
    required this.entries,
    required this.activeDomain,
    required this.onSelectDomain,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final counts = <String, int>{};
    for (final e in entries) {
      final dom = e.effectiveDomain;
      counts[dom] = (counts[dom] ?? 0) + 1;
    }
    if (counts.isEmpty) return const SizedBox.shrink();

    Widget chip(String key, String label) {
      final active = activeDomain == key;
      final accent = theme.colorScheme.primary;
      return TvFocusable(
        scaleMultiplier: 1.02,
        showFocusShadow: false,
        showFocusBorder: false,
        borderRadius: BorderRadius.circular(999),
        onTap: () => onSelectDomain(key),
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            color: active
                ? accent
                : (focused ? accent.withOpacity(0.14) : theme.colorScheme.surfaceContainerHighest.withOpacity(0.45)),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: focused && !active ? accent : Colors.transparent, width: 1),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: active ? Colors.white : theme.colorScheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            chip('', '全部域 (${entries.length})'),
            for (final dom in UnifiedSourceDomain.allDomains)
              if ((counts[dom] ?? 0) > 0) ...[
                const SizedBox(width: 6),
                chip(dom, '${UnifiedSourceDomain.labelForDomain(dom)} (${counts[dom]})'),
              ],
          ],
        ),
      ),
    );
  }
}

class DslManagedSourceRow extends StatelessWidget {
  final ToolkitResourceEntry entry;
  final int index;
  final int totalCount;
  final bool checked;
  final String? probeNote;
  final Color cardBg;
  final VoidCallback onToggleSelect;
  final VoidCallback onOpenEdit;
  final ValueChanged<bool> onToggleEnabled;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const DslManagedSourceRow({
    super.key,
    required this.entry,
    required this.index,
    required this.totalCount,
    required this.checked,
    required this.probeNote,
    required this.cardBg,
    required this.onToggleSelect,
    required this.onOpenEdit,
    required this.onToggleEnabled,
    this.onMoveUp,
    this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final originNote = entry.isAppContributed
        ? '来自 · ${entry.ownerAppId.isNotEmpty ? entry.ownerAppId : "规则"}'
        : UnifiedSourceDomain.labelForDomain(entry.effectiveDomain);
    final subLine = [
      entry.badgeLabel,
      originNote,
      if (!entry.enabled) '已停用',
      if (entry.group.isNotEmpty && entry.group != originNote) entry.group,
      if (probeNote != null) probeNote!,
    ].join(' · ');

    return TvFocusable(
      autoFocus: index == 0,
      scaleMultiplier: 1.01,
      showFocusBorder: false,
      showFocusShadow: false,
      borderRadius: BorderRadius.circular(14),
      onTap: onToggleSelect,
      onLongPress: onOpenEdit,
      builder: (_, focused) => AnimatedOpacity(
        duration: const Duration(milliseconds: 140),
        opacity: entry.enabled ? 1.0 : 0.56,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
          decoration: BoxDecoration(
            color: focused
                ? accent.withOpacity(isDark ? 0.18 : 0.08)
                : (checked ? accent.withOpacity(isDark ? 0.12 : 0.05) : cardBg),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused ? accent : (checked ? accent.withOpacity(0.55) : Colors.grey.withOpacity(0.18)),
              width: focused ? 1.5 : (checked ? 1.2 : 0.9),
            ),
          ),
          child: Row(
            children: [
              Icon(
                checked ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                color: (checked || focused) ? accent : Colors.grey,
                size: 19,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.title,
                      style: TextStyle(fontSize: 13.5, fontWeight: (focused || checked) ? FontWeight.w700 : FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subLine,
                      style: TextStyle(fontSize: 11.2, color: theme.textTheme.bodySmall?.color?.withOpacity(0.75)),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              ExcludeFocus(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (index > 0 && onMoveUp != null)
                      IconButton(
                        tooltip: '上移优先级',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                        icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                        onPressed: onMoveUp,
                      ),
                    if (index < totalCount - 1 && onMoveDown != null)
                      IconButton(
                        tooltip: '下移优先级',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints.tightFor(width: 28, height: 28),
                        icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                        onPressed: onMoveDown,
                      ),
                    Transform.scale(
                      scale: 0.76,
                      child: Switch.adaptive(
                        value: entry.enabled,
                        onChanged: onToggleEnabled,
                      ),
                    ),
                    IconButton(
                      tooltip: '编辑资源',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                      icon: Icon(Icons.edit_outlined, size: 17, color: focused ? accent : theme.hintColor),
                      onPressed: onOpenEdit,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
