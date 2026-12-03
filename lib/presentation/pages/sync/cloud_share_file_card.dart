import 'package:flutter/material.dart';
import '../../../core/market/cloud_share_drive_service.dart';

enum CloudDriveFileFilter { all, fullBackup, nativeRule }

/// 云空间分类筛选条与分组文件列表（将全量备份与单条规则清晰分层展示）
class CloudShareDriveFileList extends StatelessWidget {
  final List<CloudShareFileEntry> allFiles;
  final CloudDriveFileFilter filter;
  final ValueChanged<CloudDriveFileFilter> onFilterChanged;
  final bool busy;
  final ValueChanged<CloudShareFileEntry> onRestore;
  final ValueChanged<CloudShareFileEntry> onCopy;
  final ValueChanged<CloudShareFileEntry> onReplace;
  final ValueChanged<CloudShareFileEntry> onSettings;
  final ValueChanged<CloudShareFileEntry> onResetCode;
  final ValueChanged<CloudShareFileEntry> onDelete;

  const CloudShareDriveFileList({
    super.key,
    required this.allFiles,
    required this.filter,
    required this.onFilterChanged,
    required this.busy,
    required this.onRestore,
    required this.onCopy,
    required this.onReplace,
    required this.onSettings,
    required this.onResetCode,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final backups = allFiles.where((f) => f.fileType == 'FULL_BACKUP').toList();
    final rules = allFiles.where((f) => f.fileType != 'FULL_BACKUP').toList();
    Widget cardFor(CloudShareFileEntry item) => CloudShareFileCard(
          item: item,
          busy: busy,
          onRestore: () => onRestore(item),
          onCopy: () => onCopy(item),
          onReplace: () => onReplace(item),
          onSettings: () => onSettings(item),
          onResetCode: () => onResetCode(item),
          onDelete: () => onDelete(item),
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = constraints.maxWidth >= 700;
        const gap = 10.0;
        final cardWidth = twoColumns ? (constraints.maxWidth - gap) / 2 : constraints.maxWidth;

        Widget buildSection(String title, List<CloudShareFileEntry> items) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 6, left: 2),
                child: Text(title,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.hintColor)),
              ),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  for (final item in items)
                    SizedBox(
                      width: cardWidth,
                      child: cardFor(item),
                    ),
                ],
              ),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  for (final tab in [
                    (CloudDriveFileFilter.all, '全部 (${allFiles.length})'),
                    (CloudDriveFileFilter.fullBackup, '全量备份 (${backups.length})'),
                    (CloudDriveFileFilter.nativeRule, '单条规则 (${rules.length})'),
                  ])
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(tab.$2, style: const TextStyle(fontSize: 12)),
                      selected: filter == tab.$1,
                      onSelected: (_) => onFilterChanged(tab.$1),
                    ),
                ],
              ),
            ),
            if (filter != CloudDriveFileFilter.nativeRule && backups.isNotEmpty) ...[
              buildSection('全量备份快照 (${backups.length})', backups),
              if (filter != CloudDriveFileFilter.fullBackup && rules.isNotEmpty) const SizedBox(height: 12),
            ],
            if (filter != CloudDriveFileFilter.fullBackup && rules.isNotEmpty)
              buildSection('单条分享规则 (${rules.length})', rules),
          ],
        );
      },
    );
  }
}

/// 云空间单条文件卡片（分层排版：头部标签 + 不折断口令条 + 主操作区 + 紧凑治理栏）
class CloudShareFileCard extends StatelessWidget {
  final CloudShareFileEntry item;
  final bool busy;
  final VoidCallback onRestore;
  final VoidCallback onCopy;
  final VoidCallback onReplace;
  final VoidCallback onSettings;
  final VoidCallback onResetCode;
  final VoidCallback onDelete;

  const CloudShareFileCard({
    super.key,
    required this.item,
    required this.busy,
    required this.onRestore,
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
    final badgeBg = isBackup
        ? theme.colorScheme.primaryContainer.withOpacity(0.7)
        : theme.colorScheme.secondaryContainer.withOpacity(0.75);
    final badgeFg = isBackup
        ? theme.colorScheme.onPrimaryContainer
        : theme.colorScheme.onSecondaryContainer;
    final compactStyle = TextButton.styleFrom(
      visualDensity: VisualDensity.compact,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      minimumSize: const Size(0, 30),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.28)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(6)),
                  child: Text(
                    isBackup ? '全量备份' : '单条规则',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: badgeFg),
                  ),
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
                if (item.passwordProtected)
                  Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: Icon(Icons.lock_rounded, size: 16, color: theme.colorScheme.primary),
                  ),
                if (item.expired)
                  Container(
                    margin: const EdgeInsets.only(left: 6),
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text('已过期', style: TextStyle(fontSize: 10.5, color: theme.colorScheme.onErrorContainer)),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: onCopy,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(Icons.link_rounded, size: 15, color: theme.colorScheme.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        item.shareUri,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '首次 ${item.initialShareCode}',
                      style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: theme.hintColor),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '计费 $billed（原始 $raw） · 提取 ${item.downloadCount} 次 · '
              '${item.expireAt != null ? "过期 ${item.expireAt}" : "永久有效"}',
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
            if ((item.summary ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                item.summary!.trim(),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.5, color: theme.hintColor.withOpacity(0.85)),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  ),
                  icon: Icon(isBackup ? Icons.restore_rounded : Icons.download_rounded, size: 16),
                  label: Text(isBackup ? '恢复本地' : '导入本地', style: const TextStyle(fontSize: 12.5)),
                  onPressed: busy ? null : onRestore,
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  icon: const Icon(Icons.copy_rounded, size: 15),
                  label: const Text('复制口令', style: TextStyle(fontSize: 12.5)),
                  onPressed: onCopy,
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  icon: const Icon(Icons.system_update_alt_rounded, size: 15),
                  label: const Text('更新文件', style: TextStyle(fontSize: 12.5)),
                  onPressed: busy ? null : onReplace,
                ),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(top: 8, bottom: 4),
              child: Divider(height: 1),
            ),
            Row(
              children: [
                TextButton.icon(
                  style: compactStyle,
                  icon: const Icon(Icons.shield_outlined, size: 14),
                  label: const Text('密码/有效期', style: TextStyle(fontSize: 12)),
                  onPressed: busy ? null : onSettings,
                ),
                TextButton.icon(
                  style: compactStyle,
                  icon: const Icon(Icons.refresh_rounded, size: 14),
                  label: const Text('重置分享码', style: TextStyle(fontSize: 12)),
                  onPressed: busy ? null : onResetCode,
                ),
                const Spacer(),
                TextButton.icon(
                  style: compactStyle,
                  icon: Icon(Icons.delete_outline_rounded, size: 15, color: theme.colorScheme.error),
                  label: Text('删除', style: TextStyle(fontSize: 12, color: theme.colorScheme.error)),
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
