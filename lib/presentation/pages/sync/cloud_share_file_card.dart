import 'package:flutter/material.dart';
import '../../../core/market/cloud_share_drive_service.dart';

/// 云空间单条文件卡片（展示首次分享码、当前口令、计费体积与快捷治理操作）
class CloudShareFileCard extends StatelessWidget {
  final CloudShareFileEntry item;
  final bool busy;
  final VoidCallback onCopy;
  final VoidCallback onReplace;
  final VoidCallback onSettings;
  final VoidCallback onResetCode;
  final VoidCallback onDelete;

  const CloudShareFileCard({
    super.key,
    required this.item,
    required this.busy,
    required this.onCopy,
    required this.onReplace,
    required this.onSettings,
    required this.onResetCode,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isBackup = item.fileType == 'FULL_BACKUP';
    final billed = CloudShareUploadStreamHelper.formatBytes(item.billedSizeBytes);
    final raw = CloudShareUploadStreamHelper.formatBytes(item.rawSizeBytes);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(isBackup ? '全量备份' : '单条规则', style: const TextStyle(fontSize: 11)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                ),
                if (item.passwordProtected) const Icon(Icons.lock_rounded, size: 16),
                if (item.expired)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Text('已过期', style: TextStyle(fontSize: 11, color: theme.colorScheme.error)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '首次分配码：${item.initialShareCode}   ·   当前口令：${item.shareUri}',
              style: TextStyle(fontSize: 12.5, fontFamily: 'monospace', color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 4),
            Text(
              '计费 $billed（原始 $raw） · 提取 ${item.downloadCount} 次'
              '${item.expireAt != null ? " · 过期 ${item.expireAt}" : " · 永久有效"}',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton.icon(
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('复制口令'),
                  onPressed: onCopy,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.system_update_alt_rounded, size: 15),
                  label: const Text('更新文件'),
                  onPressed: busy ? null : onReplace,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.shield_outlined, size: 15),
                  label: const Text('密码/有效期'),
                  onPressed: busy ? null : onSettings,
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.refresh_rounded, size: 15),
                  label: const Text('重置分享码'),
                  onPressed: busy ? null : onResetCode,
                ),
                TextButton.icon(
                  icon: Icon(Icons.delete_outline_rounded, size: 16, color: theme.colorScheme.error),
                  label: Text('删除', style: TextStyle(color: theme.colorScheme.error)),
                  onPressed: busy ? null : onDelete,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
