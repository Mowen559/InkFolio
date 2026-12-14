import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';

/// 小程序管理页顶部「分享到仓库」选择器（当前使用规则置顶高亮，支持关键词过滤）
class RuleShareToRepoPicker {
  RuleShareToRepoPicker._();

  static Future<HikerRule?> pickRule(
    BuildContext context, {
    required List<HikerRule> rules,
    String? activeRuleId,
  }) {
    if (rules.isEmpty) return Future.value(null);
    final sorted = [...rules]..sort((a, b) {
        if (a.id == activeRuleId && b.id != activeRuleId) return -1;
        if (b.id == activeRuleId && a.id != activeRuleId) return 1;
        return a.title.compareTo(b.title);
      });
    String keyword = '';

    return showDialog<HikerRule>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) {
          final q = keyword.trim().toLowerCase();
          final visible = q.isEmpty
              ? sorted
              : sorted.where((r) => r.title.toLowerCase().contains(q) || r.author.toLowerCase().contains(q)).toList();
          return AlertDialog(
            title: const Text('选择要分享到仓库的小程序'),
            content: SizedBox(
              width: 400,
              height: 360,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (sorted.length > 6) ...[
                    TextField(
                      onChanged: (v) => setState(() => keyword = v),
                      decoration: const InputDecoration(
                        hintText: '搜索小程序名称或作者...',
                        prefixIcon: Icon(Icons.search, size: 18),
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Expanded(
                    child: visible.isEmpty
                        ? const Center(child: Text('未找到匹配的小程序'))
                        : ListView.separated(
                            itemCount: visible.length,
                            separatorBuilder: (_, __) => const Divider(height: 1),
                            itemBuilder: (_, idx) {
                              final r = visible[idx];
                              final isActive = r.id == activeRuleId;
                              return ListTile(
                                dense: true,
                                leading: Icon(
                                  Icons.publish_rounded,
                                  size: 20,
                                  color: isActive ? Theme.of(ctx).colorScheme.primary : Theme.of(ctx).hintColor,
                                ),
                                title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                                subtitle: Text(
                                  '${r.author.isNotEmpty ? r.author : "匿名"} · ${(r.group ?? "").isNotEmpty ? r.group : "默认"}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: isActive
                                    ? const Chip(
                                        label: Text('当前使用', style: TextStyle(fontSize: 10.5)),
                                        visualDensity: VisualDensity.compact,
                                      )
                                    : null,
                                onTap: () => Navigator.of(ctx).pop(r),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
            ],
          );
        },
      ),
    );
  }
}
