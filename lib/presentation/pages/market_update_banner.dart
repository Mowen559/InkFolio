import 'package:flutter/material.dart';
import '../../core/market/market_replaced_rule_cleanup.dart';
import '../../core/market/market_service.dart';

/// 规则仓库批量更新提示横幅（展示可更新数量、实时批量更新进度与一键升级入口）
class MarketUpdateBanner extends StatelessWidget {
  final int updatableCount;
  final bool isBatchUpdating;
  final int doneCount;
  final int totalCount;
  final VoidCallback onBatchUpdate;

  const MarketUpdateBanner({
    super.key,
    required this.updatableCount,
    required this.isBatchUpdating,
    required this.doneCount,
    required this.totalCount,
    required this.onBatchUpdate,
  });

  static Future<void> runBatchUpdate(
    BuildContext context,
    List<MarketRuleItem> items, {
    required void Function(int done, int total) onProgress,
    required Future<void> Function() onComplete,
  }) async {
    final res = await MarketService.instance.batchUpdateRules(items, onProgress: onProgress);
    if (context.mounted) {
      for (final item in items) {
        if (item.replaces.isNotEmpty) {
          await MarketReplacedRuleCleanup.handleAfterInstall(
            context,
            newRuleTitle: item.title,
            newRuleId: item.id,
            replacedIds: item.replaces,
          );
        }
      }
    }
    await onComplete();
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res.failed == 0
            ? '已完成 ${res.updated} 个规则更新'
            : '更新完成：成功 ${res.updated} 个，失败 ${res.failed} 个'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (updatableCount <= 0 && !isBatchUpdating) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final progress = (isBatchUpdating && totalCount > 0) ? (doneCount / totalCount).clamp(0.0, 1.0) : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final compactOuter = constraints.maxWidth < 300;
        return Container(
          margin: EdgeInsets.fromLTRB(compactOuter ? 10 : 16, 4, compactOuter ? 10 : 16, 8),
          padding: EdgeInsets.symmetric(horizontal: compactOuter ? 11 : 14, vertical: compactOuter ? 8 : 10),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withOpacity(0.45),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.primary.withOpacity(0.25)),
          ),
          child: LayoutBuilder(
            builder: (context, inner) {
              final narrow = inner.maxWidth < 320;
              final ultraNarrow = inner.maxWidth < 215;
              final action = FilledButton.tonal(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.symmetric(horizontal: narrow ? 9 : 11, vertical: 4),
                ),
                onPressed: isBatchUpdating ? null : onBatchUpdate,
                child: Text(
                  isBatchUpdating ? '更新中...' : '一键全部更新',
                  maxLines: 1,
                  softWrap: false,
                  style: const TextStyle(fontSize: 11.5),
                ),
              );
              final labelText = isBatchUpdating
                  ? (narrow ? '更新规则 ($doneCount/$totalCount)...' : '正在同步更新规则 ($doneCount / $totalCount)...')
                  : (narrow ? '发现 $updatableCount 个更新' : '发现 $updatableCount 个已安装规则有新版本');
              final label = Text(
                labelText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: narrow ? 12 : 12.5, fontWeight: FontWeight.w600, color: cs.onSurface),
              );
              final header = ultraNarrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(children: [
                          Icon(Icons.system_update_alt_rounded, size: 16, color: cs.primary),
                          const SizedBox(width: 6),
                          Expanded(child: label),
                        ]),
                        const SizedBox(height: 6),
                        Align(alignment: Alignment.centerRight, child: action),
                      ],
                    )
                  : Row(children: [
                      Icon(Icons.system_update_alt_rounded, size: narrow ? 16 : 18, color: cs.primary),
                      SizedBox(width: narrow ? 6 : 8),
                      Expanded(child: label),
                      SizedBox(width: narrow ? 6 : 8),
                      action,
                    ]);
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  header,
                  if (progress != null) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(value: progress, minHeight: 4),
                    ),
                  ],
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// 规则市场空态引导视图
class MarketEmptyStateView extends StatelessWidget {
  final bool hasConfiguredSource;
  final bool hasAnyRemoteRules;
  final VoidCallback onManageSources;

  const MarketEmptyStateView({
    super.key,
    required this.hasConfiguredSource,
    required this.hasAnyRemoteRules,
    required this.onManageSources,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              !hasConfiguredSource
                  ? Icons.source_outlined
                  : (!hasAnyRemoteRules ? Icons.cloud_off_rounded : Icons.storefront_outlined),
              size: 56,
              color: Colors.grey.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            Text(
              !hasConfiguredSource
                  ? '未配置规则仓库'
                  : (!hasAnyRemoteRules ? '未拉取到规则列表' : '未找到匹配的小程序规则'),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              !hasConfiguredSource
                  ? '请先在「系统设置 → 规则仓库」中填写并启用订阅地址，列表将仅从已配置仓库拉取。'
                  : (!hasAnyRemoteRules
                      ? '当前激活的规则仓库未返回有效数据或连接超时，请检查仓库地址后重试。'
                      : '未找到符合当前搜索或筛选条件的小程序规则，请尝试切换分类或更换搜索关键词。'),
              style: const TextStyle(color: Colors.grey, fontSize: 13, height: 1.5),
              textAlign: TextAlign.center,
            ),
            if (!hasAnyRemoteRules) ...[
              const SizedBox(height: 20),
              FilledButton.icon(
                icon: const Icon(Icons.source_outlined, size: 18),
                label: Text(!hasConfiguredSource ? '前往添加规则仓库' : '管理规则仓库'),
                onPressed: onManageSources,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
