import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/download/download_media_classifier.dart';
import '../../core/download/download_service.dart';
import '../../core/util/cache_manager_service.dart';
import 'downloads/download_task_card.dart';

/// 全品类离线下载与缓存管理中心（视频 / 音乐 / 听书 / 小说 / 图片）
class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Map<String, dynamic>> _allTasks = [];
  DownloadMediaType? _selectedType; // null 代表全部品类
  String _searchQuery = '';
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
    if (mounted) _loadTasks(showLoading: false);
  }

  Future<void> _loadTasks({bool showLoading = true}) async {
    if (showLoading) setState(() => _isLoading = true);
    await DownloadService.instance.init();
    final tasks = await AppDatabase.instance.getAllDownloads();
    if (mounted) {
      setState(() {
        _allTasks = tasks;
        _isLoading = false;
      });
    }
  }

  DownloadMediaType _typeOf(Map<String, dynamic> t) => DownloadMediaClassifier.infer(
        explicitType: t['media_type']?.toString(),
        ruleTitle: t['rule_title']?.toString(),
        url: t['video_url']?.toString() ?? '',
      );

  int _bytesOf(Map<String, dynamic> t) =>
      DownloadService.instance.getDiskBytes(t['id'] as String, (t['total_bytes'] as num?)?.toInt() ?? 0);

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

  @override
  Widget build(BuildContext context) {
    final totalBytes = _filteredAll.fold<int>(0, (sum, t) => sum + _bytesOf(t));
    final typeLabel = _selectedType?.label ?? '全部品类';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('离线缓存管理'),
            Text('$typeLabel · ${_filteredAll.length} 项 · ${CacheManagerService.formatBytes(totalBytes)}', style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ],
        ),
        actions: [
          if (_filteredAll.isNotEmpty)
            TextButton.icon(
              icon: const Icon(Icons.delete_sweep_outlined, size: 19),
              label: Text(_selectedType == null ? '清理已完成' : '清理${_selectedType!.label}'),
              onPressed: _selectedType == null ? _confirmClearCompleted : _confirmClearCurrentType,
            ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(132),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                child: TextField(
                  decoration: InputDecoration(
                    hintText: '搜索作品名称、章节或来源规则...',
                    prefixIcon: const Icon(Icons.search, size: 19),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 8),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onChanged: (v) => setState(() => _searchQuery = v.trim()),
                ),
              ),
              SizedBox(
                height: 40,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  children: [
                    _buildCategoryChip(null, '全部', _allTasks.length),
                    for (final type in [
                      DownloadMediaType.video,
                      DownloadMediaType.music,
                      DownloadMediaType.audiobook,
                      DownloadMediaType.novel,
                      DownloadMediaType.image,
                    ])
                      _buildCategoryChip(type, type.label, _allTasks.where((t) => _typeOf(t) == type).length),
                  ],
                ),
              ),
              TabBar(
                controller: _tabController,
                tabs: [
                  Tab(text: '全部 (${_filteredAll.length})'),
                  Tab(text: '进行中 (${_filteredActive.length})'),
                  Tab(text: '已完成 (${_filteredCompleted.length})'),
                ],
              ),
            ],
          ),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildTaskList(_filteredAll),
                _buildTaskList(_filteredActive),
                _buildTaskList(_filteredCompleted),
              ],
            ),
    );
  }

  Widget _buildCategoryChip(DownloadMediaType? type, String label, int count) {
    final selected = _selectedType == type;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text('$label ($count)', style: const TextStyle(fontSize: 12)),
        selected: selected,
        visualDensity: VisualDensity.compact,
        onSelected: (_) => setState(() => _selectedType = type),
      ),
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
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      itemCount: tasks.length,
      separatorBuilder: (_, __) => const SizedBox(height: 10),
      itemBuilder: (_, index) {
        final task = tasks[index];
        final id = task['id'] as String;
        return DownloadTaskCard(
          task: task,
          mediaType: _typeOf(task),
          liveStatus: DownloadService.instance.getStatus(id, task['status'] as String? ?? 'pending'),
          liveProgress: DownloadService.instance.getProgress(id, (task['progress'] as num?)?.toDouble() ?? 0.0),
          liveBytes: _bytesOf(task),
          onDelete: () => _confirmDeleteTask(id, task['series_title'] as String? ?? '该任务'),
        );
      },
    );
  }

  Future<void> _confirmDeleteTask(String id, String title) async {
    final ok = await _confirmDialog('确认删除', '确定要删除“$title”并彻底清理本地缓存文件吗？');
    if (ok) {
      await DownloadService.instance.deleteTask(id);
      _loadTasks(showLoading: false);
    }
  }

  Future<void> _confirmClearCurrentType() async {
    final t = _selectedType;
    if (t == null) return;
    final ok = await _confirmDialog('清理${t.label}', '确定清理所有“${t.label}”离线任务及其本地文件吗？');
    if (ok) {
      await DownloadService.instance.deleteTasksByMediaType(t);
      _loadTasks(showLoading: false);
    }
  }

  Future<void> _confirmClearCompleted() async {
    final ok = await _confirmDialog('清理全部已完成', '确定清理所有已完成的离线任务与本地文件吗？');
    if (ok) {
      for (final t in _filteredCompleted) {
        await DownloadService.instance.deleteTask(t['id'] as String);
      }
      _loadTasks(showLoading: false);
    }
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
