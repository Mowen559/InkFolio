import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';

/// 小程序规则分组治理弹窗与底板集合
///
/// 专职负责调整分组底板、新建自定义分组与管理/安全删除分组弹窗。
class RuleGroupDialogs {
  RuleGroupDialogs._();

  /// 调整小程序分组底板
  static Future<void> showChangeGroupSheet({
    required BuildContext context,
    required HikerRule rule,
    required List<String> availableGroups,
    required Future<void> Function() onReloadRules,
    required void Function(String newGroup) onSelectGroup,
  }) async {
    final currentGroup = (rule.group ?? '').trim().isEmpty ? '默认' : rule.group!.trim();
    final allGroups = await AppDatabase.instance.getAllRuleGroups();
    if (!context.mounted) return;

    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _buildHeaderIcon(ctx, Icons.drive_file_move_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('调整小程序分组', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        const SizedBox(height: 2),
                        Text(
                          rule.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
                        ),
                      ],
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await showCreateGroupDialog(
                        context: context,
                        availableGroups: availableGroups,
                        initialRuleToMove: rule,
                        onReloadRules: onReloadRules,
                        onGroupCreated: onSelectGroup,
                      );
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('新建分组'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '选择目标分组：',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(ctx).hintColor),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: allGroups.map((g) {
                  final isCurrent = g == currentGroup;
                  return ChoiceChip(
                    avatar: isCurrent ? const Icon(Icons.check, size: 16) : null,
                    label: Text(g),
                    selected: isCurrent,
                    onSelected: (selected) async {
                      if (selected && !isCurrent) {
                        Navigator.of(ctx).pop();
                        await _updateRuleGroup(context, rule, g, onReloadRules);
                      }
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
      ),
    );
  }

  static Future<void> _updateRuleGroup(
    BuildContext context,
    HikerRule rule,
    String newGroup,
    Future<void> Function() onReloadRules,
  ) async {
    await AppDatabase.instance.updateRuleGroup(rule.id, newGroup);
    await onReloadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('已将「${rule.title}」移动到分组「$newGroup」'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  /// 新建小程序分组对话框
  static Future<void> showCreateGroupDialog({
    required BuildContext context,
    required List<String> availableGroups,
    HikerRule? initialRuleToMove,
    required Future<void> Function() onReloadRules,
    required void Function(String groupName) onGroupCreated,
  }) async {
    final controller = TextEditingController();
    final formKey = GlobalKey<FormState>();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            _buildHeaderIcon(ctx, Icons.create_new_folder_outlined),
            const SizedBox(width: 12),
            const Text('新建小程序分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: controller,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: '分组名称',
                  hintText: '如：精选、学习、备用影视等',
                ),
                validator: (val) {
                  final text = val?.trim() ?? '';
                  if (text.isEmpty) return '分组名称不能为空';
                  if (text == '全部') return '「全部」为系统保留名称';
                  if (AppDatabase.builtinStandardGroups.contains(text)) return '与内置标准分组重名';
                  if (availableGroups.contains(text)) return '该分组已存在';
                  return null;
                },
              ),
              if (initialRuleToMove != null) ...[
                const SizedBox(height: 12),
                Text(
                  '新建后将自动把「${initialRuleToMove.title}」移动至该分组',
                  style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              if (formKey.currentState?.validate() != true) return;
              final groupName = controller.text.trim();
              Navigator.of(ctx).pop();

              final success = await AppDatabase.instance.addCustomRuleGroup(groupName);
              if (success) {
                if (initialRuleToMove != null) {
                  await AppDatabase.instance.updateRuleGroup(initialRuleToMove.id, groupName);
                }
                await onReloadRules();
                onGroupCreated(groupName);
                RuleImportService.changeNotifier.notifyRuleChanged();
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      initialRuleToMove != null
                          ? '已新建分组「$groupName」并移动「${initialRuleToMove.title}」'
                          : '已新建分组「$groupName」',
                    ),
                  ),
                );
              }
            },
            child: const Text('创建'),
          ),
        ],
      ),
    );
  }

  /// 管理小程序分组面板
  static Future<void> showGroupManagementDialog({
    required BuildContext context,
    required List<String> Function() availableGroupsProvider,
    required int Function(String group) countRulesInGroup,
    required Future<void> Function() onReloadRules,
    required void Function(String groupName) onGroupCreated,
  }) async {
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final groups = availableGroupsProvider();
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: Row(
              children: [
                _buildHeaderIcon(ctx, Icons.tune_rounded),
                const SizedBox(width: 12),
                const Text('管理小程序分组', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ],
            ),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.primary.withOpacity(0.06),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '内置硬性标准分组（影视、小说、漫画、听书、工具、默认）受保护不可删除；删除自定义分组时，其关联小程序会自动迁移至「默认」分组，绝不丢失数据。',
                        style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor, height: 1.4),
                      ),
                    ),
                    const SizedBox(height: 14),
                    ...groups.map((group) => _buildGroupRow(
                          context: context,
                          dialogCtx: ctx,
                          group: group,
                          count: countRulesInGroup(group),
                          onReloadRules: onReloadRules,
                          onRefreshDialog: () => setDialogState(() {}),
                        )),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        Navigator.of(ctx).pop();
                        await showCreateGroupDialog(
                          context: context,
                          availableGroups: groups,
                          onReloadRules: onReloadRules,
                          onGroupCreated: onGroupCreated,
                        );
                      },
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新建自定义分组'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('完成')),
            ],
          );
        },
      ),
    );
  }

  static Widget _buildGroupRow({
    required BuildContext context,
    required BuildContext dialogCtx,
    required String group,
    required int count,
    required Future<void> Function() onReloadRules,
    required VoidCallback onRefreshDialog,
  }) {
    final isBuiltin = AppDatabase.builtinStandardGroups.contains(group);
    final theme = Theme.of(dialogCtx);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            isBuiltin ? Icons.lock_outline_rounded : Icons.folder_outlined,
            size: 18,
            color: isBuiltin ? theme.hintColor : theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              group,
              style: TextStyle(fontWeight: isBuiltin ? FontWeight.bold : FontWeight.w500, fontSize: 14),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: theme.dividerColor.withOpacity(0.1),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text('$count 个小程序', style: TextStyle(fontSize: 11, color: theme.hintColor)),
          ),
          const SizedBox(width: 8),
          if (isBuiltin)
            Tooltip(
              message: '内置标准分组不可删除',
              child: Icon(Icons.shield_outlined, size: 16, color: theme.hintColor.withOpacity(0.5)),
            )
          else
            IconButton(
              icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
              tooltip: '删除此自定义分组',
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              onPressed: () => _confirmDeleteCustomGroup(
                context: context,
                group: group,
                count: count,
                onReloadRules: onReloadRules,
                onRefreshDialog: onRefreshDialog,
              ),
            ),
        ],
      ),
    );
  }

  static Future<void> _confirmDeleteCustomGroup({
    required BuildContext context,
    required String group,
    required int count,
    required Future<void> Function() onReloadRules,
    required VoidCallback onRefreshDialog,
  }) async {
    bool deleteWithRules = false;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (subCtx) => StatefulBuilder(
        builder: (dialogCtx, setSubState) => AlertDialog(
          title: const Text('删除分组确认'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('确定要删除分组「$group」吗？'),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: deleteWithRules,
                title: Text(
                  '同时彻底删除该分组下的所有 $count 个小程序',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.redAccent),
                ),
                subtitle: Text(
                  deleteWithRules ? '⚠️ 选中的 $count 个小程序将被物理删除，无法恢复！' : '未勾选时，小程序将自动转移至「默认」分组保留。',
                  style: TextStyle(fontSize: 11, color: Theme.of(dialogCtx).hintColor),
                ),
                onChanged: (val) => setSubState(() => deleteWithRules = val ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(subCtx).pop(false), child: const Text('取消')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.of(subCtx).pop(true),
              child: const Text('确认删除', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;
    await AppDatabase.instance.deleteCustomRuleGroup(group, deleteRules: deleteWithRules);
    await onReloadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    onRefreshDialog();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: deleteWithRules ? Colors.red.shade700 : null,
          content: Text(
            deleteWithRules
                ? '已删除分组「$group」并彻底清除了其下的 $count 个小程序'
                : '已删除分组「$group」，关联小程序已安全移至「默认」',
          ),
        ),
      );
    }
  }

  static Widget _buildHeaderIcon(BuildContext context, IconData icon) => Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: Theme.of(context).colorScheme.primary),
      );
}
