import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import 'hiker_rule_avatar.dart';

/// 负一屏第二栏单选小程序时展示的快捷操作与启动卡片。
class HikerSidebarRulePreviewCard extends StatelessWidget {
  final HikerRule rule;
  final String groupLabel;
  final bool isRunning;
  final VoidCallback onLaunch;
  final VoidCallback onClose;

  const HikerSidebarRulePreviewCard({
    super.key,
    required this.rule,
    required this.groupLabel,
    required this.isRunning,
    required this.onLaunch,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final authorText = rule.author.trim().isEmpty ? '默认作者' : rule.author.trim();
    return Container(
      key: const ValueKey('sidebar_inspected_preview_card'),
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colors.primaryContainer.withOpacity(isDark ? 0.28 : 0.46),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.primary.withOpacity(0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              HikerRuleAvatar(rule: rule, size: 32, borderRadius: 9),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rule.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '$groupLabel · $authorText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, size: 16, color: theme.hintColor),
                tooltip: '收起详情',
                onPressed: onClose,
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              runSpacing: 6,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: (isRunning ? colors.primary : colors.surface).withOpacity(isRunning ? 0.14 : 0.72),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isRunning ? '运行中' : '双击或点打开',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: isRunning ? colors.primary : theme.hintColor,
                    ),
                  ),
                ),
                FilledButton.icon(
                  key: const ValueKey('sidebar_launch_inspected_rule'),
                  onPressed: onLaunch,
                  icon: const Icon(Icons.play_arrow_rounded, size: 15),
                  label: Text(isRunning ? '回到主页' : '立即打开', style: const TextStyle(fontSize: 11.5)),
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    minimumSize: const Size(0, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
