import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/market/rule_clipboard_detector.dart';
import '../../core/market/rule_share_service.dart';
import '../../core/rules/secret_space_service.dart';
import '../../domain/models/rule.dart';
import '../pages/rules/editor/deep_app_studio_guide_dialog.dart';
import '../pages/rules/hiker_java_settings.dart';
import '../pages/rules/hiker_rule_editor_page.dart';
import '../pages/rules/rule_group_dialogs.dart';
import '../pages/rules/rule_import_dialog.dart';
import '../pages/rules/rule_single_share_sheet.dart';

/// 侧边栏「我的程序 → 已安装」顶栏右上角竖向三点菜单（替代跳页管理入口）。
class SidebarAppsMoreMenuButton extends StatelessWidget {
  final List<HikerRule> allRules;
  final VoidCallback onRefreshRules;
  final ValueChanged<String>? onSelectGroup;
  final VoidCallback? onEnterBatchMode;
  final double height;
  final bool isTv;

  const SidebarAppsMoreMenuButton({
    super.key,
    required this.allRules,
    required this.onRefreshRules,
    this.onSelectGroup,
    this.onEnterBatchMode,
    required this.height,
    this.isTv = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FeatureGuideAnchor(
      anchorId: FeatureGuideAnchors.sidebarAppsManage,
      child: SizedBox(
        width: isTv ? 36 : 28,
        height: height,
        child: PopupMenuButton<String>(
          key: const ValueKey('sidebar_apps_manage_btn'),
          tooltip: '更多管理',
          padding: EdgeInsets.zero,
          iconSize: isTv ? 21 : 18,
          icon: Icon(Icons.more_vert_rounded, size: isTv ? 21 : 18, color: theme.iconTheme.color),
          onSelected: (value) {
            if (value == 'manage_groups') {
              SidebarRuleActionsMenu.openGroupManagement(
                context,
                allRules: allRules,
                onRefreshRules: onRefreshRules,
                onGroupSelected: onSelectGroup,
              );
            } else if (value == 'batch_manage') {
              onEnterBatchMode?.call();
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem<String>(
              key: ValueKey('sidebar_apps_menu_manage_groups'),
              value: 'manage_groups',
              child: Row(
                children: [
                  Icon(Icons.folder_copy_outlined, size: 18),
                  SizedBox(width: 10),
                  Text('管理分组'),
                ],
              ),
            ),
            if (onEnterBatchMode != null)
              PopupMenuItem<String>(
                key: const ValueKey('sidebar_apps_menu_batch_manage'),
                value: 'batch_manage',
                enabled: allRules.isNotEmpty,
                child: const Row(
                  children: [
                    Icon(Icons.checklist_rounded, size: 18),
                    SizedBox(width: 10),
                    Text('批量管理'),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 侧边栏单条小程序卡片右侧竖向三点菜单（编辑 / 分享 / 功能 / 删除）。
class SidebarRuleCardMoreButton extends StatelessWidget {
  final HikerRule rule;
  final VoidCallback onOpenMenu;
  final bool isCompact;

  const SidebarRuleCardMoreButton({
    super.key,
    required this.rule,
    required this.onOpenMenu,
    this.isCompact = true,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: '更多操作',
      child: IconButton(
        key: ValueKey('sidebar_rule_more_${rule.id}'),
        icon: Icon(
          Icons.more_vert_rounded,
          size: isCompact ? 17 : 18,
          color: theme.hintColor,
        ),
        onPressed: onOpenMenu,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 26, minHeight: 32),
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

/// 侧边栏「我的程序」原地管理动作集合（无独立页面跳转）。
class SidebarRuleActionsMenu {
  SidebarRuleActionsMenu._();

  static String _normalizeGroup(HikerRule rule) {
    final g = (rule.group ?? '').trim();
    return g.isEmpty ? '默认' : g;
  }

  static int _countInGroup(List<HikerRule> rules, String group) =>
      rules.where((r) => _normalizeGroup(r) == group).length;

  static Future<List<String>> _loadGroups(List<HikerRule> fallbackRules) async {
    if (AppDatabase.isInitialized) {
      try {
        final groups = await AppDatabase.instance.getAllRuleGroups();
        if (groups.isNotEmpty) return groups;
      } catch (_) {}
    }
    final fromRules = fallbackRules.map(_normalizeGroup).toSet().toList()..sort();
    return fromRules.isEmpty ? ['默认'] : fromRules;
  }

  static Future<HikerRule> _hydrateRule(HikerRule rule) async {
    if (!AppDatabase.isInitialized || (rule.sourceJson?.trim().isNotEmpty == true)) {
      return rule;
    }
    try {
      return (await AppDatabase.instance.getRuleById(rule.id)) ?? rule;
    } catch (_) {
      return rule;
    }
  }

  /// 顶栏「管理分组」弹窗（原地新建 / 重命名 / 删除分组）。
  static Future<void> openGroupManagement(
    BuildContext context, {
    required List<HikerRule> allRules,
    required VoidCallback onRefreshRules,
    ValueChanged<String>? onGroupSelected,
  }) async {
    var groups = await _loadGroups(allRules);
    if (!context.mounted) return;
    await RuleGroupDialogs.showGroupManagementDialog(
      context: context,
      availableGroupsProvider: () => groups,
      countRulesInGroup: (g) => _countInGroup(allRules, g),
      onReloadRules: () async {
        groups = await _loadGroups(allRules);
        onRefreshRules();
      },
      onGroupCreated: (groupName) {
        onRefreshRules();
        onGroupSelected?.call(groupName);
      },
    );
  }

  /// 弹出单条小程序操作面板：编辑 / 分享 / 功能 / 删除。
  static Future<void> showCardActions(
    BuildContext context, {
    required HikerRule rule,
    required List<HikerRule> allRules,
    required VoidCallback onRefreshRules,
    ValueChanged<String>? onGroupSelected,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _dragHandle(theme),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Text(
                  rule.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_action_edit'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.edit_outlined, size: 20),
                title: const Text('编辑'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  openEditor(context, rule: rule, allRules: allRules, onRefreshRules: onRefreshRules);
                },
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_action_share'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.ios_share_rounded, size: 20),
                title: const Text('分享'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  openShare(context, rule: rule);
                },
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_action_features'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.tune_rounded, size: 20),
                title: const Text('功能'),
                subtitle: Text('规则引擎、秘密空间、分组调整', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                trailing: Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showFeaturesSheet(
                    context,
                    rule: rule,
                    allRules: allRules,
                    onRefreshRules: onRefreshRules,
                    onGroupSelected: onGroupSelected,
                  );
                },
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_action_delete'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.delete_outline_rounded, size: 20, color: Colors.redAccent),
                title: const Text('删除', style: TextStyle(color: Colors.redAccent)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  RuleImportDialog.confirmAndDeleteRule(
                    context: context,
                    rule: rule,
                    onReloadRules: () async => onRefreshRules(),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 二级「功能」面板：规则引擎切换 / 秘密空间 / 分组调整。
  static Future<void> showFeaturesSheet(
    BuildContext context, {
    required HikerRule rule,
    required List<HikerRule> allRules,
    required VoidCallback onRefreshRules,
    ValueChanged<String>? onGroupSelected,
  }) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isSecret = SecretSpaceService.instance.isRuleSecret(rule);
    final currentGroup = _normalizeGroup(rule);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _dragHandle(theme),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Text(
                  '${rule.title} · 功能',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                ),
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_feature_engine'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.memory_rounded, size: 20),
                title: const Text('规则引擎切换'),
                subtitle: Text('切换 Rhino / QuickJS 执行引擎', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showRuleEngineOverrideSheet(context, rule, onChanged: onRefreshRules);
                },
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_feature_secret'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.lock_outline_rounded, size: 20),
                title: Text(isSecret ? '移出秘密空间' : '移入秘密空间'),
                subtitle: Text(
                  isSecret ? '恢复在普通列表中显示' : '隐藏此小程序并受秘密空间密码保护',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await SecretSpaceService.instance.markRuleSecret(rule.title, !isSecret);
                  onRefreshRules();
                },
              ),
              ListTile(
                key: const ValueKey('sidebar_rule_feature_group'),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.drive_file_move_outlined, size: 20),
                title: const Text('分组调整'),
                subtitle: Text('当前分组：$currentGroup', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final groups = await _loadGroups(allRules);
                  if (!context.mounted) return;
                  await RuleGroupDialogs.showChangeGroupSheet(
                    context: context,
                    rule: rule,
                    availableGroups: groups,
                    onReloadRules: () async => onRefreshRules(),
                    onSelectGroup: (g) {
                      onRefreshRules();
                      onGroupSelected?.call(g);
                    },
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 打开规则编辑器（DeepApp 打开 Studio 引导窗）。
  static Future<void> openEditor(
    BuildContext context, {
    required HikerRule rule,
    required List<HikerRule> allRules,
    required VoidCallback onRefreshRules,
  }) async {
    final full = await _hydrateRule(rule);
    final groups = await _loadGroups(allRules);
    if (!context.mounted) return;
    if (full.isDeepApp) {
      await DeepAppStudioGuideDialog.show(
        context,
        rule: full,
        onOpenShareSheet: () => openShare(context, rule: full),
      );
      return;
    }
    await Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => HikerRuleEditorPage(
              initialRule: full,
              availableGroups: groups,
            ),
          ),
        )
        .then((_) => onRefreshRules());
  }

  /// 弹出分享模式底板（短口令 / 云空间 / .hkzip 导出）。
  static Future<void> openShare(
    BuildContext context, {
    required HikerRule rule,
  }) async {
    final full = await _hydrateRule(rule);
    if (!context.mounted) return;
    await RuleSingleShareSheet.show(
      context: context,
      rule: full,
      onCopyCloudShortCommand: () => _copyShortCommand(context, full),
    );
  }

  static Future<void> _copyShortCommand(BuildContext context, HikerRule rule) async {
    try {
      final result = await RuleShareService.instance.generateShortCommand(rule);
      RuleClipboardDetector.instance.markAsExported(result.command);
      await Clipboard.setData(ClipboardData(text: result.command));
      if (!context.mounted) return;
      final tip = result.isCloudShort
          ? '已复制标准短口令: ${rule.title}'
          : '云剪贴板暂不可用，已复制离线标准口令: ${rule.title}';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tip)));
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text(e.toString().replaceFirst('Exception: ', '')),
        ),
      );
    }
  }

  static Widget _dragHandle(ThemeData theme) => Center(
        child: Container(
          width: 36,
          height: 4,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            color: theme.dividerColor.withOpacity(0.35),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
}
