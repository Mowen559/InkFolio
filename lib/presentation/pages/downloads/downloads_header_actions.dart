import 'package:flutter/material.dart';

enum _DownloadsToolbarAction { sort, grouping, clear }

/// Responsive toolbar shared by embedded and standalone download views.
class DownloadsHeaderActions extends StatelessWidget {
  final bool hasTasks;
  final bool compact;
  final bool condensed;
  final bool mergeHlsToVideo;
  final bool sortAscending;
  final bool groupBySeries;
  final String clearLabel;
  final VoidCallback onOpenSettings;
  final VoidCallback onToggleMerge;
  final VoidCallback onToggleSort;
  final VoidCallback onToggleGrouping;
  final VoidCallback onClear;

  const DownloadsHeaderActions({
    super.key,
    required this.hasTasks,
    required this.compact,
    required this.condensed,
    required this.mergeHlsToVideo,
    required this.sortAscending,
    required this.groupBySeries,
    required this.clearLabel,
    required this.onOpenSettings,
    required this.onToggleMerge,
    required this.onToggleSort,
    required this.onToggleGrouping,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _settingsButton(context),
          _mergeButton(),
          if (hasTasks && condensed) _overflowMenu(),
          if (hasTasks && !condensed) ..._standardActions(),
        ],
      );

  Widget _settingsButton(BuildContext context) => IconButton(
        icon: Icon(Icons.tune_rounded, size: compact ? 18 : 19),
        visualDensity: compact ? VisualDensity.compact : null,
        tooltip: '下载管理与并发设置',
        onPressed: onOpenSettings,
      );

  Widget _mergeButton() => IconButton(
        icon: Icon(
          mergeHlsToVideo
              ? Icons.movie_creation_outlined
              : Icons.playlist_play_rounded,
          size: compact ? 18 : 19,
        ),
        visualDensity: compact ? VisualDensity.compact : null,
        tooltip: mergeHlsToVideo
            ? '当前：M3U8 合并为原视频（点击切为保留 M3U8）'
            : '当前：保留 M3U8 切片（点击切为合并原视频）',
        onPressed: onToggleMerge,
      );

  List<Widget> _standardActions() => [
        IconButton(
          icon: Icon(
            sortAscending
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded,
            size: compact ? 18 : 19,
          ),
          visualDensity: compact ? VisualDensity.compact : null,
          tooltip: sortAscending ? '剧集从小到大（点击切为倒序）' : '剧集从大到小（点击切为正序）',
          onPressed: onToggleSort,
        ),
        IconButton(
          icon: Icon(
            groupBySeries
                ? Icons.folder_copy_outlined
                : Icons.view_agenda_outlined,
            size: compact ? 18 : 19,
          ),
          visualDensity: compact ? VisualDensity.compact : null,
          tooltip: groupBySeries ? '按剧统合（点击切为平铺）' : '平铺列表（点击切为按剧统合）',
          onPressed: onToggleGrouping,
        ),
        _clearAction(),
      ];

  Widget _clearAction() => compact
      ? IconButton(
          icon: const Icon(Icons.delete_sweep_outlined, size: 18),
          visualDensity: VisualDensity.compact,
          tooltip: clearLabel,
          onPressed: onClear,
        )
      : TextButton.icon(
          icon: const Icon(Icons.delete_sweep_outlined, size: 19),
          label: Text(clearLabel),
          onPressed: onClear,
        );

  Widget _overflowMenu() => PopupMenuButton<_DownloadsToolbarAction>(
        tooltip: '更多操作',
        padding: EdgeInsets.zero,
        iconSize: 18,
        itemBuilder: (_) => [
          PopupMenuItem(
            value: _DownloadsToolbarAction.sort,
            child: Text(sortAscending ? '倒序排序' : '正序排序'),
          ),
          PopupMenuItem(
            value: _DownloadsToolbarAction.grouping,
            child: Text(groupBySeries ? '切换为平铺列表' : '切换为按剧统合'),
          ),
          PopupMenuItem(
            value: _DownloadsToolbarAction.clear,
            child: Text(clearLabel),
          ),
        ],
        onSelected: _selectOverflowAction,
        child: const SizedBox(
          width: 36,
          height: 36,
          child: Center(child: Icon(Icons.more_horiz_rounded, size: 18)),
        ),
      );

  void _selectOverflowAction(_DownloadsToolbarAction action) {
    switch (action) {
      case _DownloadsToolbarAction.sort:
        onToggleSort();
      case _DownloadsToolbarAction.grouping:
        onToggleGrouping();
      case _DownloadsToolbarAction.clear:
        onClear();
    }
  }
}
