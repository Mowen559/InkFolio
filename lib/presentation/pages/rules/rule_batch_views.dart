import 'package:flutter/material.dart';

/// 暂无小程序规则时的空态引导视图
class RuleEmptyStateView extends StatelessWidget {
  final VoidCallback onOpenRuleRepo;
  final VoidCallback onShowImportDialog;
  final VoidCallback? onCreateRule;

  const RuleEmptyStateView({
    super.key,
    required this.onOpenRuleRepo,
    required this.onShowImportDialog,
    this.onCreateRule,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.primary.withOpacity(0.1),
              ),
              child: Icon(Icons.layers_clear_outlined, size: 40, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 16),
            const Text('暂无小程序规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(
              '您可以从规则仓库一键导入，或粘贴海阔规则口令',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: theme.hintColor),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onOpenRuleRepo,
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: const Text('规则仓库一键导入'),
                ),
                OutlinedButton.icon(
                  onPressed: onShowImportDialog,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('导入口令'),
                ),
                if (onCreateRule != null)
                  OutlinedButton.icon(
                    onPressed: onCreateRule,
                    icon: const Icon(Icons.edit_note_rounded, size: 18),
                    label: const Text('新建规则'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部分组筛选胶囊条（隐藏空计数噪声，选中态主色胶囊）
class RuleGroupFilterBar extends StatelessWidget {
  final int totalCount;
  final List<String> availableGroups;
  final String selectedGroup;
  final int Function(String group) countRulesInGroup;
  final ValueChanged<String> onSelectGroup;
  final VoidCallback onCreateGroup;

  const RuleGroupFilterBar({
    super.key,
    required this.totalCount,
    required this.availableGroups,
    required this.selectedGroup,
    required this.countRulesInGroup,
    required this.onSelectGroup,
    required this.onCreateGroup,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final visibleGroups = availableGroups.where((g) => countRulesInGroup(g) > 0 || g == selectedGroup).toList();

    Widget buildPill({
      required String label,
      int? count,
      required bool selected,
      required VoidCallback onTap,
      IconData? leadingIcon,
    }) {
      return Material(
        color: selected ? cs.primary : cs.surfaceContainerHighest.withOpacity(0.5),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leadingIcon != null) ...[
                  Icon(leadingIcon, size: 14, color: selected ? cs.onPrimary : theme.hintColor),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? cs.onPrimary : cs.onSurface.withOpacity(0.84),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? cs.onPrimary.withOpacity(0.85) : theme.hintColor.withOpacity(0.8),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            children: [
              buildPill(
                label: '全部',
                count: totalCount,
                selected: selectedGroup == '全部',
                onTap: () => onSelectGroup('全部'),
              ),
              const SizedBox(width: 8),
              ...visibleGroups.map((g) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: buildPill(
                    label: g,
                    count: countRulesInGroup(g),
                    selected: selectedGroup == g,
                    onTap: () => onSelectGroup(g),
                  ),
                );
              }),
              buildPill(
                label: '新建',
                leadingIcon: Icons.add_rounded,
                selected: false,
                onTap: onCreateGroup,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 小程序管理页搜索栏
class RuleSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const RuleSearchBar({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SizedBox(
            height: 42,
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: '搜索名称、作者或分组...',
                hintStyle: TextStyle(fontSize: 13.5, color: theme.hintColor.withOpacity(0.75)),
                prefixIcon: Icon(Icons.search_rounded, size: 19, color: theme.hintColor),
                prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 17),
                        tooltip: '清空搜索',
                        onPressed: onClear,
                      )
                    : null,
                filled: true,
                fillColor: cs.surfaceContainerHighest.withOpacity(0.55),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: cs.primary.withOpacity(0.55), width: 1.2),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 分组或搜索筛选下无规则时的空态视图
class RuleEmptyGroupView extends StatelessWidget {
  final String selectedGroup;
  final String searchQuery;
  final VoidCallback onShowAll;
  final VoidCallback? onClearSearch;

  const RuleEmptyGroupView({
    super.key,
    required this.selectedGroup,
    this.searchQuery = '',
    required this.onShowAll,
    this.onClearSearch,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSearch = searchQuery.trim().isNotEmpty;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            hasSearch ? Icons.search_off_rounded : Icons.folder_open_outlined,
            size: 56,
            color: theme.hintColor.withOpacity(0.4),
          ),
          const SizedBox(height: 12),
          Text(
            hasSearch ? '未找到匹配「${searchQuery.trim()}」的小程序' : '分组「$selectedGroup」下暂无小程序',
            style: TextStyle(fontSize: 15, color: theme.hintColor),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: hasSearch ? (onClearSearch ?? onShowAll) : onShowAll,
            icon: Icon(hasSearch ? Icons.clear_rounded : Icons.arrow_back_rounded, size: 16),
            label: Text(hasSearch ? '清空搜索' : '查看全部小程序'),
          ),
        ],
      ),
    );
  }
}

/// 批量管理模式底部操作栏
class RuleBatchBottomBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback onDeleteSelected;

  const RuleBatchBottomBar({
    super.key,
    required this.selectedCount,
    required this.onCancel,
    required this.onDeleteSelected,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.08),
              blurRadius: 10,
              offset: const Offset(0, -3),
            ),
          ],
        ),
        child: Row(
          children: [
            Text(
              '已选择 $selectedCount 个小程序',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            OutlinedButton(onPressed: onCancel, child: const Text('取消')),
            const SizedBox(width: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: selectedCount == 0 ? null : onDeleteSelected,
              icon: const Icon(Icons.delete_sweep_rounded, size: 18),
              label: Text('彻底删除 ($selectedCount)'),
            ),
          ],
        ),
      ),
    );
  }
}
