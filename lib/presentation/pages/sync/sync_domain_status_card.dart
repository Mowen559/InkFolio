import 'package:flutter/material.dart';
import '../../../core/auth/cloud_auth_service.dart';
import '../../../core/market/rule_import_service.dart';
import '../../../core/sync/cloud_sync_doc_service.dart';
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
          if (showCloudRow && auth.isLoggedIn) ...[
            const SizedBox(height: 8),
            const _CloudRecoverableBanner(),
          ],
          if (showCloudRow) ...[
            const SizedBox(height: 10),
            const CloudE2eeSyncCard(),
          ],
        ],
      ),
    );
  }
}

/// 仅在本机存在缺失且可从云端短口令恢复的规则时显示的一键恢复条
class _CloudRecoverableBanner extends StatefulWidget {
  const _CloudRecoverableBanner();

  @override
  State<_CloudRecoverableBanner> createState() => _CloudRecoverableBannerState();
}

class _CloudRecoverableBannerState extends State<_CloudRecoverableBanner> {
  int _count = 0;
  bool _recovering = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final pending = await CloudShortcutRecoveryService.instance.findPendingRecoverable();
    if (mounted) setState(() => _count = pending.length);
  }

  Future<void> _recover() async {
    setState(() => _recovering = true);
    final res = await CloudShortcutRecoveryService.instance.recoverMissingRules();
    if (res.recovered > 0) RuleImportService.changeNotifier.notifyRuleChanged();
    if (!mounted) return;
    setState(() => _recovering = false);
    await _refresh();
    if (!mounted) return;
    final exp = res.expired > 0 ? '，${res.expired} 条已失效' : '';
    final fail = res.failed > 0 ? '，${res.failed} 条暂未拉取' : '';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('云端规则恢复完成：成功 ${res.recovered} 条$exp$fail')),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_count <= 0) return const SizedBox.shrink();
    final tokens = DeepUiTokens.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: tokens.accent.withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: tokens.accent.withOpacity(0.25), width: 0.8),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_download_rounded, size: 16, color: tokens.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '发现 $_count 条云端规则待恢复',
              style: DeepTypography.caption(tokens, color: tokens.textPrimary),
            ),
          ),
          TextButton(
            onPressed: _recovering ? null : _recover,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: Text(_recovering ? '恢复中...' : '立即恢复'),
          ),
        ],
      ),
    );
  }
}
