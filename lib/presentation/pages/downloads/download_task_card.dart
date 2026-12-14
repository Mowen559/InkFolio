import 'dart:io';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../../../core/download/download_service.dart';
import '../../../core/util/cache_manager_service.dart';
import '../../components/tv_focusable_card.dart';
import 'download_item_opener.dart';

/// 离线缓存列表单项卡片（三层式防挤压布局：信息头 / 进度区 / 独立操作栏）
class DownloadTaskCard extends StatelessWidget {
  final Map<String, dynamic> task;
  final DownloadMediaType mediaType;
  final String liveStatus;
  final double liveProgress;
  final int liveBytes;
  final bool compactInGroup;
  final VoidCallback? onOpenCompleted;
  final VoidCallback onDelete;

  const DownloadTaskCard({
    super.key,
    required this.task,
    required this.mediaType,
    required this.liveStatus,
    required this.liveProgress,
    required this.liveBytes,
    this.compactInGroup = false,
    this.onOpenCompleted,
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

  bool get _isDesktop => Platform.isWindows || Platform.isMacOS || Platform.isLinux;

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
    final isCompleted = liveStatus == 'completed';
    final isDownloading = liveStatus == 'downloading';
    final theme = Theme.of(context);
    final baseDir = DownloadService.instance.storageBaseDir;
    final taskDir = baseDir != null ? p.join(baseDir, id) : '';

    return TvFocusableCard(
      onTap: () {
        if (isCompleted) {
          if (onOpenCompleted != null) {
            onOpenCompleted!();
          } else {
            DownloadItemOpener.openCompleted(context, task, mediaType);
          }
        } else if (isDownloading) {
          DownloadService.instance.pauseTask(id);
        } else {
          DownloadService.instance.startTask(id);
        }
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withAlpha(90),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: theme.dividerColor.withAlpha(30)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(theme),
            const SizedBox(height: 12),
            _buildProgress(theme, isCompleted),
            const SizedBox(height: 10),
            _buildActionRow(context, theme, id, taskDir, isCompleted, isDownloading),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme) {
    final seriesTitle = task['series_title'] as String? ?? '未知作品';
    final episodeTitle = task['episode_title'] as String? ?? '';
    final ruleTitle = task['rule_title'] as String? ?? '默认规则';
    final headline = (compactInGroup && episodeTitle.isNotEmpty) ? episodeTitle : seriesTitle;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (!compactInGroup) ...[
          CircleAvatar(
            radius: 19,
            backgroundColor: theme.colorScheme.primary.withAlpha(28),
            child: Icon(iconForType(mediaType), size: 19, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                headline,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: compactInGroup ? 14 : 15, fontWeight: FontWeight.w700, height: 1.25),
              ),
              const SizedBox(height: 5),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (!compactInGroup)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.secondaryContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        mediaType.label,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: theme.colorScheme.onSecondaryContainer),
                      ),
                    ),
                  if (!compactInGroup && episodeTitle.isNotEmpty)
                    Text(episodeTitle, style: TextStyle(fontSize: 12, color: theme.colorScheme.primary, fontWeight: FontWeight.w600)),
                  Text('$ruleTitle · ${CacheManagerService.formatBytes(liveBytes)}', style: TextStyle(fontSize: 12, color: theme.hintColor)),
                ],
              ),
            ],
          ),
        ),
        IconButton(
          icon: const Icon(Icons.delete_outline_rounded, size: 19),
          tooltip: '删除任务与文件',
          color: Colors.red.withAlpha(190),
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          onPressed: onDelete,
        ),
      ],
    );
  }

  Widget _buildProgress(ThemeData theme, bool isCompleted) {
    final isFailed = liveStatus == 'failed';
    return Column(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: liveProgress.clamp(0.0, 1.0),
            minHeight: 5,
            backgroundColor: theme.dividerColor.withAlpha(38),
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
                style: TextStyle(fontSize: 11.5, color: isCompleted ? Colors.green : (isFailed ? Colors.red : theme.hintColor)),
              ),
            ),
            const SizedBox(width: 8),
            Text('${(liveProgress * 100).toStringAsFixed(1)}%', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
          ],
        ),
      ],
    );
  }

  Widget _buildActionRow(
    BuildContext context,
    ThemeData theme,
    String id,
    String taskDir,
    bool isCompleted,
    bool isDownloading,
  ) {
    final isFailed = liveStatus == 'failed';
    const compactPad = EdgeInsets.symmetric(horizontal: 12, vertical: 7);
    const compactMin = Size(0, 34);
    const compactText = TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600);

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (isCompleted)
          FilledButton.icon(
            style: FilledButton.styleFrom(padding: compactPad, minimumSize: compactMin, tapTargetSize: MaterialTapTargetSize.shrinkWrap, textStyle: compactText),
            icon: Icon(iconForType(mediaType), size: 16),
            label: Text(openLabelForType(mediaType)),
            onPressed: () {
              if (onOpenCompleted != null) {
                onOpenCompleted!();
              } else {
                DownloadItemOpener.openCompleted(context, task, mediaType);
              }
            },
          )
        else if (mediaType == DownloadMediaType.video)
          FilledButton.tonalIcon(
            style: FilledButton.styleFrom(padding: compactPad, minimumSize: compactMin, tapTargetSize: MaterialTapTargetSize.shrinkWrap, textStyle: compactText),
            icon: const Icon(Icons.play_circle_fill_rounded, size: 16),
            label: const Text('边下边播'),
            onPressed: () => DownloadItemOpener.streamWhileDownloading(context, task),
          ),
        if (!isCompleted)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(padding: compactPad, minimumSize: compactMin, tapTargetSize: MaterialTapTargetSize.shrinkWrap, textStyle: compactText),
            icon: Icon(isDownloading ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 16),
            label: Text(isDownloading ? '暂停' : (isFailed ? '重试' : '继续')),
            onPressed: () => isDownloading ? DownloadService.instance.pauseTask(id) : DownloadService.instance.startTask(id),
          ),
        if (taskDir.isNotEmpty && _isDesktop)
          IconButton(
            icon: const Icon(Icons.folder_open_rounded, size: 19),
            tooltip: '打开所在目录',
            visualDensity: VisualDensity.compact,
            onPressed: () => DownloadItemOpener.revealFolder(context, taskDir),
          ),
      ],
    );
  }
}
