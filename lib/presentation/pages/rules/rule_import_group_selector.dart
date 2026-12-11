import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/market/import/rule_group_recommender.dart';
import '../../../domain/models/rule.dart';
import '../../components/tv_focusable_card.dart';

/// 导入分组预确认结果（用于文件导入与规则仓库新装前选择分组）
class PreImportGroupChoice {
  final String? targetGroup;
  final bool useAutoRecommendation;

  const PreImportGroupChoice({
    required this.targetGroup,
    required this.useAutoRecommendation,
  });
}

/// 小程序导入分组选择与算法推荐展示组件
class RuleImportGroupSelector extends StatelessWidget {
  final List<String> availableGroups;
  final RuleGroupRecommendation? recommendation;
  final String? selectedGroup;
  final bool allowAutoMode;
  final ValueChanged<String?> onGroupSelected;
  final ValueChanged<String>? onGroupCreated;

  const RuleImportGroupSelector({
    super.key,
    required this.availableGroups,
    required this.recommendation,
    required this.selectedGroup,
    this.allowAutoMode = false,
    required this.onGroupSelected,
    this.onGroupCreated,
  });

  /// 弹出导入前分组确认对话框（展示规则标题、算法推荐徽章与可选分组胶囊）
  static Future<PreImportGroupChoice?> showPreImportGroupDialog({
    required BuildContext context,
    required String title,
    required List<HikerRule> previewRules,
    String? badgeLabel,
  }) async {
    final groups = await AppDatabase.instance.getAllRuleGroups();
    final existingRules = await AppDatabase.instance.getAllRuleMetadata();
    if (!context.mounted) return null;

    final rec = RuleGroupRecommender.recommendForBatch(
      previewRules,
      availableGroups: groups,
      existingRules: existingRules,
    );
    final isBatch = previewRules.length > 1;
    String? currentSelected = isBatch ? null : rec.recommendedGroup;
    var displayGroups = List<String>.from(rec.candidateGroups);

    return showDialog<PreImportGroupChoice>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              Icon(Icons.folder_special_rounded, color: Theme.of(ctx).colorScheme.primary),
              const SizedBox(width: 10),
              const Expanded(
                child: Text('确认导入与分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ),
              if (badgeLabel != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Theme.of(ctx).colorScheme.primary.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeLabel,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Theme.of(ctx).colorScheme.primary),
                  ),
                ),
            ],
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isBatch ? '$title（共 ${previewRules.length} 个小程序）' : title,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 12),
                  RuleImportGroupSelector(
                    availableGroups: displayGroups,
                    recommendation: rec,
                    selectedGroup: currentSelected,
                    allowAutoMode: isBatch,
                    onGroupSelected: (g) => setDialogState(() => currentSelected = g),
                    onGroupCreated: (newGrp) => setDialogState(() {
                      displayGroups = RuleGroupRecommender.buildOrderedGroups(
                        [...displayGroups, newGrp],
                        extraGroup: newGrp,
                      );
                      currentSelected = newGrp;
                    }),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('取消')),
            FilledButton.icon(
              onPressed: () => Navigator.of(ctx).pop(
                PreImportGroupChoice(
                  targetGroup: currentSelected,
                  useAutoRecommendation: currentSelected == null,
                ),
              ),
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('确认导入'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _promptCreateCustomGroup(BuildContext context) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final created = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('新建导入分组', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
        content: Form(
          key: formKey,
          child: TextFormField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '分组名称', hintText: '如：精选、主力追剧、常用工具'),
            validator: (val) {
              final t = val?.trim() ?? '';
              if (t.isEmpty) return '分组名称不能为空';
              if (t == '全部') return '「全部」为系统保留名称';
              if (AppDatabase.builtinStandardGroups.contains(t) || availableGroups.contains(t)) {
                return '该分组已存在';
              }
              return null;
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState?.validate() == true) {
                Navigator.of(ctx).pop(controller.text.trim());
              }
            },
            child: const Text('创建并选中'),
          ),
        ],
      ),
    );
    if (created != null && created.isNotEmpty) {
      await AppDatabase.instance.addCustomRuleGroup(created);
      onGroupCreated?.call(created);
      onGroupSelected(created);
    }
  }

  static const String _autoGroupToken = '__auto_group_recommendation__';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rec = recommendation;
    final recommendedGroup = (rec != null && rec.isConfident) ? rec.recommendedGroup : null;
    final baseOrdered = RuleGroupRecommender.buildOrderedGroups(
      [...availableGroups, if (selectedGroup != null) selectedGroup!],
      extraGroup: recommendedGroup,
    );
    // 将算法推荐分组置顶，方便在下拉框中优先选择
    final ordered = recommendedGroup != null && baseOrdered.contains(recommendedGroup)
        ? [recommendedGroup, ...baseOrdered.where((g) => g != recommendedGroup)]
        : baseOrdered;

    final String? dropdownValue = selectedGroup ?? (allowAutoMode ? _autoGroupToken : null);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.folder_outlined, size: 15, color: theme.colorScheme.primary),
            const SizedBox(width: 6),
            const Text('导入到分组', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
            const Spacer(),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              onPressed: () => _promptCreateCustomGroup(context),
              icon: const Icon(Icons.add_rounded, size: 15),
              label: const Text('新建分组', style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
        if (rec != null && rec.isConfident) ...[
          const SizedBox(height: 6),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onGroupSelected(rec.recommendedGroup),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.teal.withOpacity(0.1),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.teal.withOpacity(0.28), width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.auto_awesome_rounded, size: 13, color: Colors.teal),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      '算法推荐：「${rec.recommendedGroup}」（${rec.reason}）',
                      style: const TextStyle(fontSize: 11.5, color: Colors.teal, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 8),
        if (DeviceProfile.isTv(context))
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (allowAutoMode)
                _TvGroupChip(
                  label: '按算法自动归类',
                  selected: selectedGroup == null,
                  onTap: () => onGroupSelected(null),
                ),
              for (final group in ordered)
                _TvGroupChip(
                  label: recommendedGroup == group ? '$group · 推荐' : group,
                  selected: selectedGroup == group,
                  onTap: () => onGroupSelected(group),
                ),
            ],
          )
        else
          DropdownButtonFormField<String>(
          value: dropdownValue,
          isExpanded: true,
          menuMaxHeight: 320,
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 20),
          hint: const Text('请选择导入分组', style: TextStyle(fontSize: 13)),
          decoration: InputDecoration(
            isDense: true,
            filled: true,
            fillColor: isDark ? Colors.white.withOpacity(0.04) : Colors.black.withOpacity(0.025),
            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: theme.dividerColor.withOpacity(0.25)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: theme.dividerColor.withOpacity(0.25)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(10),
              borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.2),
            ),
          ),
          items: [
            if (allowAutoMode)
              const DropdownMenuItem<String>(
                value: _autoGroupToken,
                child: Row(
                  children: [
                    Icon(Icons.auto_awesome_rounded, size: 15, color: Colors.teal),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '按算法自动归类',
                        style: TextStyle(fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ...ordered.map((group) {
              final isRecommended = recommendedGroup == group;
              return DropdownMenuItem<String>(
                value: group,
                child: Row(
                  children: [
                    Icon(
                      isRecommended ? Icons.auto_awesome_rounded : Icons.folder_outlined,
                      size: 15,
                      color: isRecommended ? Colors.teal : theme.hintColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isRecommended ? '$group · 推荐' : group,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isRecommended ? FontWeight.w600 : FontWeight.normal,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
          onChanged: (val) {
            if (val == null) return;
            onGroupSelected(val == _autoGroupToken ? null : val);
          },
        ),
      ],
    );
  }
}

class _TvGroupChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TvGroupChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.04,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? cs.primary.withOpacity(0.16) : cs.surfaceContainerHighest.withOpacity(0.4),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? cs.primary : Theme.of(context).dividerColor.withOpacity(0.3),
            width: selected ? 1.4 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? cs.primary : cs.onSurface,
          ),
        ),
      ),
    );
  }
}
