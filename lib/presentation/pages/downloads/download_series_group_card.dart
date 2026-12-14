import 'package:flutter/material.dart';
import '../../../core/download/download_service.dart';
import '../../../core/util/cache_manager_service.dart';
import 'download_item_opener.dart';
import 'download_series_grouping.dart';
import 'download_task_card.dart';

/// 按剧集/作品归集的折叠式离线缓存卡片（对齐桌面端 DownloadSeriesGroupCard）
class DownloadSeriesGroupCard extends StatelessWidget {
  final DownloadSeriesGroup group;
  final bool isCollapsed;
  final String Function(Map<String, dynamic> task) statusResolver;
  final double Function(Map<String, dynamic> task) progressResolver;
  final int Function(Map<String, dynamic> task) bytesResolver;
  final VoidCallback onToggleCollapse;
  final VoidCallback onDeleteSeries;
  final void Function(Map<String, dynamic> task) onDeleteTask;

  const DownloadSeriesGroupCard({
    super.key,
    required this.group,
    required this.isCollapsed,
    required this.statusResolver,
    required this.progressResolver,
    required this.bytesResolver,
    required this.onToggleCollapse,
    required this.onDeleteSeries,
    required this.onDeleteTask,
  });

  void _openGroupTask(BuildContext context, Map<String, dynamic> task) {
    final playlist = DownloadSeriesGrouping.buildOfflinePlaylist(
      group.tasks,
      task,
      statusResolver: statusResolver,
    );
    DownloadItemOpener.openCompleted(
      context,
      task,
      group.mediaType,
      seriesEpisodes: playlist.episodes.length > 1 ? playlist.episodes : null,
      initialEpisodeIndex: playlist.initialIndex,
    );
  }

  Map<String, dynamic>? _pickQuickPlayTask() {
    for (final t in group.tasks) {
      if (statusResolver(t) == 'completed') return t;
    }
    if (group.mediaType == DownloadMediaType.video && group.tasks.isNotEmpty) {
      return group.tasks.first;
    }
    return null;
  }

  String _collapsedEpisodePreview() {
    final labels = group.tasks
        .take(5)
        .map((t) => DownloadSeriesGrouping.extractSeriesAndEpisode(t).episodeLabel)
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    if (labels.isEmpty) return '点击展开查看 ${group.tasks.length} 项内容';
    final suffix = group.tasks.length > 5 ? ' ...等 ${group.tasks.length} 集' : '';
    return '${labels.join(' · ')}$suffix';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quickTask = _pickQuickPlayTask();
    final quickCompleted = quickTask != null && statusResolver(quickTask) == 'completed';
    final isAllDone = group.completedCount == group.tasks.length;

    return Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withAlpha(70),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor.withAlpha(42)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onToggleCollapse,
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                final narrow = constraints.maxWidth < 290;
                return Padding(
                  padding: EdgeInsets.fromLTRB(narrow ? 8 : 12, 12, narrow ? 4 : 8, 10),
                  child: Row(
                    children: [
                      Icon(
                        isCollapsed ? Icons.chevron_right_rounded : Icons.expand_more_rounded,
                        size: narrow ? 20 : 22,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      SizedBox(width: narrow ? 4 : 6),
                      if (!narrow) ...[
                        CircleAvatar(
                          radius: 18,
                          backgroundColor: theme.colorScheme.primary.withAlpha(28),
                          child: Icon(
                            DownloadTaskCard.iconForType(group.mediaType),
                            size: 18,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              group.seriesName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: narrow ? 14 : 15.5, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 4),
                            Wrap(
                              spacing: 6,
                              runSpacing: 4,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _buildBadge(
                                  theme,
                                  '共 ${group.tasks.length} 集',
                                  theme.colorScheme.secondaryContainer,
                                  theme.colorScheme.onSecondaryContainer,
                                ),
                                if (group.completedCount > 0)
                                  _buildBadge(
                                    theme,
                                    isAllDone ? '已全部缓存' : '已缓存 ${group.completedCount} 集',
                                    Colors.green.withAlpha(28),
                                    Colors.green.shade700,
                                  ),
                                if (group.activeCount > 0)
                                  _buildBadge(
                                    theme,
                                    '${group.activeCount} 缓存中',
                                    theme.colorScheme.primary.withAlpha(26),
                                    theme.colorScheme.primary,
                                  ),
                                Text(
                                  CacheManagerService.formatBytes(group.totalBytes),
                                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (quickTask != null)
                        narrow
                            ? IconButton(
                                icon: Icon(
                                  quickCompleted
                                      ? Icons.play_arrow_rounded
                                      : Icons.play_circle_outline_rounded,
                                  size: 19,
                                  color: theme.colorScheme.primary,
                                ),
                                tooltip: quickCompleted
                                    ? DownloadTaskCard.openLabelForType(group.mediaType)
                                    : '边下边播',
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                                onPressed: () => quickCompleted
                                    ? _openGroupTask(context, quickTask)
                                    : DownloadItemOpener.streamWhileDownloading(context, quickTask),
                              )
                            : TextButton.icon(
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                  minimumSize: const Size(0, 32),
                                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                ),
                                icon: Icon(
                                  quickCompleted
                                      ? Icons.play_arrow_rounded
                                      : Icons.play_circle_outline_rounded,
                                  size: 18,
                                ),
                                label: Text(
                                  quickCompleted
                                      ? DownloadTaskCard.openLabelForType(group.mediaType)
                                      : '边下边播',
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                                ),
                                onPressed: () => quickCompleted
                                    ? _openGroupTask(context, quickTask)
                                    : DownloadItemOpener.streamWhileDownloading(context, quickTask),
                              ),
                      IconButton(
                        icon: Icon(Icons.delete_outline_rounded, size: narrow ? 17 : 19),
                        tooltip: '删除「${group.seriesName}」全部缓存',
                        color: Colors.red.withAlpha(190),
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: BoxConstraints(
                          minWidth: narrow ? 28 : 32,
                          minHeight: narrow ? 28 : 32,
                        ),
                        onPressed: onDeleteSeries,
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          LinearProgressIndicator(
            value: group.averageProgress,
            minHeight: 3,
            backgroundColor: theme.dividerColor.withAlpha(28),
            valueColor: AlwaysStoppedAnimation<Color>(
              isAllDone ? Colors.green : theme.colorScheme.primary,
            ),
          ),
          if (isCollapsed)
            InkWell(
              onTap: onToggleCollapse,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Text(
                  _collapsedEpisodePreview(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
              child: Column(
                children: [
                  for (var i = 0; i < group.tasks.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    DownloadTaskCard(
                      task: group.tasks[i],
                      mediaType: group.mediaType,
                      liveStatus: statusResolver(group.tasks[i]),
                      liveProgress: progressResolver(group.tasks[i]),
                      liveBytes: bytesResolver(group.tasks[i]),
                      compactInGroup: true,
                      onOpenCompleted: () => _openGroupTask(context, group.tasks[i]),
                      onDelete: () => onDeleteTask(group.tasks[i]),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBadge(ThemeData theme, String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg)),
    );
  }
}
