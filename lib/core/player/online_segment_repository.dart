import 'dart:collection';
import 'package:dio/dio.dart';
import 'external_media_config.dart';

enum OnlineSegmentKind { recap, intro, outro, credits, preview }

class OnlineSkipSegment {
  final OnlineSegmentKind kind;
  final Duration start;
  final Duration end;
  final String provider;

  const OnlineSkipSegment({
    required this.kind,
    required this.start,
    required this.end,
    required this.provider,
  });

  bool contains(Duration position) => position >= start && position < end;
  String get dedupKey => '${kind.name}_${start.inSeconds}_${end.inSeconds}';
}

class OnlineSegmentQueryResult {
  final int? statusCode;
  final Map<String, dynamic>? body;
  final int? retryAfterSeconds;

  const OnlineSegmentQueryResult({
    this.statusCode,
    this.body,
    this.retryAfterSeconds,
  });
}

class _CacheEntry {
  final Map<String, dynamic>? body;
  final DateTime expiresAt;
  const _CacheEntry(this.body, this.expiresAt);
}

/// Optional online intro/outro segment lookup with LRU/TTL caching and 429 cooldown.
/// Never caches timeouts or 5xx responses as negative results.
class OnlineSegmentRepository {
  static const int maxCacheEntries = 160;
  static const Duration hitTtl = Duration(days: 7);
  static const Duration missTtl = Duration(days: 1);
  static final RegExp _nonStandardEpisodeRe = RegExp(
    r'花絮|预告|特辑|特别篇|[上下]篇|[上下]集?$|trailer|extras|pv|cm',
    caseSensitive: false,
  );

  final Dio _dio;
  final DateTime Function() _clock;
  final LinkedHashMap<String, _CacheEntry> _cache = LinkedHashMap();
  final Map<String, DateTime> _hostCooldownUntil = {};
  final Future<OnlineSegmentQueryResult> Function(String url)? _customFetcher;

  OnlineSegmentRepository({
    Dio? dio,
    DateTime Function()? clock,
    Future<OnlineSegmentQueryResult> Function(String url)? customFetcher,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 6),
              receiveTimeout: const Duration(seconds: 8),
              validateStatus: (_) => true,
            )),
        _clock = clock ?? DateTime.now,
        _customFetcher = customFetcher;

  static bool isNonStandardEpisode(String episodeTitle) {
    return episodeTitle.trim().isNotEmpty && _nonStandardEpisodeRe.hasMatch(episodeTitle);
  }

  Future<List<OnlineSkipSegment>> fetchSegments({
    required ExternalMediaIntegrationConfig config,
    required int tmdbId,
    required bool isMovie,
    int? season,
    int? episode,
    String episodeTitle = '',
    String? imdbId,
    Duration? duration,
  }) async {
    if (!config.isTmdbSkipActive || tmdbId <= 0) return const [];
    if (isNonStandardEpisode(episodeTitle)) return const [];
    if (!isMovie && ((season ?? 0) <= 0 || (episode ?? 0) <= 0)) return const [];

    final suffix = isMovie ? '' : '&season=$season&episode=$episode';
    Map<String, dynamic>? primary;
    Map<String, dynamic>? secondary;

    if (config.enableTheIntroDb && duration != null && duration > Duration.zero) {
      final url = '${config.effectiveTheIntroDbBaseUrl}/v4/media?tmdb_id=$tmdbId$suffix&duration_ms=${duration.inMilliseconds}';
      primary = _validateScope(
        await _cachedQuery(url),
        isMovie: isMovie,
        season: season,
        episode: episode,
      );
    }

    if (config.enableIntroDbApp && imdbId != null && RegExp(r'^tt\d+$').hasMatch(imdbId)) {
      final params = isMovie ? '&is_movie=true' : suffix;
      final url = '${config.effectiveIntroDbAppBaseUrl}/segments?imdb_id=$imdbId$params';
      final body = await _cachedQuery(url);
      if (body != null && (body['imdb_id'] == null || body['imdb_id'] == imdbId)) {
        secondary = _validateScope(body, isMovie: isMovie, season: season, episode: episode);
      }
    }

    return _mergeSegments(primary, secondary, duration);
  }

  Future<Map<String, dynamic>?> _cachedQuery(String url) async {
    final now = _clock();
    final host = Uri.tryParse(url)?.host ?? url;
    final cached = _cache.remove(url);
    if (cached != null && cached.expiresAt.isAfter(now)) {
      _cache[url] = cached;
      return cached.body;
    }
    final cooldown = _hostCooldownUntil[host];
    if (cooldown != null && cooldown.isAfter(now)) {
      return null;
    }

    final result = await _performRequest(url);
    final code = result.statusCode ?? 0;
    if (code == 200) {
      final body = result.body;
      final hasSegments = body != null && _hasAnySegmentField(body);
      _putCache(url, body, now.add(hasSegments ? hitTtl : missTtl));
      return body;
    }
    if (code == 404) {
      _putCache(url, null, now.add(missTtl));
      return null;
    }
    if (code == 429) {
      final retrySecs = (result.retryAfterSeconds ?? 60).clamp(1, 86400);
      _hostCooldownUntil[host] = now.add(Duration(seconds: retrySecs));
      return null;
    }
    // Timeouts, parse errors, and 5xx MUST NOT populate negative cache.
    return null;
  }

  Future<OnlineSegmentQueryResult> _performRequest(String url) async {
    final fetcher = _customFetcher;
    if (fetcher != null) {
      try {
        return await fetcher(url);
      } catch (_) {
        return const OnlineSegmentQueryResult(statusCode: 0);
      }
    }
    try {
      final resp = await _dio.get<dynamic>(url);
      final retryAfter = int.tryParse(resp.headers.value('retry-after') ?? '');
      final body = resp.data is Map ? Map<String, dynamic>.from(resp.data as Map) : null;
      return OnlineSegmentQueryResult(
        statusCode: resp.statusCode,
        body: body,
        retryAfterSeconds: retryAfter,
      );
    } catch (_) {
      return const OnlineSegmentQueryResult(statusCode: 0);
    }
  }

  void _putCache(String key, Map<String, dynamic>? body, DateTime expiresAt) {
    _cache[key] = _CacheEntry(body, expiresAt);
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  bool _hasAnySegmentField(Map<String, dynamic> body) {
    for (final k in const ['intro', 'recap', 'outro', 'credits', 'preview']) {
      if (body[k] != null) return true;
    }
    return false;
  }

  Map<String, dynamic>? _validateScope(
    Map<String, dynamic>? body, {
    required bool isMovie,
    int? season,
    int? episode,
  }) {
    if (body == null) return null;
    final rawType = (body['type'] ?? body['media_type'] ?? (isMovie ? 'movie' : 'tv')).toString();
    if (rawType != (isMovie ? 'movie' : 'tv')) return null;
    if (!isMovie) {
      final s = (body['season'] as num?)?.toInt();
      final e = (body['episode'] as num?)?.toInt();
      if ((s != null && s != season) || (e != null && e != episode)) return null;
    }
    return body;
  }

  List<OnlineSkipSegment> _mergeSegments(
    Map<String, dynamic>? primary,
    Map<String, dynamic>? secondary,
    Duration? duration,
  ) {
    final result = <OnlineSkipSegment>[];
    final seenKinds = <OnlineSegmentKind>{};
    for (final entry in [
      ('theintrodb', primary),
      ('introdb.app', secondary),
    ]) {
      final body = entry.$2;
      if (body == null) continue;
      for (final kind in OnlineSegmentKind.values) {
        if (seenKinds.contains(kind)) continue;
        final seg = _parseSegment(body[kind.name], kind, entry.$1, duration);
        if (seg != null) {
          seenKinds.add(kind);
          result.add(seg);
        }
      }
    }
    result.sort((a, b) => a.start.compareTo(b.start));
    return result;
  }

  OnlineSkipSegment? _parseSegment(
    dynamic raw,
    OnlineSegmentKind kind,
    String provider,
    Duration? totalDuration,
  ) {
    if (raw is! Map) return null;
    final startMs = _toMillis(raw['start_ms'], isMillisField: true) ??
        _toMillis(raw['start'], isMillisField: false);
    final endMs = _toMillis(raw['end_ms'], isMillisField: true) ??
        _toMillis(raw['end'], isMillisField: false);
    if (startMs == null || endMs == null || endMs <= startMs) return null;
    final maxMs = (totalDuration != null && totalDuration > Duration.zero)
        ? totalDuration.inMilliseconds
        : null;
    final clampedEnd = maxMs != null && endMs > maxMs ? maxMs : endMs;
    if (clampedEnd <= startMs) return null;
    return OnlineSkipSegment(
      kind: kind,
      start: Duration(milliseconds: startMs),
      end: Duration(milliseconds: clampedEnd),
      provider: provider,
    );
  }

  int? _toMillis(dynamic value, {required bool isMillisField}) {
    if (value is! num || !value.isFinite || value < 0) return null;
    return isMillisField ? value.round() : (value * 1000).round();
  }
}
