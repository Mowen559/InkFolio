import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/device/device_profile.dart';
import '../../components/tv_focusable_card.dart';
import 'rule_aggregation_manager_page.dart';

/// 界面与浏览偏好中的多线路聚合与直达播放开关分区
class AggregationSettingsSection extends StatefulWidget {
  final bool isDark;

  const AggregationSettingsSection({super.key, required this.isDark});

  @override
  State<AggregationSettingsSection> createState() => _AggregationSettingsSectionState();
}

class _AggregationSettingsSectionState extends State<AggregationSettingsSection> {
  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_onChanged);
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    final aggEnabled = AppSettings.instance.enableMultiLineAggregation;
    final autoPlayEnabled = AppSettings.instance.autoPlayOnDetailEnter;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildSwitchTile(
          context: context,
          isTv: isTv,
          icon: Icons.bolt_rounded,
          iconColor: Colors.orange.shade700,
          title: '多线路自动聚合模式',
          subtitle: '开启后自动合并影视多条线路，仅展示一套剧集并择优并发起播；默认关闭，可在详情页按规则切换',
          value: aggEnabled,
          onChanged: (val) => AppSettings.instance.setEnableMultiLineAggregation(val),
        ),
        SizedBox(height: isTv ? 14 : 12),
        _buildSwitchTile(
          context: context,
          isTv: isTv,
          icon: Icons.play_circle_outline_rounded,
          iconColor: Colors.blueAccent,
          title: '聚合模式进入详情直接播放',
          subtitle: '开启后进入影视详情自动读取历史进度续播，无进度则默认直接起播第一集',
          value: autoPlayEnabled,
          onChanged: (val) => AppSettings.instance.setAutoPlayOnDetailEnter(val),
        ),
        SizedBox(height: isTv ? 14 : 12),
        _buildManagePerAppTile(context: context, isTv: isTv),
      ],
    );
  }

  Widget _buildManagePerAppTile({required BuildContext context, required bool isTv}) {
    final theme = Theme.of(context);
    final isDark = widget.isDark;
    final enabledCount = AppSettings.instance.ruleAggregationOverrides.values.where((v) => v).length;
    final subtitleText = enabledCount > 0
        ? '已为 $enabledCount 个小程序单独开启；支持全部开启、仅影视动漫开启或按单个开关'
        : '避免小说/漫画/网盘/工具等非影视误判，点击按单个小程序独立开启或关闭';

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const RuleAggregationManagerPage()),
      ),
      builder: (ctx, isFocused) {
        final cardBg = isFocused
            ? (isDark ? theme.colorScheme.primary.withAlpha(55) : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(color: theme.colorScheme.primary, width: isTv ? 2.5 : 2.0)
            : Border.all(color: isDark ? Colors.white12 : Colors.grey.withAlpha(50), width: 1.0);
        return Container(
          padding: EdgeInsets.symmetric(horizontal: isTv ? 20 : 16, vertical: isTv ? 14 : 12),
          decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(14), border: cardBorder),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: Colors.teal.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(Icons.tune_rounded, color: Colors.teal, size: isTv ? 28 : 24),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '按小程序独立管理聚合模式',
                      style: TextStyle(fontSize: isTv ? 17 : 15, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface),
                    ),
                    SizedBox(height: isTv ? 6 : 4),
                    Text(subtitleText, style: TextStyle(fontSize: isTv ? 13 : 12, color: theme.colorScheme.onSurface.withAlpha(140))),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSwitchTile({
    required BuildContext context,
    required bool isTv,
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required bool value,
    required Future<void> Function(bool) onChanged,
  }) {
    final theme = Theme.of(context);
    final isDark = widget.isDark;

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () => onChanged(!value),
      builder: (ctx, isFocused) {
        final cardBg = isFocused
            ? (isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(color: theme.colorScheme.primary, width: isTv ? 2.5 : 2.0)
            : Border.all(
                color: isDark ? Colors.white12 : Colors.grey.withAlpha(50),
                width: 1.0,
              );
        final titleColor = isFocused
            ? (isDark ? Colors.white : theme.colorScheme.primary)
            : theme.colorScheme.onSurface;

        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: isTv ? 20 : 16,
            vertical: isTv ? 14 : 12,
          ),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(14),
            border: cardBorder,
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: iconColor.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(icon, color: iconColor, size: isTv ? 28 : 24),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: isTv ? 17 : 15,
                        fontWeight: isFocused ? FontWeight.bold : FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                    SizedBox(height: isTv ? 6 : 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: isTv ? 13 : 12,
                        color: isFocused
                            ? theme.colorScheme.onSurface.withAlpha(190)
                            : theme.colorScheme.onSurface.withAlpha(140),
                      ),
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
