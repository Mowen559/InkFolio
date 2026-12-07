import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import '../../components/tv_focusable_card.dart';
import 'rule_search_input_manager_page.dart';

/// 设置页中的「隐藏小程序自带搜索框」统一入口卡片（支持全局开关与按小程序独立控制）
class RuleSearchInputSettingsSection extends StatefulWidget {
  final bool isDark;
  final List<HikerRule>? initialRules;

  const RuleSearchInputSettingsSection({
    super.key,
    required this.isDark,
    this.initialRules,
  });

  @override
  State<RuleSearchInputSettingsSection> createState() => _RuleSearchInputSettingsSectionState();
}

class _RuleSearchInputSettingsSectionState extends State<RuleSearchInputSettingsSection> {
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
      if (mounted) setState(() => _rules = loaded);
    } catch (_) {}
  }

  ({String badgeText, bool isActive}) _resolveStatusSummary() {
    final settings = AppSettings.instance;
    if (_rules.isNotEmpty) {
      final hiddenCount = _rules.where((r) => settings.isHideRuleSearchInputForRule(r.title)).length;
      if (hiddenCount == 0) return (badgeText: '全部保留', isActive: false);
      if (hiddenCount == _rules.length) return (badgeText: '全部隐藏', isActive: true);
      return (badgeText: '隐藏 $hiddenCount/${_rules.length}', isActive: true);
    }
    final keepOverrides = settings.ruleHideSearchOverrides.values.where((v) => !v).length;
    final hideOverrides = settings.ruleHideSearchOverrides.values.where((v) => v).length;
    if (settings.hideRuleSearchInput) {
      return (
        badgeText: keepOverrides > 0 ? '全局隐藏 · 保留 $keepOverrides' : '全局隐藏',
        isActive: true,
      );
    }
    if (hideOverrides > 0) return (badgeText: '已隐藏 $hideOverrides 个', isActive: true);
    return (badgeText: '全部保留', isActive: false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final summary = _resolveStatusSummary();

    return TvFocusable(
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.03 : 1.01,
      onTap: () async {
        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => RuleSearchInputManagerPage(initialRules: widget.initialRules),
          ),
        );
        await _loadRules();
      },
      builder: (context, isFocused) {
        final cardBg = isFocused
            ? (widget.isDark
                ? theme.colorScheme.primary.withAlpha(55)
                : theme.colorScheme.primaryContainer.withAlpha(160))
            : (widget.isDark ? theme.colorScheme.surface : Colors.white);
        final cardBorder = isFocused
            ? Border.all(color: theme.colorScheme.primary, width: isTv ? 2.5 : 2.0)
            : Border.all(color: widget.isDark ? Colors.white12 : Colors.grey.withAlpha(50), width: 1.0);

        return Container(
          padding: EdgeInsets.symmetric(horizontal: isTv ? 20 : 16, vertical: isTv ? 14 : 12),
          decoration: BoxDecoration(color: cardBg, borderRadius: BorderRadius.circular(14), border: cardBorder),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isTv ? 12 : 10),
                decoration: BoxDecoration(
                  color: Colors.purple.withAlpha(isFocused ? 50 : 25),
                  borderRadius: BorderRadius.circular(isTv ? 12 : 10),
                ),
                child: Icon(Icons.search_off_rounded, color: Colors.purple, size: isTv ? 28 : 24),
              ),
              SizedBox(width: isTv ? 16 : 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '隐藏小程序自带搜索框',
                      style: TextStyle(
                        fontSize: isTv ? 17 : 15,
                        fontWeight: isFocused ? FontWeight.bold : FontWeight.w600,
                      ),
                    ),
                    SizedBox(height: isTv ? 6 : 4),
                    Text(
                      '可全局隐藏自带搜索框，也可按单个小程序保留（如多源聚合类规则）',
                      style: TextStyle(fontSize: isTv ? 13 : 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: (summary.isActive ? Colors.purple : Colors.grey).withAlpha(24),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  summary.badgeText,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: summary.isActive ? Colors.purple : Colors.grey.shade600,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: theme.hintColor),
            ],
          ),
        );
      },
    );
  }
}
