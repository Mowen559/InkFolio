import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/database/app_database.dart';
import '../../../core/market/market_service.dart';
import '../../../domain/models/rule_source.dart';

/// 添加或编辑单个规则仓库订阅源弹窗（支持单仓库启用与剪贴板一键粘贴）
Future<RuleSource?> showRuleSourceEditDialog(
  BuildContext context, {
  RuleSource? existing,
  required bool mockMode,
}) async {
  final nameCtrl = TextEditingController(text: existing?.name ?? '');
  final urlCtrl = TextEditingController(text: existing?.url ?? '');
  final descCtrl = TextEditingController(text: existing?.description ?? '');

  final saved = await showDialog<RuleSource>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDialogState) => AlertDialog(
        title: Text(existing == null ? '添加规则仓库' : '更换订阅链接'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: '仓库名称',
                    hintText: '输入仓库名称',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: urlCtrl,
                  decoration: InputDecoration(
                    labelText: '仓库索引地址',
                    hintText: 'https://...',
                    isDense: true,
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.content_paste_rounded, size: 18),
                      tooltip: '粘贴地址',
                      onPressed: () async {
                        final data = await Clipboard.getData('text/plain');
                        final pasted = data?.text?.trim() ?? '';
                        if (pasted.isNotEmpty) {
                          urlCtrl.text = pasted;
                          setDialogState(() {});
                        }
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: descCtrl,
                  decoration: const InputDecoration(
                    labelText: '备注说明（选填）',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              final url = urlCtrl.text.trim();
              if (name.isEmpty || url.isEmpty) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                  const SnackBar(content: Text('请填写完整的仓库名称与索引地址')),
                );
                return;
              }
              final newSource = RuleSource(
                id: existing?.id ?? 'src_${DateTime.now().millisecondsSinceEpoch}',
                name: name,
                url: url,
                description: descCtrl.text.trim().isEmpty ? null : descCtrl.text.trim(),
                isActive: true,
                createdAt: existing?.createdAt ?? DateTime.now().millisecondsSinceEpoch,
              );
              if (!mockMode) {
                final allStored = await AppDatabase.instance.getRuleSources();
                for (final item in allStored) {
                  if (item.id != newSource.id) {
                    await AppDatabase.instance.deleteRuleSource(item.id);
                  }
                }
                if (existing == null || !allStored.any((item) => item.id == newSource.id)) {
                  await AppDatabase.instance.addRuleSource(newSource);
                } else {
                  await AppDatabase.instance.updateRuleSource(newSource);
                }
                await AppDatabase.instance.setActiveRuleSource(newSource.id);
                await MarketService.instance.setSubscriptionUrl(url);
              }
              if (ctx.mounted) Navigator.pop(ctx, newSource);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    ),
  );

  nameCtrl.dispose();
  urlCtrl.dispose();
  descCtrl.dispose();
  return saved;
}
