import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../market/cloud_share_drive_service.dart';
import '../market/export/deepcloud_compact_backup_codec.dart';
import '../market/rule_import_service.dart';
import '../../presentation/pages/rules/rule_import_post_prompt.dart';
import '../../presentation/pages/sync/cloud_share_drive_dialogs.dart';

/// 客户端 `dccloud://` 原生分享码与全量紧凑备份拉取协调器（含密码弹窗与拉取后确认恢复覆盖本地）
class CloudShareImportCoordinator {
  CloudShareImportCoordinator._();

  static Future<bool> tryHandleCloudShareUri(
    BuildContext context,
    String rawText, {
    required Future<void> Function() onReloadRules,
    ValueChanged<HikerRule>? onOpenRule,
  }) async {
    final parsed = CloudShareDriveService.parseShareUri(rawText);
    if (parsed == null) return false;
    final pulled = await pullWithPasswordPrompt(context, rawText);
    if (pulled == null || !context.mounted) return true;
    await confirmAndApplyPulled(
      context,
      pulled,
      onReloadRules: onReloadRules,
      onOpenRule: onOpenRule,
    );
    return true;
  }

  /// 直接拉取云端备份/规则文件并在拉取成功后询问用户是否恢复覆盖本地
  static Future<void> pullAndPromptRestore(
    BuildContext context,
    CloudShareFileEntry item, {
    Future<void> Function()? onReloadRules,
    VoidCallback? onPullFinished,
  }) async {
    final pulled = await pullWithPasswordPrompt(context, item.shareUri);
    onPullFinished?.call();
    if (pulled == null || !context.mounted) return;
    await confirmAndApplyPulled(
      context,
      pulled,
      onReloadRules: onReloadRules ?? () async {},
      requireConfirmForRule: true,
    );
  }

  static Future<CloudSharePullResult?> pullWithPasswordPrompt(
    BuildContext context,
    String rawInput,
  ) async {
    final parsed = CloudShareDriveService.parseShareUri(rawInput);
    final code = parsed?.code ?? rawInput.trim();
    var password = parsed?.password;
    String? pwdError;

    while (context.mounted) {
      try {
        final meta = await CloudShareDriveService.instance.fetchPublicMeta(code);
        if (meta.staleWarning && meta.fileType != 'FULL_BACKUP' && context.mounted) {
          final proceed = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('导入确认'),
              content: Text(
                '规则名称：${meta.title}\n'
                '⚠️ 该规则已超过 ${meta.staleDays} 天未更新，可能存在接口或短口令失效风险。\n\n'
                '通过分享码提取导入不扣墨水，是否继续导入？',
              ),
              actions: [
                TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
                FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('继续导入')),
              ],
            ),
          );
          if (proceed != true || !context.mounted) return null;
        }
        return await CloudShareDriveService.instance.pullPublicFile(
          code,
          password: password,
        );
      } on CloudSharePasswordRequiredException catch (needPwd) {
        if (!context.mounted) return null;
        final entered = await CloudShareDriveDialogs.promptSharePassword(
          context,
          title: needPwd.meta?.title ?? code,
          ownerUsername: needPwd.meta?.ownerUsername,
          errorHint: pwdError,
        );
        if (entered == null || entered.isEmpty) {
          return null;
        }
        password = entered;
        pwdError = '提取密码不正确，请重新输入';
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: Colors.red.shade700,
              content: Text('⚠️ ${e.toString().replaceFirst("Exception: ", "")}'),
            ),
          );
        }
        return null;
      }
    }
    return null;
  }

  static Future<void> confirmAndApplyPulled(
    BuildContext context,
    CloudSharePullResult pulled, {
    required Future<void> Function() onReloadRules,
    ValueChanged<HikerRule>? onOpenRule,
    bool requireConfirmForRule = false,
  }) async {
    if (pulled.fileType == 'FULL_BACKUP') {
      final sizeLine = pulled.rawSizeBytes > 0
          ? '体积：${CloudShareUploadStreamHelper.formatBytes(pulled.billedSizeBytes)}（解压 ${CloudShareUploadStreamHelper.formatBytes(pulled.rawSizeBytes)}）\n'
          : '';
      final summaryLine = (pulled.summary ?? '').trim().isNotEmpty ? '${pulled.summary!.trim()}\n' : '';
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已拉取云端全量备份，是否恢复并覆盖本地？'),
          content: Text(
            '名称：${pulled.title}\n'
            '作者：${pulled.ownerUsername ?? "云端用户"}\n'
            '$summaryLine'
            '$sizeLine\n'
            '确认后将在本地解压，并把规则、订阅源、足迹与收藏合并覆盖到本地规则库（保留自定义分组）。',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('暂不恢复')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认恢复覆盖本地')),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      final res = await DeepCloudCompactBackupCodec.restoreFromPull(
        contentFormat: pulled.contentFormat,
        contentText: pulled.contentText,
        contentBase64: pulled.contentBase64,
      );
      await onReloadRules();
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              res.success
                  ? '✅ 已恢复备份并更新本地：${res.importedRules.length} 个规则、${res.historyCount} 条足迹与 ${res.favoriteCount} 条收藏'
                  : '⚠️ ${res.message}',
            ),
          ),
        );
      }
      return;
    }

    final contentText = (pulled.contentText ?? '').trim();
    if (contentText.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('⚠️ 云空间返回的规则正文为空')),
        );
      }
      return;
    }

    if (requireConfirmForRule) {
      final confirmRule = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('已拉取云端规则，是否导入到本地？'),
          content: Text('规则名称：${pulled.title}\n确认后将导入并覆盖/合并本地同名规则。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认导入本地')),
          ],
        ),
      );
      if (confirmRule != true || !context.mounted) return;
    }

    final shareCode = pulled.shareCode.trim();
    final importRes = await RuleImportService.instance.parseAndImport(
      contentText,
      useAutoGroupRecommendation: true,
      activateImported: false,
      originKind: shareCode.isNotEmpty ? 'dccloud' : null,
      originCode: shareCode.isNotEmpty ? 'dccloud://$shareCode' : null,
    );
    if (!context.mounted) return;
    if (importRes.success) {
      await onReloadRules();
      if (!context.mounted) return;
      await RuleImportPostPrompt.showAndMaybeOpen(
        context: context,
        importedRules: importRes.rules,
        message: '已从墨海云空间导入：${pulled.title}',
        warnings: importRes.warnings,
        onOpenRule: onOpenRule,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text('⚠️ ${importRes.message}')),
      );
    }
  }
}
