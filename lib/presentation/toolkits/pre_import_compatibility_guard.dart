import 'package:flutter/material.dart';
import '../../core/market/market_rule_item.dart';
import '../../core/toolkits/platform_capability_matrix.dart';
import '../pages/sync/lan_sync_subpage.dart';

/// 规则市场安装前的平台兼容性与局域网协同预警护栏（P2-B）
class PreImportCompatibilityGuard {
  PreImportCompatibilityGuard._();

  static bool _suppressInSession = false;

  @visibleForTesting
  static void resetSessionForTesting() => _suppressInSession = false;

  /// 若条目依赖受限能力且尚未配对局域网协同节点，弹出兼容预警，返回 true 表示允许继续安装
  static Future<bool> confirmMarketInstall(
    BuildContext context,
    MarketRuleItem item, {
    PlatformCapabilityReport? reportOverride,
    VoidCallback? onOpenLanPairingOverride,
  }) async {
    if (_suppressInSession) return true;
    final report = reportOverride ?? await PlatformCapabilityMatrix.evaluateCurrent();
    final notice = PlatformCapabilityMatrix.inspectMarketItem(item, report);
    if (!notice.shouldWarn || !context.mounted) return true;

    return _showNoticeDialog(
      context,
      notice: notice,
      platform: report.platform,
      onOpenLanPairingOverride: onOpenLanPairingOverride,
    );
  }

  static Future<bool> _showNoticeDialog(
    BuildContext context, {
    required ImportCompatibilityNotice notice,
    required String platform,
    VoidCallback? onOpenLanPairingOverride,
  }) async {
    var skipFurther = false;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return StatefulBuilder(
          builder: (ctx, setState) => AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            title: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800, size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('跨端兼容性提示', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '「${notice.targetTitle}」在当前端 (${platform.toUpperCase()}) 依赖以下受限运行时：',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                  for (final it in notice.blockedOrRelayItems) ...[
                    Container(
                      width: double.infinity,
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${it.title} · ${it.level.label}',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 3),
                          Text(it.summary, style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant)),
                          if (it.fallbackHint.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text('建议：${it.fallbackHint}', style: TextStyle(fontSize: 11, color: cs.primary)),
                          ],
                        ],
                      ),
                    ),
                  ],
                  CheckboxListTile(
                    value: skipFurther,
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('本次会话不再提示此类兼容预警', style: TextStyle(fontSize: 12)),
                    onChanged: (v) => setState(() => skipFurther = v ?? false),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              OutlinedButton.icon(
                onPressed: () {
                  Navigator.of(ctx).pop(false);
                  if (onOpenLanPairingOverride != null) {
                    onOpenLanPairingOverride();
                  } else if (context.mounted) {
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LanSyncSubpage()));
                  }
                },
                icon: const Icon(Icons.hub_rounded, size: 16),
                label: const Text('去配对局域网节点'),
              ),
              FilledButton(
                onPressed: () {
                  if (skipFurther) _suppressInSession = true;
                  Navigator.of(ctx).pop(true);
                },
                child: const Text('仍要安装'),
              ),
            ],
          ),
        );
      },
    );
    return res == true;
  }
}
