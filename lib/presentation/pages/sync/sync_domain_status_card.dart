import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/sync/sync_manager.dart';

/// 云端超轻漫游 + WebDAV V2 分域同步实时状态看板（零巨石页臃肿）
class SyncDomainStatusCard extends StatelessWidget {
  final bool showCloudRow;
  final VoidCallback? onSyncNow;
  final bool isBusy;

  const SyncDomainStatusCard({
    super.key,
    this.showCloudRow = true,
    this.onSyncNow,
    this.isBusy = false,
  });

  String _formatStats(Map<String, int> stats) {
    if (stats.isEmpty) return '尚未完成分域对齐';
    return '源 ${stats['sources'] ?? 0} · 规则 ${stats['rules'] ?? 0} · 历史 ${stats['history'] ?? 0} · 收藏 ${stats['favorites'] ?? 0} · 断点 ${stats['play_progress'] ?? 0}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final mgr = SyncManager.instance;
    final auth = CloudAuthService.instance;
    final stats = mgr.syncState.lastV2Stats;
    final cloudMsg = mgr.lastCloudSyncResult?.message;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? theme.colorScheme.surface : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? Colors.white12 : Colors.grey.withAlpha(55),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sync_lock_rounded, size: 18, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '多端同步分工与实时状态',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
              if (onSyncNow != null)
                TextButton(
                  onPressed: isBusy ? null : onSyncNow,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  child: Text(isBusy ? '同步中...' : '立即同步'),
                ),
            ],
          ),
          if (showCloudRow) ...[
            const SizedBox(height: 6),
            Text(
              auth.isLoggedIn
                  ? '云端账号（${auth.username ?? "已登录"}）：仅轻量漫游「核心能力 / 收藏 / 设置」，不传历史记录'
                  : '云端账号：未登录（登录后可跨端漫游核心能力、收藏与设置）',
              style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurface.withAlpha(170)),
            ),
            if (cloudMsg != null && cloudMsg.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                cloudMsg,
                style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary),
              ),
            ],
          ],
          const SizedBox(height: 6),
          Text(
            'WebDAV V2 分域树：${_formatStats(stats)}',
            style: TextStyle(fontSize: 11.5, color: theme.colorScheme.onSurface.withAlpha(190)),
          ),
          const SizedBox(height: 3),
          Text(
            '说明：完整源目录、历史、断点进度与规则文件通过私有 WebDAV 按域增量同步，互不覆盖。',
            style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurface.withAlpha(130)),
          ),
        ],
      ),
    );
  }
}
