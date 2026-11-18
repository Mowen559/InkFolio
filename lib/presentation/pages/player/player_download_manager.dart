import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/download/download_service.dart';

/// 播放器选集缓存与离线下载中枢
///
/// 专职负责检查已有离线任务、单集缓存入队与批量后台下载任务分发。
class PlayerDownloadManager {
  PlayerDownloadManager._();

  /// 格式化时间 Duration 为友好文本
  static String formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  /// 加载数据库中当前影视的离线缓存任务状态
  static Future<Map<String, String>> loadExistingDownloadTasks(String seriesTitle) async {
    try {
      final existingTasks = await AppDatabase.instance.getAllDownloads();
      final map = <String, String>{};
      for (final t in existingTasks) {
        if (t['series_title'] == seriesTitle) {
          final ep = t['episode_title'] as String?;
          final status = t['status'] as String?;
          if (ep != null && status != null) {
            map[ep] = status;
          }
        }
      }
      return map;
    } catch (e) {
      debugPrint('[PlayerDownloadManager] 读取下载任务列表失败: $e');
      return {};
    }
  }

  /// 缓存指定集
  static Future<bool> downloadEpisodeAtIndex({
    required int epIndex,
    required String seriesTitle,
    required String? ruleTitle,
    required List<dynamic>? episodes,
    required String defaultVideoUrl,
    required String? resolvedPlayUrl,
    required int currentEpIndex,
    required void Function(String text, IconData? icon) showOsd,
    bool showToast = true,
  }) async {
    final epTitle = (episodes != null && epIndex < episodes.length)
        ? (episodes[epIndex]['title'] ?? '第${epIndex + 1}集')
        : '正片';
    final targetUrl = (epIndex == currentEpIndex)
        ? (resolvedPlayUrl ?? defaultVideoUrl)
        : (episodes != null && epIndex < episodes.length
            ? (episodes[epIndex]['url'] ?? defaultVideoUrl)
            : defaultVideoUrl);

    final taskId = '${ruleTitle ?? "default"}_${seriesTitle}_$epTitle'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    try {
      await DownloadService.instance.enqueueTask(
        id: taskId,
        ruleTitle: ruleTitle ?? '默认规则',
        seriesTitle: seriesTitle,
        episodeTitle: epTitle,
        videoUrl: targetUrl,
      );
      if (showToast) {
        showOsd('已加入离线缓存: $epTitle', Icons.download_done_rounded);
      }
      return true;
    } catch (e) {
      if (showToast) {
        showOsd('添加离线缓存失败: $e', Icons.error_outline);
      }
      return false;
    }
  }

  /// 批量开始下载选中的剧集
  static Future<int> startBatchDownload({
    required Set<int> selectedIndices,
    required String seriesTitle,
    required String? ruleTitle,
    required List<dynamic>? episodes,
    required String defaultVideoUrl,
    required String? resolvedPlayUrl,
    required int currentEpIndex,
    required void Function(String text, IconData? icon) showOsd,
  }) async {
    if (selectedIndices.isEmpty) return 0;
    final sortedIndices = selectedIndices.toList()..sort();
    int successCount = 0;

    for (final idx in sortedIndices) {
      final success = await downloadEpisodeAtIndex(
        epIndex: idx,
        seriesTitle: seriesTitle,
        ruleTitle: ruleTitle,
        episodes: episodes,
        defaultVideoUrl: defaultVideoUrl,
        resolvedPlayUrl: resolvedPlayUrl,
        currentEpIndex: currentEpIndex,
        showOsd: showOsd,
        showToast: false,
      );
      if (success) successCount++;
    }
    return successCount;
  }
}

/// 播放器选集抽屉与批量下载交互状态控制器
class PlayerEpisodeStateController {
  static const int episodePageSize = 50;

  final String seriesTitle;
  final String? ruleTitle;
  final List<Map<String, String>>? episodes;
  final String defaultVideoUrl;
  final int Function() currentEpIndexProvider;
  final String? Function() resolvedPlayUrlProvider;
  final void Function(VoidCallback fn) setState;
  final void Function(String text, IconData? icon) showOsd;
  final VoidCallback cancelHideTimer;

  bool showEpisodeDrawer = false;
  bool isEpisodesReversed = false;
  int episodeRangeIndex = 0;
  bool isBatchDownloadMode = false;
  final Set<int> selectedDownloadIndices = {};
  Map<String, String> downloadStatusMap = {};
  bool isEnqueueingBatch = false;

  PlayerEpisodeStateController({
    required this.seriesTitle,
    required this.ruleTitle,
    required this.episodes,
    required this.defaultVideoUrl,
    required this.currentEpIndexProvider,
    required this.resolvedPlayUrlProvider,
    required this.setState,
    required this.showOsd,
    required this.cancelHideTimer,
  });

  int rangeIndexForEpisode(int epIndex, int totalCount, bool reversed) {
    if (totalCount <= episodePageSize) return 0;
    final displayPos = reversed ? (totalCount - 1 - epIndex) : epIndex;
    return (displayPos ~/ episodePageSize).clamp(0, (totalCount - 1) ~/ episodePageSize);
  }

  void openDrawer() {
    final total = episodes?.length ?? 0;
    setState(() {
      showEpisodeDrawer = true;
      isBatchDownloadMode = false;
      episodeRangeIndex = rangeIndexForEpisode(currentEpIndexProvider(), total, isEpisodesReversed);
    });
    cancelHideTimer();
    loadExistingDownloadTasks();
  }

  void closeDrawer() {
    setState(() {
      showEpisodeDrawer = false;
      isBatchDownloadMode = false;
    });
  }

  void toggleReversed() {
    final total = episodes?.length ?? 0;
    setState(() {
      isEpisodesReversed = !isEpisodesReversed;
      episodeRangeIndex = rangeIndexForEpisode(currentEpIndexProvider(), total, isEpisodesReversed);
    });
  }

  Future<void> loadExistingDownloadTasks() async {
    final map = await PlayerDownloadManager.loadExistingDownloadTasks(seriesTitle);
    setState(() => downloadStatusMap = map);
  }

  void enterBatchDownloadMode() {
    final total = episodes?.length ?? 0;
    if (total == 0) return;
    final curIdx = currentEpIndexProvider();
    setState(() {
      showEpisodeDrawer = true;
      isBatchDownloadMode = true;
      episodeRangeIndex = rangeIndexForEpisode(curIdx, total, isEpisodesReversed);
      selectedDownloadIndices
        ..clear()
        ..add(curIdx);
    });
    cancelHideTimer();
    loadExistingDownloadTasks();
  }

  void toggleSelectAll() {
    final total = episodes?.length ?? 0;
    if (total == 0) return;
    setState(() {
      if (selectedDownloadIndices.length == total) {
        selectedDownloadIndices.clear();
      } else {
        selectedDownloadIndices
          ..clear()
          ..addAll(List.generate(total, (i) => i));
      }
    });
  }

  void toggleItem(int index) {
    setState(() {
      if (selectedDownloadIndices.contains(index)) {
        selectedDownloadIndices.remove(index);
      } else {
        selectedDownloadIndices.add(index);
      }
    });
  }

  void handleDownloadAction() {
    if (episodes != null && episodes!.length > 1) {
      enterBatchDownloadMode();
    } else {
      PlayerDownloadManager.downloadEpisodeAtIndex(
        epIndex: currentEpIndexProvider(),
        seriesTitle: seriesTitle,
        ruleTitle: ruleTitle,
        episodes: episodes,
        defaultVideoUrl: defaultVideoUrl,
        resolvedPlayUrl: resolvedPlayUrlProvider(),
        currentEpIndex: currentEpIndexProvider(),
        showOsd: showOsd,
      );
    }
  }

  Future<void> startBatchDownload() async {
    if (selectedDownloadIndices.isEmpty) return;
    setState(() => isEnqueueingBatch = true);

    final successCount = await PlayerDownloadManager.startBatchDownload(
      selectedIndices: selectedDownloadIndices,
      seriesTitle: seriesTitle,
      ruleTitle: ruleTitle,
      episodes: episodes,
      defaultVideoUrl: defaultVideoUrl,
      resolvedPlayUrl: resolvedPlayUrlProvider(),
      currentEpIndex: currentEpIndexProvider(),
      showOsd: showOsd,
    );

    setState(() {
      isEnqueueingBatch = false;
      isBatchDownloadMode = false;
    });
    showOsd('已添加 $successCount 个视频至后台下载队列', Icons.download_done_rounded);
    loadExistingDownloadTasks();
  }
}
