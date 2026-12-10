import 'dart:convert';
import 'package:dio/dio.dart';
import '../database/app_database.dart';
import 'dsl_resource_source_store.dart';
import 'dsl_toolkit_catalog_router.dart';

/// 单部追更影视条目快照
class TrackedSeriesEntry {
  final String entryId;
  final String appId;
  final String sourceId;
  final String sourceType;
  final String apiBase;
  final String detailUrl;
  final String itemId;
  final String title;
  final String cover;
  final String badge;
  final int episodeCount;
  final bool hasUpdate;
  final int updatedAtMs;

  const TrackedSeriesEntry({
    required this.entryId,
    this.appId = '',
    required this.sourceId,
    this.sourceType = '',
    this.apiBase = '',
    this.detailUrl = '',
    required this.itemId,
    required this.title,
    this.cover = '',
    this.badge = '',
    this.episodeCount = 0,
    this.hasUpdate = false,
    this.updatedAtMs = 0,
  });

  static String buildId(String sourceId, String itemId) =>
      '${sourceId.trim()}::${itemId.trim()}';

  TrackedSeriesEntry copyWith({
    String? sourceType,
    String? apiBase,
    String? detailUrl,
    String? title,
    String? cover,
    String? badge,
    int? episodeCount,
    bool? hasUpdate,
    int? updatedAtMs,
  }) {
    return TrackedSeriesEntry(
      entryId: entryId,
      appId: appId,
      sourceId: sourceId,
      sourceType: sourceType ?? this.sourceType,
      apiBase: apiBase ?? this.apiBase,
      detailUrl: detailUrl ?? this.detailUrl,
      itemId: itemId,
      title: title ?? this.title,
      cover: cover ?? this.cover,
      badge: badge ?? this.badge,
      episodeCount: episodeCount ?? this.episodeCount,
      hasUpdate: hasUpdate ?? this.hasUpdate,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => {
        'entryId': entryId,
        if (appId.isNotEmpty) 'appId': appId,
        'sourceId': sourceId,
        if (sourceType.isNotEmpty) 'sourceType': sourceType,
        if (apiBase.isNotEmpty) 'apiBase': apiBase,
        if (detailUrl.isNotEmpty) 'detailUrl': detailUrl,
        'itemId': itemId,
        'title': title,
        'cover': cover,
        'badge': badge,
        'episodeCount': episodeCount,
        'hasUpdate': hasUpdate,
        'updatedAtMs': updatedAtMs,
      };

  factory TrackedSeriesEntry.fromJson(Map<String, dynamic> json) {
    final sourceId = '${json['sourceId'] ?? ''}'.trim();
    final itemId = '${json['itemId'] ?? ''}'.trim();
    final rawId = '${json['entryId'] ?? ''}'.trim();
    return TrackedSeriesEntry(
      entryId: rawId.isNotEmpty ? rawId : buildId(sourceId, itemId),
      appId: '${json['appId'] ?? ''}'.trim(),
      sourceId: sourceId,
      sourceType: '${json['sourceType'] ?? ''}'.trim(),
      apiBase: '${json['apiBase'] ?? ''}'.trim(),
      detailUrl: '${json['detailUrl'] ?? ''}'.trim(),
      itemId: itemId,
      title: '${json['title'] ?? ''}'.trim(),
      cover: '${json['cover'] ?? ''}'.trim(),
      badge: '${json['badge'] ?? ''}'.trim(),
      episodeCount: int.tryParse('${json['episodeCount'] ?? 0}') ?? 0,
      hasUpdate: json['hasUpdate'] == true,
      updatedAtMs: int.tryParse('${json['updatedAtMs'] ?? 0}') ?? 0,
    );
  }

  /// 转换为 DSL 通用卡片列表契约对象
  Map<String, dynamic> toCardMap() {
    final badgeText = hasUpdate
        ? '更新${episodeCount > 0 ? "·$episodeCount集" : ""}'
        : (badge.isNotEmpty ? badge : '追更中');
    final effectiveDetailUrl = detailUrl.isNotEmpty ? detailUrl : itemId;
    return {
      'id': itemId,
      'entryId': entryId,
      if (appId.isNotEmpty) 'appId': appId,
      'sourceId': sourceId,
      if (sourceType.isNotEmpty) 'sourceType': sourceType,
      'title': title,
      'cover': cover,
      'banner': cover,
      'badge': badgeText,
      'subtitle': episodeCount > 0 ? '已跟进 $episodeCount 集' : '等待剧集同步',
      'url': effectiveDetailUrl,
      'detailUrl': effectiveDetailUrl,
      'apiBase': apiBase,
      'episodeCount': episodeCount,
      'hasUpdate': hasUpdate,
      'tracking': true,
    };
  }
}

/// 「追更中」核心持久化与更新检测服务（零内置商用域名）
class SeriesTrackerService {
  SeriesTrackerService._();

  static const String storageKey = 'dsl_series_tracker_v1';

  static Future<List<TrackedSeriesEntry>> loadTracked({String appId = ''}) async {
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final cleanAppId = appId.trim();
      return decoded
          .whereType<Map>()
          .map((e) => TrackedSeriesEntry.fromJson(Map<String, dynamic>.from(e)))
          .where((e) => e.itemId.isNotEmpty && e.title.isNotEmpty)
          .where((e) => cleanAppId.isEmpty || e.appId == cleanAppId)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<bool> isTracked({
    required String sourceId,
    required String itemId,
    String appId = '',
  }) async {
    final targetId = TrackedSeriesEntry.buildId(sourceId, itemId);
    final items = await loadTracked(appId: appId);
    return items.any((e) => e.entryId == targetId || e.itemId == itemId.trim());
  }

  static Future<Map<String, dynamic>> toggleTrack({
    required String sourceId,
    required String itemId,
    required String title,
    String appId = '',
    String sourceType = '',
    String apiBase = '',
    String detailUrl = '',
    String cover = '',
    String badge = '',
    int episodeCount = 0,
  }) async {
    final cleanItemId = itemId.trim();
    final cleanTitle = title.trim();
    if (cleanItemId.isEmpty || cleanTitle.isEmpty) {
      return const {'tracked': false};
    }
    final cleanAppId = appId.trim();
    final targetId = TrackedSeriesEntry.buildId(sourceId, cleanItemId);
    final current = List<TrackedSeriesEntry>.from(await loadTracked());
    final existingIdx = current.indexWhere(
      (e) => e.entryId == targetId && (cleanAppId.isEmpty || e.appId.isEmpty || e.appId == cleanAppId),
    );
    if (existingIdx >= 0) {
      current.removeAt(existingIdx);
      await _saveAll(current);
      return {'tracked': false, 'label': '加入追更', 'entryId': targetId};
    }
    final added = TrackedSeriesEntry(
      entryId: targetId,
      appId: cleanAppId,
      sourceId: sourceId.trim(),
      sourceType: sourceType.trim(),
      apiBase: apiBase.trim(),
      detailUrl: detailUrl.trim(),
      itemId: cleanItemId,
      title: cleanTitle,
      cover: cover.trim(),
      badge: badge.trim().isNotEmpty ? badge.trim() : '追更中',
      episodeCount: episodeCount > 0 ? episodeCount : 0,
      hasUpdate: false,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    current.insert(0, added);
    await _saveAll(current);
    return {'tracked': true, 'label': '已追更 · 点击取消', 'entryId': targetId, 'entry': added.toCardMap()};
  }

  static Future<void> removeTracked(String entryId, {String appId = ''}) async {
    final cleanAppId = appId.trim();
    final current = List<TrackedSeriesEntry>.from(await loadTracked());
    current.removeWhere(
      (e) => (e.entryId == entryId || e.itemId == entryId) && (cleanAppId.isEmpty || e.appId == cleanAppId),
    );
    await _saveAll(current);
  }

  static Future<void> clearAll({String appId = ''}) async {
    final cleanAppId = appId.trim();
    if (cleanAppId.isEmpty) {
      await _saveAll(const []);
      return;
    }
    final current = List<TrackedSeriesEntry>.from(await loadTracked());
    current.removeWhere((e) => e.appId == cleanAppId);
    await _saveAll(current);
  }

  /// 向关联影视源检查追更剧集数量增量并更新提醒状态
  static Future<List<Map<String, dynamic>>> checkUpdates(
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final current = List<TrackedSeriesEntry>.from(await loadTracked());
    if (current.isEmpty) return const [];
    final sources = await DslResourceSourceStore.loadAll();
    final byId = {for (final s in sources) s.id: s};
    var changed = false;

    for (var i = 0; i < current.length; i++) {
      final item = current[i];
      final src = byId[item.sourceId];
      if (src == null) continue;
      try {
        final detail = await DslToolkitCatalogRouter.handleCatalogStage(
          src,
          stage: 'detail',
          step: {'id': item.itemId, 'title': item.title, 'cover': item.cover},
          dio: dio,
          cancelToken: cancelToken,
        );
        if (detail is! Map) continue;
        final playlists = detail['playlists'];
        var maxEpisodes = 0;
        if (playlists is List) {
          for (final pl in playlists.whereType<Map>()) {
            final eps = pl['episodes'];
            if (eps is List && eps.length > maxEpisodes) {
              maxEpisodes = eps.length;
            }
          }
        }
        if (maxEpisodes > item.episodeCount) {
          current[i] = item.copyWith(
            episodeCount: maxEpisodes,
            badge: '更新至 $maxEpisodes 集',
            hasUpdate: item.episodeCount > 0,
            updatedAtMs: DateTime.now().millisecondsSinceEpoch,
          );
          changed = true;
        }
      } catch (_) {}
    }

    if (changed) await _saveAll(current);
    return current.map((e) => e.toCardMap()).toList();
  }

  static Future<void> _saveAll(List<TrackedSeriesEntry> items) async {
    final raw = jsonEncode(items.map((e) => e.toJson()).toList());
    await AppDatabase.instance.putVar(storageKey, raw);
  }
}
