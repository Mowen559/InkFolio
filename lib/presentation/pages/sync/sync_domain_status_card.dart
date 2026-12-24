import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/sync/sync_manager.dart';
import '../../theme/deep_ui_primitives.dart';
import '../../theme/deep_ui_tokens.dart';
import 'cloud_e2ee_sync_card.dart';

/// 云端与 WebDAV 同步状态卡（精简直观、跟肤渲染）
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
    if (stats.isEmpty) return '未同步';
    return '源 ${stats['sources'] ?? 0} · 规则 ${stats['rules'] ?? 0} · 历史 ${stats['history'] ?? 0} · 收藏 ${stats['favorites'] ?? 0} · 进度 ${stats['play_progress'] ?? 0}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final mgr = SyncManager.instance;
    final auth = CloudAuthService.instance;
    final stats = mgr.syncState.lastV2Stats;
    final cloudMsg = mgr.lastCloudSyncResult?.message;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        border: Border.all(color: tokens.borderSubtle, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sync_rounded, size: 18, color: tokens.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '同步状态',
                  style: DeepTypography.title(tokens, size: 14),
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
                  ? '云端（${auth.username ?? "已登录"}）· 同步收藏与设置'
                  : '云端 · 未登录',
              style: DeepTypography.caption(tokens, color: tokens.textSecondary),
            ),
            if (cloudMsg != null && cloudMsg.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(
                cloudMsg,
                style: DeepTypography.caption(tokens, color: tokens.accent),
              ),
            ],
          ],
          const SizedBox(height: 6),
          Text(
            'WebDAV · ${_formatStats(stats)}',
            style: DeepTypography.caption(tokens, color: tokens.textSecondary)
                .copyWith(fontFeatures: DeepTypography.tabular),
          ),
          const SizedBox(height: 4),
          Text(
            '无来源、含密钥订阅与超大规则仅留本机或走 WebDAV 同步；收藏随账号同步',
            style: DeepTypography.caption(tokens, size: 11),
          ),
          if (showCloudRow) ...[
            const SizedBox(height: 10),
            const CloudE2eeSyncCard(),
          ],
        ],
      ),
    );
  }
}
