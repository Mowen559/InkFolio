import 'package:flutter/material.dart';
import '../../../core/market/cloud_share_drive_service.dart';
import '../../components/tv_focusable_card.dart';
import 'cloud_invite_redeem_card.dart';

/// 云空间顶部配额概览与操作卡片
class CloudShareDriveQuotaCard extends StatelessWidget {
  final CloudShareDriveSummary? drive;
  final bool busy;
  final String? error;
  final String? pullingTitle;
  final CloudUploadProgress? uploadProgress;
  final Future<void> Function() onReload;
  final VoidCallback onUploadRule;
  final VoidCallback onUploadBackup;
  final VoidCallback? onCancelUpload;

  const CloudShareDriveQuotaCard({
    super.key,
    required this.drive,
    required this.busy,
    required this.error,
    required this.pullingTitle,
    required this.uploadProgress,
    required this.onReload,
    required this.onUploadRule,
    required this.onUploadBackup,
    this.onCancelUpload,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = drive;
    final pct = (d != null && d.quotaBytes > 0) ? (d.usedBytes / d.quotaBytes).clamp(0.0, 1.0) : 0.0;
    final expireHint = formatQuotaExpireText(d?.quotaExpireAt);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.cloud_done_outlined, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('云空间配额', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      Text('高压缩去重计费', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                    ],
                  ),
                ),
                if (d != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withOpacity(0.55),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      '${CloudShareUploadStreamHelper.formatBytes(d.usedBytes)} / ${CloudShareUploadStreamHelper.formatBytes(d.quotaBytes)}',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: pct, minHeight: 7, borderRadius: BorderRadius.circular(4)),
            if (expireHint.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text('当前含限时云空间权益，最近到期时间：$expireHint',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.primary)),
            ],
            if (d != null && d.overQuota) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '当前云空间已超限只读保护中（部分额度可能已过期）：已上传文件与分享口令安全保留，请兑换扩容或清理旧文件释放空间。',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ] else if (d != null && !d.quotaEnabled) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.errorContainer.withOpacity(0.5),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '当前账号规则云空间额度为 0 B（管理员未开启默认额度，且未通过含额度的邀请码获赠或手动开通）。',
                  style: TextStyle(fontSize: 12, color: theme.colorScheme.onErrorContainer),
                ),
              ),
            ],
            if (d != null && !d.inviteRedeemed) ...[
              const SizedBox(height: 10),
              CloudInviteRedeemCard(onRedeemed: onReload, compact: true),
            ],
            if (error != null) ...[
              const SizedBox(height: 10),
              Text(error!, style: TextStyle(fontSize: 12.5, color: theme.colorScheme.error)),
            ],
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, constraints) {
                final uploadRuleBtn = TvFocusable(
                  onTap: (busy || !(d?.quotaEnabled ?? false)) ? null : onUploadRule,
                  borderRadius: BorderRadius.circular(10),
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                    icon: const Icon(Icons.upload_file_rounded, size: 17),
                    label: const Text('上传规则'),
                    onPressed: (busy || !(d?.quotaEnabled ?? false)) ? null : onUploadRule,
                  ),
                );
                final uploadBackupBtn = TvFocusable(
                  onTap: (busy || !(d?.quotaEnabled ?? false)) ? null : onUploadBackup,
                  borderRadius: BorderRadius.circular(10),
                  child: FilledButton.tonalIcon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    ),
                    icon: const Icon(Icons.compress_rounded, size: 17),
                    label: const Text('上传全量备份'),
                    onPressed: (busy || !(d?.quotaEnabled ?? false)) ? null : onUploadBackup,
                  ),
                );
                if (constraints.maxWidth < 520) {
                  return Row(
                    children: [
                      Expanded(child: uploadRuleBtn),
                      const SizedBox(width: 10),
                      Expanded(child: uploadBackupBtn),
                    ],
                  );
                }
                return Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [uploadRuleBtn, uploadBackupBtn],
                );
              },
            ),
            if (pullingTitle != null) ...[
              const SizedBox(height: 10),
              Row(
                children: [
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 8),
                  Expanded(child: Text('正在从云端拉取「$pullingTitle」...', style: const TextStyle(fontSize: 12.5))),
                ],
              ),
            ],
            if (uploadProgress != null)
              CloudShareUploadProgressCard(progress: uploadProgress!, onCancel: onCancelUpload),
            const SizedBox(height: 8),
            Text(
              '提示：分享口令默认永久有效；若在此删除文件、重置分享码或达到过期时间，原分享口令将立即失效。',
              style: TextStyle(fontSize: 12, color: theme.hintColor),
            ),
          ],
        ),
      ),
    );
  }
}

/// 云空间流式上传进度卡片（只读展示管理员下发的带宽波动范围、进度、速率与取消操作，用户无权改限速）
class CloudShareUploadProgressCard extends StatelessWidget {
  final CloudUploadProgress progress;
  final VoidCallback? onCancel;

  const CloudShareUploadProgressCard({
    super.key,
    required this.progress,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompressing = progress.stage == CloudUploadStage.compressing;
    final pct = (progress.fraction * 100).clamp(0.0, 100.0);
    final etaSec = progress.estimatedRemainingSeconds;
    final minLabel = CloudShareUploadStreamHelper.formatSpeed(progress.minRateBytesPerSec.toDouble());
    final maxLabel = CloudShareUploadStreamHelper.formatSpeed(progress.maxRateBytesPerSec.toDouble());
    final rateRangeText = progress.minRateBytesPerSec == progress.maxRateBytesPerSec
        ? maxLabel
        : '$minLabel ~ $maxLabel';

    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withOpacity(0.28),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.colorScheme.primary.withOpacity(0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  value: isCompressing ? null : progress.fraction,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  isCompressing ? '正在高压缩打包本地数据库与规则...' : '正在流式上传至云空间',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
              if (!isCompressing)
                Text(
                  '${pct.toStringAsFixed(0)}%',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: theme.colorScheme.primary),
                ),
              if (onCancel != null && !isCompressing) ...[
                const SizedBox(width: 6),
                TextButton(
                  onPressed: onCancel,
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 28),
                  ),
                  child: const Text('取消'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: isCompressing ? null : progress.fraction,
            minHeight: 7,
            borderRadius: BorderRadius.circular(4),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              if (!isCompressing)
                Text(
                  '${CloudShareUploadStreamHelper.formatBytes(progress.sentBytes)} / ${CloudShareUploadStreamHelper.formatBytes(progress.totalBytes)}',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
              if (!isCompressing)
                Text(
                  '速率 ${CloudShareUploadStreamHelper.formatSpeed(progress.bytesPerSecond)}',
                  style: TextStyle(fontSize: 11.5, color: theme.colorScheme.primary, fontWeight: FontWeight.w500),
                ),
              Text(
                '云端限速 $rateRangeText',
                style: TextStyle(fontSize: 11.5, color: theme.hintColor),
              ),
              if (etaSec != null && etaSec > 0)
                Text(
                  '预计剩余 ${etaSec}s',
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
