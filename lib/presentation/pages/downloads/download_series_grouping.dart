import 'dart:io';
import '../../../core/download/download_media_classifier.dart';
import '../../../core/engine/netdisk_episode_cleaner.dart';

/// 按作品聚合后的离线缓存分组模型（对齐桌面端 DownloadSeriesGroupCard）
class DownloadSeriesGroup {
  final String groupKey;
  final String seriesName;
  final DownloadMediaType mediaType;
  final List<Map<String, dynamic>> tasks;
  final int totalBytes;
  final int completedCount;
  final int activeCount;
  final double averageProgress;
  final int latestCreatedAt;

  const DownloadSeriesGroup({
    required this.groupKey,
    required this.seriesName,
    required this.mediaType,
    required this.tasks,
    required this.totalBytes,
    required this.completedCount,
    required this.activeCount,
    required this.averageProgress,
    required this.latestCreatedAt,
  });

  bool get isMultiEpisode => tasks.length > 1;
}

/// 离线缓存任务的剧集归属解析、自然升序排序与离线选集清单生成工具
class DownloadSeriesGrouping {
  DownloadSeriesGrouping._();

  static final RegExp _explicitEpRegex = RegExp(r'第\s*0*(\d+)\s*[集话期章节回卷部]');
  static final RegExp _epCodeRegex = RegExp(r'(?:S\d+\s*)?(?:EP?|E)\s*0*(\d+)\b', caseSensitive: false);
  static final RegExp _anyNumberRegex = RegExp(r'0*(\d+)');
  static final RegExp _chunkRegex = RegExp(r'(\d+|\D+)');
  static final RegExp _splitSeriesEpRegex = RegExp(
    r'\s*[-_—|]\s*|\s+(?=第?\s*\d+\s*[集话期章节回]|EP?\d+\b|S\d+E\d+\b)',
    caseSensitive: false,
  );

  /// 提取任务归属的纯净作品名与单集展示名
  static ({String seriesName, String episodeLabel}) extractSeriesAndEpisode(
    Map<String, dynamic> task,
  ) {
    final rawSeries = (task['series_title']?.toString() ?? '').trim();
    final rawEp = (task['episode_title']?.toString() ?? '').trim();
    if (rawEp.isNotEmpty) {
      final cleanedSeries = rawSeries.isNotEmpty ? NetdiskEpisodeCleaner.cleanSeriesTitle(rawSeries) : '';
      return (
        seriesName: cleanedSeries.isNotEmpty ? cleanedSeries : (rawSeries.isNotEmpty ? rawSeries : '未知作品'),
        episodeLabel: rawEp,
      );
    }
    final clean = rawSeries.replaceAll(RegExp(r'\.(mp4|m3u8|mkv|avi|flv|ts|mov)$', caseSensitive: false), '').trim();
    if (clean.isEmpty) {
      return (seriesName: '未知作品', episodeLabel: '');
    }
    final netdisk = NetdiskEpisodeCleaner.parse(rawSeries);
    if (netdisk.episode != null && netdisk.seriesTitle.isNotEmpty) {
      return (seriesName: netdisk.seriesTitle, episodeLabel: netdisk.formattedEpisodeLabel);
    }
    final match = _splitSeriesEpRegex.firstMatch(clean);
    if (match != null && match.start >= 2) {
      final left = clean.substring(0, match.start).trim();
      final right = clean.substring(match.end).trim();
      if (left.length >= 2 && right.isNotEmpty) {
        return (seriesName: left, episodeLabel: right);
      }
    }
    return (seriesName: netdisk.seriesTitle.isNotEmpty ? netdisk.seriesTitle : clean, episodeLabel: '');
  }

  /// 从单集标题提取主排序集数（支持 `S02E05`、`第2季·第05集`、`第3集` / `EP05` / `S1E12` / 纯数字 `1, 3, 5`）
  static int? extractEpisodeSortNumber(String label) {
    final trimmed = label.trim();
    if (trimmed.isEmpty) return null;
    final parsed = NetdiskEpisodeCleaner.parse(trimmed);
    if (parsed.episode != null) {
      return parsed.season != null ? parsed.season! * 100000 + parsed.episode! : parsed.episode!;
    }
    final explicit = _explicitEpRegex.firstMatch(trimmed);
    if (explicit != null) return int.tryParse(explicit.group(1)!);
    final epCode = _epCodeRegex.firstMatch(trimmed);
    if (epCode != null) return int.tryParse(epCode.group(1)!);
    final anyNum = _anyNumberRegex.firstMatch(trimmed);
    if (anyNum != null) return int.tryParse(anyNum.group(1)!);
    return null;
  }

  /// 自然序字符串比较（保证 `第2集 < 第10集`、`EP3 < EP12`）
  static int naturalCompare(String a, String b) {
    final chunksA = _chunkRegex.allMatches(a.trim().toLowerCase()).map((m) => m.group(0)!).toList();
    final chunksB = _chunkRegex.allMatches(b.trim().toLowerCase()).map((m) => m.group(0)!).toList();
    final minLen = chunksA.length < chunksB.length ? chunksA.length : chunksB.length;
    for (var i = 0; i < minLen; i++) {
      final ca = chunksA[i];
      final cb = chunksB[i];
      final na = int.tryParse(ca);
      final nb = int.tryParse(cb);
      final cmp = (na != null && nb != null) ? na.compareTo(nb) : ca.compareTo(cb);
      if (cmp != 0) return cmp;
    }
    return chunksA.length.compareTo(chunksB.length);
  }

  /// 比较两条缓存任务的剧集顺序（默认 `ascending = true`，即从小到大排列）
  static int compareTasks(
    Map<String, dynamic> a,
    Map<String, dynamic> b, {
    bool ascending = true,
    bool compareSeriesFirst = false,
  }) {
    final infoA = extractSeriesAndEpisode(a);
    final infoB = extractSeriesAndEpisode(b);
    if (compareSeriesFirst) {
      final sCmp = naturalCompare(infoA.seriesName, infoB.seriesName);
      if (sCmp != 0) return sCmp;
    }

    final numA = extractEpisodeSortNumber(infoA.episodeLabel);
    final numB = extractEpisodeSortNumber(infoB.episodeLabel);
    if (numA != null && numB != null && numA != numB) {
      return ascending ? numA.compareTo(numB) : numB.compareTo(numA);
    }
    if ((numA != null) != (numB != null)) {
      return numA != null ? -1 : 1;
    }

    final nat = naturalCompare(infoA.episodeLabel, infoB.episodeLabel);
    if (nat != 0) return ascending ? nat : -nat;

    final tsA = (a['created_at'] as num?)?.toInt() ?? 0;
    final tsB = (b['created_at'] as num?)?.toInt() ?? 0;
    return ascending ? tsA.compareTo(tsB) : tsB.compareTo(tsA);
  }

  /// 将任务列表按作品统合分组，并按指定顺序排序组内剧集（默认从小到大）
  static List<DownloadSeriesGroup> groupAndSort(
    List<Map<String, dynamic>> tasks, {
    required DownloadMediaType Function(Map<String, dynamic> task) typeResolver,
    required String Function(Map<String, dynamic> task) statusResolver,
    required double Function(Map<String, dynamic> task) progressResolver,
    required int Function(Map<String, dynamic> task) bytesResolver,
    bool ascending = true,
  }) {
    final buckets = <String, _SeriesBucket>{};
    for (final task in tasks) {
      final info = extractSeriesAndEpisode(task);
      final type = typeResolver(task);
      final key = '${info.seriesName}||${type.name}';
      final bucket = buckets.putIfAbsent(
        key,
        () => _SeriesBucket(groupKey: key, seriesName: info.seriesName, mediaType: type),
      );
      bucket.tasks.add(task);
      bucket.totalBytes += bytesResolver(task);
      final st = statusResolver(task);
      final prog = progressResolver(task).clamp(0.0, 1.0);
      bucket.progressSum += st == 'completed' ? 1.0 : prog;
      if (st == 'completed') {
        bucket.completedCount++;
      } else if (st == 'downloading' || st == 'pending') {
        bucket.activeCount++;
      }
      final createdAt = (task['created_at'] as num?)?.toInt() ?? 0;
      if (createdAt > bucket.latestCreatedAt) {
        bucket.latestCreatedAt = createdAt;
      }
    }

    final groups = <DownloadSeriesGroup>[];
    for (final b in buckets.values) {
      final sorted = List<Map<String, dynamic>>.from(b.tasks)
        ..sort((a, c) => compareTasks(a, c, ascending: ascending));
      groups.add(
        DownloadSeriesGroup(
          groupKey: b.groupKey,
          seriesName: b.seriesName,
          mediaType: b.mediaType,
          tasks: sorted,
          totalBytes: b.totalBytes,
          completedCount: b.completedCount,
          activeCount: b.activeCount,
          averageProgress: sorted.isEmpty ? 0.0 : (b.progressSum / sorted.length).clamp(0.0, 1.0),
          latestCreatedAt: b.latestCreatedAt,
        ),
      );
    }

    groups.sort((a, b) {
      if ((a.activeCount > 0) != (b.activeCount > 0)) {
        return a.activeCount > 0 ? -1 : 1;
      }
      return b.latestCreatedAt.compareTo(a.latestCreatedAt);
    });
    return groups;
  }

  /// 为分组内已缓存剧集构建有序离线播放列表，返回完整剧集条目及当前点击索引
  static ({List<Map<String, String>> episodes, int initialIndex}) buildOfflinePlaylist(
    List<Map<String, dynamic>> sortedGroupTasks,
    Map<String, dynamic> targetTask, {
    required String Function(Map<String, dynamic> task) statusResolver,
    bool verifyFileExists = true,
  }) {
    final completed = sortedGroupTasks.where((t) {
      if (statusResolver(t) != 'completed') return false;
      final localPath = (t['local_path']?.toString() ?? '').trim();
      if (localPath.isEmpty) return false;
      return !verifyFileExists || File(localPath).existsSync();
    }).toList(growable: false);

    final episodes = <Map<String, String>>[];
    var initialIndex = 0;
    final targetId = targetTask['id']?.toString() ?? '';
    for (var i = 0; i < completed.length; i++) {
      final t = completed[i];
      final info = extractSeriesAndEpisode(t);
      final title = info.episodeLabel.isNotEmpty
          ? info.episodeLabel
          : (t['episode_title']?.toString().trim().isNotEmpty == true
              ? t['episode_title'].toString().trim()
              : '第 ${i + 1} 集');
      final localPath = t['local_path'].toString();
      episodes.add({'title': title, 'url': 'file://$localPath'});
      if ((t['id']?.toString() ?? '') == targetId) {
        initialIndex = i;
      }
    }
    return (episodes: episodes, initialIndex: initialIndex);
  }
}

class _SeriesBucket {
  final String groupKey;
  final String seriesName;
  final DownloadMediaType mediaType;
  final List<Map<String, dynamic>> tasks = <Map<String, dynamic>>[];
  int totalBytes = 0;
  int completedCount = 0;
  int activeCount = 0;
  double progressSum = 0.0;
  int latestCreatedAt = 0;

  _SeriesBucket({
    required this.groupKey,
    required this.seriesName,
    required this.mediaType,
  });
}
