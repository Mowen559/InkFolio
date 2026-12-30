import 'dart:collection';
import '../database/app_database.dart';
import '../router/hiker_action_parser.dart';
import 'm3u8_quality_service.dart';
import 'racing_quality_policy.dart';

class _RememberedTrackPool {
  final List<M3u8Track> tracks;
  final M3u8Track? activeTrack;
  final DateTime savedAt;

  const _RememberedTrackPool({
    required this.tracks,
    required this.activeTrack,
    required this.savedAt,
  });

  bool isFresh(DateTime now, Duration ttl) => now.difference(savedAt) <= ttl;
}

/// 播放器画质偏好记忆与多线路轨道池记忆中枢
///
/// - 默认优先高画质（4K > 2K > 1080P > 720P > 480P > 360P）；
/// - 用户手动切换清晰度后，记忆该剧/全局偏好画质以便后续切集/续播复用；
/// - 记忆同一集下各条线路已探测到的不同画质列表，防止切轨、重进或二次解析丢失可选项。
class PlayerQualityMemory {
  PlayerQualityMemory._();
  static final PlayerQualityMemory instance = PlayerQualityMemory._();

  static const String _prefVarKey = '__player_preferred_quality__';
  static const int _maxEpisodePools = 32;
  static const Duration defaultPoolTtl = Duration(minutes: 12);

  String? _globalPreferredQuality;
  bool _loadedFromDb = false;
  final Map<String, String> _seriesPreferredQuality = {};
  final LinkedHashMap<String, _RememberedTrackPool> _episodePools = LinkedHashMap();

  static String _normUrl(String url) => HikerActionParser.extractUrlAndHeaders(url).url.trim();

  static String _seriesKey(String? ruleTitle, String? detailUrl) =>
      '${ruleTitle ?? ''}|${detailUrl ?? ''}';

  static String _episodeKey(
    String? ruleTitle,
    String? detailUrl,
    String rawPlayUrl, {
    int? episodeIndex,
  }) =>
      '${ruleTitle ?? ''}|${detailUrl ?? ''}|${episodeIndex ?? -1}|${rawPlayUrl.trim()}';

  /// 标准画质等级序（数值越高画质越好；独立区分 `原画` > `1080P` 以对齐 RacingQualityPolicy）
  static int qualityTierRank(String? qualityLabel) {
    switch (qualityLabel?.toUpperCase()) {
      case '8K':
        return 8;
      case '4K':
        return 7;
      case '2K':
        return 6;
      case '原画':
        return 5;
      case '1080P':
        return 4;
      case '720P':
        return 3;
      case '480P':
        return 2;
      case '360P':
        return 1;
      default:
        return 0;
    }
  }

  static String? detectTrackQuality(M3u8Track track) => M3u8QualityService.inferQualityFromHint(
        label: track.label,
        url: track.url,
        bandwidth: track.bandwidth,
        resolution: track.resolution,
      );

  /// 懒加载持久化的全局画质偏好
  Future<String?> loadPreferredQuality({String? ruleTitle, String? detailUrl}) async {
    final seriesVal = _seriesPreferredQuality[_seriesKey(ruleTitle, detailUrl)];
    if (seriesVal != null) return seriesVal;
    if (!_loadedFromDb) {
      _loadedFromDb = true;
      try {
        final raw = await AppDatabase.instance.getVar(_prefVarKey);
        if (raw != null && raw.trim().isNotEmpty) {
          _globalPreferredQuality = raw.trim().toUpperCase();
        }
      } catch (_) {}
    }
    return _globalPreferredQuality;
  }

  String? getCachedPreferredQuality({String? ruleTitle, String? detailUrl}) =>
      _seriesPreferredQuality[_seriesKey(ruleTitle, detailUrl)] ?? _globalPreferredQuality;

  /// 记忆用户主动选择的画质偏好（仅在真实多画质选择场景持久化全局偏好，避免换线路污染）
  Future<void> rememberUserSelectedQuality(
    M3u8Track track, {
    String? ruleTitle,
    String? detailUrl,
    bool persistGlobal = true,
  }) async {
    final quality = detectTrackQuality(track);
    if (quality == null) return;
    final normQ = quality.toUpperCase();
    _seriesPreferredQuality[_seriesKey(ruleTitle, detailUrl)] = normQ;
    if (!persistGlobal) return;
    _globalPreferredQuality = normQ;
    _loadedFromDb = true;
    try {
      await AppDatabase.instance.putVar(_prefVarKey, normQ);
    } catch (_) {}
  }

  /// 记忆当前集全部可用线路与多画质列表（去重保留各自不同画质并按优劣排序）
  void rememberEpisodeTracks({
    required String? ruleTitle,
    required String? detailUrl,
    required String rawPlayUrl,
    required List<M3u8Track> tracks,
    M3u8Track? activeTrack,
    int? episodeIndex,
  }) {
    final key = _episodeKey(ruleTitle, detailUrl, rawPlayUrl, episodeIndex: episodeIndex);
    if (rawPlayUrl.trim().isEmpty || tracks.isEmpty) return;

    final seen = <String>{};
    final deduped = <M3u8Track>[];
    for (final t in tracks) {
      final nk = _normUrl(t.url);
      if (nk.isEmpty || !seen.add(nk)) continue;
      deduped.add(t);
    }
    if (deduped.isEmpty) return;
    deduped.sort((a, b) => RacingQualityPolicy.scoreCandidateQuality(
          label: b.label,
          url: b.url,
          bandwidth: b.bandwidth,
        ).compareTo(RacingQualityPolicy.scoreCandidateQuality(
          label: a.label,
          url: a.url,
          bandwidth: a.bandwidth,
        )));

    _episodePools.remove(key);
    _episodePools[key] = _RememberedTrackPool(
      tracks: List<M3u8Track>.unmodifiable(deduped),
      activeTrack: activeTrack,
      savedAt: DateTime.now(),
    );
    while (_episodePools.length > _maxEpisodePools) {
      _episodePools.remove(_episodePools.keys.first);
    }
  }

  /// 回溯同一集先前已探测到的全部画质轨道
  ({List<M3u8Track> tracks, M3u8Track? activeTrack})? recallEpisodeTracks({
    required String? ruleTitle,
    required String? detailUrl,
    required String rawPlayUrl,
    int? episodeIndex,
    DateTime? now,
    Duration ttl = defaultPoolTtl,
  }) {
    final key = _episodeKey(ruleTitle, detailUrl, rawPlayUrl, episodeIndex: episodeIndex);
    final pool = _episodePools[key];
    if (pool == null) return null;
    if (!pool.isFresh(now ?? DateTime.now(), ttl)) {
      _episodePools.remove(key);
      return null;
    }
    return (tracks: List<M3u8Track>.from(pool.tracks), activeTrack: pool.activeTrack);
  }

  void invalidateEpisodeTracks({
    required String? ruleTitle,
    required String? detailUrl,
    required String rawPlayUrl,
    int? episodeIndex,
  }) {
    _episodePools.remove(_episodeKey(ruleTitle, detailUrl, rawPlayUrl, episodeIndex: episodeIndex));
  }

  void clearForTesting() {
    _globalPreferredQuality = null;
    _loadedFromDb = false;
    _seriesPreferredQuality.clear();
    _episodePools.clear();
  }

  /// 从轨道池中选择最匹配用户偏好的轨道；无偏好时默认优先最高画质
  static M3u8Track pickBestOrPreferredTrack(
    List<M3u8Track> tracks, {
    String? preferredQuality,
    Set<String> failedUrls = const {},
  }) {
    final normalizedFails = failedUrls.map(_normUrl).toSet();
    final healthy = tracks.where((t) {
      final k = _normUrl(t.url);
      return k.isNotEmpty && !failedUrls.contains(t.url) && !normalizedFails.contains(k);
    }).toList();
    final pool = healthy.isNotEmpty ? healthy : tracks;

    final sorted = List<M3u8Track>.of(pool)
      ..sort((a, b) => RacingQualityPolicy.scoreCandidateQuality(
            label: b.label,
            url: b.url,
            bandwidth: b.bandwidth,
          ).compareTo(RacingQualityPolicy.scoreCandidateQuality(
            label: a.label,
            url: a.url,
            bandwidth: a.bandwidth,
          )));

    if (preferredQuality != null && preferredQuality.isNotEmpty) {
      final targetNorm = preferredQuality.toUpperCase();
      for (final t in sorted) {
        if (detectTrackQuality(t)?.toUpperCase() == targetNorm) {
          return t;
        }
      }
    }
    return sorted.first;
  }

  /// 判断后台新发现的高画质源是否应当自动升级切换（避免抢跑降质）
  static bool shouldAutoUpgrade({
    required M3u8Track? current,
    required M3u8Track candidate,
    String? preferredQuality,
    bool manualLocked = false,
  }) {
    if (manualLocked) return false;
    final candQuality = detectTrackQuality(candidate);
    final candTier = qualityTierRank(candQuality);
    if (candTier <= 0) return false;
    final curQuality = current != null ? detectTrackQuality(current) : null;
    final curTier = qualityTierRank(curQuality);

    if (preferredQuality != null && preferredQuality.isNotEmpty) {
      final prefUpper = preferredQuality.toUpperCase();
      final prefTier = qualityTierRank(prefUpper);
      if (curQuality?.toUpperCase() == prefUpper) return false;
      if (candQuality?.toUpperCase() == prefUpper) return true;
      return candTier > curTier && (prefTier == 0 || candTier <= prefTier);
    }
    return candTier > curTier;
  }
}
