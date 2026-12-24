import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../pages/rules/rule_import_dialog.dart';
import 'hiker_curved_rule_picker.dart';
import 'sidebar_rule_actions_menu.dart';

/// 侧边栏「我的程序 → 已安装」容器：支持原地浏览与原地批量管理（无独立跳页）。
class SidebarAppsExplorer extends StatefulWidget {
  final Widget Function(VoidCallback? onEnterBatchMode) searchBarBuilder;
  final List<HikerRule> allRules;
  final List<HikerRule> filteredRules;
  final String Function(HikerRule) groupName;
  final HikerRule? currentRule;
  final ValueChanged<HikerRule> onLaunchRule;
  final VoidCallback onRefreshRules;
  final FocusNode pickerFocusNode;

  const SidebarAppsExplorer({
    super.key,
    required this.searchBarBuilder,
    required this.allRules,
    required this.filteredRules,
    required this.groupName,
    required this.currentRule,
    required this.onLaunchRule,
    required this.onRefreshRules,
    required this.pickerFocusNode,
  });

  @override
  State<SidebarAppsExplorer> createState() => _SidebarAppsExplorerState();
}

class _SidebarAppsExplorerState extends State<SidebarAppsExplorer> {
  bool _isBatchMode = false;
  final Set<String> _selectedIds = {};

  void _enterBatchMode() {
    if (widget.allRules.isEmpty) return;
    setState(() {
      _isBatchMode = true;
      _selectedIds.clear();
    });
  }

  void _exitBatchMode() {
    setState(() {
      _isBatchMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelect(String ruleId) {
    setState(() {
      if (!_selectedIds.add(ruleId)) {
        _selectedIds.remove(ruleId);
      }
    });
  }

  void _toggleSelectAll() {
    final visibleIds = widget.filteredRules.map((r) => r.id).toSet();
    setState(() {
      if (visibleIds.isNotEmpty && _selectedIds.containsAll(visibleIds)) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  Future<void> _deleteSelected() async {
    final deleted = await RuleImportDialog.confirmAndDeleteSelectedRules(
      context: context,
      selectedRuleIds: _selectedIds,
      onReloadRules: () async => widget.onRefreshRules(),
    );
    if (deleted && mounted) {
      _exitBatchMode();
    }
  }

  @override
  void didUpdateWidget(covariant SidebarAppsExplorer oldWidget) {
    super.didUpdateWidget(oldWidget);
    final alive = widget.allRules.map((r) => r.id).toSet();
    _selectedIds.removeWhere((id) => !alive.contains(id));
    if (widget.allRules.isEmpty && _isBatchMode) {
      _isBatchMode = false;
      _selectedIds.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visibleIds = widget.filteredRules.map((r) => r.id).toSet();
    final allSelected =
        visibleIds.isNotEmpty && _selectedIds.containsAll(visibleIds);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
          child: _isBatchMode
              ? _SidebarBatchHeaderBar(
                  selectedCount: _selectedIds.length,
                  allSelected: allSelected,
                  onExit: _exitBatchMode,
                  onToggleSelectAll: _toggleSelectAll,
                )
              : widget.searchBarBuilder(
                  widget.allRules.isEmpty ? null : _enterBatchMode,
                ),
        ),
        Container(
          height: 1,
          color: isDark
              ? Colors.white.withOpacity(0.06)
              : Colors.black.withOpacity(0.04),
        ),
        Expanded(
          child: HikerCurvedRulePicker(
            rules: widget.filteredRules,
            groupName: widget.groupName,
            currentRule: widget.currentRule,
            onActivate: widget.onLaunchRule,
            isBatchMode: _isBatchMode,
            selectedRuleIds: _selectedIds,
            onToggleSelect: (rule) => _toggleSelect(rule.id),
            onMoreAction: _isBatchMode
                ? null
                : (rule) => SidebarRuleActionsMenu.showCardActions(
                      context,
                      rule: rule,
                      allRules: widget.allRules,
                      onRefreshRules: widget.onRefreshRules,
                    ),
            showHeader: false,
            focusNode: widget.pickerFocusNode,
          ),
        ),
        if (_isBatchMode)
          _SidebarBatchBottomBar(
            selectedCount: _selectedIds.length,
            onCancel: _exitBatchMode,
            onDelete: _selectedIds.isEmpty ? null : _deleteSelected,
          ),
      ],
    );
  }
}

class _SidebarBatchHeaderBar extends StatelessWidget {
  final int selectedCount;
  final bool allSelected;
  final VoidCallback onExit;
  final VoidCallback onToggleSelectAll;

  const _SidebarBatchHeaderBar({
    required this.selectedCount,
    required this.allSelected,
    required this.onExit,
    required this.onToggleSelectAll,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 35,
      child: Row(
        children: [
          IconButton(
            key: const ValueKey('sidebar_batch_exit_btn'),
            icon: const Icon(Icons.close_rounded, size: 18),
            tooltip: '退出批量管理',
            onPressed: onExit,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 32),
          ),
          const SizedBox(width: 2),
          Expanded(
            child: Text(
              '已选 $selectedCount 项',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
            ),
          ),
          TextButton(
            key: const ValueKey('sidebar_batch_select_all_btn'),
            onPressed: onToggleSelectAll,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 30),
            ),
            child: Text(
              allSelected ? '取消全选' : '全选',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarBatchBottomBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback? onDelete;

  const _SidebarBatchBottomBar({
    required this.selectedCount,
    required this.onCancel,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: isDark
                ? Colors.white.withOpacity(0.08)
                : Colors.black.withOpacity(0.06),
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              key: const ValueKey('sidebar_batch_cancel_btn'),
              onPressed: onCancel,
              style: OutlinedButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              ),
              child: const Text('取消', style: TextStyle(fontSize: 12.5)),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              key: const ValueKey('sidebar_batch_delete_btn'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.redAccent,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              ),
              onPressed: onDelete,
              icon: const Icon(Icons.delete_outline_rounded, size: 15),
              label: Text(
                '删除 ($selectedCount)',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
