import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../../domain/models/hiker_rule_export_serializer.dart';
import '../../../domain/models/rule.dart';

/// 云空间上传/替换/安全设置/密码提取弹窗集合
class CloudShareDriveDialogs {
  CloudShareDriveDialogs._();

  static Future<String?> promptSharePassword(
    BuildContext context, {
    required String title,
    String? ownerUsername,
    String? errorHint,
  }) async {
    final ctrl = TextEditingController();
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.lock_outline_rounded, color: Theme.of(ctx).colorScheme.primary),
            const SizedBox(width: 8),
            const Expanded(child: Text('需要共享提取密码', style: TextStyle(fontSize: 16))),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '「$title」${ownerUsername != null && ownerUsername.isNotEmpty ? "（由 $ownerUsername 分享）" : ""}已开启密码保护。',
              style: TextStyle(fontSize: 13, color: Theme.of(ctx).hintColor),
            ),
            if (errorHint != null && errorHint.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(errorHint, style: TextStyle(fontSize: 12, color: Theme.of(ctx).colorScheme.error)),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '提取密码',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onSubmitted: (_) => Navigator.of(ctx).pop(ctrl.text.trim()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('验证并提取'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  static Future<({String? password, int? expireDays})?> promptUploadOptions(
    BuildContext context, {
    required String title,
  }) async {
    final pwdCtrl = TextEditingController();
    int expireDays = 0;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text(
            '上传至规则云空间 · $title',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pwdCtrl,
                decoration: const InputDecoration(
                  labelText: '提取密码',
                  hintText: '留空则公开免密',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: expireDays,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '分享有效期',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(
                    value: 0,
                    child: Text('永久有效', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 1,
                    child: Text('1 天后过期', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 7,
                    child: Text('7 天后过期', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                  DropdownMenuItem(
                    value: 30,
                    child: Text('30 天后过期', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ],
                onChanged: (v) => setState(() => expireDays = v ?? 0),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('上传生成分享码')),
          ],
        ),
      ),
    );
    final pwd = pwdCtrl.text.trim();
    pwdCtrl.dispose();
    if (confirmed != true) return null;
    return (password: pwd.isEmpty ? null : pwd, expireDays: expireDays);
  }

  static Future<({int expireDays, bool clearExpire, String? password, bool clearPassword})?>
      promptFileSettings(BuildContext context, CloudShareFileEntry item) async {
    int modeExpire = -1; // -1 保持, 0 永久, >0 天数
    int modePwd = item.passwordProtected ? 0 : 1; // 0 保持, 1 设置新密码, 2 清除密码
    final pwdCtrl = TextEditingController();

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: Text('分享策略设置 · ${item.title}', style: const TextStyle(fontSize: 16)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DropdownButtonFormField<int>(
                value: modeExpire,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '过期时间',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: -1, child: Text('保持当前设置', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 0, child: Text('设为永久有效', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 1, child: Text('自此刻起 1 天后过期', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 7, child: Text('自此刻起 7 天后过期', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  DropdownMenuItem(value: 30, child: Text('自此刻起 30 天后过期', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => modeExpire = v ?? -1),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                value: modePwd,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: '提取密码策略',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  if (item.passwordProtected)
                    const DropdownMenuItem(value: 0, child: Text('保持当前密码', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  const DropdownMenuItem(value: 1, child: Text('设置新提取密码', maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (item.passwordProtected)
                    const DropdownMenuItem(value: 2, child: Text('取消密码保护（设为公开）', maxLines: 1, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => modePwd = v ?? 0),
              ),
              if (modePwd == 1) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: pwdCtrl,
                  decoration: const InputDecoration(
                    labelText: '新提取密码',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('保存设置')),
          ],
        ),
      ),
    );
    final pwd = pwdCtrl.text.trim();
    pwdCtrl.dispose();
    if (ok != true) return null;
    return (
      expireDays: modeExpire > 0 ? modeExpire : 0,
      clearExpire: modeExpire == 0,
      password: (modePwd == 1 && pwd.isNotEmpty) ? pwd : null,
      clearPassword: modePwd == 2,
    );
  }

  /// 选择本地规则（支持海阔规则与墨海原生 DeepApp）或外部 .json/.dcapp 文件
  static Future<({HikerRule? rule, String? rawJson, String? title})?> pickNativeRuleSource(
    BuildContext context, {
    String dialogTitle = '选择要上传的规则',
  }) async {
    final allRules = await AppDatabase.instance.getAllRules();
    final rules = allRules.where((r) => r.isDeepApp).toList();
    if (!context.mounted) return null;

    return showDialog<({HikerRule? rule, String? rawJson, String? title})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(dialogTitle, style: const TextStyle(fontSize: 16)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.upload_file_outlined),
                label: const Text('从本地文件选择 (.json / .dcapp)'),
                onPressed: () async {
                  final picked = await FilePicker.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: const ['json', 'dcapp', 'txt'],
                  );
                  final path = picked?.files.single.path;
                  if (path == null || !ctx.mounted) return;
                  final raw = (await File(path).readAsString()).trim();
                  if (!ctx.mounted) return;
                  Navigator.of(ctx).pop((rule: null, rawJson: raw, title: picked?.files.single.name));
                },
              ),
              const SizedBox(height: 12),
              Text(
                rules.isEmpty ? '本地暂未安装程序，可从上方选择本地文件上传。' : '从已安装程序中选择：',
                style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
              ),
              if (rules.isNotEmpty) ...[
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: rules.length,
                    itemBuilder: (_, idx) {
                      final r = rules[idx];
                      final payload = r.isDeepApp
                          ? (jsonDecode(r.sourceJson ?? '{}') is Map ? r.sourceJson : null)
                          : jsonEncode(HikerRuleExportSerializer.sanitize(r));
                      return ListTile(
                        dense: true,
                        leading: Icon(r.isDeepApp ? Icons.extension_rounded : Icons.code_rounded, size: 18),
                        title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('原生应用 · v${r.version}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        onTap: () => Navigator.of(ctx).pop((rule: r, rawJson: payload, title: r.title)),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('取消')),
        ],
      ),
    );
  }
}
