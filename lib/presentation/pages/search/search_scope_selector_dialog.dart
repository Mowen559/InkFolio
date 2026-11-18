import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import 'search_scope.dart';

/// 搜索范围与模式选择器底板 (SearchScopeSelectorDialog)
///
/// 专职负责：
/// 1. 全网多源聚合模式选择；
/// 2. 分组聚合（影视/小说/漫画等）切换；
/// 3. 单规则独占模式选择。
class SearchScopeSelectorDialog extends StatelessWidget {
  final SearchScope currentScope;
  final List<HikerRule> availableRules;
  final List<String> availableGroups;
  final ValueChanged<SearchScope> onScopeSelected;

  const SearchScopeSelectorDialog({
    super.key,
    required this.currentScope,
    required this.availableRules,
    required this.availableGroups,
    required this.onScopeSelected,
  });

  /// 静态呼出方法
  static Future<void> show({
    required BuildContext context,
    required SearchScope currentScope,
    required List<HikerRule> availableRules,
    required List<String> availableGroups,
    required ValueChanged<SearchScope> onScopeSelected,
  }) {
    return showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => SearchScopeSelectorDialog(
        currentScope: currentScope,
        availableRules: availableRules,
        availableGroups: availableGroups,
        onScopeSelected: onScopeSelected,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.tune_rounded, color: theme.colorScheme.primary),
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    '选择搜索范围与模式',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 1. 全网多源聚合模式
              _buildScopeOptionTile(
                context: context,
                title: '全网多源聚合搜索',
                subtitle: '并发检索全库所有可用小程序规则 (共 ${availableRules.length} 个)',
                icon: Icons.all_inclusive_rounded,
                isSelected: currentScope.type == SearchScopeType.all,
                onTap: () {
                  Navigator.of(context).pop();
                  onScopeSelected(SearchScope.all());
                },
              ),
              const SizedBox(height: 14),

              // 2. 按整个分组聚合搜索
              Text(
                '按整个分组的小程序搜索：',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.hintColor,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: availableGroups.map((group) {
                  final groupRules = availableRules.where((r) {
                    final g = (r.group ?? '').trim();
                    return (g.isEmpty ? '默认' : g) == group;
                  }).toList();
                  final isSelected =
                      currentScope.type == SearchScopeType.group && currentScope.groupName == group;

                  return ChoiceChip(
                    avatar: Icon(
                      isSelected ? Icons.check_circle_rounded : Icons.folder_special_outlined,
                      size: 16,
                      color: isSelected ? Colors.white : theme.colorScheme.primary,
                    ),
                    label: Text('$group (${groupRules.length})'),
                    selected: isSelected,
                    onSelected: (selected) {
                      if (selected) {
                        Navigator.of(context).pop();
                        onScopeSelected(SearchScope.group(group));
                      }
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),

              // 3. 按单个小程序搜索
              Text(
                '按单个小程序规则搜索：',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: theme.hintColor,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: availableRules.map((rule) {
                  final isSelected =
                      currentScope.type == SearchScopeType.single && currentScope.rule?.id == rule.id;

                  return ChoiceChip(
                    avatar: Icon(
                      isSelected ? Icons.check_circle_rounded : Icons.extension_outlined,
                      size: 15,
                      color: isSelected ? Colors.white : theme.colorScheme.primary,
                    ),
                    label: Text(rule.title),
                    selected: isSelected,
                    onSelected: (selected) {
                      if (selected) {
                        Navigator.of(context).pop();
                        onScopeSelected(SearchScope.single(rule));
                      }
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScopeOptionTile({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withOpacity(0.08)
              : theme.colorScheme.surfaceContainerHighest.withOpacity(0.3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : theme.dividerColor.withOpacity(0.1),
            width: isSelected ? 1.5 : 0.8,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: isSelected ? theme.colorScheme.primary : theme.hintColor, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                      fontSize: 14,
                      color: isSelected ? theme.colorScheme.primary : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle_rounded, color: theme.colorScheme.primary, size: 20),
          ],
        ),
      ),
    );
  }
}
