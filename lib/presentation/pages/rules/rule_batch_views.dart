import 'package:flutter/material.dart';

/// 分组筛选下无规则时的空态视图
class RuleEmptyGroupView extends StatelessWidget {
  final String selectedGroup;
  final VoidCallback onShowAll;

  const RuleEmptyGroupView({
    super.key,
    required this.selectedGroup,
    required this.onShowAll,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.folder_open_outlined,
            size: 56,
            color: theme.hintColor.withOpacity(0.4),
          ),
          const SizedBox(height: 12),
          Text(
            '分组「$selectedGroup」下暂无小程序',
            style: TextStyle(fontSize: 15, color: theme.hintColor),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: onShowAll,
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('查看全部小程序'),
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
