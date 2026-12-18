import 'dart:convert';
import 'package:dio/dio.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'detail_credits_and_reviews_helper.dart';
import 'local_credential_vault_service.dart';
import 'tmdb_cache_store.dart';
import 'tmdb_models.dart';

export 'tmdb_models.dart';

class _TmdbCacheItem {
  final dynamic data;
  final int timestampMs;
  const _TmdbCacheItem(this.data, this.timestampMs);
}

/// 纯白盒 TMDB 刮削、影视元数据检索与图像重写引擎（供独立小程序、Widget.tmdb 及自定义页复用）
class TmdbToolkitService {
  TmdbToolkitService._();

  static const String _configStorageKey = 'dsl_tmdb_config_v1';
  static final Map<String, _TmdbCacheItem> _memoryCache = {};
  static TmdbConfig? _configCache;
  static int _configDbEpoch = -1;
  static int _configKvEpoch = -1;

  static final RegExp _noiseRe = RegExp(
    r'\b(1080p|2160p|720p|480p|4k|bluray|blu-ray|bdrip|brrip|webrip|web-dl|webdl|hdtv|dvdrip|remux|hdr|dv|x264|x265|h264|h265|hevc|avc|aac|ac3|dts|truehd|atmos|10bit|8bit|hi10p|uncut|extended|remastered|proper|repack|multi|dual|chs|cht|gb|big5)\b.*$',
    caseSensitive: false,
  );
  static final RegExp _episodeRe = RegExp(r'S(\d{1,2})E(\d{1,3})', caseSensitive: false);
  static final RegExp _movieYearRe = RegExp(r'^(.+?)[.(（【\[\s]+((?:19|20)\d{2})');

  static void clearCacheForTest() {
    _memoryCache.clear();
    _configCache = null;
    TmdbCacheStore.clearForTest();
  }

  static Future<TmdbConfig> loadConfig() async {
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_configCache != null && _configDbEpoch == de && _configKvEpoch == ke) {
      return _configCache!;
    }
    var cfg = const TmdbConfig();
    try {
      final raw = await AppDatabase.instance.getVar(_configStorageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) cfg = TmdbConfig.fromMap(Map<String, dynamic>.from(decoded));
      } else {
        final vaultRec = (await LocalCredentialVaultService.loadNamespace('tmdb'))['config'];
        if (vaultRec != null && vaultRec.secret.trim().startsWith('{')) {
          final decoded = jsonDecode(vaultRec.secret);
          if (decoded is Map) cfg = TmdbConfig.fromMap(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
    if (de == AppDatabase.dbInstanceEpoch && ke == AppDatabase.kvMutationEpoch) {
      _configCache = cfg;
      _configDbEpoch = de;
      _configKvEpoch = ke;
    }
    return cfg;
  }

  static Future<void> saveConfig(TmdbConfig config) async {
    _memoryCache.clear();
    _configCache = null;
    final encoded = jsonEncode(config.toMap());
    await AppDatabase.instance.putVar(_configStorageKey, encoded);
    _configCache = config;
    _configDbEpoch = AppDatabase.dbInstanceEpoch;
    _configKvEpoch = AppDatabase.kvMutationEpoch;
    try {
      if (config.isConfigured || config.apiProxy.trim().isNotEmpty || config.imageProxy.trim().isNotEmpty) {
        await LocalCredentialVaultService.saveSecret(
          'tmdb',
          'config',
          encoded,
          accountName: 'TMDB',
          ruleMap: const {'title': 'TMDB 配置', 'tokenOnly': true},
        );
      } else {
        await LocalCredentialVaultService.clearSecret('tmdb', 'config');
      }
    } catch (_) {}
  }

  static String _cleanTitle(String raw) {
    final trimmed = raw.trim();
    if (RegExp(r'^[0-9a-f]{24,}$', caseSensitive: false).hasMatch(trimmed) ||
        RegExp(r'^https?://', caseSensitive: false).hasMatch(trimmed)) {
      return '';
    }
    return trimmed
        .replaceFirst(RegExp(r'^[A-Za-z0-9]{1,3}\^'), '')
        .replaceAll(RegExp(r'[《》〈〉「」『』]'), '')
        .replaceAll(RegExp(r'[\(\（\[【][^)\）\]】]*(?:国漫|日漫|美剧|韩剧|全集|4K|1080P|HDR|臻彩|高码|杜比|蓝光|原盘|纯享|重制|特效|国语|粤语|中字|双语|双字|内封|内嵌|压制|修复|未删减|合集|抢先|DV|IMAX|\d+fps|夸克|阿里|百度|迅雷|UC|完结|更新|\d{4})[^)\）\]】]*[\)\）\]】]', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'(?:更新至?\s*\d+\s*集|全\s*\d+\s*集|第\s*\d+\s*[-~～到至]\s*\d+\s*集|夸克网盘|阿里云盘|百度网盘|UC网盘|高码率|无删减|网盘资源).*$'), '')
        .replaceAll(RegExp(r'(?<=[\u4e00-\u9fa5])[._]+(?=[\u4e00-\u9fa5])'), '')
        .replaceAll(RegExp(r'[._]+'), ' ')
        .replaceAll(_noiseRe, '')
        .replaceAll(RegExp(r'[\s\-(\[（【]+$'), '')
        .trim();
  }

  /// 文件名/片名一站式刮削（离线解析 + TMDB 候选匹配）
  static ParsedMediaFilename parseMediaFilename(String basename) {
    final stem = basename
        .replaceAll(RegExp(r'\.[A-Za-z0-9]{2,5}$'), '')
        .replaceAll(RegExp(r'^.*[/\\]'), '')
        .replaceFirst(RegExp(r'^[A-Za-z0-9]{1,3}\^'), '');
    final ep = _episodeRe.firstMatch(stem);
    if (ep != null) {
      final series = _cleanTitle(stem.substring(0, ep.start));
      return ParsedMediaFilename(
        type: 'episode',
        title: series.isNotEmpty ? series : stem,
        series: series.isNotEmpty ? series : stem,
        season: int.tryParse(ep.group(1) ?? ''),
        episode: int.tryParse(ep.group(2) ?? ''),
      );
    }
    final mv = _movieYearRe.firstMatch(stem);
    if (mv != null) {
      final cleaned = _cleanTitle(mv.group(1) ?? '');
      return ParsedMediaFilename(
        type: 'movie',
        title: cleaned.isNotEmpty ? cleaned : stem,
        year: int.tryParse(mv.group(2) ?? ''),
      );
    }
    final cleaned = _cleanTitle(stem);
    return ParsedMediaFilename(type: 'movie', title: cleaned.isNotEmpty ? cleaned : stem);
  }

  static String resolveImageUrl(String? path, {String size = 'w500', TmdbConfig? config}) {
    final clean = (path ?? '').trim();
    if (clean.isEmpty) return '';
    if (clean.startsWith('http://') || clean.startsWith('https://')) {
      final customProxy = config?.imageProxy.trim() ?? '';
      if (customProxy.isNotEmpty && clean.contains('image.tmdb.org/t/p/')) {
        return clean.replaceFirst(RegExp(r'https?://image\.tmdb\.org/t/p'), config!.effectiveImageBase);
      }
      return clean;
    }
    final base = config?.effectiveImageBase ?? TmdbConfig.defaultImageBase;
    final normalized = clean.startsWith('/') ? clean : '/$clean';
    return '$base/$size$normalized';
  }

  static Future<dynamic> requestEndpoint(
    Dio dio,
    String endpoint, {
    Map<String, dynamic>? query,
    CancelToken? cancelToken,
    TmdbConfig? overrideConfig,
  }) async {
    final cfg = overrideConfig ?? await loadConfig();
    if (!cfg.isConfigured) {
      throw StateError('尚未配置 TMDB API Key（请在「组件与刮削 -> TMDB 刮削器」中设置您自己的 v3 Key 或 v4 Read Access Token）');
    }
    final cleanEp = endpoint.startsWith('/') ? endpoint : '/$endpoint';
    final params = <String, dynamic>{
      'language': cfg.language,
      if (query != null) ...query,
    };
    final headers = <String, dynamic>{};
    if (cfg.apiKey.startsWith('eyJ')) {
      headers['Authorization'] = 'Bearer ${cfg.apiKey}';
    } else {
      params.putIfAbsent('api_key', () => cfg.apiKey);
    }
    final cacheKey = '$cleanEp::${jsonEncode(params)}';
    final hit = _memoryCache[cacheKey];
    final now = DateTime.now().millisecondsSinceEpoch;
    if (hit != null && now - hit.timestampMs < 120000) return hit.data;

    final url = '${cfg.effectiveApiBase}$cleanEp';
    final opts = Options(headers: headers, responseType: ResponseType.json, connectTimeout: const Duration(seconds: 6), sendTimeout: const Duration(seconds: 10), receiveTimeout: const Duration(seconds: 12), validateStatus: (_) => true);
    Response<dynamic> resp;
    try {
      resp = await dio.get<dynamic>(url, queryParameters: params, cancelToken: cancelToken, options: opts);
    } on DioException {
      if (!identical(dio, AppHttpClient.instance.directDio)) rethrow;
      resp = await AppHttpClient.instance.dio.get<dynamic>(url, queryParameters: params, cancelToken: cancelToken, options: opts);
    }
    final code = resp.statusCode ?? 0;
    if (code < 200 || code >= 300) {
      final errMsg = resp.data is Map ? '${resp.data['status_message'] ?? resp.data['message'] ?? ''}' : '';
      throw StateError('TMDB 请求失败 ($code)${errMsg.isNotEmpty ? ': $errMsg' : ''}');
    }
    final data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    _memoryCache[cacheKey] = _TmdbCacheItem(data, now);
    return data;
  }

  static List<Map<String, dynamic>> normalizeResultList(
    dynamic rawData,
    TmdbConfig cfg, {
    String? fallbackMediaType,
  }) {
    final list = rawData is Map && rawData['results'] is List ? (rawData['results'] as List).whereType<Map>() : const <Map>[];
    final out = <Map<String, dynamic>>[];
    for (final r in list) {
      final mediaType = '${r['media_type'] ?? fallbackMediaType ?? (r['first_air_date'] != null ? 'tv' : 'movie')}';
      if (mediaType == 'person') continue;
      final dateStr = '${r['release_date'] ?? r['first_air_date'] ?? ''}';
      final year = dateStr.length >= 4 ? dateStr.substring(0, 4) : '';
      final vote = r['vote_average'] is num ? (r['vote_average'] as num).toDouble() : 0.0;
      final idStr = '${r['id'] ?? ''}';
      out.add({
        'id': idStr,
        'tmdbId': r['id'],
        'mediaType': mediaType,
        'title': '${r['title'] ?? r['name'] ?? r['original_title'] ?? r['original_name'] ?? '未命名'}',
        'cover': resolveImageUrl(r['poster_path']?.toString(), size: 'w500', config: cfg),
        'backdrop': resolveImageUrl(r['backdrop_path']?.toString(), size: 'w780', config: cfg),
        'posterPath': '${r['poster_path'] ?? ''}',
        'backdropPath': '${r['backdrop_path'] ?? ''}',
        'year': year,
        'rating': vote > 0 ? vote.toStringAsFixed(1) : '',
        'badge': vote > 0 ? '★ ${vote.toStringAsFixed(1)}' : (mediaType == 'tv' ? '剧集' : '电影'),
        'subtitle': [if (year.isNotEmpty) year, mediaType == 'tv' ? '剧集' : '电影'].join(' · '),
        'description': '${r['overview'] ?? ''}',
        'url': 'tmdb://$mediaType/$idStr',
        'sourceId': 'toolkit-tmdb-scraper',
        'sourceType': 'tmdb',
      });
    }
    return out;
  }

  static Future<List<Map<String, dynamic>>> fetchTrending(
    Dio dio, {
    String mediaType = 'all',
    String timeWindow = 'day',
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final cfg = await loadConfig();
    if (!cfg.isConfigured) return const [];
    final data = await requestEndpoint(dio, '/trending/$mediaType/$timeWindow', query: {'page': page}, cancelToken: cancelToken, overrideConfig: cfg);
    return normalizeResultList(data, cfg);
  }

  static Future<List<Map<String, dynamic>>> discover(
    Dio dio, {
    String mediaType = 'movie',
    String sortBy = 'popularity.desc',
    String genre = '',
    int page = 1,
    CancelToken? cancelToken,
  }) async {
    final cfg = await loadConfig();
    if (!cfg.isConfigured) return const [];
    final data = await requestEndpoint(
      dio,
      '/discover/$mediaType',
      query: {
        'sort_by': sortBy,
        'page': page,
        if (genre.trim().isNotEmpty) 'with_genres': genre.trim(),
      },
      cancelToken: cancelToken,
      overrideConfig: cfg,
    );
    return normalizeResultList(data, cfg, fallbackMediaType: mediaType);
  }

  static Future<List<Map<String, dynamic>>> search(
    Dio dio,
    String keyword, {
    String mediaType = 'multi',
    int page = 1,
    int? year,
    CancelToken? cancelToken,
  }) async {
    final cfg = await loadConfig();
    if (keyword.trim().isEmpty) return const [];
    if (!cfg.isConfigured) {
      return page == 1
          ? await TmdbCacheStore.searchOfflineHistory(keyword)
          : const <Map<String, dynamic>>[];
    }
    try {
      final data = await requestEndpoint(
        dio,
        '/search/$mediaType',
        query: {
          'query': keyword.trim(),
          'page': page,
          if (year != null && mediaType == 'movie') 'primary_release_year': year,
          if (year != null && mediaType == 'tv') 'first_air_date_year': year,
        },
        cancelToken: cancelToken,
        overrideConfig: cfg,
      );
      final out = normalizeResultList(data, cfg, fallbackMediaType: mediaType == 'multi' ? null : mediaType);
      if (out.isEmpty && page == 1) {
        final cleaned = _cleanTitle(keyword);
        if (cleaned.isNotEmpty && cleaned != keyword.trim()) {
          return search(dio, cleaned, mediaType: mediaType, year: year, cancelToken: cancelToken);
        }
      }
      if (out.isNotEmpty && page == 1) {
        await TmdbCacheStore.recordHistoryItem(out.first, query: keyword.trim());
      }
      return out;
    } catch (_) {
      final offline = page == 1 ? await TmdbCacheStore.searchOfflineHistory(keyword) : const <Map<String, dynamic>>[];
      if (offline.isNotEmpty) return offline;
      rethrow;
    }
  }

  static int? _pickTargetSeasonNumber(
    List seasons, {
    String? contextTitle,
    int? expectedEpisodeCount,
  }) {
    final valid = seasons.whereType<Map>().where((s) => (s['season_number'] is int) && (s['season_number'] as int) > 0).toList();
    if (valid.isEmpty) return null;
    final cleanTitle = (contextTitle ?? '').trim();
    final seasonNumMatch = RegExp(r'(?:S0?(\d{1,2})|第\s*(\d{1,2})\s*季)', caseSensitive: false).firstMatch(cleanTitle);
    if (seasonNumMatch != null) {
      final wanted = int.tryParse(seasonNumMatch.group(1) ?? seasonNumMatch.group(2) ?? '');
      if (wanted != null && valid.any((s) => s['season_number'] == wanted)) return wanted;
    }
    if (cleanTitle.isNotEmpty) {
      for (final s in valid) {
        final sName = '${s['name'] ?? ''}'.trim();
        if (sName.length >= 2 && !RegExp(r'^(?:第\s*\d+\s*季|Season\s*\d+)$', caseSensitive: false).hasMatch(sName) && cleanTitle.contains(sName)) {
          return s['season_number'] as int;
        }
      }
    }
    if (expectedEpisodeCount != null && expectedEpisodeCount > 0) {
      for (final s in valid) {
        if (s['episode_count'] == expectedEpisodeCount) return s['season_number'] as int;
      }
    }
    final s1 = valid.where((s) => s['season_number'] == 1).toList();
    return (s1.isNotEmpty ? s1.first['season_number'] : valid.first['season_number']) as int?;
  }

  static Future<Map<String, dynamic>> fetchDetail(
    Dio dio, {
    required String tmdbId,
    String mediaType = 'movie',
    String? contextTitle,
    int? expectedEpisodeCount,
    CancelToken? cancelToken,
  }) async {
    final cfg = await loadConfig();
    final cleanId = tmdbId.replaceAll('tmdb://', '').split('/').last;
    final diskHit = await TmdbCacheStore.getCachedDetail(mediaType, cleanId);
    if (diskHit != null && diskHit['schemaV'] == 2) {
      await TmdbCacheStore.recordHistoryItem(diskHit);
      return diskHit;
    }
    if (!cfg.isConfigured || cleanId.isEmpty) {
      return {'id': tmdbId, 'title': tmdbId, 'description': '尚未配置 TMDB API Key', 'playlists': const []};
    }
    final data = await requestEndpoint(
      dio,
      '/$mediaType/$cleanId',
      query: {'append_to_response': 'credits,similar,images,reviews'},
      cancelToken: cancelToken,
      overrideConfig: cfg,
    );
    if (data is! Map) return const {};
    final genres = data['genres'] is List ? (data['genres'] as List).whereType<Map>().map((g) => '${g['name'] ?? ''}').where((s) => s.isNotEmpty).join(' / ') : '';
    final castList = DetailCreditsAndReviewsHelper.extractTmdbCastList(data['credits'], cfg);
    final cast = data['credits'] is Map && data['credits']['cast'] is List
        ? (data['credits']['cast'] as List).whereType<Map>().take(6).map((c) => '${c['name'] ?? ''}').where((s) => s.isNotEmpty).join('、')
        : '';
    var reviews = DetailCreditsAndReviewsHelper.extractTmdbReviews(data['reviews'], cfg);
    if (reviews.isEmpty && cfg.language.toLowerCase() != 'en-us') {
      try {
        final enRev = await requestEndpoint(dio, '/$mediaType/$cleanId/reviews', query: const {'language': 'en-US'}, cancelToken: cancelToken, overrideConfig: cfg);
        reviews = DetailCreditsAndReviewsHelper.extractTmdbReviews(enRev, cfg);
      } catch (_) {}
    }
    final dateStr = '${data['release_date'] ?? data['first_air_date'] ?? ''}';
    final year = dateStr.length >= 4 ? dateStr.substring(0, 4) : '';
    final vote = data['vote_average'] is num ? (data['vote_average'] as num).toStringAsFixed(1) : '';
    var tmdbEpisodes = const <Map<String, dynamic>>[];
    int? seasonNum;
    if (mediaType == 'tv' && data['seasons'] is List) {
      seasonNum = _pickTargetSeasonNumber(
        data['seasons'] as List,
        contextTitle: contextTitle,
        expectedEpisodeCount: expectedEpisodeCount,
      );
      if (seasonNum != null) {
        try {
          final sData = await requestEndpoint(dio, '/tv/$cleanId/season/$seasonNum', cancelToken: cancelToken, overrideConfig: cfg);
          if (sData is Map && sData['episodes'] is List) {
            tmdbEpisodes = [
              for (final ep in (sData['episodes'] as List).whereType<Map>())
                if (ep['episode_number'] is int)
                  {
                    'episodeNumber': ep['episode_number'],
                    'name': '${ep['name'] ?? ''}'.trim(),
                    'overview': '${ep['overview'] ?? ''}'.trim(),
                    'runtime': ep['runtime'],
                    'still': resolveImageUrl(ep['still_path']?.toString(), size: 'w300', config: cfg),
                  },
            ];
          }
        } catch (_) {}
      }
    }
    final detailOut = {
      'schemaV': 2,
      'id': cleanId,
      'tmdbId': data['id'],
      'mediaType': mediaType,
      'title': '${data['title'] ?? data['name'] ?? ''}',
      'cover': resolveImageUrl(data['poster_path']?.toString(), size: 'w500', config: cfg),
      'backdrop': resolveImageUrl(data['backdrop_path']?.toString(), size: 'w1280', config: cfg),
      if (DetailCreditsAndReviewsHelper.extractTmdbBackdrops(data['images'], cfg).isNotEmpty)
        'backdrops': DetailCreditsAndReviewsHelper.extractTmdbBackdrops(data['images'], cfg),
      'year': year,
      'rating': vote,
      'description': [
        if ('${data['overview'] ?? ''}'.isNotEmpty) '${data['overview']}',
        if (genres.isNotEmpty) '类型：$genres',
        if (cast.isNotEmpty) '主演：$cast',
      ].join('\n'),
      'genres': genres,
      'cast': cast,
      if (castList.isNotEmpty) 'castList': castList,
      if (reviews.isNotEmpty) 'reviews': reviews,
      if (seasonNum != null) 'seasonNumber': seasonNum,
      if (tmdbEpisodes.isNotEmpty) 'episodes': tmdbEpisodes,
      'similar': normalizeResultList(data['similar'], cfg, fallbackMediaType: mediaType),
      'playlists': const [],
    };
    await TmdbCacheStore.putCachedDetail(mediaType, cleanId, detailOut);
    return detailOut;
  }

  /// 文件名/片名一站式刮削（离线解析 + 持久缓存 + TMDB 候选匹配）
  static Future<Map<String, dynamic>> scrapeFilename(
    Dio dio,
    String filenameOrTitle, {
    int? overrideYear,
    String? overrideMediaType,
    CancelToken? cancelToken,
  }) async {
    final parsed = parseMediaFilename(filenameOrTitle);
    final queryType = overrideMediaType ?? (parsed.type == 'episode' ? 'tv' : 'movie');
    final queryTitle = parsed.series ?? parsed.title;
    final targetYear = overrideYear ?? parsed.year;
    final cachedScrape = await TmdbCacheStore.getCachedScrape(queryTitle, queryType, targetYear);
    if (cachedScrape != null) {
      return {'parsed': parsed.toMap(), ...cachedScrape, 'configured': true, 'fromCache': true};
    }
    final cfg = await loadConfig();
    if (!cfg.isConfigured) {
      return {'parsed': parsed.toMap(), 'matched': null, 'candidates': const [], 'configured': false};
    }
    var hits = await search(
      dio,
      queryTitle,
      mediaType: queryType,
      year: targetYear,
      cancelToken: cancelToken,
    );
    if (hits.isEmpty && targetYear != null) {
      hits = await search(dio, queryTitle, mediaType: queryType, cancelToken: cancelToken);
    }
    if (hits.isEmpty) {
      final bareTitle = queryTitle
          .replaceAll(RegExp(r'[\(\（\[【](?!第\s*\d+\s*季|Season\s*\d+)[^)\）\]】]*[\)\）\]】]'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (bareTitle.isNotEmpty && bareTitle != queryTitle) {
        hits = await search(dio, bareTitle, mediaType: queryType, cancelToken: cancelToken);
      }
    }
    final result = {
      'parsed': parsed.toMap(),
      'matched': hits.isNotEmpty ? hits.first : null,
      'candidates': hits.take(8).toList(),
      'configured': true,
    };
    await TmdbCacheStore.putCachedScrape(queryTitle, queryType, targetYear, result);
    return result;
  }
}
