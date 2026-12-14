import 'package:flutter/material.dart';
import '../../core/market/market_rule_item.dart';

/// 规则仓库历史快照版本选择底部抽屉（对应方案 A history/ 多版本回滚）
class MarketVersionHistorySheet extends StatelessWidget {
  final MarketRuleItem item;
  final String? installedVersion;

  const MarketVersionHistorySheet({
    super.key,
    required this.item,
    this.installedVersion,
  });

  static Future<MarketRuleVersion?> show(
    BuildContext context, {
    required MarketRuleItem item,
    String? installedVersion,
  }) {
    return showModalBottomSheet<MarketRuleVersion>(
      context: context,
      isScrollControlled: true,
      builder: (_) => MarketVersionHistorySheet(item: item, installedVersion: installedVersion),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.65),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${item.title} · 历史版本 (${item.versions.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 8),
                itemCount: item.versions.length,
                separatorBuilder: (_, __) => const Divider(height: 1, indent: 16, endIndent: 16),
                itemBuilder: (_, idx) {
                  final v = item.versions[idx];
                  final isCurrentInstalled = installedVersion != null && installedVersion == v.version;
                  return ListTile(
                    dense: true,
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            'v${v.version}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (idx == 0) ...[
                          const SizedBox(width: 6),
                          Text('最新', style: TextStyle(fontSize: 11, color: theme.colorScheme.primary)),
                        ],
                        if (isCurrentInstalled) ...[
                          const SizedBox(width: 6),
                          const Text('当前已装', style: TextStyle(fontSize: 11, color: Colors.green)),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      '${v.updatedAt ?? ''} ${v.notes ?? ''}'.trim(),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: isCurrentInstalled ? null : () => Navigator.of(context).pop(v),
                      child: Text(isCurrentInstalled ? '使用中' : '安装此版', style: const TextStyle(fontSize: 12)),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
