import 'dart:async';
import 'package:dio/dio.dart';

typedef CatalogStageFetcher = Future<dynamic> Function(
  Map<String, dynamic> step, {
  required String hostAppId,
  required Dio dio,
  CancelToken? cancelToken,
});

/// 首页全分类平铺聚合加载器：限流并发逐个增量回调，兼容 List/Map 目录格式，防止单分类超时拖慢首屏。
class DslHomeSectionsLoader {
  DslHomeSectionsLoader._();

  static const int _maxConcurrentRequests = 3;
  static const Duration _perCategoryTimeout = Duration(seconds: 8);
  static const Duration _cacheTtl = Duration(seconds: 60);

  static final Map<String, ({DateTime expireAt, List<Map<String, dynamic>> data})> _cache = {};

  static const Set<String> _placeholderLabels = {
    '全部', '全部频道', '全部资源', '首页', '推荐', '精选', 'latest', 'all',
  };

  static void clearCache() => _cache.clear();

  static bool isAllPlaceholder(Map<String, dynamic> cat) {
    final val = '${cat['value'] ?? cat['id'] ?? ''}'.trim();
    final label = '${cat['label'] ?? cat['title'] ?? cat['name'] ?? ''}'.trim();
    if (val.isEmpty) return true;
    return _placeholderLabels.contains(label.toLowerCase());
  }

  static List<Map<String, dynamic>> normalizeCategoryOptions(dynamic raw) {
    if (raw is! List) return const [];
    final seen = <String>{};
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      if (isAllPlaceholder(map)) continue;
      final val = '${map['value'] ?? map['id'] ?? ''}'.trim();
      final label = '${map['label'] ?? map['title'] ?? map['name'] ?? val}'.trim();
      if (val.isEmpty || label.isEmpty || !seen.add(val)) continue;
      out.add({...map, 'value': val, 'label': label});
    }
    return out;
  }

  static List<Map<String, dynamic>> _extractItems(dynamic raw, int maxItems) {
    final dynamic listCandidate = raw is List
        ? raw
        : (raw is Map ? (raw['list'] ?? raw['items'] ?? raw['data']) : null);
    if (listCandidate is! List || listCandidate.isEmpty) return const [];
    return listCandidate
        .whereType<Map>()
        .take(maxItems)
        .map((e) => Map<String, dynamic>.from(e))
        .toList(growable: false);
  }

  static Future<List<Map<String, dynamic>>> load(
    Map<String, dynamic> step, {
    required String hostAppId,
    required Dio dio,
    required CatalogStageFetcher queryStage,
    CancelToken? cancelToken,
    void Function(List<Map<String, dynamic>> partial)? onPartial,
  }) async {
    final maxCategories = (int.tryParse('${step['maxCategories'] ?? 8}') ?? 8).clamp(1, 16);
    final maxPerCategory = (int.tryParse('${step['maxItemsPerCategory'] ?? 6}') ?? 6).clamp(1, 24);
    final srcKey = '${step['sourceId'] ?? ''}'.trim();
    final apiKey = '${step['apiBaseUrl'] ?? step['apiBase'] ?? ''}'.trim();
    final cacheKey = '$hostAppId::$srcKey::$apiKey::$maxCategories::$maxPerCategory';

    final cached = step['bypassCache'] == true ? null : _cache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expireAt)) {
      return cached.data;
    }

    var categories = normalizeCategoryOptions(step['categories']);
    if (categories.isEmpty) {
      try {
        final rawCategories = await queryStage(
          {...step, 'stage': 'categories'},
          hostAppId: hostAppId,
          dio: dio,
          cancelToken: cancelToken,
        ).timeout(_perCategoryTimeout);
        categories = normalizeCategoryOptions(rawCategories);
      } catch (_) {
        categories = const [];
      }
    }
    if (categories.isEmpty) return const [];

    final candidates = categories.take((maxCategories + 2).clamp(1, categories.length)).toList(growable: false);
    final slots = List<Map<String, dynamic>?>.filled(candidates.length, null);
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (cancelToken?.isCancelled == true) return;
        final i = nextIndex++;
        if (i >= candidates.length) return;
        final cat = candidates[i];
        final val = '${cat['value'] ?? ''}';
        final label = '${cat['label'] ?? val}';
        try {
          final rawList = await queryStage(
            {...step, 'stage': 'list', 'category': val, 'page': 1},
            hostAppId: hostAppId,
            dio: dio,
            cancelToken: cancelToken,
          ).timeout(_perCategoryTimeout, onTimeout: () => const <dynamic>[]);
          final items = _extractItems(rawList, maxPerCategory);
          if (items.isEmpty) continue;
          slots[i] = <String, dynamic>{
            'categoryId': val,
            'title': label,
            'id': val,
            'label': label,
            'value': val,
            'items': items,
          };
          if (onPartial != null && cancelToken?.isCancelled != true) {
            onPartial(slots.whereType<Map<String, dynamic>>().take(maxCategories).toList(growable: false));
          }
        } catch (_) {}
      }
    }

    final workerCount = candidates.length < _maxConcurrentRequests ? candidates.length : _maxConcurrentRequests;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    final result = slots.whereType<Map<String, dynamic>>().take(maxCategories).toList(growable: false);
    if (result.isNotEmpty) {
      _cache[cacheKey] = (expireAt: DateTime.now().add(_cacheTtl), data: result);
    }
    return result;
  }
}
