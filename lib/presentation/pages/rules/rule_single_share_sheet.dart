import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'rule_repo_share_dialog.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../core/market/export/hiker_single_rule_exporter.dart';
import '../../../core/market/rule_clipboard_detector.dart';
import '../../../core/market/rule_share_service.dart';
import '../../../domain/models/rule.dart';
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
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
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
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '兼容原版海阔视界 Android、DeepCloud 桌面端与移动端互导',
                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                  ),
                ),
                const SizedBox(height: 10),
                if (rule.isDeepApp) ...[
                  ListTile(
                    leading: const Icon(Icons.cloud_done_outlined, color: Colors.blue),
                    title: const Text('分享到墨海规则云空间 (dccloud://)'),
                    subtitle: const Text('墨海原生规则专用通道，支持设置密码、有效期与后续覆盖更新'),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _shareDeepAppToCloudDrive(context, rule);
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.folder_shared_outlined, color: Colors.indigo),
                    title: const Text('打开我的规则云空间管理'),
                    subtitle: const Text('查看首次分享码、重置口令、更新替换或删除已有文件'),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => const CloudShareDrivePage()),
                      );
                    },
                  ),
                ] else ...[
                  ListTile(
                    leading: const Icon(Icons.cloud_upload_outlined, color: Colors.blue),
                    title: const Text('复制云剪贴板短口令（推荐）'),
                    subtitle: const Text('原版海阔规则走云剪切 5/6 两行精简口令，离线时自动回退'),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onCopyCloudShortCommand();
                    },
                  ),
                ],
                ListTile(
                  leading: const Icon(Icons.code_rounded, color: Colors.deepPurple),
                  title: const Text('复制离线完整口令 (￥home_rule_v2￥)'),
                  subtitle: const Text('纯本地 Base64 编码，无需联网永久有效'),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final cmd = RuleShareService.instance.buildStandardRuleCommand(rule);
                    RuleClipboardDetector.instance.markAsExported(cmd);
                    await Clipboard.setData(ClipboardData(text: cmd));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('已复制离线标准海阔口令: ${rule.title}')),
                      );
                    }
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.folder_zip_rounded, color: Colors.teal),
                  title: const Text('导出 .hkzip 小程序压缩包'),
                  subtitle: const Text('自动打包规则及本地 rules/、data/、libs/ 沙箱依赖文件'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _exportSingleHkZip(context, rule);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.publish_rounded, color: Colors.orange),
                  title: const Text('分享到规则仓库'),
                  subtitle: const Text('提交至社区规则仓库，自动填充登录用户名并附带简短说明'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    RuleRepoShareDialog.show(context, rule);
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

  static Future<void> _shareDeepAppToCloudDrive(BuildContext context, HikerRule rule) async {
    if (!CloudAuthService.instance.isLoggedIn) {
      final goLogin = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('需要登录云端通行证'),
          content: const Text('墨海原生规则通过专属规则云空间进行分享。请先登录账号并确认已获取可用空间额度。'),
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

    final opts = await CloudShareDriveDialogs.promptUploadOptions(context, title: rule.title);
    if (opts == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final uploaded = await CloudShareDriveService.instance.uploadNativeRule(
        rule,
        password: opts.password,
        expireDays: opts.expireDays,
      );
      RuleClipboardDetector.instance.markAsExported(uploaded.shareUri);
      await Clipboard.setData(ClipboardData(text: uploaded.shareUri));
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('已上传规则云空间并复制口令：${uploaded.shareUri}')),
      );
    } catch (e) {
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(backgroundColor: Colors.red.shade700, content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }
}
