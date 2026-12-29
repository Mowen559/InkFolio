import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/cloud_share_import_coordinator.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import '../rules/rule_import_post_prompt.dart';
import '../sync/cloud_auth_subpage.dart';

/// 规则分享列表卡片与一键导入辅助（兼容 200px 窄栏，严禁出现「免费」字样）
class MarketPlazaCard extends StatelessWidget {
  final PlazaRuleCard card;
  final bool isMine;
  final bool importing;
  final VoidCallback onTapCard;
  final VoidCallback onQuickImport;

  const MarketPlazaCard({
    super.key,
    required this.card,
    required this.isMine,
    required this.importing,
    required this.onTapCard,
    required this.onQuickImport,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final priceLabel = isMine ? '我的分享' : (card.unlockedByMe ? '已解锁' : '${card.totalInkCost} 墨水');
    final highlightGreen = isMine || card.unlockedByMe;

    return Material(
      color: cs.surfaceContainerHighest.withOpacity(0.35),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTapCard,
        child: Padding(
          padding: const EdgeInsets.all(9.5),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      card.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: highlightGreen ? Colors.green.withOpacity(0.14) : cs.primary.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      priceLabel,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: highlightGreen ? Colors.green.shade700 : cs.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(
                '${isMine ? "我" : card.ownerUsername} · 赞 ${card.likeCount} · 评 ${card.commentCount} · 导 ${card.downloadCount}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
              if (card.staleWarning) ...[
                const SizedBox(height: 3),
                Text(
                  '⚠️ 已超过 ${card.staleDays} 天未更新，可能存在失效风险',
                  style: TextStyle(fontSize: 10.5, color: cs.error),
                ),
              ],
              const SizedBox(height: 5),
              Row(
                children: [
                  Flexible(
                    child: FilledButton.tonalIcon(
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                        minimumSize: const Size(0, 27),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      onPressed: importing ? null : onQuickImport,
                      icon: importing
                          ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.download_rounded, size: 13.5),
                      label: Text(
                        isMine
                            ? '本人导入'
                            : (card.unlockedByMe ? '已解锁 · 导入' : '${card.totalInkCost} 墨水导入'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(_localizeCategory(card.category), style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  static String _localizeCategory(String raw) => switch (raw.trim().toLowerCase()) {
        'video' => '影视',
        'audio' => '音频',
        'comic' => '漫画',
        'tool' => '工具',
        'crawler' => '采集',
        _ => raw,
      };
}

Future<bool> quickImportPlazaCard(
  BuildContext context,
  PlazaRuleCard card, {
  required bool isMine,
  ValueChanged<HikerRule>? onOpenRule,
}) async {
  if (!CloudAuthService.instance.isLoggedIn) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
    return false;
  }
  if (!isMine && card.staleWarning && !card.unlockedByMe) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('确认消耗 ${card.totalInkCost} 墨水导入？'),
        content: Text('⚠️ 该规则已超过 ${card.staleDays} 天未更新，可能存在失效风险，是否继续消耗 ${card.totalInkCost} 墨水导入？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text('${card.totalInkCost} 墨水导入')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
  }

  try {
    final pulled = await CommunityPlazaService.instance.pullPlazaRule(card.id);
    final text = (pulled.contentText ?? '').trim();
    final res = await RuleImportService.instance.parseAndImport(
      text,
      useAutoGroupRecommendation: true,
      activateImported: false,
    );
    if (!context.mounted) return res.success;
    if (res.success) {
      await RuleImportPostPrompt.showAndMaybeOpen(
        context: context,
        importedRules: res.rules,
        message: '导入成功「${pulled.title}」${pulled.inkCharged > 0 ? "（消耗 ${pulled.inkCharged} 墨水）" : ""}',
        warnings: res.warnings,
        targetPageUrl: res.targetPageUrl,
        onOpenRule: onOpenRule,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('⚠️ ${res.message}'),
        ),
      );
    }
    return res.success;
  } on InkBalanceInsufficientException catch (e) {
    if (!context.mounted) return false;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('墨水余额不足'),
        content: Text('${e.message}\n可前往「云端通行证」每日签到领取 +5 墨水。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('关闭')),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
            },
            child: const Text('去签到领墨水'),
          ),
        ],
      ),
    );
    return false;
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: Colors.red.shade700,
          content: Text(e.toString().replaceFirst('Exception: ', '')),
        ),
      );
    }
    return false;
  }
}

Future<void> showPullShareCodeDialog(
  BuildContext context, {
  required VoidCallback onImported,
  ValueChanged<HikerRule>? onOpenRule,
}) async {
  final ctrl = TextEditingController();
  final raw = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('通过分享口令导入'),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        decoration: const InputDecoration(
          labelText: '分享码或 dccloud:// 口令',
          hintText: '粘贴 dccloud://CODE 或 8 位分享码',
          border: OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('提取并导入')),
      ],
    ),
  );
  ctrl.dispose();
  if (raw == null || raw.isEmpty || !context.mounted) return;
  final pulled = await CloudShareImportCoordinator.pullWithPasswordPrompt(context, raw);
  if (pulled == null || !context.mounted) return;
  await CloudShareImportCoordinator.confirmAndApplyPulled(
    context,
    pulled,
    onReloadRules: () async => onImported(),
    onOpenRule: onOpenRule,
  );
}
