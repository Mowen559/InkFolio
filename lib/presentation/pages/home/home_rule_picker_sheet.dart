import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../components/hiker_rule_avatar.dart';
import '../rules/editor/deep_app_studio_guide_dialog.dart';
import '../rules/hiker_java_settings.dart';
import '../rules/hiker_rule_editor_page.dart';

/// 首页视界小程序/规则选择器底部弹窗
class HomeRulePickerSheet extends StatelessWidget {
  final List<HikerRule> rules;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onSelectRule;
  final VoidCallback onOpenRulesManager;

  const HomeRulePickerSheet({
    super.key,
    required this.rules,
    required this.currentRule,
    required this.onSelectRule,
    required this.onOpenRulesManager,
  });

  /// 静态调起弹窗便捷方法
  static Future<void> show(
    BuildContext context, {
    required List<HikerRule> rules,
    required HikerRule? currentRule,
    required ValueChanged<HikerRule> onSelectRule,
    required VoidCallback onOpenRulesManager,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => HomeRulePickerSheet(
        rules: rules,
        currentRule: currentRule,
        onSelectRule: (rule) {
          Navigator.of(ctx).pop();
          onSelectRule(rule);
        },
        onOpenRulesManager: () {
          Navigator.of(ctx).pop();
          onOpenRulesManager();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);

    return Container(
      decoration: BoxDecoration(
        color: theme.scaffoldBackgroundColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: theme.dividerColor.withOpacity(0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Row(
              children: [
                const Icon(Icons.layers_rounded, size: 20),
                const SizedBox(width: 8),
                const Text(
                  '切换视界小程序',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
                const Spacer(),
                if (currentRule != null) ...[
                  IconButton(
                    tooltip: '切换执行引擎（Rhino / QuickJS）',
                    icon: const Icon(Icons.memory_rounded, size: 19),
                    onPressed: () {
                      final nav = Navigator.of(context);
                      final rule = currentRule!;
                      nav.pop();
                      showRuleEngineOverrideSheet(nav.context, rule);
                    },
                  ),
                  IconButton(
                    tooltip: '编辑当前规则',
                    icon: const Icon(Icons.edit_outlined, size: 19),
                    onPressed: () {
                      final nav = Navigator.of(context);
                      final rule = currentRule!;
                      if (rule.isDeepApp) {
                        nav.pop();
                        DeepAppStudioGuideDialog.show(nav.context, rule: rule);
                        return;
                      }
                      nav.pop();
                      nav.push(
                        MaterialPageRoute(
                          builder: (_) => HikerRuleEditorPage(initialRule: rule),
                        ),
                      );
                    },
                  ),
                ],
                IconButton(
                  tooltip: '组件仓库与自定义页面',
                  icon: const Icon(Icons.widgets_outlined, size: 19),
                  onPressed: () {
                    final nav = Navigator.of(context);
                    nav.pop();
                    nav.pushNamed('/widget_hub');
                  },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.tune_rounded, size: 18),
                  label: const Text('规则管理'),
                  onPressed: onOpenRulesManager,
                ),
              ],
            ),
            const SizedBox(height: 8),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: mediaQuery.size.height * 0.45,
              ),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: rules.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, idx) {
                  final r = rules[idx];
                  final isSelected = r.id == currentRule?.id;
                  return _buildRuleTile(theme, r, isSelected);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRuleTile(ThemeData theme, HikerRule r, bool isSelected) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => onSelectRule(r),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected ? theme.colorScheme.primary.withOpacity(0.08) : theme.cardColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : theme.dividerColor.withOpacity(0.1),
            width: isSelected ? 1.5 : 0.8,
          ),
        ),
        child: Row(
          children: [
            HikerRuleAvatar(
              rule: r,
              size: 36,
              borderRadius: 18,
              fallback: CircleAvatar(
                radius: 18,
                backgroundColor: isSelected
                    ? theme.colorScheme.primary
                    : theme.colorScheme.surfaceContainerHighest,
                child: Icon(
                  Icons.extension_rounded,
                  size: 18,
                  color: isSelected ? Colors.white : Colors.grey,
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    r.title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                      color: isSelected ? theme.colorScheme.primary : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${r.author.isNotEmpty ? r.author : "默认"} · v${r.version}',
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.hintColor,
                    ),
                  ),
                ],
              ),
            ),
            if (isSelected)
              Icon(
                Icons.check_circle_rounded,
                color: theme.colorScheme.primary,
                size: 20,
              ),
          ],
        ),
      ),
    );
  }
}
