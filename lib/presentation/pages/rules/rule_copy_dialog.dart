import 'package:flutter/material.dart';
import '../../../core/market/rule_copy_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../core/rules/hiker_rule_validator.dart';
import '../../../domain/models/rule.dart';

/// 规则编辑器「另存为新规则（重新生成 ID）」校验与弹窗辅助器
class RuleCopyDialog {
  RuleCopyDialog._();

  static Future<String?> promptTitle(BuildContext context, String initialTitle) async {
    final ctrl = TextEditingController(text: initialTitle);
    String? errorText;
    final result = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> submit() async {
            final title = ctrl.text.trim();
            final err = await RuleImportService.validateNewRuleTitle(title);
            if (!ctx.mounted) return;
            if (err != null) {
              setDialogState(() => errorText = err);
              return;
            }
            Navigator.of(ctx).pop(title);
          }

          return AlertDialog(
            title: const Text('另存为新规则'),
            content: SizedBox(
              width: 420,
              child: TextField(
                controller: ctrl,
                autofocus: true,
                maxLength: 80,
                decoration: InputDecoration(
                  labelText: '新规则名称',
                  helperText: '将按新名称重新生成规则 ID，原规则保持不变',
                  errorText: errorText,
                  border: const OutlineInputBorder(),
                  counterText: '',
                ),
                onSubmitted: (_) => submit(),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('取消')),
              FilledButton(onPressed: submit, child: const Text('另存为')),
            ],
          );
        },
      ),
    );
    ctrl.dispose();
    return result;
  }

  static Future<HikerRule?> validateAndBuildCopy(
    BuildContext context, {
    required HikerRule source,
    required String fallbackTitle,
  }) async {
    final result = HikerRuleValidator.validateRule(source);
    if (!result.valid) {
      final msgs = result.errors.map((e) => '• ${e.field}: ${e.message}').join('\n');
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('校验未通过'),
          content: SelectableText(msgs),
          actions: [FilledButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('去修改'))],
        ),
      );
      return null;
    }
    if (result.warnings.isNotEmpty) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('发现 ${result.warnings.length} 条提示，仍要另存吗？'),
          content: SelectableText(result.warnings.map((w) => '• ${w.message}').join('\n')),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('返回修改')),
            FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('仍要另存')),
          ],
        ),
      );
      if (proceed != true || !context.mounted) return null;
    }
    final suggested = await RuleCopyService.suggestCopyTitle(
      source.title.trim().isEmpty ? fallbackTitle : source.title,
    );
    if (!context.mounted) return null;
    final newTitle = await promptTitle(context, suggested);
    if (newTitle == null) return null;
    return RuleCopyService.buildCopy(source: source, newTitle: newTitle);
  }
}
