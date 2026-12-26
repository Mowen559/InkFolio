import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/community_plaza_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../core/toolkits/source_pool_share_codec.dart';
import '../../../domain/models/rule.dart';
import '../sync/cloud_auth_subpage.dart';

/// 规则分享作者自管操作（更新短口令 / 重置30天未更新计时 / 删除分享）
Future<bool> showPlazaOwnerRefreshDialog(
  BuildContext context,
  PlazaRuleCard card, {
  required VoidCallback onSuccess,
  required ValueChanged<String> onError,
}) async {
  final tokenCtrl = TextEditingController();
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('更新短口令 / 刷新有效状态'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('确认规则仍可用可重置 30 天未更新提醒；如需更换短口令请在下方粘贴新口令。', style: TextStyle(fontSize: 12.5)),
          const SizedBox(height: 10),
          TextField(
            controller: tokenCtrl,
            maxLines: 3,
            decoration: const InputDecoration(hintText: '可选：粘贴新的规则短口令...', border: OutlineInputBorder(), isDense: true),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        TextButton(onPressed: () => Navigator.of(ctx).pop('confirm'), child: const Text('确认仍有效')),
        FilledButton(onPressed: () => Navigator.of(ctx).pop('update'), child: const Text('更新口令')),
      ],
    ),
  );
  final newToken = tokenCtrl.text.trim();
  tokenCtrl.dispose();
  if (action == null || !context.mounted) return false;
  if (action == 'update' && newToken.isEmpty) {
    onError('请输入新的短口令或点击「确认仍有效」');
    return false;
  }
  try {
    await CommunityPlazaService.instance.updateShareSettings(
      card.id,
      newContentText: action == 'update' ? newToken : null,
      refreshStaleness: true,
    );
    onSuccess();
    return true;
  } catch (e) {
    onError(e.toString().replaceFirst('Exception: ', ''));
    return false;
  }
}

Future<bool> confirmAndDeletePlazaShare(
  BuildContext context,
  PlazaRuleCard card, {
  required VoidCallback onDeleted,
  required ValueChanged<String> onError,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('删除分享「${card.title}」？'),
      content: const Text('删除后分享码立即失效且不再展示在规则分享列表，确认继续？'),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text('确认删除'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return false;
  try {
    await CommunityPlazaService.instance.deletePlazaShare(card.id);
    onDeleted();
    return true;
  } catch (e) {
    onError(e.toString().replaceFirst('Exception: ', ''));
    return false;
  }
}

Future<void> pullAndImportPlazaRule(
  BuildContext context,
  PlazaRuleCard card, {
  required bool unlocked,
  required bool staleWarning,
  required ValueChanged<bool> setImporting,
  required VoidCallback onUnlocked,
  required VoidCallback onChanged,
  required void Function(String msg, {bool isError}) showMsg,
  ValueChanged<HikerRule>? onOpenRule,
}) async {
  if (!CloudAuthService.instance.isLoggedIn) {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
    return;
  }
  if (staleWarning && !unlocked) {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('确认消耗 ${card.totalInkCost} 墨水导入？'),
        content: Text('⚠️ 该规则已超过 ${card.staleDays} 天未更新，可能存在失效问题，是否继续消耗 ${card.totalInkCost} 墨水导入？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: Text('${card.totalInkCost} 墨水导入')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
  }

  setImporting(true);
  try {
    final pulled = await CommunityPlazaService.instance.pullPlazaRule(card.id);
    final rawPulled = (pulled.contentText ?? '').trim();
    final sourceShareRes = await SourcePoolShareCodec.tryImportPlazaSourceShare(rawPulled);
    if (sourceShareRes != null) {
      if (!context.mounted) return;
      onUnlocked();
      onChanged();
      showMsg(
        sourceShareRes.ok
            ? '${sourceShareRes.message}${pulled.inkCharged > 0 ? "（消耗 ${pulled.inkCharged} 墨水）" : ""}'
            : '⚠️ ${sourceShareRes.message}',
        isError: !sourceShareRes.ok,
      );
      return;
    }
    final res = await RuleImportService.instance.parseAndImport(
      rawPulled,
      useAutoGroupRecommendation: true,
      activateImported: false,
    );
    if (!context.mounted) return;
    onUnlocked();
    onChanged();
    if (res.success && res.rules.isNotEmpty && onOpenRule != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('导入成功「${pulled.title}」${pulled.inkCharged > 0 ? "（消耗 ${pulled.inkCharged} 墨水）" : ""}'),
          action: SnackBarAction(
            label: '立即打开',
            onPressed: () {
              if (Navigator.of(context).canPop()) Navigator.of(context).pop();
              onOpenRule(res.rules.first);
            },
          ),
        ),
      );
    } else {
      showMsg(
        res.success
            ? '导入成功「${pulled.title}」${pulled.inkCharged > 0 ? "（消耗 ${pulled.inkCharged} 墨水）" : ""}'
            : '⚠️ ${res.message}',
        isError: !res.success,
      );
    }
  } on InkBalanceInsufficientException catch (e) {
    if (!context.mounted) return;
    showDialog<void>(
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
  } catch (e) {
    if (context.mounted) showMsg(e.toString().replaceFirst('Exception: ', ''), isError: true);
  } finally {
    setImporting(false);
  }
}
