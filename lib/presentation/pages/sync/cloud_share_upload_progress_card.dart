import 'package:flutter/material.dart';
import '../../../core/market/cloud_share_upload_stream_helper.dart';

/// 云空间限速流式上传进度卡片（展示百分比、已传/总大小、实时速率、限速档位与取消操作）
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
    final limitLabel = CloudShareUploadStreamHelper.formatSpeed(progress.rateLimitBytesPerSec.toDouble());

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
                  isCompressing ? '正在高压缩打包本地数据库与规则...' : '正在限速流式上传至云空间',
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
                '限速上限 ${progress.rateLimitBytesPerSec > 0 ? limitLabel : "不限速"}',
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

/// 备份上传限速档位选择器（避免占满云端服务器带宽）
class CloudShareRateLimitSelector extends StatelessWidget {
  final int selectedBytesPerSec;
  final bool enabled;
  final ValueChanged<int> onChanged;

  const CloudShareRateLimitSelector({
    super.key,
    required this.selectedBytesPerSec,
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Icon(Icons.speed_rounded, size: 15, color: theme.hintColor),
        Text('上传限速', style: TextStyle(fontSize: 12, color: theme.hintColor)),
        for (final preset in CloudShareUploadStreamHelper.ratePresets)
          ChoiceChip(
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            label: Text(preset.label, style: const TextStyle(fontSize: 11.5)),
            selected: selectedBytesPerSec == preset.bytesPerSec,
            onSelected: enabled ? (_) => onChanged(preset.bytesPerSec) : null,
          ),
      ],
    );
  }
}
