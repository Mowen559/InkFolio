import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_resource_pack_store.dart';
import '../../core/toolkits/toolkit_models.dart';
import 'dsl_resource_pack_edit_sheet.dart';

/// 备用订阅地址管理弹窗（支持添加、删除、设为主地址）
Future<List<String>?> showDslBackupUrlsDialog(
  BuildContext context, {
  required String currentMainUrl,
  required List<String> initialBackups,
  required ValueChanged<String> onPromoteMainUrl,
}) async {
  final backups = List<String>.from(initialBackups);
  final addCtrl = TextEditingController();
  await showDialog<void>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: const Text('备用订阅地址', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: addCtrl,
                      decoration: const InputDecoration(
                        hintText: '输入备用订阅链接 (https://...)',
                        isDense: true,
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () {
                      final val = addCtrl.text.trim();
                      if (val.isEmpty) return;
                      if (!backups.contains(val)) {
                        setLocal(() => backups.add(val));
                      }
                      addCtrl.clear();
                    },
                    child: const Text('添加'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (backups.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    '暂无备用地址，主地址失效时可自动按备用地址顺序回退',
                    style: TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: backups.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (_, i) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        backups[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () {
                              final promoted = backups[i];
                              setLocal(() {
                                backups.removeAt(i);
                                if (currentMainUrl.isNotEmpty && !backups.contains(currentMainUrl)) {
                                  backups.insert(0, currentMainUrl);
                                }
                              });
                              onPromoteMainUrl(promoted);
                            },
                            child: const Text('设为主地址', style: TextStyle(fontSize: 11.5)),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18),
                            onPressed: () => setLocal(() => backups.removeAt(i)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('完成'))],
      ),
    ),
  );
  addCtrl.dispose();
  return backups;
}

/// 在资源管理列表顶部展示已导入的订阅资源包（支持一键编辑订阅链接与整包删除）
class DslResourcePackStrip extends StatelessWidget {
  final List<DslResourcePack> packs;
  final List<ToolkitResourceEntry> entries;
  final Future<void> Function() onChanged;

  const DslResourcePackStrip({
    super.key,
    required this.packs,
    required this.entries,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    if (packs.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '订阅资源包 (${packs.length})',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: theme.hintColor),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: packs.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (ctx, i) {
                final pack = packs[i];
                final count = entries.where((e) => e.packId == pack.id).length;
                return InkWell(
                  onTap: () async {
                    if (await DslResourcePackEditSheet.show(ctx, pack, memberCount: count)) {
                      await onChanged();
                    }
                  },
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    width: 220,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: theme.dividerColor.withOpacity(0.25)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                pack.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                              ),
                            ),
                            Text(
                              '$count条',
                              style: TextStyle(fontSize: 11, color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          pack.subscriptionUrl.isNotEmpty ? pack.subscriptionUrl : pack.badgeLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: theme.hintColor),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// 管理面板顶部操作胶囊按钮
class DslManageActionPill extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool danger;
  final VoidCallback? onTap;

  const DslManageActionPill({
    super.key,
    required this.label,
    required this.icon,
    this.danger = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onTap != null;
    final fg = !enabled ? Colors.grey : (danger ? Colors.red.shade600 : theme.colorScheme.onSurface);
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(enabled ? 0.55 : 0.25),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: fg),
            const SizedBox(width: 5),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: fg)),
          ],
        ),
      ),
    );
  }
}
