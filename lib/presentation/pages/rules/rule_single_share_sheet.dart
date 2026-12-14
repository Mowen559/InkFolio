import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../core/market/export/hiker_single_rule_exporter.dart';
import '../../../core/market/rule_clipboard_detector.dart';
import '../../../core/market/rule_share_service.dart';
import '../../../domain/models/rule.dart';
import '../market/plaza_publish_dialog.dart';
import '../sync/cloud_auth_subpage.dart';
import '../sync/cloud_share_drive_dialogs.dart';
import '../sync/cloud_share_drive_page.dart';

/// 单条小程序分享与 `.hkzip` 打包导出底板
class RuleSingleShareSheet {
  RuleSingleShareSheet._();

  static Future<void> show({
    required BuildContext context,
    required HikerRule rule,
    required VoidCallback onCopyCloudShortCommand,
  }) {
    final isTv = DeviceProfile.isTv(context);
    final offlineOnly = CloudAuthService.instance.isOfflineOnlyMode;
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '分享与导出「${rule.title}」',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 10),
                if (!offlineOnly && !rule.isDeepApp)
                  ListTile(
                    leading: const Icon(Icons.share_outlined, color: Colors.pink),
                    title: const Text('发布到「规则分享」(+1 墨水)'),
                    subtitle: const Text('仅上传轻量短口令至社区广场，不占云空间'),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      if (!CloudAuthService.instance.isLoggedIn) {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
                        return;
                      }
                      final full = await CloudShareRuleReuseHelper.hydrateRuleIfNeeded(rule);
                      if (!context.mounted) return;
                      final outcome = await PlazaPublishDialog.show(context, initialRule: full);
                      if (outcome != null && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.rewardNotice)));
                      }
                    },
                  ),
                if (!offlineOnly) ...[
                  ListTile(
                    leading: const Icon(Icons.cloud_done_outlined, color: Colors.blue),
                    title: const Text('上传至规则云空间 (dccloud://)'),
                    subtitle: const Text('生成云端短码，支持密码、有效期与覆盖更新'),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _shareRuleToCloudDrive(context, rule);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.folder_shared_outlined, color: Colors.indigo),
                    title: const Text('管理我的规则云空间'),
                    subtitle: const Text('查看分享码、改密码或替换/删除规则'),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      if (!CloudAuthService.instance.isLoggedIn) {
                        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
                        return;
                      }
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const CloudShareDrivePage()),
                      );
                    },
                  ),
                ],
                if (!isTv && !rule.isDeepApp)
                  ListTile(
                    leading: const Icon(Icons.cloud_upload_outlined, color: Colors.lightBlue),
                    title: const Text('复制云剪贴板短口令'),
                    subtitle: const Text('两行云剪切短码，离线自动回退'),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onCopyCloudShortCommand();
                    },
                  ),
                if (!isTv)
                  ListTile(
                    leading: const Icon(Icons.code_rounded, color: Colors.deepPurple),
                    title: const Text('复制离线完整口令'),
                    subtitle: const Text('Base64 完整口令，离线永久有效'),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      final full = await CloudShareRuleReuseHelper.hydrateRuleIfNeeded(rule);
                      final cmd = RuleShareService.instance.buildStandardRuleCommand(full);
                      RuleClipboardDetector.instance.markAsExported(cmd);
                      await Clipboard.setData(ClipboardData(text: cmd));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('已复制离线完整口令: ${full.title}')),
                        );
                      }
                    },
                  ),
                if (!isTv)
                  ListTile(
                    leading: const Icon(Icons.folder_zip_rounded, color: Colors.teal),
                    title: const Text('导出 .hkzip 压缩包'),
                    subtitle: const Text('打包规则与本地 rules/data/libs 依赖'),
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      final full = await CloudShareRuleReuseHelper.hydrateRuleIfNeeded(rule);
                      if (context.mounted) await _exportSingleHkZip(context, full);
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Future<void> _exportSingleHkZip(BuildContext context, HikerRule rule) async {
    final defaultName = HikerSingleRuleExporter.buildDefaultFileName(rule);
    final messenger = ScaffoldMessenger.of(context);

    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      final picked = await FilePicker.saveFile(
        dialogTitle: '导出海阔小程序包 (.hkzip)',
        fileName: defaultName,
        type: FileType.custom,
        allowedExtensions: const ['hkzip', 'zip'],
      );
      if (picked == null || picked.trim().isEmpty || !context.mounted) return;
      final lower = picked.toLowerCase();
      final outPath = (lower.endsWith('.hkzip') || lower.endsWith('.zip')) ? picked : '$picked.hkzip';
      final res = await HikerSingleRuleExporter.instance.exportRuleToZip(rule, outPath);
      if (!context.mounted) return;
      _notifyResult(messenger, rule.title, res);
      return;
    }

    // 移动端：生成临时包后调用系统保存器，若取消则支持快速写入 Download
    final tempDir = await Directory.systemTemp.createTemp('hk_single_export_');
    final tempPath = p.join(tempDir.path, defaultName);
    try {
      final res = await HikerSingleRuleExporter.instance.exportRuleToZip(rule, tempPath);
      if (!res.success) {
        _notifyResult(messenger, rule.title, res);
        return;
      }
      final bytes = await File(tempPath).readAsBytes();
      final saved = await FilePicker.saveFile(
        dialogTitle: '保存小程序包 (.hkzip)',
        fileName: defaultName,
        type: FileType.custom,
        allowedExtensions: const ['hkzip', 'zip'],
        bytes: bytes,
      );
      if (saved != null && saved.trim().isNotEmpty) {
        _notifyResult(
          messenger,
          rule.title,
          HikerSingleRuleExportResult(
            success: true,
            filePath: saved,
            assetCount: res.assetCount,
            byteSize: res.byteSize,
          ),
        );
        return;
      }
      // 回退保存至应用导出目录确保手机上一键可达
      final fallbackDir = await _resolveMobileFallbackDir();
      final fallbackPath = p.join(fallbackDir, defaultName);
      await File(fallbackPath).writeAsBytes(bytes, flush: true);
      _notifyResult(
        messenger,
        rule.title,
        HikerSingleRuleExportResult(
          success: true,
          filePath: fallbackPath,
          assetCount: res.assetCount,
          byteSize: res.byteSize,
        ),
      );
    } finally {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<String> _resolveMobileFallbackDir() async {
    if (Platform.isAndroid) {
      final pubDl = Directory('/storage/emulated/0/Download');
      try {
        if (await pubDl.exists()) {
          final probe = File(p.join(pubDl.path, '.dc_probe'));
          await probe.writeAsString('1');
          await probe.delete();
          return pubDl.path;
        }
      } catch (_) {}
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final d = Directory(p.join(ext.path, 'Exports'));
        await d.create(recursive: true);
        return d.path;
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    final d = Directory(p.join(docs.path, 'Exports'));
    await d.create(recursive: true);
    return d.path;
  }

  static void _notifyResult(
    ScaffoldMessengerState messenger,
    String title,
    HikerSingleRuleExportResult res,
  ) {
    if (!res.success) {
      messenger.showSnackBar(
        SnackBar(content: Text('导出失败: ${res.error ?? "未知错误"}'), backgroundColor: Colors.red),
      );
      return;
    }
    final kb = (res.byteSize / 1024).toStringAsFixed(1);
    messenger.showSnackBar(
      SnackBar(
        content: Text('已导出「$title」(.hkzip, 含 ${res.assetCount} 个沙箱文件, $kb KB)\n路径: ${res.filePath}'),
        duration: const Duration(seconds: 4),
      ),
    );
  }

  static Future<void> _shareRuleToCloudDrive(BuildContext context, HikerRule rule) async {
    if (!CloudAuthService.instance.isLoggedIn) {
      final goLogin = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('需要登录云端账号'),
          content: const Text('请先登录后再上传规则至规则云空间。'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('前往登录')),
          ],
        ),
      );
      if (goLogin == true && context.mounted) {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const CloudAuthSubpage()));
      }
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    try {
      final res = await CloudShareDriveService.instance.shareOrReuseNativeRule(
        rule,
        promptUploadOptions: (ruleTitle) async {
          if (!context.mounted) return null;
          return CloudShareDriveDialogs.promptUploadOptions(context, title: ruleTitle);
        },
      );
      if (res == null || !context.mounted) return;
      final uri = res.entry.shareUri;
      RuleClipboardDetector.instance.markAsExported(uri);
      await Clipboard.setData(ClipboardData(text: uri));
      if (!context.mounted) return;
      final tip = switch (res.status) {
        CloudShareReuseStatus.reusedExisting => '云空间已存在该规则，已直接获取并复制口令：$uri',
        CloudShareReuseStatus.refreshedExpired => '原云分享口令已过期，已自动刷新并复制新口令：$uri',
        CloudShareReuseStatus.repairedAndReused => '已自动补全云端规则内容并复制口令：$uri',
        CloudShareReuseStatus.uploadedNew => '已上传规则云空间并复制口令：$uri',
      };
      messenger.showSnackBar(SnackBar(content: Text(tip)));
    } catch (e) {
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }
}
