import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';

/// 聚合与自动播放管理页顶部的「全局策略」分组卡片
class AggregationGlobalPolicyCard extends StatelessWidget {
  final bool hasActiveAggregation;

  const AggregationGlobalPolicyCard({
    super.key,
    required this.hasActiveAggregation,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final aggEnabled = AppSettings.instance.enableMultiLineAggregation;
    final autoPlayEnabled = AppSettings.instance.autoPlayOnDetailEnter;

    final autoPlaySubtitle = hasActiveAggregation
        ? '进入详情页时自动续播，无记录则播第 1 集'
        : '仅在多线路聚合开启时生效（当前未启用）';

    return Container(
      decoration: BoxDecoration(
        color: isDark ? cs.surfaceContainerLow : cs.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: cs.outlineVariant.withOpacity(isDark ? 0.28 : 0.45),
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _PolicySwitchRow(
            icon: Icons.bolt_rounded,
            iconColor: Colors.orange.shade700,
            title: '默认开启多线路聚合',
            subtitle: '合并多条播放线路，只展示一套选集',
            value: aggEnabled,
            isTv: isTv,
            onChanged: (v) => AppSettings.instance.setEnableMultiLineAggregation(v),
          ),
          Divider(
            height: 1,
            thickness: 0.6,
            indent: isTv ? 64 : 58,
            endIndent: 14,
            color: cs.outlineVariant.withOpacity(isDark ? 0.22 : 0.35),
          ),
          _PolicySwitchRow(
            icon: Icons.play_circle_outline_rounded,
            iconColor: Colors.blueAccent,
            title: '进入详情自动起播',
            subtitle: autoPlaySubtitle,
            value: autoPlayEnabled,
            isTv: isTv,
            onChanged: (v) => AppSettings.instance.setAutoPlayOnDetailEnter(v),
          ),
        ],
      ),
    );
  }
}

class _PolicySwitchRow extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool value;
  final bool isTv;
  final ValueChanged<bool> onChanged;

  const _PolicySwitchRow({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.isTv,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: isTv ? 1.015 : 1.0,
      showFocusShadow: false,
      onTap: () => onChanged(!value),
      builder: (ctx, isFocused) {
        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 18 : 14,
            vertical: isTv ? 12 : 10,
          ),
          decoration: BoxDecoration(
            color: isFocused
                ? (isDark ? cs.primary.withAlpha(45) : cs.primaryContainer.withAlpha(120))
                : Colors.transparent,
            border: isFocused
                ? Border.all(color: cs.primary, width: isTv ? 2.5 : 1.5)
                : null,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Container(
                width: isTv ? 40 : 36,
                height: isTv ? 40 : 36,
                decoration: BoxDecoration(
                  color: iconColor.withOpacity(isFocused ? 0.2 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: isTv ? 22 : 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: isTv ? 16 : 14.5,
                        fontWeight: FontWeight.w600,
                        color: isFocused ? (isDark ? Colors.white : cs.primary) : cs.onSurface,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: isTv ? 12.5 : 12,
                        color: cs.onSurface.withOpacity(isFocused ? 0.8 : 0.6),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Switch(value: value, onChanged: onChanged),
            ],
          ),
        );
      },
    );
  }
}
