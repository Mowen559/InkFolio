import 'package:flutter/material.dart';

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
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 4, 14, 10),
          child: TextField(
            controller: controller,
            onChanged: onChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: '搜索小程序名称、作者或分组...',
              prefixIcon: const Icon(Icons.search_rounded, size: 20),
              suffixIcon: query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 18),
                      tooltip: '清空搜索',
                      onPressed: onClear,
                    )
                  : null,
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
