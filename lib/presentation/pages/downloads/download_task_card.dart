import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/download/download_service.dart';
import '../../../core/util/cache_manager_service.dart';
import '../../components/tv_focusable_card.dart';
import 'download_item_opener.dart';

/// 离线缓存列表单项卡片（支持品类标识、体积展示、视频边下边播与分类打开）
class DownloadTaskCard extends StatelessWidget {
  final Map<String, dynamic> task;
  final DownloadMediaType mediaType;
  final String liveStatus;
  final double liveProgress;
  final int liveBytes;
  final VoidCallback onDelete;

  const DownloadTaskCard({
    super.key,
    required this.task,
    required this.mediaType,
    required this.liveStatus,
    required this.liveProgress,
    required this.liveBytes,
    required this.onDelete,
  });

  static IconData iconForType(DownloadMediaType type) => switch (type) {
        DownloadMediaType.video => Icons.movie_outlined,
        DownloadMediaType.music => Icons.music_note_rounded,
        DownloadMediaType.audiobook => Icons.headphones_rounded,
        DownloadMediaType.novel => Icons.menu_book_rounded,
        DownloadMediaType.image => Icons.photo_library_outlined,
        DownloadMediaType.other => Icons.insert_drive_file_outlined,
      };

  static String openLabelForType(DownloadMediaType type) => switch (type) {
        DownloadMediaType.video => '播放',
        DownloadMediaType.music || DownloadMediaType.audiobook => '收听',
        DownloadMediaType.novel => '阅读',
        DownloadMediaType.image => '看图',
        DownloadMediaType.other => '打开',
      };

  String _statusLabel() {
    final err = task['error_message']?.toString() ?? '';
    return switch (liveStatus) {
      'downloading' => '正在缓存...',
      'paused' => '已暂停',
      'completed' => '已就绪 (离线可用)',
      'failed' => err.isNotEmpty ? '失败: $err' : '下载异常，点击重试',
      _ => '等待调度',
    };
  }

  @override
  Widget build(BuildContext context) {
    final id = task['id'] as String;
    final seriesTitle = task['series_title'] as String? ?? '未知作品';
    final episodeTitle = task['episode_title'] as String? ?? '';
    final ruleTitle = task['rule_title'] as String? ?? '默认规则';
    final isCompleted = liveStatus == 'completed';
    final isDownloading = liveStatus == 'downloading';
    final isFailed = liveStatus == 'failed';
    final theme = Theme.of(context);
    final baseDir = DownloadService.instance.storageBaseDir;
    final taskDir = baseDir != null ? p.join(baseDir, id) : '';

    return TvFocusableCard(
      onTap: () {
        if (isCompleted) {
          DownloadItemOpener.openCompleted(context, task, mediaType);
        } else if (isDownloading) {
          DownloadService.instance.pauseTask(id);
        } else {
          DownloadService.instance.startTask(id);
        }
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.dividerColor.withOpacity(0.1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: theme.colorScheme.primary.withOpacity(0.12),
                  child: Icon(iconForType(mediaType), size: 19, color: theme.colorScheme.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(seriesTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 3),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(color: theme.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(5)),
                            child: Text(mediaType.label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: theme.colorScheme.onSecondaryContainer)),
                          ),
                          if (episodeTitle.isNotEmpty)
                            Text(episodeTitle, style: TextStyle(fontSize: 12, color: theme.colorScheme.primary, fontWeight: FontWeight.w600)),
                          Text('$ruleTitle · ${CacheManagerService.formatBytes(liveBytes)}', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!isCompleted && mediaType == DownloadMediaType.video)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
                      icon: const Icon(Icons.play_circle_fill_rounded, size: 16),
                      label: const Text('边下边播', style: TextStyle(fontSize: 12)),
                      onPressed: () => DownloadItemOpener.streamWhileDownloading(context, task),
                    ),
                  ),
                if (isCompleted)
                  FilledButton.icon(
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
                    icon: Icon(iconForType(mediaType), size: 16),
                    label: Text(openLabelForType(mediaType), style: const TextStyle(fontSize: 12)),
                    onPressed: () => DownloadItemOpener.openCompleted(context, task, mediaType),
                  )
                else if (isDownloading)
                  IconButton(
                    icon: const Icon(Icons.pause_circle_outline_rounded, size: 26),
                    tooltip: '暂停',
                    color: theme.colorScheme.primary,
                    onPressed: () => DownloadService.instance.pauseTask(id),
                  )
                else
                  IconButton(
                    icon: const Icon(Icons.play_circle_outline_rounded, size: 26),
                    tooltip: isFailed ? '重试' : '继续',
                    color: theme.colorScheme.primary,
                    onPressed: () => DownloadService.instance.startTask(id),
                  ),
                if (taskDir.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.folder_open_rounded, size: 19),
                    tooltip: '打开所在目录',
                    onPressed: () => DownloadItemOpener.revealFolder(context, taskDir),
                  ),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  tooltip: '删除任务与文件',
                  color: Colors.red.withOpacity(0.75),
                  onPressed: onDelete,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: liveProgress.clamp(0.0, 1.0),
                minHeight: 5,
                backgroundColor: theme.dividerColor.withOpacity(0.15),
                valueColor: AlwaysStoppedAnimation<Color>(
                  isCompleted ? Colors.green : (isFailed ? Colors.red : theme.colorScheme.primary),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    _statusLabel(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: isCompleted ? Colors.green : (isFailed ? Colors.red : Colors.grey)),
                  ),
                ),
                const SizedBox(width: 8),
                Text('${(liveProgress * 100).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
