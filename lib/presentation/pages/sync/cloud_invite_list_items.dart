import 'package:flutter/material.dart';
import '../../../core/auth/cloud_invite_quota_service.dart';

String formatInviteBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

bool isInviteCodeAvailable(InviteCodeEntry c) => c.status == 1 && c.usedCount < c.maxUses;

class InviteSectionCard extends StatelessWidget {
  final String title;
  final Widget trailing;
  final List<Widget> children;
  final Widget? footer;

  const InviteSectionCard({
    super.key,
    required this.title,
    required this.trailing,
    required this.children,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant.withOpacity(0.55)),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
              trailing,
            ],
          ),
          const SizedBox(height: 8),
          ...children,
          if (footer != null) ...[
            const SizedBox(height: 6),
            footer!,
          ],
        ],
      ),
    );
  }
}

class InviteCodeRow extends StatelessWidget {
  final InviteCodeEntry code;
  final VoidCallback onCopy;

  const InviteCodeRow({super.key, required this.code, required this.onCopy});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final available = isInviteCodeAvailable(code);
    final disabled = code.status != 1;
    final statusLabel = disabled ? '已停用' : (available ? '可用' : '已用完');
    final ratio = code.maxUses > 0 ? (code.usedCount / code.maxUses).clamp(0.0, 1.0) : 0.0;

    return InkWell(
      onTap: onCopy,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: available ? colors.primaryContainer.withOpacity(0.20) : colors.surfaceContainerHighest.withOpacity(0.28),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: available ? colors.primary.withOpacity(0.30) : colors.outlineVariant.withOpacity(0.45),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          code.code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            fontFamily: 'monospace',
                            color: available ? colors.onSurface : theme.hintColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(
                          color: available ? colors.primary.withOpacity(0.12) : colors.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          statusLabel,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            color: available ? colors.primary : theme.hintColor,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: ratio,
                            minHeight: 3,
                            backgroundColor: colors.outlineVariant.withOpacity(0.35),
                            color: available ? colors.primary : theme.hintColor.withOpacity(0.5),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${code.usedCount}/${code.maxUses}',
                        style: TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: theme.hintColor),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.copy_rounded, size: 15, color: available ? colors.primary : theme.hintColor),
          ],
        ),
      ),
    );
  }
}

class InviteRecordRow extends StatelessWidget {
  final InviteRecordEntry record;

  const InviteRecordRow({super.key, required this.record});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final rawName = (record.inviteeUsername ?? '').trim();
    final name = rawName.isNotEmpty ? rawName : '用户#${record.inviteeId}';
    final hasReward = record.inviterRewardBytes > 0;
    final rewardText = hasReward ? '+${formatInviteBytes(record.inviterRewardBytes)}' : '已使用';

    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colors.onSurface),
              ),
              const SizedBox(height: 1),
              Text(
                '用码 ${record.code}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: theme.hintColor),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: hasReward ? colors.primary.withOpacity(0.10) : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            rewardText,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: hasReward ? colors.primary : theme.hintColor,
            ),
          ),
        ),
      ],
    );
  }
}
