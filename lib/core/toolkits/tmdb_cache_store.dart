import 'dart:convert';
import '../database/app_database.dart';

/// TMDB 影视元数据持久化缓存与刮削历史存储
///
/// 在本机 `AppDatabase` 中维护：
/// 1. `dsl_tmdb_scrape_history_v1`：按最近访问排序的已刮削/查看影视历史清单（供「影视元数据刮削」展示及离线回查）；
/// 2. `dsl_tmdb_meta_cache_v1`：详情（`fetchDetail`）与文件名匹配（`scrapeFilename`）磁盘快照（默认 7 天有效），
///    使其他小程序声明引用 `metadata-provider` 并传值时可秒级命中本地缓存，无需重复请求外网。
class TmdbCacheStore {
  TmdbCacheStore._();

  static const String _historyKey = 'dsl_tmdb_scrape_history_v1';
  static const String _metaCacheKey = 'dsl_tmdb_meta_cache_v1';
  static const int _maxHistory = 80;
  static const int _maxCacheEntries = 150;
  static const int _ttlMs = 7 * 24 * 60 * 60 * 1000;

  static List<Map<String, dynamic>>? _memHistory;
  static Map<String, dynamic>? _memMetaCache;

  static void clearForTest() {
    _memHistory = <Map<String, dynamic>>[];
    _memMetaCache = <String, dynamic>{};
  }

  static Future<String?> _readVarSafe(String key) async {
    try {
      return await AppDatabase.instance.getVar(key);
    } catch (_) {
      return null;
    }
  }

  static Future<void> _writeVarSafe(String key, String value) async {
    try {
      await AppDatabase.instance.putVar(key, value);
    } catch (_) {}
  }

  static String _buildScrapeKey(String title, String mediaType, int? year) =>
      'scrape::${title.trim().toLowerCase()}::${mediaType.trim().toLowerCase()}::${year ?? ''}';

  static String _buildDetailKey(String mediaType, String cleanId) =>
      'detail::${mediaType.trim().toLowerCase()}::${cleanId.trim()}';

  static Future<Map<String, dynamic>> _loadMetaCache() async {
    if (_memMetaCache != null) return _memMetaCache!;
    final raw = await _readVarSafe(_metaCacheKey);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _memMetaCache = Map<String, dynamic>.from(decoded);
          return _memMetaCache!;
        }
      } catch (_) {}
    }
    _memMetaCache = <String, dynamic>{};
    return _memMetaCache!;
  }

  static Future<void> _saveMetaCache(Map<String, dynamic> map) async {
    if (map.length > _maxCacheEntries) {
      final entries = map.entries.toList()
        ..sort((a, b) {
          final ta = a.value is Map ? ((a.value as Map)['cachedAt'] as num?)?.toInt() ?? 0 : 0;
          final tb = b.value is Map ? ((b.value as Map)['cachedAt'] as num?)?.toInt() ?? 0 : 0;
          return tb.compareTo(ta);
        });
      map = {for (final e in entries.take(_maxCacheEntries)) e.key: e.value};
    }
    _memMetaCache = map;
    await _writeVarSafe(_metaCacheKey, jsonEncode(map));
  }

  static Future<List<Map<String, dynamic>>> loadHistory() async {
    if (_memHistory != null) return List<Map<String, dynamic>>.from(_memHistory!);
    final raw = await _readVarSafe(_historyKey);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _memHistory = decoded
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .toList();
          return List<Map<String, dynamic>>.from(_memHistory!);
        }
      } catch (_) {}
    }
    _memHistory = <Map<String, dynamic>>[];
    return const [];
  }

  static Future<void> recordHistoryItem(
    Map<String, dynamic> rawItem, {
    String? query,
  }) async {
    final tmdbId = '${rawItem['tmdbId'] ?? rawItem['id'] ?? ''}'.trim();
    final title = '${rawItem['title'] ?? ''}'.trim();
    if (tmdbId.isEmpty || title.isEmpty || title == tmdbId) return;
    final mediaType = '${rawItem['mediaType'] ?? 'movie'}'.trim();
    final now = DateTime.now().millisecondsSinceEpoch;
    final year = '${rawItem['year'] ?? ''}'.trim();
    final rating = '${rawItem['rating'] ?? ''}'.trim();
    final existingBadge = '${rawItem['badge'] ?? ''}'.trim();
    final existingSub = '${rawItem['subtitle'] ?? ''}'.trim();

    final normalized = <String, dynamic>{
      'id': tmdbId,
      'tmdbId': rawItem['tmdbId'] ?? int.tryParse(tmdbId) ?? tmdbId,
      'mediaType': mediaType,
      'title': title,
      'cover': '${rawItem['cover'] ?? ''}'.trim(),
      'backdrop': '${rawItem['backdrop'] ?? ''}'.trim(),
      'year': year,
      'rating': rating,
      'badge': existingBadge.isNotEmpty
          ? existingBadge
          : (rating.isNotEmpty ? '★ $rating' : (mediaType == 'tv' ? '剧集' : '电影')),
      'subtitle': existingSub.isNotEmpty
          ? existingSub
          : [if (year.isNotEmpty) year, mediaType == 'tv' ? '剧集' : '电影'].join(' · '),
      'description': '${rawItem['description'] ?? ''}'.trim(),
      'genres': '${rawItem['genres'] ?? ''}'.trim(),
      'cast': '${rawItem['cast'] ?? ''}'.trim(),
      'url': 'tmdb://$mediaType/$tmdbId',
      'sourceId': 'toolkit-tmdb-scraper',
      'sourceType': 'tmdb',
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      'cachedAt': now,
    };

    final list = await loadHistory();
    final key = '$mediaType::$tmdbId';
    final filtered = list.where((e) => '${e['mediaType'] ?? 'movie'}::${e['tmdbId'] ?? e['id'] ?? ''}' != key).toList();
    filtered.insert(0, normalized);
    final trimmed = filtered.take(_maxHistory).toList();
    _memHistory = trimmed;
    await _writeVarSafe(_historyKey, jsonEncode(trimmed));
  }

  static Future<void> clearHistory() async {
    _memHistory = <Map<String, dynamic>>[];
    _memMetaCache = <String, dynamic>{};
    await _writeVarSafe(_historyKey, '[]');
    await _writeVarSafe(_metaCacheKey, '{}');
  }

  static Future<Map<String, dynamic>?> getCachedDetail(String mediaType, String cleanId) async {
    final map = await _loadMetaCache();
    final entry = map[_buildDetailKey(mediaType, cleanId)];
    if (entry is! Map) return null;
    final ts = (entry['cachedAt'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - ts > _ttlMs) return null;
    final data = entry['data'];
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  static Future<void> putCachedDetail(String mediaType, String cleanId, Map<String, dynamic> detail) async {
    if (cleanId.trim().isEmpty || detail.isEmpty) return;
    final map = await _loadMetaCache();
    map[_buildDetailKey(mediaType, cleanId)] = {
      'cachedAt': DateTime.now().millisecondsSinceEpoch,
      'data': detail,
    };
    await _saveMetaCache(map);
    await recordHistoryItem(detail);
  }

  static Future<Map<String, dynamic>?> getCachedScrape(String title, String mediaType, int? year) async {
    if (title.trim().isEmpty) return null;
    final map = await _loadMetaCache();
    final entry = map[_buildScrapeKey(title, mediaType, year)];
    if (entry is! Map) return null;
    final ts = (entry['cachedAt'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - ts > _ttlMs) return null;
    final data = entry['data'];
    return data is Map ? Map<String, dynamic>.from(data) : null;
  }

  static Future<void> putCachedScrape(String title, String mediaType, int? year, Map<String, dynamic> scrape) async {
    if (title.trim().isEmpty || scrape['matched'] is! Map) return;
    final map = await _loadMetaCache();
    map[_buildScrapeKey(title, mediaType, year)] = {
      'cachedAt': DateTime.now().millisecondsSinceEpoch,
      'data': scrape,
    };
    await _saveMetaCache(map);
    await recordHistoryItem(Map<String, dynamic>.from(scrape['matched'] as Map), query: title);
  }

  static Future<List<Map<String, dynamic>>> searchOfflineHistory(String keyword) async {
    final kw = keyword.trim().toLowerCase();
    if (kw.isEmpty) return const [];
    final list = await loadHistory();
    return list.where((e) {
      final t = '${e['title'] ?? ''}'.toLowerCase();
      final q = '${e['query'] ?? ''}'.toLowerCase();
      return t.contains(kw) || q.contains(kw);
    }).toList();
  }
}
