import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/download/download_hls_merger.dart';
import '../../core/download/download_media_classifier.dart';
import '../../core/download/download_service.dart';
import '../../core/util/cache_manager_service.dart';
import 'downloads/download_series_group_card.dart';
import 'downloads/download_series_grouping.dart';
import 'downloads/download_task_card.dart';
import 'downloads/downloads_search_filter_bar.dart';
import 'settings/download_settings_sheet.dart';

/// 全品类离线下载与缓存管理中心（视频 / 音乐 / 听书 / 小说 / 图片）
class DownloadsPage extends StatefulWidget {
  final bool embedded;
  const DownloadsPage({super.key, this.embedded = false});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Map<String, dynamic>> _allTasks = [];
  DownloadMediaType? _selectedType; // null 代表全部品类
  String _searchQuery = '';
  bool _isLoading = true;
  bool _groupBySeries = true;
  bool _sortAscending = true;
  bool _mergeHlsToVideo = true;
  final Set<String> _collapsedSeriesKeys = <String>{};
  int _loadedTaskListVersion = -1;
  Timer? _reloadDebounceTimer;
  bool _isReloadingTasks = false;
  bool _pendingReload = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    DownloadService.instance.addListener(_onDownloadServiceUpdate);
    _loadMergePref();
    _loadTasks();
  }

  Future<void> _loadMergePref() async {
    try {
      final enabled = await DownloadHlsMerger.isMergeEnabled();
      if (mounted) setState(() => _mergeHlsToVideo = enabled);
    } catch (_) {}
  }

  Future<void> _toggleMergePref() async {
    final next = !_mergeHlsToVideo;
    await DownloadHlsMerger.setMergeEnabled(next);
    if (!mounted) return;
    setState(() => _mergeHlsToVideo = next);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(next ? '已切换：下载完成后合并为原视频文件' : '已切换：保留 M3U8 索引与本地切片')));
  }

  @override
  void dispose() {
    _reloadDebounceTimer?.cancel();
    DownloadService.instance.removeListener(_onDownloadServiceUpdate);
    _tabController.dispose();
    super.dispose();
  }

  void _onDownloadServiceUpdate() {
    if (!mounted) return;
    final ver = DownloadService.instance.taskListVersion;
    if (ver != _loadedTaskListVersion) {
      _scheduleReloadTasks();
    } else {
      // 纯进度/字节心跳：直接读取内存快照重绘，零 SQLite 查询
      setState(() {});
    }
  }

  void _scheduleReloadTasks() {
    if (_reloadDebounceTimer?.isActive ?? false) return;
    _reloadDebounceTimer = Timer(const Duration(milliseconds: 80), () {
      if (mounted) _loadTasks(showLoading: false);
    });
  }

  Future<void> _loadTasks({bool showLoading = true}) async {
    if (_isReloadingTasks) {
      _pendingReload = true;
      return;
    }
    _isReloadingTasks = true;
    try {
      if (showLoading && mounted) setState(() => _isLoading = true);
      await DownloadService.instance.init();
      final targetVer = DownloadService.instance.taskListVersion;
      final tasks = await AppDatabase.instance.getAllDownloads();
      if (mounted) {
        setState(() {
          _allTasks = tasks;
          _loadedTaskListVersion = targetVer;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    } finally {
      _isReloadingTasks = false;
      if (_pendingReload && mounted) {
        _pendingReload = false;
        unawaited(_loadTasks(showLoading: false));
      }
    }
  }

  DownloadMediaType _typeOf(Map<String, dynamic> t) => DownloadMediaClassifier.infer(
        explicitType: t['media_type']?.toString(),
        ruleTitle: t['rule_title']?.toString(),
        url: t['video_url']?.toString() ?? '',
      );

  int _bytesOf(Map<String, dynamic> t) =>
      DownloadService.instance.getDiskBytes(t['id'] as String, (t['total_bytes'] as num?)?.toInt() ?? 0);

  String _statusOf(Map<String, dynamic> t) =>
      DownloadService.instance.getStatus(t['id'] as String, t['status'] as String? ?? 'pending');

  double _progressOf(Map<String, dynamic> t) =>
      DownloadService.instance.getProgress(t['id'] as String, (t['progress'] as num?)?.toDouble() ?? 0.0);

  List<Map<String, dynamic>> _applyFilters(List<Map<String, dynamic>> raw) {
    return raw.where((t) {
      if (_selectedType != null && _typeOf(t) != _selectedType) return false;
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final text = '${t['series_title']} ${t['episode_title']} ${t['rule_title']}'.toLowerCase();
        if (!text.contains(q)) return false;
      }
      return true;
    }).toList();
  }

  List<Map<String, dynamic>> get _filteredAll => _applyFilters(_allTasks);
  List<Map<String, dynamic>> get _filteredActive => _filteredAll
      .where((t) => DownloadService.instance.getStatus(t['id'] as String, t['status'] as String? ?? '') != 'completed')
      .toList();
  List<Map<String, dynamic>> get _filteredCompleted => _filteredAll
      .where((t) => DownloadService.instance.getStatus(t['id'] as String, t['status'] as String? ?? '') == 'completed')
      .toList();

  List<Widget> _buildHeaderActions(BuildContext context, {bool compact = false}) => [
        IconButton(
          icon: Icon(Icons.tune_rounded, size: compact ? 18 : 19),
          visualDensity: compact ? VisualDensity.compact : null,
          tooltip: '下载管理与并发设置',
          onPressed: () async {
            await DownloadSettingsSheet.show(context);
            await _loadMergePref();
          },
        ),
        IconButton(
          icon: Icon(_mergeHlsToVideo ? Icons.movie_creation_outlined : Icons.playlist_play_rounded, size: compact ? 18 : 19),
          visualDensity: compact ? VisualDensity.compact : null,
          tooltip: _mergeHlsToVideo ? '当前：M3U8 合并为原视频（点击切为保留 M3U8）' : '当前：保留 M3U8 切片（点击切为合并原视频）',
          onPressed: _toggleMergePref,
        ),
        if (_filteredAll.isNotEmpty) ...[
          IconButton(
            icon: Icon(_sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: compact ? 18 : 19),
            visualDensity: compact ? VisualDensity.compact : null,
            tooltip: _sortAscending ? '剧集从小到大（点击切为倒序）' : '剧集从大到小（点击切为正序）',
            onPressed: () => setState(() => _sortAscending = !_sortAscending),
          ),
          IconButton(
            icon: Icon(_groupBySeries ? Icons.folder_copy_outlined : Icons.view_agenda_outlined, size: compact ? 18 : 19),
            visualDensity: compact ? VisualDensity.compact : null,
            tooltip: _groupBySeries ? '按剧统合（点击切为平铺）' : '平铺列表（点击切为按剧统合）',
            onPressed: () => setState(() => _groupBySeries = !_groupBySeries),
          ),
          if (!compact)
            TextButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined, size: 19),
              label: Text(_selectedType == null ? '清理已完成' : '清理${_selectedType!.label}'),
              onPressed: _selectedType == null ? _confirmClearCompleted : _confirmClearCurrentType,
            )
          else
            IconButton(
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              visualDensity: VisualDensity.compact,
              tooltip: _selectedType == null ? '清理已完成' : '清理${_selectedType!.label}',
              onPressed: _selectedType == null ? _confirmClearCompleted : _confirmClearCurrentType,
            ),
        ],
      ];

  @override
  Widget build(BuildContext context) {
    final totalBytes = _filteredAll.fold<int>(0, (sum, t) => sum + _bytesOf(t));
    final typeLabel = _selectedType?.label ?? '全部品类';
    final searchAndTypeBar = DownloadsSearchFilterBar(
      embedded: widget.embedded,
      selectedType: _selectedType,
      allTasks: _allTasks,
      typeResolver: _typeOf,
      onSearchChanged: (v) => setState(() => _searchQuery = v),
      onSelectType: (val) => setState(() => _selectedType = val),
    );
    final tabBar = TabBar(
      controller: _tabController,
      isScrollable: widget.embedded,
      tabAlignment: widget.embedded ? TabAlignment.start : null,
      labelStyle: TextStyle(fontSize: widget.embedded ? 12 : 14, fontWeight: FontWeight.w600),
      tabs: [
        Tab(text: '全部 (${_filteredAll.length})'),
        Tab(text: '进行中 (${_filteredActive.length})'),
        Tab(text: '已完成 (${_filteredCompleted.length})'),
      ],
    );
    final taskTabsView = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : TabBarView(
            controller: _tabController,
            children: [
              _buildTaskList(_filteredAll),
              _buildTaskList(_filteredActive),
              _buildTaskList(_filteredCompleted),
            ],
          );

    if (widget.embedded) {
      final theme = Theme.of(context);
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 4, 2),
            child: Row(
              children: [
                Icon(Icons.download_for_offline_outlined, size: 17, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '离线缓存 · ${CacheManagerService.formatBytes(totalBytes)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
                ..._buildHeaderActions(context, compact: true),
              ],
            ),
          ),
          searchAndTypeBar,
          tabBar,
          Expanded(child: taskTabsView),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('离线缓存管理'),
            Text('$typeLabel · ${_filteredAll.length} 项 · ${CacheManagerService.formatBytes(totalBytes)}', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ],
        ),
        actions: _buildHeaderActions(context),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(92),
          child: Column(
            children: [
              searchAndTypeBar,
              tabBar,
            ],
          ),
        ),
      ),
      body: taskTabsView,
    );
  }

  Widget _buildTaskList(List<Map<String, dynamic>> tasks) {
    if (tasks.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.download_done_rounded, size: 58, color: Colors.grey.withOpacity(0.35)),
            const SizedBox(height: 12),
            const Text('暂无匹配的离线缓存任务', style: TextStyle(color: Colors.grey, fontSize: 14)),
          ],
        ),
      );
    }

    if (!_groupBySeries) {
      final flatSorted = List<Map<String, dynamic>>.from(tasks)
        ..sort((a, b) => DownloadSeriesGrouping.compareTasks(
              a,
              b,
              ascending: _sortAscending,
              compareSeriesFirst: true,
            ));
      return ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        itemCount: flatSorted.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, index) {
          final task = flatSorted[index];
          final id = task['id'] as String;
          return DownloadTaskCard(
            task: task,
            mediaType: _typeOf(task),
            liveStatus: _statusOf(task),
            liveProgress: _progressOf(task),
            liveBytes: _bytesOf(task),
            onDelete: () => _confirmDeleteTask(id, task['series_title'] as String? ?? '该任务'),
          );
        },
      );
    }

    final groups = DownloadSeriesGrouping.groupAndSort(
      tasks,
      typeResolver: _typeOf,
      statusResolver: _statusOf,
      progressResolver: _progressOf,
      bytesResolver: _bytesOf,
      ascending: _sortAscending,
    );
    final multiGroupKeys = groups.where((g) => g.isMultiEpisode).map((g) => g.groupKey).toList();
    final hasAnyExpandedMulti = multiGroupKeys.any((k) => !_collapsedSeriesKeys.contains(k));

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      itemCount: groups.length + (multiGroupKeys.isNotEmpty ? 1 : 0),
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, rawIdx) {
        if (multiGroupKeys.isNotEmpty && rawIdx == 0) {
          return Row(
            children: [
              Text(
                '共 ${groups.length} 部作品 · ${_sortAscending ? "剧集从小到大" : "剧集从大到小"}',
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
              ),
              const Spacer(),
              TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                icon: Icon(hasAnyExpandedMulti ? Icons.unfold_less_rounded : Icons.unfold_more_rounded, size: 16),
                label: Text(hasAnyExpandedMulti ? '全部收拢' : '全部展开', style: const TextStyle(fontSize: 12)),
                onPressed: () {
                  setState(() {
                    if (hasAnyExpandedMulti) {
                      _collapsedSeriesKeys.addAll(multiGroupKeys);
                    } else {
                      _collapsedSeriesKeys.removeAll(multiGroupKeys);
                    }
                  });
                },
              ),
            ],
          );
        }
        final idx = multiGroupKeys.isNotEmpty ? rawIdx - 1 : rawIdx;
        final group = groups[idx];
        if (!group.isMultiEpisode) {
          final task = group.tasks.single;
          final id = task['id'] as String;
          return DownloadTaskCard(
            task: task,
            mediaType: group.mediaType,
            liveStatus: _statusOf(task),
            liveProgress: _progressOf(task),
            liveBytes: _bytesOf(task),
            onDelete: () => _confirmDeleteTask(id, task['series_title'] as String? ?? '该任务'),
          );
        }
        return DownloadSeriesGroupCard(
          group: group,
          isCollapsed: _collapsedSeriesKeys.contains(group.groupKey),
          statusResolver: _statusOf,
          progressResolver: _progressOf,
          bytesResolver: _bytesOf,
          onToggleCollapse: () {
            setState(() {
              if (!_collapsedSeriesKeys.add(group.groupKey)) {
                _collapsedSeriesKeys.remove(group.groupKey);
              }
            });
          },
          onDeleteSeries: () => _confirmDeleteSeriesGroup(group),
          onDeleteTask: (t) => _confirmDeleteTask(
            t['id'] as String,
            '${group.seriesName} ${t['episode_title'] ?? ''}'.trim(),
          ),
        );
      },
    );
  }

  Future<void> _confirmDeleteSeriesGroup(DownloadSeriesGroup group) async {
    final msg = '确定要删除“${group.seriesName}”全部 ${group.tasks.length} 集任务并清理本地文件吗？';
    if (!await _confirmDialog('删除整剧缓存', msg)) return;
    for (final t in group.tasks) {
      await DownloadService.instance.deleteTask(t['id'] as String);
    }
    _loadTasks(showLoading: false);
  }

  Future<void> _confirmDeleteTask(String id, String title) async {
    if (!await _confirmDialog('确认删除', '确定要删除“$title”并彻底清理本地缓存文件吗？')) return;
    await DownloadService.instance.deleteTask(id);
    _loadTasks(showLoading: false);
  }

  Future<void> _confirmClearCurrentType() async {
    final t = _selectedType;
    if (t == null) return;
    if (!await _confirmDialog('清理${t.label}', '确定清理所有“${t.label}”离线任务及其本地文件吗？')) return;
    await DownloadService.instance.deleteTasksByMediaType(t);
    _loadTasks(showLoading: false);
  }

  Future<void> _confirmClearCompleted() async {
    if (!await _confirmDialog('清理全部已完成', '确定清理所有已完成的离线任务与本地文件吗？')) return;
    for (final t in _filteredCompleted) {
      await DownloadService.instance.deleteTask(t['id'] as String);
    }
    _loadTasks(showLoading: false);
  }

  Future<bool> _confirmDialog(String title, String content) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确认清理')),
        ],
      ),
    );
    return res == true;
  }
}
