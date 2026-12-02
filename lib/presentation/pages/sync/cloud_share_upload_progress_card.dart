import 'package:flutter/material.dart';
import '../../../core/market/cloud_share_upload_stream_helper.dart';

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
