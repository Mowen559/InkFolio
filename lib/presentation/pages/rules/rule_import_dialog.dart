import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../domain/models/rule.dart';
import 'hiker_file_import_helper.dart';
import 'local_script_discovery_sheet.dart';

/// 小程序口令导入、解析反馈与删除确认对话框集合
class RuleImportDialog {
  RuleImportDialog._();

  /// 显示口令导入输入框对话框
  static void showImportDialog({
    required BuildContext context,
    required Future<void> Function() onReloadRules,
  }) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.primary.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.add_link_rounded, color: Theme.of(ctx).colorScheme.primary),
            ),
            const SizedBox(width: 12),
            const Text('导入小程序口令', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                maxLines: 4,
                decoration: const InputDecoration(
                  hintText: '粘贴海阔云口令 (云60000le...)、￥口令、base64:// 或 JSON 规则...',
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await HikerFileImportHelper.pickAndImportFile(
                        context: context,
                        onImported: onReloadRules,
                      );
                    },
                    icon: const Icon(Icons.folder_zip_outlined, size: 16),
                    label: const Text('导入文件/备份包'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Navigator.of(ctx).pop();
                      await LocalScriptDiscoverySheet.pickAndDiscover(
                        context: context,
                        onImported: onReloadRules,
                      );
                    },
                    icon: const Icon(Icons.account_tree_outlined, size: 16),
                    label: const Text('扫描本地脚本目录'),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null && data!.text!.isNotEmpty) {
                        controller.text = data.text!;
                      }
                    },
                    icon: const Icon(Icons.content_paste_rounded, size: 16),
                    label: const Text('粘贴剪贴板'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                '支持海阔小程序包 (.hkzip/.hk小程序.zip)、合集包 (.hkpkg)、规则文件 (.hiker/.json/.txt) 及海阔完整备份 (.zip/.db)',
                style: TextStyle(fontSize: 11.5, color: Theme.of(ctx).hintColor),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final text = controller.text.trim();
              if (text.isEmpty) return;
              Navigator.of(ctx).pop();
              await importRuleFromText(
                context: context,
                rawText: text,
                onReloadRules: onReloadRules,
              );
            },
            child: const Text('确认导入'),
          ),
        ],
      ),
    );
  }

  /// 解析并导入文本规则，附带进度条与结果提示
  static Future<void> importRuleFromText({
    required BuildContext context,
    required String rawText,
    required Future<void> Function() onReloadRules,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(
        content: Row(
          children: [
            SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Text(
                '正在解析并下载口令规则，请稍候...',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        duration: Duration(seconds: 15),
      ),
    );

    try {
      final result = await RuleImportService.instance.parseAndImport(rawText);
      messenger.hideCurrentSnackBar();
      if (!context.mounted) return;

      if (result.success) {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.green.shade700,
            content: Text('✅ ${result.message}'),
          ),
        );
        await onReloadRules();
        RuleImportService.changeNotifier.notifyRuleChanged();
      } else {
        messenger.showSnackBar(
          SnackBar(
            backgroundColor: Colors.red.shade700,
            content: Text('⚠️ ${result.message}'),
          ),
        );
      }
    } catch (e) {
      messenger.hideCurrentSnackBar();
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.red.shade700,
          content: Text('⚠️ 规则导入失败: $e'),
        ),
      );
    }
  }

  /// 删除规则二次确认对话框
  static Future<void> confirmAndDeleteRule({
    required BuildContext context,
    required HikerRule rule,
    required Future<void> Function() onReloadRules,
    void Function(String ruleId)? onRemovedRuleId,
  }) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除小程序「${rule.title}」吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      final targetId = rule.id.trim().isNotEmpty ? rule.id : rule.title;
      final deleted = await AppDatabase.instance.deleteRule(targetId);
      onRemovedRuleId?.call(rule.id);
      await onReloadRules();
      RuleImportService.changeNotifier.notifyRuleChanged();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: deleted > 0 ? Colors.teal.shade700 : Colors.red.shade700,
            content: Text(deleted > 0 ? '已删除小程序「${rule.title}」' : '未找到对应规则记录「${rule.title}」'),
          ),
        );
      }
    }
  }

  /// 批量删除选中的小程序
  static Future<bool> confirmAndDeleteSelectedRules({
    required BuildContext context,
    required Set<String> selectedRuleIds,
    required Future<void> Function() onReloadRules,
  }) async {
    if (selectedRuleIds.isEmpty) return false;
    final count = selectedRuleIds.length;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('批量删除确认'),
        content: Text('确定要彻底删除已选中的 $count 个小程序吗？此操作无法撤销。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('确认删除 ($count)', style: const TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm != true) return false;
    final deleted = await AppDatabase.instance.deleteRules(Set<String>.from(selectedRuleIds));
    await onReloadRules();
    RuleImportService.changeNotifier.notifyRuleChanged();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade700,
          content: Text('已成功批量删除 $deleted 个小程序'),
        ),
      );
    }
    return true;
  }
}
