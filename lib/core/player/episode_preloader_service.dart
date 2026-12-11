import 'dart:async';
import 'dart:collection';
import '../dsl/dsl_episode_play_resolver.dart';
import '../network/http_client.dart';
import '../router/parser/hiker_action_models.dart';
import 'hiker_cenc_proxy_handler.dart';
import 'hiker_media_action.dart';
import 'm3u8_quality_service.dart';
import 'video_fast_loader_service.dart';

/// 下一集静默预解析缓存结果
class PreloadedEpisodeEntry {
  final String key;
  final String playUrl;
  final M3u8Track primaryTrack;
  final List<M3u8Track> candidateTracks;
  final List<HikerSubtitleItem> subtitles;
  final DateTime resolvedAt;

  const PreloadedEpisodeEntry({
    required this.key,
    required this.playUrl,
    required this.primaryTrack,
    required this.candidateTracks,
    required this.subtitles,
    required this.resolvedAt,
  });

  bool isFresh(DateTime now, Duration ttl) => now.difference(resolvedAt) <= ttl;
}

/// 连播「下一集静默预解析」服务（单飞去重 + 短效防盗链 TTL 守卫 + 0 等待秒切集）
class EpisodePreloaderService {
  static final EpisodePreloaderService instance = EpisodePreloaderService._();
  EpisodePreloaderService._();

  static const Duration defaultTtl = Duration(minutes: 8);
  static const int maxCachedEntries = 12;
  static const int defaultPreloadLeadSeconds = 150;

  final LinkedHashMap<String, PreloadedEpisodeEntry> _cache = LinkedHashMap();
  final Map<String, Completer<void>> _inFlight = {};
  final Map<String, Future<PreloadedEpisodeEntry?>> _inFlightFutures = {};

  static String buildCacheKey({
    required String? ruleTitle,
    required String? detailUrl,
    required int episodeIndex,
    required String rawUrl,
  }) {
    return '${ruleTitle ?? ""}|${detailUrl ?? ""}|$episodeIndex|${rawUrl.trim()}';
  }

  /// 判断当前播放位置是否应触发下一集静默预热（纯函数，便于单测验证）
  static bool shouldTriggerPreload({
    required Duration position,
    required Duration duration,
    required int currentEpIndex,
    required int totalEpisodes,
    int? rememberedOutroSeconds,
    bool isLiveStream = false,
  }) {
    if (isLiveStream) return false;
    if (currentEpIndex < 0 || currentEpIndex + 1 >= totalEpisodes) return false;
    if (duration.inSeconds < 10 || position <= Duration.zero) return false;
    final remaining = (duration - position).inSeconds;
    if (remaining <= 1) return false;
    // 短剧（<= 180s）在起播 1 秒后即可提前预加载下一集，实现无缝秒切
    if (duration.inSeconds <= 180) {
      return position.inSeconds >= 1;
    }
    final triggerWindow = (rememberedOutroSeconds != null && rememberedOutroSeconds > 0)
        ? (rememberedOutroSeconds + 35).clamp(defaultPreloadLeadSeconds, 240)
        : defaultPreloadLeadSeconds;
    return remaining <= triggerWindow;
  }

  /// 读取未过期的预解析缓存；若同一集正在后台预加载中则短时等待并复用结果，避免重复解析
  Future<PreloadedEpisodeEntry?> waitOrPeekFresh({
    required String? ruleTitle,
    required String? detailUrl,
    required int episodeIndex,
    required String rawUrl,
    Duration maxWait = const Duration(seconds: 4),
  }) async {
    final cached = peekFresh(
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      episodeIndex: episodeIndex,
      rawUrl: rawUrl,
    );
    if (cached != null) return cached;
    final key = buildCacheKey(
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      episodeIndex: episodeIndex,
      rawUrl: rawUrl,
    );
    final inflight = _inFlightFutures[key];
    if (inflight == null) return null;
    try {
      return await inflight.timeout(maxWait, onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  /// 读取未过期的预解析缓存（切集命中即用）
  PreloadedEpisodeEntry? peekFresh({
    required String? ruleTitle,
    required String? detailUrl,
    required int episodeIndex,
    required String rawUrl,
    DateTime? now,
    Duration ttl = defaultTtl,
  }) {
    final key = buildCacheKey(
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      episodeIndex: episodeIndex,
      rawUrl: rawUrl,
    );
    final entry = _cache[key];
    if (entry == null) return null;
    if (!entry.isFresh(now ?? DateTime.now(), ttl)) {
      _cache.remove(key);
      return null;
    }
    return entry;
  }

  /// 手动写入缓存（同时支持单元测试注入）
  void putEntry(PreloadedEpisodeEntry entry) {
    _cache.remove(entry.key);
    _cache[entry.key] = entry;
    while (_cache.length > maxCachedEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  void invalidate({
    required String? ruleTitle,
    required String? detailUrl,
    required int episodeIndex,
    required String rawUrl,
  }) {
    final key = buildCacheKey(
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      episodeIndex: episodeIndex,
      rawUrl: rawUrl,
    );
    _cache.remove(key);
    _inFlightFutures.remove(key);
    _inFlight.remove(key)?.complete();
  }

  void clearAll() {
    _cache.clear();
    _inFlightFutures.clear();
    for (final c in _inFlight.values) {
      if (!c.isCompleted) c.complete();
    }
    _inFlight.clear();
  }

  /// 在播放进入尾段时后台单飞静默预解析下一集
  void maybePreloadNextEpisode({
    required List<Map<String, String>>? episodes,
    required int currentEpIndex,
    required Duration position,
    required Duration duration,
    required String? ruleTitle,
    required String? detailUrl,
    Map<String, dynamic>? pageParams,
    int? rememberedOutroSeconds,
  }) {
    if (episodes == null) return;
    if (!shouldTriggerPreload(
      position: position,
      duration: duration,
      currentEpIndex: currentEpIndex,
      totalEpisodes: episodes.length,
      rememberedOutroSeconds: rememberedOutroSeconds,
    )) {
      return;
    }

    preloadEpisodeAt(
      episodes: episodes,
      episodeIndex: currentEpIndex + 1,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      pageParams: pageParams,
    );
  }

  /// 单飞静默预解析指定集数的流地址与前序 TS 分片（供详情页首集秒开与播放稳态提前预热下一集复用）
  void preloadEpisodeAt({
    required List<Map<String, String>>? episodes,
    required int episodeIndex,
    required String? ruleTitle,
    required String? detailUrl,
    Map<String, dynamic>? pageParams,
  }) {
    if (episodes == null || episodeIndex < 0 || episodeIndex >= episodes.length) return;
    final rawUrl = (episodes[episodeIndex]['url'] ?? '').trim();
    if (rawUrl.isEmpty) return;

    final key = buildCacheKey(
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      episodeIndex: episodeIndex,
      rawUrl: rawUrl,
    );
    if (_inFlight.containsKey(key)) return;
    if (peekFresh(
          ruleTitle: ruleTitle,
          detailUrl: detailUrl,
          episodeIndex: episodeIndex,
          rawUrl: rawUrl,
        ) !=
        null) {
      return;
    }

    final effectiveParams = DslEpisodePlayResolver.withEpisodeParams(pageParams, episodes, episodeIndex);
    final job = _runPreload(
      key: key,
      rawUrl: rawUrl,
      episodeIndex: episodeIndex,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      pageParams: effectiveParams,
    );
    _inFlightFutures[key] = job;
    unawaited(job.whenComplete(() {
      if (identical(_inFlightFutures[key], job)) _inFlightFutures.remove(key);
    }));
  }

  Future<PreloadedEpisodeEntry?> _runPreload({
    required String key,
    required String rawUrl,
    required int episodeIndex,
    required String? ruleTitle,
    required String? detailUrl,
    Map<String, dynamic>? pageParams,
  }) async {
    final cancelToken = Completer<void>();
    _inFlight[key] = cancelToken;
    try {
      final choices = hikerVideoChoices(rawUrl);
      final resolvedTracks = <M3u8Track>[];
      final collectedSubs = <HikerSubtitleItem>[];
      final seenUrls = <String>{};

      final capped = choices.take(6).toList();
      var idx = 0;
      final workers = capped.length < 3 ? capped.length : 3;
      await Future.wait(
        List.generate(workers, (_) async {
          while (idx < capped.length && !cancelToken.isCompleted) {
            final choice = capped[idx++];
            for (final s in choice.subtitles) {
              if (!collectedSubs.any((e) => e.url == s.url)) collectedSubs.add(s);
            }
            final resolvedList = await resolveHikerVideoSource(
              choice,
              ruleTitle: ruleTitle,
              detailUrl: detailUrl,
              pageParams: pageParams,
              position: episodeIndex,
              cancelled: cancelToken.future,
            ).timeout(const Duration(seconds: 8), onTimeout: () => const []);

            for (final r in resolvedList) {
              for (final s in r.subtitles) {
                if (!collectedSubs.any((e) => e.url == s.url)) collectedSubs.add(s);
              }
              final headers = <String, String>{...r.headers};
              if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
                headers['User-Agent'] = AppHttpClient.platformDefaultUa;
              }
              if (!seenUrls.add(r.url.trim())) continue;
              resolvedTracks.add(M3u8Track(
                label: M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: r.label, trackUrl: r.url),
                url: r.url,
                bandwidth: 0,
                isDefault: false,
                headers: headers,
                audioUrl: r.audioUrl,
              ));
            }
          }
        }),
      );

      if (resolvedTracks.isEmpty || cancelToken.isCompleted) return null;
      final preferredQ = await PlayerQualityMemory.instance.loadPreferredQuality(
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
      );
      if (cancelToken.isCompleted) return null;
      final M3u8Track primary = (resolvedTracks.length > 1 && preferredQ == null)
          ? await VideoFastLoaderService.instance.raceFastestTrack(resolvedTracks, maxTimeoutMs: 1200)
          : PlayerQualityMemory.pickBestOrPreferredTrack(resolvedTracks, preferredQuality: preferredQ);
      if (cancelToken.isCompleted) return null;
      PlayerQualityMemory.instance.rememberEpisodeTracks(
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        rawPlayUrl: rawUrl,
        tracks: resolvedTracks,
        activeTrack: primary,
        episodeIndex: episodeIndex,
      );

      // 若是 HLS 流且不含一次性高敏 Token，顺带预热前几片 TS 分片；若是 CENC 加密短剧流则提前预拉取并解密
      if (!VideoFastLoaderService.hasSensitiveAuthToken(primary.url) &&
          (primary.url.contains('.m3u8') || primary.url.contains('/hls/'))) {
        unawaited(VideoFastLoaderService.instance.prewarmM3u8Segments(
          primary.url,
          headers: primary.headers.isNotEmpty ? primary.headers : null,
          cancelled: cancelToken.future,
        ));
      } else if (primary.url.contains('/proxy?') &&
          primary.url.contains('rg=') &&
          primary.url.contains('k=')) {
        unawaited(HikerCencProxyHandler.prefetchProxyUrl(primary.url));
      }

      if (cancelToken.isCompleted) return null;
      final entry = PreloadedEpisodeEntry(
        key: key,
        playUrl: primary.url,
        primaryTrack: primary,
        candidateTracks: resolvedTracks,
        subtitles: collectedSubs,
        resolvedAt: DateTime.now(),
      );
      putEntry(entry);
      return entry;
    } catch (_) {
      return null;
    } finally {
      if (identical(_inFlight[key], cancelToken)) {
        _inFlight.remove(key);
      }
    }
  }
}
