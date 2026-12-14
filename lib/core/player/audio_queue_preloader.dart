import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../download/download_media_classifier.dart';
import 'audio_service.dart';
import 'media_url_expiry_guard.dart';
import 'models/music_track.dart';

typedef ResolvedAudioPayload = ({
  String url,
  Map<String, String> headers,
  String? lyric,
});

class _CachedAudioEntry {
  final ResolvedAudioPayload payload;
  final DateTime resolvedAt;

  const _CachedAudioEntry({required this.payload, required this.resolvedAt});
}

/// 音频/听书播放队列下一集静默预解析缓存（单飞去重 + 过期/报错淘汰）
class AudioQueuePreloader {
  AudioQueuePreloader._();
  static final AudioQueuePreloader instance = AudioQueuePreloader._();

  static const Duration cacheTtl = Duration(minutes: 6);
  static const int maxEntries = 8;

  final LinkedHashMap<String, _CachedAudioEntry> _cache = LinkedHashMap();
  final Map<String, Future<ResolvedAudioPayload?>> _inFlight = {};
  Timer? _pendingTimer;

  @visibleForTesting
  Duration prefetchDelay = const Duration(milliseconds: 900);

  @visibleForTesting
  Future<ResolvedAudioPayload?> Function(AudioTrack track, int position)?
      debugResolverOverride;

  static String buildKey(AudioTrack track, int position) {
    final pos = track.chapterIndex ?? position;
    return '${track.ruleTitle ?? ""}|${track.detailUrl ?? ""}|$pos|${track.url.trim()}';
  }

  /// 优先读取新鲜且未过期的预解析缓存（命中并发预热任务时直接复用）
  Future<ResolvedAudioPayload?> resolvePreferCached({
    required AudioTrack track,
    required int position,
    required Future<void> cancelled,
  }) async {
    final key = buildKey(track, position);
    final cached = _peekFresh(key);
    if (cached != null) return cached;

    final inflight = _inFlight[key];
    if (inflight != null) {
      try {
        final joined = await inflight.timeout(const Duration(seconds: 5), onTimeout: () => null);
        if (joined != null && !MediaUrlExpiryGuard.isLikelyExpired(joined.url)) {
          return joined;
        }
      } catch (_) {}
    }

    return _resolveAndCache(track: track, position: position, key: key, cancelled: cancelled);
  }

  /// 当前曲目稳定起播后延迟静默预解析下一集（快速切歌自动取消）
  void scheduleNextTrack({
    required List<AudioTrack> playlist,
    required int currentIndex,
    required AudioLoopMode loopMode,
    required bool Function() isStillCurrent,
  }) {
    _pendingTimer?.cancel();
    final nextIdx = pickNextIndex(playlist.length, currentIndex, loopMode);
    if (nextIdx == null) return;
    final nextTrack = playlist[nextIdx];
    final key = buildKey(nextTrack, nextIdx);
    if (_peekFresh(key) != null || _inFlight.containsKey(key)) return;

    void runPrefetch() {
      if (!isStillCurrent()) return;
      unawaited(_resolveAndCache(
        track: nextTrack,
        position: nextIdx,
        key: key,
        cancelled: Completer<void>().future,
      ).catchError((_) => null));
    }

    if (prefetchDelay <= Duration.zero) {
      runPrefetch();
    } else {
      _pendingTimer = Timer(prefetchDelay, runPrefetch);
    }
  }

  static int? pickNextIndex(int total, int currentIndex, AudioLoopMode loopMode) {
    if (total <= 1 || currentIndex < 0 || currentIndex >= total) return null;
    if (loopMode == AudioLoopMode.singleLoop || loopMode == AudioLoopMode.shuffle) return null;
    if (currentIndex + 1 < total) return currentIndex + 1;
    if (loopMode == AudioLoopMode.listLoop) return 0;
    return null;
  }

  void invalidate(AudioTrack track, int position) {
    _cache.remove(buildKey(track, position));
  }

  void clear() {
    _pendingTimer?.cancel();
    _cache.clear();
  }

  ResolvedAudioPayload? _peekFresh(String key) {
    final entry = _cache[key];
    if (entry == null) return null;
    final expired = DateTime.now().difference(entry.resolvedAt) > cacheTtl ||
        MediaUrlExpiryGuard.isLikelyExpired(entry.payload.url);
    if (expired) {
      _cache.remove(key);
      return null;
    }
    return entry.payload;
  }

  Future<ResolvedAudioPayload?> _resolveAndCache({
    required AudioTrack track,
    required int position,
    required String key,
    required Future<void> cancelled,
  }) {
    final future = (debugResolverOverride != null
            ? debugResolverOverride!(track, position)
            : DownloadMediaClassifier.resolveAudioPreferOffline(
                rawUrl: track.url,
                album: track.album,
                title: track.title,
                ruleTitle: track.ruleTitle,
                rule: track.rule,
                detailUrl: track.detailUrl,
                position: position,
                pageParams: track.pageParams,
                cancelled: cancelled,
              ))
        .then((res) {
      if (res != null && res.url.isNotEmpty && !MediaUrlExpiryGuard.isLikelyExpired(res.url)) {
        _cache[key] = _CachedAudioEntry(payload: res, resolvedAt: DateTime.now());
        if (_cache.length > maxEntries) _cache.remove(_cache.keys.first);
      }
      return res;
    }).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }
}
