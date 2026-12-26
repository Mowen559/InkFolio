import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../sync/trakt_sync_coordinator.dart';
import '../toolkits/tmdb_toolkit_service.dart';
import 'external_media_config.dart';
import 'online_segment_repository.dart';
import 'online_skip_countdown.dart';
import 'player_skip_intro_outro.dart';

class ResolvedTmdbMatch {
  final int tmdbId;
  final bool isMovie;
  final String title;
  final int? year;
  final String? imdbId;

  const ResolvedTmdbMatch({
    required this.tmdbId,
    required this.isMovie,
    required this.title,
    this.year,
    this.imdbId,
  });

  ResolvedTmdbMatch copyWith({String? imdbId}) => ResolvedTmdbMatch(
        tmdbId: tmdbId,
        isMovie: isMovie,
        title: title,
        year: year,
        imdbId: imdbId ?? this.imdbId,
      );
}

class ParsedMediaIdentity {
  final String queryTitle;
  final int? year;
  final bool isMovie;
  final int season;
  final int episode;

  const ParsedMediaIdentity({
    required this.queryTitle,
    this.year,
    required this.isMovie,
    this.season = 0,
    this.episode = 0,
  });

  bool get hasEpisodeCoordinate => isMovie || (season > 0 && episode > 0);
}

typedef TmdbSearchCallback = Future<ResolvedTmdbMatch?> Function({
  required String title,
  int? year,
  required bool preferMovie,
  required TmdbConfig tmdbConfig,
});

typedef TmdbImdbCallback = Future<String?> Function({
  required int tmdbId,
  required bool isMovie,
  required TmdbConfig tmdbConfig,
});

/// Coordinates optional TMDB online intro/outro matching (5s cancelable countdown)
/// and Trakt >=85% watched auto-enqueue, reusing the single `TmdbToolkitService`
/// config/client and `dsl_series_tracker_sync_v1` store.
class PlayerExternalMediaController {
  final TmdbSearchCallback? _customSearcher;
  final TmdbImdbCallback? _customImdbFetcher;
  final OnlineSegmentRepository _segmentRepo;
  final TraktSyncCoordinator _traktCoordinator;
  final OnlineSkipCountdownController countdown = OnlineSkipCountdownController();
  final ValueNotifier<OnlineSkipCountdownState?> countdownState = ValueNotifier(null);

  final Map<String, ResolvedTmdbMatch?> _matchCache = {};
  ExternalMediaIntegrationConfig _config = const ExternalMediaIntegrationConfig();
  ParsedMediaIdentity? _currentIdentity;
  ResolvedTmdbMatch? _currentMatch;
  String _currentEpisodeTitle = '';
  bool _segmentsLoadedForEpisode = false;
  bool _segmentsLoading = false;
  bool _traktEnqueuedForEpisode = false;
  int _episodeEpoch = 0;

  PlayerExternalMediaController({
    TmdbSearchCallback? tmdbSearcher,
    TmdbImdbCallback? imdbFetcher,
    OnlineSegmentRepository? segmentRepo,
    TraktSyncCoordinator? traktCoordinator,
  })  : _customSearcher = tmdbSearcher,
        _customImdbFetcher = imdbFetcher,
        _segmentRepo = segmentRepo ?? OnlineSegmentRepository(),
        _traktCoordinator = traktCoordinator ?? TraktSyncCoordinator();

  static ParsedMediaIdentity parseMediaIdentity({
    required String seriesTitle,
    String episodeTitle = '',
    bool hasMultipleEpisodes = false,
  }) {
    final rawSeries = seriesTitle.trim();
    // Reuse TmdbToolkitService.parseMediaFilename for SxxExx / year / title cleanup.
    final parsedFile = TmdbToolkitService.parseMediaFilename('$rawSeries $episodeTitle');
    final cnSeason = RegExp(r'第\s*([0-9一二三四五六七八九十]{1,2})\s*季').firstMatch(rawSeries);
    final enSeason = RegExp(r'\bS(\d{1,2})(?:\s*E\d+|\b)', caseSensitive: false).firstMatch('$rawSeries $episodeTitle');
    final cnEp = RegExp(r'第\s*(\d{1,4})\s*[集话期回]').firstMatch(episodeTitle);
    final enEp = RegExp(r'\b(?:EP?|E)\s*(\d{1,4})\b', caseSensitive: false).firstMatch(episodeTitle);
    final pureNum = RegExp(r'^\s*0*(\d{1,4})\s*$').firstMatch(episodeTitle);

    final season = parsedFile.season ??
        (cnSeason != null
            ? _parseSeasonNumber(cnSeason.group(1)!)
            : (int.tryParse(enSeason?.group(1) ?? '') ?? 0));
    final episode = parsedFile.episode ??
        int.tryParse(cnEp?.group(1) ?? enEp?.group(1) ?? pureNum?.group(1) ?? '') ??
        0;

    final isTv = parsedFile.type == 'episode' || hasMultipleEpisodes || season > 0 || episode > 0;
    final cleanSeries = TmdbToolkitService.parseMediaFilename(
      rawSeries
          .replaceAll(RegExp(r'第\s*[0-9一二三四五六七八九十]{1,2}\s*季'), ' ')
          .replaceAll(RegExp(r'\bS\d{1,2}(?:E\d{1,4})?\b', caseSensitive: false), ' ')
          .trim(),
    );
    final title = cleanSeries.title.trim().isNotEmpty ? cleanSeries.title.trim() : rawSeries;

    return ParsedMediaIdentity(
      queryTitle: title,
      year: parsedFile.year ?? cleanSeries.year,
      isMovie: !isTv,
      season: isTv ? (season > 0 ? season : 1) : 0,
      episode: isTv ? episode : 0,
    );
  }

  static int _parseSeasonNumber(String raw) {
    final numeric = int.tryParse(raw);
    if (numeric != null) return numeric;
    const map = {
      '一': 1, '二': 2, '三': 3, '四': 4, '五': 5,
      '六': 6, '七': 7, '八': 8, '九': 9, '十': 10,
    };
    return map[raw] ?? 0;
  }

  void resetForNewEpisode() {
    _episodeEpoch++;
    _segmentsLoadedForEpisode = false;
    _segmentsLoading = false;
    _traktEnqueuedForEpisode = false;
    _currentIdentity = null;
    _currentMatch = null;
    _currentEpisodeTitle = '';
    countdown.resetForNewEpisode();
    countdownState.value = null;
  }

  Future<void> prepareForEpisode({
    required String seriesTitle,
    required String episodeTitle,
    required bool hasMultipleEpisodes,
    Duration? duration,
    ExternalMediaIntegrationConfig? configOverride,
    TmdbConfig? tmdbConfigOverride,
  }) async {
    final epoch = _episodeEpoch;
    final rawCfg = configOverride ?? await ExternalMediaConfigStore.load();
    final tmdbCfg = tmdbConfigOverride ?? await TmdbToolkitService.loadConfig();

    // Unify TMDB credential source with TmdbToolkitService (`dsl_tmdb_config_v1`).
    _config = rawCfg.copyWith(
      tmdbReadAccessToken: tmdbCfg.isConfigured ? tmdbCfg.apiKey : rawCfg.tmdbReadAccessToken,
      tmdbApiBaseUrl: tmdbCfg.effectiveApiBase,
    );
    if (!_config.isTmdbSkipActive && !_config.isTraktActive) return;

    final identity = parseMediaIdentity(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      hasMultipleEpisodes: hasMultipleEpisodes,
    );
    _currentIdentity = identity;
    _currentEpisodeTitle = episodeTitle;
    if (identity.queryTitle.isEmpty || !_config.hasTmdbToken) return;

    final effectiveTmdbCfg = tmdbCfg.isConfigured
        ? tmdbCfg
        : TmdbConfig(apiKey: _config.tmdbReadAccessToken, apiProxy: _config.effectiveTmdbApiBaseUrl);

    final cacheKey = '${identity.isMovie ? "m" : "t"}:${identity.queryTitle.toLowerCase()}:${identity.year ?? ""}';
    ResolvedTmdbMatch? match;
    if (_matchCache.containsKey(cacheKey)) {
      match = _matchCache[cacheKey];
    } else {
      match = await _searchTmdb(identity, effectiveTmdbCfg);
      if (match != null && match.imdbId == null && _config.enableIntroDbApp) {
        final imdb = await _fetchImdbId(match, effectiveTmdbCfg);
        if (imdb != null) match = match.copyWith(imdbId: imdb);
      }
      _matchCache[cacheKey] = match;
    }

    if (epoch != _episodeEpoch || match == null) return;
    _currentMatch = match;
    await _maybeLoadSegments(epoch: epoch, duration: duration);
  }

  Future<ResolvedTmdbMatch?> _searchTmdb(ParsedMediaIdentity identity, TmdbConfig tmdbCfg) async {
    final custom = _customSearcher;
    if (custom != null) {
      return custom(
        title: identity.queryTitle,
        year: identity.year,
        preferMovie: identity.isMovie,
        tmdbConfig: tmdbCfg,
      );
    }
    final order = identity.isMovie ? const ['movie', 'tv'] : const ['tv', 'movie'];
    for (final kind in order) {
      try {
        final data = await TmdbToolkitService.requestEndpoint(
          AppHttpClient.instance.directDio,
          '/search/$kind',
          query: {
            'query': identity.queryTitle,
            'include_adult': false,
            if (identity.year != null && kind == 'movie') 'year': identity.year,
            if (identity.year != null && kind == 'tv') 'first_air_date_year': identity.year,
          },
          overrideConfig: tmdbCfg,
        );
        final results = data is Map ? data['results'] : null;
        if (results is! List || results.isEmpty || results.first is! Map) continue;
        final first = Map<String, dynamic>.from(results.first as Map);
        final id = (first['id'] as num?)?.toInt() ?? 0;
        if (id <= 0) continue;
        final dateStr = (first[kind == 'movie' ? 'release_date' : 'first_air_date'] ?? '').toString();
        final year = dateStr.length >= 4 ? int.tryParse(dateStr.substring(0, 4)) : null;
        final label = (first[kind == 'movie' ? 'title' : 'name'] ?? identity.queryTitle).toString();
        return ResolvedTmdbMatch(tmdbId: id, isMovie: kind == 'movie', title: label, year: year);
      } catch (_) {}
    }
    return null;
  }

  Future<String?> _fetchImdbId(ResolvedTmdbMatch match, TmdbConfig tmdbCfg) async {
    final custom = _customImdbFetcher;
    if (custom != null) {
      return custom(tmdbId: match.tmdbId, isMovie: match.isMovie, tmdbConfig: tmdbCfg);
    }
    try {
      final kind = match.isMovie ? 'movie' : 'tv';
      final data = await TmdbToolkitService.requestEndpoint(
        AppHttpClient.instance.directDio,
        '/$kind/${match.tmdbId}/external_ids',
        overrideConfig: tmdbCfg,
      );
      final imdb = data is Map ? (data['imdb_id']?.toString().trim() ?? '') : '';
      if (RegExp(r'^tt\d+$').hasMatch(imdb)) return imdb;
    } catch (_) {}
    return null;
  }

  Future<void> _maybeLoadSegments({required int epoch, Duration? duration}) async {
    if (_segmentsLoadedForEpisode || _segmentsLoading) return;
    final match = _currentMatch;
    final identity = _currentIdentity;
    if (match == null || identity == null || !_config.isTmdbSkipActive) return;
    if (_config.enableTheIntroDb && (duration == null || duration <= Duration.zero)) return;
    if (!match.isMovie && (identity.season <= 0 || identity.episode <= 0)) return;

    _segmentsLoading = true;
    try {
      final segs = await _segmentRepo.fetchSegments(
        config: _config,
        tmdbId: match.tmdbId,
        isMovie: match.isMovie,
        season: identity.season,
        episode: identity.episode,
        episodeTitle: _currentEpisodeTitle,
        imdbId: match.imdbId,
        duration: duration,
      );
      if (epoch == _episodeEpoch) {
        countdown.setSegments(segs);
        _segmentsLoadedForEpisode = true;
      }
    } finally {
      if (epoch == _episodeEpoch) _segmentsLoading = false;
    }
  }

  Duration? onProgressTick({
    required Duration position,
    required Duration duration,
    required SeriesSkipRule? manualRule,
    required bool hasResumeConflict,
    required bool isUserSeeking,
    DateTime? now,
  }) {
    if (!_segmentsLoadedForEpisode && _currentMatch != null && duration > Duration.zero) {
      final _ = _maybeLoadSegments(epoch: _episodeEpoch, duration: duration);
    }

    final seekTarget = countdown.evaluateTick(
      position: position,
      manualRule: manualRule,
      hasResumeConflict: hasResumeConflict,
      isUserSeeking: isUserSeeking,
      now: now ?? DateTime.now(),
      countdownSeconds: _config.countdownSeconds,
    );
    _syncCountdownNotifier();
    _maybeEnqueueTrakt(position: position, duration: duration);
    return seekTarget;
  }

  void _maybeEnqueueTrakt({required Duration position, required Duration duration}) {
    if (_traktEnqueuedForEpisode || !_config.isTraktActive) return;
    final match = _currentMatch;
    final identity = _currentIdentity;
    if (match == null || identity == null) return;
    if (duration.inSeconds < _config.minDurationSeconds) return;
    if (position.inMilliseconds / duration.inMilliseconds < _config.watchedThreshold) return;
    _traktEnqueuedForEpisode = true;
    final epoch = _episodeEpoch;
    _traktCoordinator
        .maybeEnqueueWatched(
          config: _config,
          position: position,
          duration: duration,
          title: match.title,
          isMovie: match.isMovie,
          season: identity.season,
          episode: identity.episode,
          tmdbId: match.tmdbId,
          imdbId: match.imdbId,
        )
        .then<void>((added) async {
          if (added && epoch == _episodeEpoch) {
            await _traktCoordinator.flushOutbox(_config);
          }
        })
        .catchError((_) {});
  }

  void cancelCountdown() {
    countdown.cancelActive();
    _syncCountdownNotifier();
  }

  Duration? skipCountdownNow() {
    final target = countdown.skipNow();
    _syncCountdownNotifier();
    return target;
  }

  void _syncCountdownNotifier() {
    final next = countdown.activeState;
    final prev = countdownState.value;
    if (prev?.segment.dedupKey == next?.segment.dedupKey && prev?.secondsLeft == next?.secondsLeft) {
      return;
    }
    countdownState.value = next;
  }

  void dispose() {
    _episodeEpoch++;
    countdownState.dispose();
  }
}
