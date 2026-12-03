import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import '../../components/tv_focusable_card.dart';
import 'rule_aggregation_manager_page.dart';

/// 设置页中的「多线路聚合与自动播放」统一入口卡片
class AggregationSettingsSection extends StatefulWidget {
  final bool isDark;
  final List<HikerRule>? initialRules;

  const AggregationSettingsSection({
    super.key,
    required this.isDark,
    this.initialRules,
  });

  @override
  State<AggregationSettingsSection> createState() => _AggregationSettingsSectionState();
}

class _AggregationSettingsSectionState extends State<AggregationSettingsSection> {
  List<HikerRule> _rules = const [];

  @override
  void initState() {
    super.initState();
    AppSettings.instance.addListener(_onChanged);
    RuleImportService.changeNotifier.addListener(_loadRules);
    if (widget.initialRules != null) {
      _rules = List<HikerRule>.from(widget.initialRules!);
    } else {
      _loadRules();
    }
  }

  @override
  void dispose() {
    AppSettings.instance.removeListener(_onChanged);
    RuleImportService.changeNotifier.removeListener(_loadRules);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadRules() async {
    if (widget.initialRules != null) return;
    try {
      final loaded = await AppDatabase.instance.getAllRules();
      if (mounted) {
        setState(() => _rules = loaded);
      }
    } catch (_) {}
  }

  ({String badgeText, bool isActive}) _resolveStatusSummary() {
    final settings = AppSettings.instance;
    if (_rules.isNotEmpty) {
      final enabledCount = _rules.where((r) => settings.isAggregationEnabledForRule(r.title)).length;
      if (enabledCount == 0) {
        return (badgeText: '已关闭', isActive: false);
      }
      if (enabledCount == _rules.length) {
        return (badgeText: '全部开启', isActive: true);
      }
      return (badgeText: '已开启 $enabledCount 个', isActive: true);
    }

    final globalAgg = settings.enableMultiLineAggregation;
    final overrides = settings.ruleAggregationOverrides.values;
    final overrideOn = overrides.where((v) => v).length;
    final overrideOff = overrides.where((v) => !v).length;
    if (globalAgg) {
      return (
        badgeText: overrideOff > 0 ? '全局开 · 例外 $overrideOff' : '全局开启',
        isActive: true,
      );
    }
    if (overrideOn > 0) {
      return (badgeText: '已开启 $overrideOn 个', isActive: true);
    }
    return (badgeText: '已关闭', isActive: false);
  }

  Future<void> _openManagerPage() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => RuleAggregationManagerPage(initialRules: widget.initialRules),
      ),
    );
    await _loadRules();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = widget.isDark;
    final isTv = DeviceProfile.isTv(context);
    final status = _resolveStatusSummary();
    final accentColor = status.isActive ? Colors.orange.shade700 : Colors.grey;

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: _openManagerPage,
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
            vertical: isTv ? 16 : 14,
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
                  color: Colors.orange.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(
                  Icons.bolt_rounded,
                  color: Colors.orange.shade700,
                  size: isTv ? 28 : 24,
                ),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '多线路聚合与自动播放',
                      style: TextStyle(
                        fontSize: isTv ? 17 : 15,
                        fontWeight: isFocused ? FontWeight.bold : FontWeight.w600,
                        color: titleColor,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: isTv ? 5 : 3),
                    Text(
                      '合并多条播放源，统一管理默认聚合、自动起播与单个小程序开关',
                      style: TextStyle(
                        fontSize: isTv ? 13 : 12,
                        color: isFocused
                            ? theme.colorScheme.onSurface.withAlpha(190)
                            : theme.colorScheme.onSurface.withAlpha(140),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: EdgeInsets.symmetric(
                  horizontal: isTv ? 9 : 7,
                  vertical: isTv ? 4 : 3,
                ),
                decoration: BoxDecoration(
                  color: accentColor.withAlpha(isFocused ? 40 : 22),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  status.badgeText,
                  style: TextStyle(
                    fontSize: isTv ? 11.5 : 11,
                    fontWeight: FontWeight.w600,
                    color: accentColor,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                size: isTv ? 24 : 20,
                color: isFocused
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurface.withAlpha(100),
              ),
            ],
          ),
        );
      },
    );
  }
}
