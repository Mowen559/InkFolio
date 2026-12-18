import 'package:dio/dio.dart';

/// Bangumi (bgm.tv) 公开 v0 API 刮削器：补充动漫/剧集声优角色表与社区评分标签（无需 API Key）
class BangumiToolkitService {
  BangumiToolkitService._();

  static const String _baseUrl = 'https://api.bgm.tv/v0';
  static const Map<String, String> _headers = {
    'User-Agent': 'DeepCloud/1.0 (https://github.com/deepcloud)',
    'Accept': 'application/json',
  };
  static final Map<String, Map<String, dynamic>> _cache = {};

  static void clearCacheForTest() => _cache.clear();

  static String _norm(String raw) => raw
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_:：·.。,，!！?？()（）\[\]【】《》「」]'), '');

  static bool _isTitleMatch(String query, Map subject) {
    final nq = _norm(query);
    if (nq.length < 2) return false;
    final candidates = [
      '${subject['name_cn'] ?? ''}',
      '${subject['name'] ?? ''}',
    ].map(_norm).where((s) => s.isNotEmpty);
    for (final c in candidates) {
      if (c == nq) return true;
      if ((c.contains(nq) || nq.contains(c)) &&
          (c.length >= nq.length ? nq.length * 2 >= c.length : c.length * 2 >= nq.length)) {
        return true;
      }
    }
    return false;
  }

  static Future<dynamic> _safeGet(
    Dio dio,
    String path, {
    CancelToken? cancelToken,
  }) async {
    try {
      final resp = await dio.get<dynamic>(
        '$_baseUrl$path',
        cancelToken: cancelToken,
        options: Options(
          headers: _headers,
          responseType: ResponseType.json,
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 5),
          validateStatus: (_) => true,
        ),
      );
      return (resp.statusCode ?? 0) >= 200 && (resp.statusCode ?? 0) < 300 ? resp.data : null;
    } catch (_) {
      return null;
    }
  }

  /// 按标题检索 Bangumi 条目并拉取角色声优、制作人员及社区评分标签
  static Future<Map<String, dynamic>> fetchEnrichment(
    Dio dio, {
    required String title,
    int? year,
    CancelToken? cancelToken,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) return const {};
    final cacheKey = '${_norm(cleanTitle)}|${year ?? ''}';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    try {
      final searchResp = await dio.post<dynamic>(
        '$_baseUrl/search/subjects',
        queryParameters: const {'limit': 5},
        data: {
          'keyword': cleanTitle,
          'sort': 'match',
          'filter': const {'type': [2, 6]},
        },
        cancelToken: cancelToken,
        options: Options(
          headers: {..._headers, 'Content-Type': 'application/json'},
          responseType: ResponseType.json,
          connectTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 5),
          validateStatus: (_) => true,
        ),
      );
      if ((searchResp.statusCode ?? 0) < 200 || (searchResp.statusCode ?? 0) >= 300) return const {};
      final list = searchResp.data is Map && searchResp.data['data'] is List
          ? (searchResp.data['data'] as List).whereType<Map>().toList()
          : const <Map>[];
      final matched = list.cast<Map?>().firstWhere(
            (s) => s != null && _isTitleMatch(cleanTitle, s),
            orElse: () => null,
          );
      final id = matched?['id'];
      if (id == null) return const {};

      final results = await Future.wait([
        _safeGet(dio, '/subjects/$id', cancelToken: cancelToken),
        _safeGet(dio, '/subjects/$id/characters', cancelToken: cancelToken),
        _safeGet(dio, '/subjects/$id/persons', cancelToken: cancelToken),
      ]);

      final out = buildEnrichmentMap(
        subjectId: id,
        subject: results[0] is Map ? results[0] as Map : matched!,
        characters: results[1] is List ? results[1] as List : const [],
        persons: results[2] is List ? results[2] as List : const [],
      );
      if (_cache.length >= 64) _cache.remove(_cache.keys.first);
      _cache[cacheKey] = out;
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// 将 Bangumi 条目、角色、人物响应规整为通用详情增强字段
  static Map<String, dynamic> buildEnrichmentMap({
    required Object subjectId,
    required Map subject,
    required List characters,
    required List persons,
  }) {
    final castList = <Map<String, dynamic>>[];
    final seen = <String>{};

    for (final p in persons.whereType<Map>()) {
      final rel = '${p['relation'] ?? ''}'.trim();
      if (!rel.contains('导演') && !rel.contains('监督')) continue;
      final name = '${p['name'] ?? ''}'.trim();
      if (name.isEmpty || !seen.add('d:$name')) continue;
      final imgs = p['images'] is Map ? p['images'] as Map : const {};
      castList.add({
        'id': '${p['id'] ?? ''}',
        'name': name,
        'character': rel,
        'role': 'director',
        'avatar': '${imgs['medium'] ?? imgs['grid'] ?? ''}'.trim(),
      });
      if (castList.length >= 2) break;
    }

    var cvCount = 0;
    for (final c in characters.whereType<Map>()) {
      final charName = '${c['name'] ?? ''}'.trim();
      final actors = c['actors'] is List ? (c['actors'] as List).whereType<Map>().toList() : const <Map>[];
      if (actors.isEmpty) continue;
      final actor = actors.first;
      final actorName = '${actor['name'] ?? ''}'.trim();
      if (actorName.isEmpty || !seen.add('a:$actorName|$charName')) continue;
      final imgs = actor['images'] is Map ? actor['images'] as Map : const {};
      castList.add({
        'id': '${actor['id'] ?? ''}',
        'name': actorName,
        'character': charName.isNotEmpty ? 'CV: $charName' : '声优',
        'role': 'actor',
        'avatar': '${imgs['medium'] ?? imgs['grid'] ?? ''}'.trim(),
      });
      cvCount++;
      if (cvCount >= 12) break;
    }

    final ratingObj = subject['rating'] is Map ? subject['rating'] as Map : const {};
    final scoreNum = ratingObj['score'] is num ? (ratingObj['score'] as num).toDouble() : 0.0;
    final tagsList = subject['tags'] is List
        ? (subject['tags'] as List)
            .whereType<Map>()
            .take(6)
            .map((t) => '${t['name'] ?? ''}'.trim())
            .where((s) => s.isNotEmpty)
            .toList()
        : const <String>[];
    final imgs = subject['images'] is Map ? subject['images'] as Map : const {};

    return {
      'bgmId': subjectId,
      if (scoreNum > 0) 'bgmScore': scoreNum.toStringAsFixed(1),
      if (tagsList.isNotEmpty) 'bgmTags': tagsList,
      'bgmSummary': '${subject['summary'] ?? ''}'.trim(),
      'bgmCover': '${imgs['large'] ?? imgs['common'] ?? ''}'.trim(),
      if (castList.isNotEmpty) 'castList': castList,
    };
  }
}
