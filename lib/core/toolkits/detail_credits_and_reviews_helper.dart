import 'tmdb_toolkit_service.dart';

/// 详情页演职员表与外部影评数据结构化提取工具
class DetailCreditsAndReviewsHelper {
  DetailCreditsAndReviewsHelper._();

  static String _resolveAvatar(String? rawPath, TmdbConfig cfg) {
    var clean = (rawPath ?? '').trim();
    if (clean.isEmpty) return '';
    if (clean.startsWith('/http://') || clean.startsWith('/https://')) {
      clean = clean.substring(1);
    }
    return TmdbToolkitService.resolveImageUrl(clean, size: 'w185', config: cfg);
  }

  /// 从 TMDB `credits` 提取结构化演职员列表（导演优先，最多 12 位演员）
  static List<Map<String, dynamic>> extractTmdbCastList(
    dynamic rawCredits,
    TmdbConfig cfg,
  ) {
    if (rawCredits is! Map) return const [];
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};

    final crew = rawCredits['crew'];
    if (crew is List) {
      for (final item in crew.whereType<Map>()) {
        if ('${item['job'] ?? ''}'.trim() != 'Director') continue;
        final name = '${item['name'] ?? ''}'.trim();
        if (name.isEmpty || !seen.add('d:$name')) continue;
        out.add({
          'id': '${item['id'] ?? ''}',
          'name': name,
          'character': '导演',
          'role': 'director',
          'avatar': _resolveAvatar(item['profile_path']?.toString(), cfg),
        });
        if (out.length >= 2) break;
      }
    }

    final cast = rawCredits['cast'];
    if (cast is List) {
      var actorCount = 0;
      for (final item in cast.whereType<Map>()) {
        final name = '${item['name'] ?? ''}'.trim();
        if (name.isEmpty || !seen.add('a:$name')) continue;
        out.add({
          'id': '${item['id'] ?? ''}',
          'name': name,
          'character': '${item['character'] ?? ''}'.trim(),
          'role': 'actor',
          'avatar': _resolveAvatar(item['profile_path']?.toString(), cfg),
        });
        actorCount++;
        if (actorCount >= 12) break;
      }
    }
    return out;
  }

  /// 从 TMDB `reviews` 提取结构化影评列表（最多 10 条）
  static List<Map<String, dynamic>> extractTmdbReviews(
    dynamic rawReviews,
    TmdbConfig cfg,
  ) {
    final results = rawReviews is Map
        ? rawReviews['results']
        : (rawReviews is List ? rawReviews : null);
    if (results is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final item in results.whereType<Map>()) {
      final content = '${item['content'] ?? ''}'.trim();
      if (content.isEmpty) continue;
      final details = item['author_details'] is Map
          ? item['author_details'] as Map
          : const <String, dynamic>{};
      final author = '${details['name'] ?? details['username'] ?? item['author'] ?? '匿名影迷'}'.trim();
      final rawRating = details['rating'];
      final rating = rawRating is num && rawRating > 0
          ? rawRating.toStringAsFixed(rawRating % 1 == 0 ? 0 : 1)
          : '';
      final rawDate = '${item['created_at'] ?? ''}'.trim();
      final createdAt = rawDate.length >= 10 ? rawDate.substring(0, 10) : rawDate;
      out.add({
        'id': '${item['id'] ?? ''}',
        'author': author.isNotEmpty ? author : '匿名影迷',
        'avatar': _resolveAvatar(details['avatar_path']?.toString(), cfg),
        'rating': rating,
        'content': content,
        'createdAt': createdAt,
        'source': 'TMDB',
      });
      if (out.length >= 10) break;
    }
    return out;
  }

  /// 从 TMDB `images.backdrops` 提取高清横版剧照列表（最多 10 张）
  static List<String> extractTmdbBackdrops(dynamic rawImages, TmdbConfig cfg) {
    if (rawImages is! Map || rawImages['backdrops'] is! List) return const [];
    final out = <String>[];
    for (final item in (rawImages['backdrops'] as List).whereType<Map>()) {
      final path = '${item['file_path'] ?? ''}'.trim();
      if (path.isEmpty) continue;
      final url = TmdbToolkitService.resolveImageUrl(path, size: 'w780', config: cfg);
      if (url.isNotEmpty && !out.contains(url)) out.add(url);
      if (out.length >= 10) break;
    }
    return out;
  }

  /// 从采集源自身字段解析演职员兜底列表（适用于短剧等未入库 TMDB 的内容）
  static List<Map<String, dynamic>> parseSourceCastFallback(
    Map<String, dynamic> detail,
  ) {
    final out = <Map<String, dynamic>>[];
    final seen = <String>{};
    void appendNames(String raw, {required String role, required String label, required int limit}) {
      var added = 0;
      for (final seg in raw.split(RegExp(r'[,，、/|]+'))) {
        final name = seg.trim();
        if (name.isEmpty || name == '未知' || name == '内详' || !seen.add('$role:$name')) continue;
        out.add({'name': name, 'character': label, 'role': role, 'avatar': ''});
        added++;
        if (added >= limit) break;
      }
    }

    final directors = '${detail['director'] ?? detail['vodDirector'] ?? detail['vod_director'] ?? ''}'.trim();
    if (directors.isNotEmpty) {
      appendNames(directors, role: 'director', label: '导演', limit: 2);
    }
    final actors = '${detail['actor'] ?? detail['actors'] ?? detail['vodActor'] ?? detail['vod_actor'] ?? detail['cast'] ?? ''}'.trim();
    if (actors.isNotEmpty) {
      appendNames(actors, role: 'actor', label: '演员', limit: 12);
    }
    return out;
  }
}
