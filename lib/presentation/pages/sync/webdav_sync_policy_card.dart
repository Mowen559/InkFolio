import 'package:flutter/material.dart';

/// WebDAV 自动化策略、流量守卫与云端删除告警横幅卡片
class WebDavSyncPolicySection extends StatelessWidget {
  final bool busy;
  final bool autoSyncOnStartup;
  final bool autoPushEnabled;
  final bool wifiOnly;
  final bool allowSelfSignedCert;
  final int syncIntervalMinutes;
  final int snapshotIntervalHours;
  final bool showCloudDeletedBanner;
  final ValueChanged<bool> onAutoSyncChanged;
  final ValueChanged<bool> onAutoPushChanged;
  final ValueChanged<bool> onWifiOnlyChanged;
  final ValueChanged<bool>? onAllowSelfSignedCertChanged;
  final ValueChanged<int> onSyncIntervalChanged;
  final ValueChanged<int> onSnapshotIntervalChanged;
  final VoidCallback onReuploadSnapshot;
  final VoidCallback onResetSyncState;

  const WebDavSyncPolicySection({
    super.key,
    required this.busy,
    required this.autoSyncOnStartup,
    required this.autoPushEnabled,
    required this.wifiOnly,
    this.allowSelfSignedCert = false,
    required this.syncIntervalMinutes,
    required this.snapshotIntervalHours,
    required this.showCloudDeletedBanner,
    required this.onAutoSyncChanged,
    required this.onAutoPushChanged,
    required this.onWifiOnlyChanged,
    this.onAllowSelfSignedCertChanged,
    required this.onSyncIntervalChanged,
    required this.onSnapshotIntervalChanged,
    required this.onReuploadSnapshot,
    required this.onResetSyncState,
  });

  static Future<void> showCloudDeletedDialog(
    BuildContext context, {
    required String detail,
    required VoidCallback onReuploadSnapshot,
    required VoidCallback onResetSyncState,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange),
            SizedBox(width: 8),
            Text('云端备份已被删除'),
          ],
        ),
        content: Text(detail),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('稍后处理')),
          OutlinedButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              onResetSyncState();
            },
            child: const Text('重置同步游标'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              onReuploadSnapshot();
            },
            child: const Text('重新上传快照'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showCloudDeletedBanner) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.orange.withAlpha(26),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.orange.shade600.withAlpha(140)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.warning_amber_rounded, color: Colors.orange.shade800, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '检测到云端 WebDAV 备份文件已被删除',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Colors.orange.shade900),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  '您之前的云端备份或同步目录已不存在。本地规则、历史和收藏均已安全保留，您可以重新上传全量快照或重置本地同步游标。',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurface.withAlpha(200), height: 1.4),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.cloud_upload_outlined, size: 16),
                      label: const Text('重新上传快照'),
                      onPressed: busy ? null : onReuploadSnapshot,
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.restart_alt_rounded, size: 16),
                      label: const Text('重置同步游标'),
                      onPressed: busy ? null : onResetSyncState,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('仅在 Wi-Fi 下自动同步', style: TextStyle(fontSize: 14)),
          subtitle: const Text('移动蜂窝网络下暂停自动上传与拉取，防止消耗手机流量', style: TextStyle(fontSize: 12)),
          value: wifiOnly,
          onChanged: busy ? null : onWifiOnlyChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('允许自签名 TLS 证书', style: TextStyle(fontSize: 14)),
          subtitle: const Text('内网 IP 自动放行；若通过公网 DDNS 域名访问自建 NAS 请开启', style: TextStyle(fontSize: 12)),
          value: allowSelfSignedCert,
          onChanged: busy ? null : onAllowSelfSignedCertChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('启动应用时自动检查增量更新', style: TextStyle(fontSize: 14)),
          subtitle: const Text('仅拉取轻量多端增量补丁，不再每次启动下载全量快照', style: TextStyle(fontSize: 12)),
          value: autoSyncOnStartup,
          onChanged: busy ? null : onAutoSyncChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('数据变更时自动推送增量', style: TextStyle(fontSize: 14)),
          subtitle: const Text('规则增删与收藏变化自动同步小体积增量（删除操作立即入列）', style: TextStyle(fontSize: 12)),
          value: autoPushEnabled,
          onChanged: busy ? null : onAutoPushChanged,
        ),
        const SizedBox(height: 6),
        LayoutBuilder(
          builder: (context, constraints) {
            final syncField = DropdownButtonFormField<int>(
              value: const [0, 5, 15, 30, 60].contains(syncIntervalMinutes) ? syncIntervalMinutes : 15,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '自动同步频率',
                border: OutlineInputBorder(),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('实时防抖 (3秒)', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 5, child: Text('每 5 分钟', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 15, child: Text('每 15 分钟 (省流)', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 30, child: Text('每 30 分钟', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 60, child: Text('每 1 小时', maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: busy ? null : (v) => v != null ? onSyncIntervalChanged(v) : null,
            );
            final snapshotField = DropdownButtonFormField<int>(
              value: const [0, 24, 72, 168].contains(snapshotIntervalHours) ? snapshotIntervalHours : 24,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: '全量兜底周期',
                border: OutlineInputBorder(),
                isDense: true,
                contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 12),
              ),
              items: const [
                DropdownMenuItem(value: 0, child: Text('仅手动推送快照', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 24, child: Text('每 24 小时', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 72, child: Text('每 3 天', maxLines: 1, overflow: TextOverflow.ellipsis)),
                DropdownMenuItem(value: 168, child: Text('每 7 天', maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: busy ? null : (v) => v != null ? onSnapshotIntervalChanged(v) : null,
            );

            if (constraints.maxWidth < 340) {
              return Column(
                children: [
                  syncField,
                  const SizedBox(height: 10),
                  snapshotField,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: syncField),
                const SizedBox(width: 10),
                Expanded(child: snapshotField),
              ],
            );
          },
        ),
      ],
    );
  }
}
