import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../market/cloud_share_drive_service.dart';
import '../market/export/deepcloud_compact_backup_codec.dart';
import '../market/rule_import_service.dart';
import '../../presentation/pages/rules/rule_import_post_prompt.dart';
import '../../presentation/pages/sync/cloud_share_drive_dialogs.dart';

/// 客户端 `dccloud://` 原生分享码与全量紧凑备份拉取协调器（含交互式提取密码弹窗与恢复确认）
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

    String? password = parsed.password;
    CloudSharePullResult? pulled;
    String? pwdError;

    while (context.mounted) {
      try {
        pulled = await CloudShareDriveService.instance.pullPublicFile(
          parsed.code,
          password: password,
        );
        break;
      } on CloudSharePasswordRequiredException catch (needPwd) {
        if (!context.mounted) return true;
        final entered = await CloudShareDriveDialogs.promptSharePassword(
          context,
          title: needPwd.meta?.title ?? parsed.code,
          ownerUsername: needPwd.meta?.ownerUsername,
          errorHint: pwdError,
        );
        if (entered == null || entered.isEmpty) {
          return true;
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
        return true;
      }
    }

    if (pulled == null || !context.mounted) return true;

    if (pulled.fileType == 'FULL_BACKUP') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('导入云端全量备份「${pulled!.title}」'),
          content: Text(
            '作者：${pulled.ownerUsername ?? "云端用户"}\n'
            '${pulled.summary ?? ""}\n\n'
            '点击确认后将自动解压并将规则与记录合并覆盖到本地规则库（保留自定义分组）。',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('立即合并还原')),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return true;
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
                  ? '✅ 已从云空间恢复 ${res.importedRules.length} 个规则、${res.historyCount} 条足迹与 ${res.favoriteCount} 条收藏'
                  : '⚠️ ${res.message}',
            ),
          ),
        );
      }
      return true;
    }

    // NATIVE_RULE -> parse DeepApp JSON & merge cleanly
    final contentText = (pulled.contentText ?? '').trim();
    if (contentText.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('⚠️ 云空间返回的规则正文为空')),
        );
      }
      return true;
    }

    final importRes = await RuleImportService.instance.parseAndImport(
      contentText,
      useAutoGroupRecommendation: true,
      activateImported: false,
    );
    if (!context.mounted) return true;
    if (importRes.success) {
      await onReloadRules();
      if (!context.mounted) return true;
      await RuleImportPostPrompt.showAndMaybeOpen(
        context: context,
        importedRules: importRes.rules,
        message: '已从墨海云口令导入：${pulled.title}',
        warnings: importRes.warnings,
        onOpenRule: onOpenRule,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text('⚠️ ${importRes.message}')),
      );
    }
    return true;
  }
}
