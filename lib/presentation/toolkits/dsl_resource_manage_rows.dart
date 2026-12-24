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
  final VoidCallback? onRevokeGrant;
  final VoidCallback? onTestResolve;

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
    this.onRevokeGrant,
    this.onTestResolve,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final isDark = theme.brightness == Brightness.dark;
    final subParts = <String>[
      if (entry.isAppContributed) ...[
        '自带通道',
        if (entry.ownerAppId.isNotEmpty) entry.ownerAppId,
      ] else ...[
        entry.badgeLabel,
        UnifiedSourceDomain.labelForDomain(entry.effectiveDomain),
      ],
      if (!entry.enabled) '已停用',
      if (entry.group.isNotEmpty &&
          entry.group != UnifiedSourceDomain.labelForDomain(entry.effectiveDomain) &&
          !entry.isAppContributed)
        entry.group,
      if (entry.supportedPlatforms.isNotEmpty) entry.supportedPlatforms.join(','),
      if (probeNote != null) probeNote!,
    ];
    final subLine = subParts.join(' · ');

    final roleLabels = <String>{
      for (final r in entry.effectiveRoles)
        if (UnifiedSourceDomain.shortLabelForRole(r).isNotEmpty) UnifiedSourceDomain.shortLabelForRole(r),
    }.take(2).toList(growable: false);
    final kindLabel = roleLabels.isEmpty ? UnifiedSourceDomain.shortLabelForKind(entry.kind) : '';
    final displayBadges = roleLabels.isNotEmpty ? roleLabels : (kindLabel.isNotEmpty ? [kindLabel] : const <String>[]);
    final isOverridden =
        entry.overriddenUrl.trim().isNotEmpty || entry.backupUrls.isNotEmpty || entry.proxyEnabled;
    final isShared = entry.isAppContributed && entry.sharedToPool;
    final missingPlatforms = entry.kind == 'audio_custom_script' && entry.supportedPlatforms.isEmpty;

    Widget microBadge(String text, Color color) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1),
          decoration: BoxDecoration(
            color: color.withOpacity(isDark ? 0.20 : 0.10),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Text(
            text,
            style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: color, height: 1.25),
          ),
        );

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
                    if (displayBadges.isNotEmpty || isOverridden || isShared || missingPlatforms) ...[
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 4,
                        runSpacing: 2,
                        children: [
                          for (final lbl in displayBadges)
                            microBadge(lbl, lbl == '直播' ? Colors.teal.shade600 : (lbl == '解析' ? Colors.deepPurple.shade400 : accent)),
                          if (missingPlatforms) microBadge('未探测到平台', Colors.amber.shade800),
                          if (isOverridden) microBadge('已覆写', Colors.amber.shade700),
                          if (isShared) microBadge('已共享', Colors.teal.shade600),
                        ],
                      ),
                    ],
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
                    if (onTestResolve != null)
                      IconButton(
                        tooltip: '试解析一首测试曲目',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                        icon: Icon(Icons.play_circle_outline_rounded, size: 17, color: accent),
                        onPressed: onTestResolve,
                      ),
                    if (onRevokeGrant != null)
                      IconButton(
                        tooltip: '取消授权（不影响公共源池）',
                        visualDensity: VisualDensity.compact,
                        constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                        icon: Icon(Icons.link_off_rounded, size: 17, color: Colors.orange.shade700),
                        onPressed: onRevokeGrant,
                      ),
                    IconButton(
                      tooltip: entry.isAppContributed ? '管理通道覆写' : '编辑资源',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints.tightFor(width: 30, height: 30),
                      icon: Icon(
                        entry.isAppContributed ? Icons.tune_rounded : Icons.edit_outlined,
                        size: 17,
                        color: focused ? accent : theme.hintColor,
                      ),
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
