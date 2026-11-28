import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/auth/cloud_invite_quota_service.dart';

/// 个人邀请码分享与双向奖励明细卡片（无发码权限时自动隐藏）
class CloudMyInviteCard extends StatelessWidget {
  final MyInviteSummaryInfo summary;
  final bool creating;
  final VoidCallback onCreateInvite;

  const CloudMyInviteCard({
    super.key,
    required this.summary,
    required this.creating,
    required this.onCreateInvite,
  });

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  static String _fmtRule(int bytes, int? days) {
    final sizeText = _fmtBytes(bytes);
    if (bytes > 0 && days != null && days > 0) {
      return '$sizeText（$days 天）';
    }
    return sizeText;
  }

  String _buildRewardCopy() {
    if (summary.inviteGrantBytes <= 0 && summary.inviteRewardBytes <= 0) {
      return '当前邀请码不含空间奖励';
    }
    final friendText = _fmtRule(summary.inviteGrantBytes, summary.inviteGrantDays);
    final inviterText = _fmtRule(summary.inviteRewardBytes, summary.inviteRewardDays);
    return '好友获 $friendText · 您获返奖 $inviterText';
  }

  String _buildPolicyCopy() {
    final parts = <String>[];
    if (summary.rewardGrantedBytes > 0) {
      parts.add('累计返奖 ${_fmtBytes(summary.rewardGrantedBytes)}');
    }
    if (summary.inviteRewardMaxCount > 0) {
      parts.add('返奖上限 ${summary.inviteRewardMaxCount} 次');
    }
    parts.add(
      summary.inviteChildQuotaLifetime > 0
          ? '被邀人可再发 ${summary.inviteChildQuotaLifetime} 码'
          : '被邀人不可再发码',
    );
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    if (summary.lifetimeQuota <= 0) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(128),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.confirmation_number_outlined, size: 17, color: theme.colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '我的邀请码（剩余 ${summary.remainingInviteQuota}/${summary.lifetimeQuota}）',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: (creating || summary.remainingInviteQuota <= 0) ? null : onCreateInvite,
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(creating ? '生成中' : '生成'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(_buildRewardCopy(), style: TextStyle(fontSize: 12, color: theme.colorScheme.onSurfaceVariant)),
          const SizedBox(height: 2),
          Text(_buildPolicyCopy(), style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
          if (summary.codes.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: summary.codes.take(5).map((c) {
                final usedUp = c.usedCount >= c.maxUses || c.status != 1;
                return ActionChip(
                  avatar: Icon(usedUp ? Icons.check_circle_outline : Icons.copy, size: 14),
                  label: Text(
                    '${c.code} (${c.usedCount}/${c.maxUses})',
                    style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace'),
                  ),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: c.code));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已复制邀请码：${c.code}')),
                    );
                  },
                );
              }).toList(),
            ),
          ],
          if (summary.records.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...summary.records.take(3).map(
              (r) => Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Row(
                  children: [
                    Icon(Icons.card_giftcard_outlined, size: 13, color: theme.hintColor),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        '${r.inviteeUsername ?? '用户#${r.inviteeId}'} 使用 ${r.code} · 返奖 ${_fmtBytes(r.inviterRewardBytes)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: theme.hintColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
