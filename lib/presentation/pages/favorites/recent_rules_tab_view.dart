import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_rule_avatar.dart';
import '../../components/tv_focusable_card.dart';

/// 最近访问小程序列表页签（默认展示最多 30 个最近打开的小程序）
class RecentRulesTabView extends StatelessWidget {
  final List<({HikerRule rule, int visitedAt})> entries;
  final String? currentRuleId;
  final ValueChanged<HikerRule> onSelectRule;
  final ValueChanged<HikerRule> onRemoveRule;

  const RecentRulesTabView({
    super.key,
    required this.entries,
    required this.currentRuleId,
    required this.onSelectRule,
    required this.onRemoveRule,
  });

  static String formatRelativeVisitTime(int visitedAtMs, {DateTime? now}) {
    if (visitedAtMs <= 0) return '最近访问';
    final current = now ?? DateTime.now();
    final diff = current.difference(DateTime.fromMillisecondsSinceEpoch(visitedAtMs));
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';
    if (diff.inDays < 30) return '${diff.inDays}天前';
    final dt = DateTime.fromMillisecondsSinceEpoch(visitedAtMs);
    return '${dt.month}/${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;

    if (entries.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final tight = constraints.maxHeight < 220;
          return SingleChildScrollView(
            padding: EdgeInsets.all(tight ? 12 : 32),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - (tight ? 24 : 64)).clamp(0.0, double.infinity),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: tight ? 48 : 76,
                      height: tight ? 48 : 76,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: cs.primary.withOpacity(0.08),
                      ),
                      child: Icon(Icons.history_rounded, size: tight ? 24 : 38, color: cs.primary),
                    ),
                    SizedBox(height: tight ? 8 : 16),
                    Text(
                      '暂无最近访问的小程序',
                      style: TextStyle(fontSize: tight ? 14 : 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '在主页打开或切换小程序后，系统将默认保存最近访问的 30 个小程序',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: tight ? 11 : 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(isExpanded ? 20 : 12, 10, isExpanded ? 20 : 12, 2),
          child: Row(
            children: [
              Icon(Icons.schedule_rounded, size: 14, color: theme.hintColor),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '最近访问 ${entries.length} 款 · 默认保留最近 30 个',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final crossCount = w < 300 ? 1 : (w < 520 ? 2 : (w < 780 && !isTv ? 3 : 4));
              return GridView.builder(
                padding: EdgeInsets.symmetric(horizontal: w < 300 ? 10 : (isExpanded ? 20 : 12), vertical: 10),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossCount,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  mainAxisExtent: w < 300 ? 68 : 82,
                ),
                itemCount: entries.length,
            itemBuilder: (ctx, idx) {
              final entry = entries[idx];
              final rule = entry.rule;
              final isActive = currentRuleId != null && rule.id == currentRuleId;
              final rawGroup = (rule.group ?? '').trim();
              final metaPrefix = (rawGroup.isNotEmpty && rawGroup != '默认')
                  ? rawGroup
                  : (rule.author.trim().isNotEmpty ? rule.author.trim() : '');
              final timeText = formatRelativeVisitTime(entry.visitedAt);
              final subtitle = metaPrefix.isNotEmpty ? '$metaPrefix · $timeText' : timeText;

              return TvFocusable(
                onTap: () => onSelectRule(rule),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  decoration: BoxDecoration(
                    color: isActive ? cs.primary.withOpacity(0.08) : cs.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isActive
                          ? cs.primary.withOpacity(0.55)
                          : cs.outlineVariant.withOpacity(0.32),
                      width: isActive ? 1.2 : 0.8,
                    ),
                  ),
                  child: Row(
                    children: [
                      HikerRuleAvatar(rule: rule, size: 42, borderRadius: 10),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    rule.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: isActive ? cs.primary : cs.onSurface,
                                    ),
                                  ),
                                ),
                                if (isActive) ...[
                                  const SizedBox(width: 4),
                                  Container(
                                    width: 6,
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: cs.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, color: theme.hintColor),
                            ),
                          ],
                        ),
                      ),
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => onRemoveRule(rule),
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: Icon(
                            Icons.close_rounded,
                            size: 15,
                            color: theme.hintColor.withOpacity(0.65),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
            },
          ),
        ),
      ],
    );
  }
}
