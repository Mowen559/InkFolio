import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/download/download_service.dart';
import '../components/tv_focusable_card.dart';
import 'player_page.dart';

/// 离线缓存下载管理中心 (脱机自治管理大厅)
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Map<String, dynamic>> _allTasks = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    DownloadService.instance.addListener(_onDownloadServiceUpdate);
    _loadTasks();
  }

  @override
  void dispose() {
    DownloadService.instance.removeListener(_onDownloadServiceUpdate);
    _tabController.dispose();
    super.dispose();
  }

  void _onDownloadServiceUpdate() {
    if (mounted) {
      _loadTasks(showLoading: false);
    }
  }

  Future<void> _loadTasks({bool showLoading = true}) async {
    if (showLoading) {
      setState(() => _isLoading = true);
    }
    final tasks = await AppDatabase.instance.getAllDownloads();
    if (mounted) {
      setState(() {
        _allTasks = tasks;
        _isLoading = false;
      });
    }
  }

  List<Map<String, dynamic>> get _downloadingTasks => _allTasks
      .where((t) =>
          t['status'] == 'downloading' ||
          t['status'] == 'pending' ||
          t['status'] == 'paused' ||
          t['status'] == 'failed')
      .toList();

  List<Map<String, dynamic>> get _completedTasks =>
      _allTasks.where((t) => t['status'] == 'completed').toList();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('离线缓存'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: '全部 (${_allTasks.length})'),
            Tab(text: '下载中 (${_downloadingTasks.length})'),
            Tab(text: '已完成 (${_completedTasks.length})'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.cleaning_services_outlined),
            tooltip: '清空已完成记录',
            onPressed: _completedTasks.isEmpty ? null : _confirmClearCompleted,
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildTaskList(_allTasks),
                _buildTaskList(_downloadingTasks),
                _buildTaskList(_completedTasks),
              ],
            ),
    );
  }

  Widget _buildTaskList(List<Map<String, dynamic>> tasks) {
    if (tasks.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.download_done_rounded,
              size: 64,
              color: Colors.grey.withOpacity(0.4),
            ),
            const SizedBox(height: 16),
            const Text(
              '暂无相关缓存任务',
              style: TextStyle(color: Colors.grey, fontSize: 15),
            ),
          ],
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      itemCount: tasks.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final task = tasks[index];
        return _buildTaskCard(task);
      },
    );
  }

  Widget _buildTaskCard(Map<String, dynamic> task) {
    final id = task['id'] as String;
    final seriesTitle = task['series_title'] as String? ?? '未知作品';
    final episodeTitle = task['episode_title'] as String? ?? '';
    final ruleTitle = task['rule_title'] as String? ?? '未知规则';
    final rawStatus = task['status'] as String? ?? 'pending';
    final localPath = task['local_path'] as String? ?? '';

    // 内存实时态优先
    final liveStatus = DownloadService.instance.getStatus(id, rawStatus);
    final liveProgress = DownloadService.instance.getProgress(
      id,
      (task['progress'] as num?)?.toDouble() ?? 0.0,
    );

    final isCompleted = liveStatus == 'completed';
    final isDownloading = liveStatus == 'downloading';
    final isPaused = liveStatus == 'paused';
    final isFailed = liveStatus == 'failed';

    return TvFocusableCard(
      onTap: () {
        if (isCompleted) {
          _playLocalVideo(seriesTitle, episodeTitle, localPath);
        } else if (isDownloading) {
          DownloadService.instance.pauseTask(id);
        } else {
          DownloadService.instance.startTask(id);
        }
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.35),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: Theme.of(context).dividerColor.withOpacity(0.1),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        seriesTitle,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          if (episodeTitle.isNotEmpty) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withOpacity(0.12),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                episodeTitle,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Text(
                            ruleTitle,
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.color
                                  ?.withOpacity(0.7),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                _buildStatusAction(
                  id: id,
                  status: liveStatus,
                  onPlay: () => _playLocalVideo(
                    seriesTitle,
                    episodeTitle,
                    localPath,
                  ),
                  onPause: () => DownloadService.instance.pauseTask(id),
                  onResume: () => DownloadService.instance.startTask(id),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  tooltip: '删除任务与文件',
                  color: Colors.red.withOpacity(0.7),
                  onPressed: () => _confirmDeleteTask(id, seriesTitle),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: liveProgress.clamp(0.0, 1.0),
                minHeight: 6,
                backgroundColor: Theme.of(context).dividerColor.withOpacity(0.15),
                valueColor: AlwaysStoppedAnimation<Color>(
                  isCompleted
                      ? Colors.green
                      : isFailed
                          ? Colors.red
                          : Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _getStatusLabel(liveStatus),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: isCompleted
                        ? Colors.green
                        : isFailed
                            ? Colors.red
                            : Colors.grey,
                  ),
                ),
                Text(
                  '${(liveProgress * 100).toStringAsFixed(1)}%',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusAction({
    required String id,
    required String status,
    required VoidCallback onPlay,
    required VoidCallback onPause,
    required VoidCallback onResume,
  }) {
    if (status == 'completed') {
      return ElevatedButton.icon(
        style: ElevatedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          visualDensity: VisualDensity.compact,
        ),
        icon: const Icon(Icons.play_arrow_rounded, size: 18),
        label: const Text('播放'),
        onPressed: onPlay,
      );
    }
    if (status == 'downloading') {
      return IconButton(
        icon: const Icon(Icons.pause_circle_outline_rounded, size: 28),
        tooltip: '暂停',
        color: Theme.of(context).colorScheme.primary,
        onPressed: onPause,
      );
    }
    return IconButton(
      icon: const Icon(Icons.play_circle_outline_rounded, size: 28),
      tooltip: '开始/继续',
      color: Theme.of(context).colorScheme.primary,
      onPressed: onResume,
    );
  }

  String _getStatusLabel(String status) {
    switch (status) {
      case 'downloading':
        return '正在下载切片...';
      case 'paused':
        return '已暂停';
      case 'completed':
        return '已就绪 (脱机自治)';
      case 'failed':
        return '下载遇到问题，点击重试';
      default:
        return '等待调度';
    }
  }

  void _playLocalVideo(
    String seriesTitle,
    String episodeTitle,
    String localPath,
  ) {
    if (localPath.isEmpty || !File(localPath).existsSync()) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('本地视频文件缺失或已被清理')),
      );
      return;
    }

    final playUrl = 'file://$localPath';
    final fullTitle =
        episodeTitle.isNotEmpty ? '$seriesTitle - $episodeTitle' : seriesTitle;

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          videoUrl: playUrl,
          title: fullTitle,
        ),
      ),
    );
  }

  Future<void> _confirmDeleteTask(String id, String title) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('确定要删除“$title”的下载任务并清理本地切片文件吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await DownloadService.instance.deleteTask(id);
      _loadTasks(showLoading: false);
    }
  }

  Future<void> _confirmClearCompleted() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空已完成记录'),
        content: const Text('确定清空所有已完成任务记录吗？(注意：本地下载文件将被保留)'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await AppDatabase.instance.clearCompletedDownloads();
      _loadTasks(showLoading: false);
    }
  }
}
