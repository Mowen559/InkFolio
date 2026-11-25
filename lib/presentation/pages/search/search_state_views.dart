import 'package:flutter/material.dart';
import 'search_scope.dart';

/// 搜索中加载态视图
class SearchSearchingState extends StatelessWidget {
  const SearchSearchingState({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: theme.colorScheme.primary),
          const SizedBox(height: 16),
          Text(
            '全网多源聚合深度检索中...',
            style: TextStyle(fontSize: 13, color: theme.hintColor),
          ),
        ],
      ),
    );
  }
}

/// 搜索结果为空时的引导状态视图
class SearchEmptyState extends StatelessWidget {
  final SearchScope currentScope;
  final String queryText;
  final VoidCallback onSwitchToGlobal;

  const SearchEmptyState({
    super.key,
    required this.currentScope,
    required this.queryText,
    required this.onSwitchToGlobal,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isScoped = currentScope.type != SearchScopeType.all;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.search_off_rounded,
                size: 48,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '未找到相关内容',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '在「${currentScope.label}」中未检索到与「$queryText」匹配的条目',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: theme.hintColor,
              ),
            ),
            if (isScoped) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: onSwitchToGlobal,
                icon: const Icon(Icons.travel_explore_rounded, size: 18),
                label: const Text('一键切换为全网多源聚合搜索'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                ),
              ),
            ] else ...[
              const SizedBox(height: 16),
              Text(
                '建议精简关键词、检查错别字，或导入更多小程序规则源',
                style: TextStyle(fontSize: 12, color: theme.hintColor.withOpacity(0.8)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
