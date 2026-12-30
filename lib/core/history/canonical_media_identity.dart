import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../player/line_aggregator_helpers.dart';
import '../player/multi_line_aggregator.dart';
import 'history_display_formatter.dart';

/// 标准化作品身份模型（支持分层归一：TMDB 异步别名 > 规范剧名 > 源详情页）
@immutable
class CanonicalWorkRef {
  final String workTitle;
  final String workKey;
  final int? season;
  final int? year;
  final String mediaKind; // 'tv' | 'movie' | 'video'

  const CanonicalWorkRef({
    required this.workTitle,
    required this.workKey,
    this.season,
    this.year,
    this.mediaKind = 'video',
  });
}

/// 跨源续播时长对齐结果（3A）
@immutable
class ResumeAlignmentResult {
  final int targetSeconds;
  final bool alignedByRatio;

  const ResumeAlignmentResult({
    required this.targetSeconds,
    required this.alignedByRatio,
  });
}

/// 大厂级历史回溯统一规范纯逻辑引擎（落实 1A / 2A / 3A / 4A / 5A）
class CanonicalMediaIdentity {
  CanonicalMediaIdentity._();

  static const int effectiveWatchThresholdSeconds = 30;
  static const int crossSourceOverwriteGuardSeconds = 15;
  static const int durationDeltaExactToleranceSeconds = 30;
  static const double completedRatioThreshold = 0.92;
  static const int completedRemainingSecondsThreshold = 15;

  static final RegExp _yearBracketRegex = RegExp(r'[（(\[【]\s*((?:19|20)\d{2})\s*[）)\]】]');
  static final RegExp _trailingYearRegex = RegExp(r'(?:^|\s)((?:19|20)\d{2})$');
  static final RegExp _qualityNoiseRegex = RegExp(
    r'(?:^|[\s._\-/（(\[【])(?:8k|4k|2160p|2k|1440p|1080p|720p|480p|uhd|fhd|hdr|hd|bd|原画|蓝光|超清|高清|国语|粤语|中字|双语|全集|已完结|完结|更新至\d+[集话]?)(?:$|[\s._\-/）)\]】])',
    caseSensitive: false,
  );
  static final RegExp _seasonZhRegex = RegExp(r'[\s._\-]*第\s*([一二两三四五六七八九十\d]{1,3})\s*[季部辑](?:\s|$)');
  static final RegExp _seasonEnRegex = RegExp(r'(?:^|[\s._\-])(?:season\s*|s0?)(\d{1,2})(?:$|[\s._\-])', caseSensitive: false);
  static final RegExp _trailingSequelNumRegex = RegExp(r'^(.+?[\u4e00-\u9fa5])\s*([2-9]|1\d)$');
  static final RegExp _numericEpisodeKeyRegex = RegExp(r'^(\d+)(_[A-Z0-9\u4e00-\u9fa5]+)?$');
  static final RegExp _seasonEpisodeKeyRegex = RegExp(r'^S(\d+)-E(\d+)(_[A-Z0-9\u4e00-\u9fa5]+)?$', caseSensitive: false);
  static final RegExp _movieTokenRegex = RegExp(
    r'^(?:正片|全集|电影|高清|超清|1080P|4K|2160P|原画|蓝光|HD|BD|播放|立即播放|国语|粤语|中字)+$',
    caseSensitive: false,
  );
  static const Set<String> _genericTitles = {
    '', '未知影片', '未命名视频', '未知规则', '正在播放', '默认', '未知',
  };

  /// 从脏剧名中提取统一作品键、季号与年份（5A：把「第二季 / S2 / 庆余年2」提取至 `season`）
  static CanonicalWorkRef parseWorkAndSeason(
    String? rawSeries, {
    String? ruleTitle,
    String mediaKind = 'video',
  }) {
    var clean = HistoryDisplayFormatter.cleanText(rawSeries).trim();
    if (clean.isEmpty) {
      return CanonicalWorkRef(workTitle: '', workKey: '', mediaKind: mediaKind);
    }

    int? year;
    final yb = _yearBracketRegex.firstMatch(clean);
    if (yb != null) {
      year = int.tryParse(yb.group(1) ?? '');
      clean = clean.replaceRange(yb.start, yb.end, ' ').trim();
    } else {
      final ty = _trailingYearRegex.firstMatch(clean);
      if (ty != null && clean.length > 5) {
        year = int.tryParse(ty.group(1) ?? '');
        clean = clean.substring(0, ty.start).trim();
      }
    }

    for (int i = 0; i < 3; i++) {
      final next = clean.replaceAll(_qualityNoiseRegex, ' ').trim();
      if (next == clean) break;
      clean = next;
    }

    int? season;
    final sZh = _seasonZhRegex.firstMatch(clean);
    if (sZh != null) {
      final rawToken = sZh.group(1) ?? '';
      season = int.tryParse(rawToken) ?? LineAggregatorHelpers.parseChineseNumber(rawToken);
      if (season != null && season >= 1 && season <= 30) {
        clean = clean.replaceRange(sZh.start, sZh.end, ' ').trim();
      } else {
        season = null;
      }
    }
    if (season == null) {
      final sEn = _seasonEnRegex.firstMatch(clean);
      if (sEn != null) {
        final parsed = int.tryParse(sEn.group(1) ?? '');
        if (parsed != null && parsed >= 1 && parsed <= 30) {
          season = parsed;
          clean = clean.replaceRange(sEn.start, sEn.end, ' ').trim();
        }
      }
    }
    if (season == null) {
      final seq = _trailingSequelNumRegex.firstMatch(clean);
      if (seq != null) {
        final base = (seq.group(1) ?? '').trim();
        final numVal = int.tryParse(seq.group(2) ?? '');
        if (base.length >= 2 && numVal != null && numVal >= 2 && numVal <= 19) {
          clean = base;
          season = numVal;
        }
      }
    }

    clean = clean.replaceAll(RegExp(r'[\s·:：\-_|]+$'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
    final cleanRule = HistoryDisplayFormatter.cleanText(ruleTitle).trim().toLowerCase();
    final lower = clean.toLowerCase();
    if (_genericTitles.contains(clean) || (cleanRule.isNotEmpty && lower == cleanRule)) {
      return CanonicalWorkRef(workTitle: '', workKey: '', season: season, year: year, mediaKind: mediaKind);
    }
    return CanonicalWorkRef(
      workTitle: clean,
      workKey: lower,
      season: season,
      year: year,
      mediaKind: mediaKind,
    );
  }

  /// 将集名统一为 `S{season}-E{ep}`（无季号默认 `S1`；保留番外/SP 后缀与 `MOVIE_MAIN`）（5A）
  static String normalizeCanonicalEpisodeKey(
    String? rawEpisodeTitle, {
    int? seriesSeason,
  }) {
    final clean = HistoryDisplayFormatter.cleanText(rawEpisodeTitle).trim();
    if (clean.isEmpty) return '';
    final stripped = MultiLineAggregator.stripDecorations(clean).replaceAll(RegExp(r'\s+'), '');
    if (_movieTokenRegex.hasMatch(stripped)) return 'MOVIE_MAIN';

    final rawKey = MultiLineAggregator.extractUniversalEpisodeKey(clean, 0, 2).key;
    if (rawKey.isEmpty) return '';
    if (rawKey == 'MOVIE_MAIN') return 'MOVIE_MAIN';

    final seMatch = _seasonEpisodeKeyRegex.firstMatch(rawKey);
    if (seMatch != null) {
      final s = int.tryParse(seMatch.group(1) ?? '') ?? 1;
      final e = int.tryParse(seMatch.group(2) ?? '') ?? 1;
      final suffix = seMatch.group(3) ?? '';
      return 'S$s-E$e$suffix';
    }

    final numMatch = _numericEpisodeKeyRegex.firstMatch(rawKey);
    if (numMatch != null) {
      final e = int.tryParse(numMatch.group(1) ?? '');
      final suffix = numMatch.group(2) ?? '';
      if (e != null && e > 0 && e < 10000) {
        final s = (seriesSeason != null && seriesSeason >= 1 && seriesSeason <= 30) ? seriesSeason : 1;
        return 'S$s-E$e$suffix';
      }
    }
    return rawKey;
  }

  /// 返回向后兼容的候选键列表（新规范 `S1-E3` + 老版本纯数字 `3`）
  static List<String> compatibleEpisodeKeys(String canonicalEpKey) {
    final clean = canonicalEpKey.trim();
    if (clean.isEmpty) return const [];
    final m = _seasonEpisodeKeyRegex.firstMatch(clean);
    if (m != null && m.group(1) == '1') {
      final epNum = m.group(2)!;
      final suffix = m.group(3) ?? '';
      return [clean, '$epNum$suffix'];
    }
    return [clean];
  }

  /// 2A：判定单集是否已看完（保留 `completed` 状态而非直接破坏性丢弃）
  static bool isEpisodeCompleted({required int progress, required int duration}) {
    if (duration <= 30 || progress <= 0) return false;
    return (progress / duration) >= completedRatioThreshold ||
        (duration - progress) <= completedRemainingSecondsThreshold;
  }

  /// 3A：跨源/换线时长偏差对齐（`<=30s` 用绝对秒数，`>30s` 按进度百分比对齐）
  static ResumeAlignmentResult alignCrossSourceResumeSeconds({
    required int savedProgress,
    required int savedDuration,
    required int currentDuration,
  }) {
    if (savedProgress <= 3) {
      return ResumeAlignmentResult(targetSeconds: savedProgress, alignedByRatio: false);
    }
    if (savedDuration <= 60 || currentDuration <= 60) {
      final capped = currentDuration > 15 ? savedProgress.clamp(0, currentDuration - 10) : savedProgress;
      return ResumeAlignmentResult(targetSeconds: capped, alignedByRatio: false);
    }
    final delta = (savedDuration - currentDuration).abs();
    if (delta <= durationDeltaExactToleranceSeconds) {
      final capped = savedProgress.clamp(0, currentDuration - 10);
      return ResumeAlignmentResult(targetSeconds: capped, alignedByRatio: false);
    }
    final ratio = (savedProgress / savedDuration).clamp(0.0, 0.96);
    final aligned = (ratio * currentDuration).round().clamp(4, currentDuration - 10);
    return ResumeAlignmentResult(targetSeconds: aligned, alignedByRatio: true);
  }

  /// 4A：主续播指针更新守卫（换集看满 >=30s 才切主指针；短扫旧集不覆盖主进度）
  static bool shouldUpdatePrimarySeriesPointer({
    required int watchedSeconds,
    required bool isSameEpisode,
    required bool completed,
    required bool allowReset,
    required bool hasExistingPointer,
  }) {
    if (!hasExistingPointer || isSameEpisode || completed || allowReset) return true;
    return watchedSeconds >= effectiveWatchThresholdSeconds;
  }

  /// 3A：防跨源低秒数覆盖已有高进度守卫（播满 15s 前禁止低进度覆盖旧高进度）
  static bool shouldBlockCrossSourceLowOverwrite({
    required int incomingProgress,
    required int existingProgress,
    required bool isSameEpisode,
    required bool allowReset,
  }) {
    if (allowReset || !isSameEpisode) return false;
    return existingProgress > 30 && incomingProgress < crossSourceOverwriteGuardSeconds;
  }

  /// 1A：校验 TMDB 异步别名绑定合法性（防止电影与剧集串剧、翻拍跨年份误绑）
  static bool isValidTmdbAliasBinding({
    required String tmdbMediaType,
    required String tmdbId,
    required String workMediaKind,
    int? tmdbYear,
    int? workYear,
    required String canonicalWorkKey,
  }) {
    final normType = tmdbMediaType.trim().toLowerCase();
    final normId = tmdbId.trim();
    if (normId.isEmpty || canonicalWorkKey.trim().length < 2) return false;
    if (normType != 'movie' && normType != 'tv') return false;
    final normKind = workMediaKind.trim().toLowerCase();
    if (normKind == 'movie' && normType != 'movie') return false;
    if (normKind == 'tv' && normType != 'tv') return false;
    if (const {'audio', 'audiobook', 'comic', 'novel'}.contains(normKind)) return false;
    if (tmdbYear != null && workYear != null && (tmdbYear - workYear).abs() > 1) {
      return false;
    }
    return true;
  }
}

/// 1A：TMDB 异步别名本地持久化映射表（单键有界 256 条 / 90 天 TTL，绝不阻塞本地 0ms 读写）
class TmdbWorkAliasStore {
  TmdbWorkAliasStore._();
  static final TmdbWorkAliasStore instance = TmdbWorkAliasStore._();

  static const String _storageKey = '__dc_tmdb_work_aliases_v1';
  static const int _maxEntries = 256;
  static const int _ttlMs = 90 * 24 * 60 * 60 * 1000;

  Map<String, ({String tmdbKey, int updatedAt})>? _cache;

  @visibleForTesting
  void clearForTest() => _cache = {};

  Future<Map<String, ({String tmdbKey, int updatedAt})>> _ensureLoaded({
    Future<String?> Function(String)? getVar,
  }) async {
    if (_cache != null) return _cache!;
    _cache = {};
    try {
      final raw = await (getVar ?? AppDatabase.instance.getVar)(_storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final now = DateTime.now().millisecondsSinceEpoch;
          decoded.forEach((k, v) {
            if (v is Map) {
              final tk = '${v['t'] ?? ''}'.trim();
              final ts = (v['u'] as num?)?.toInt() ?? 0;
              if (tk.isNotEmpty && now - ts <= _ttlMs) {
                _cache!['$k'] = (tmdbKey: tk, updatedAt: ts);
              }
            }
          });
        }
      }
    } catch (_) {}
    return _cache!;
  }

  /// 同步只读查询已缓存的 TMDB 规范别名（0ms，未加载时直接返回 `null`）
  String? peekTmdbAlias(String canonicalWorkKey) {
    final hit = _cache?[canonicalWorkKey.trim().toLowerCase()];
    if (hit == null) return null;
    if (DateTime.now().millisecondsSinceEpoch - hit.updatedAt > _ttlMs) {
      _cache?.remove(canonicalWorkKey.trim().toLowerCase());
      return null;
    }
    return hit.tmdbKey;
  }

  Future<String?> resolveTmdbAlias(
    String canonicalWorkKey, {
    Future<String?> Function(String)? getVar,
  }) async {
    final map = await _ensureLoaded(getVar: getVar);
    final key = canonicalWorkKey.trim().toLowerCase();
    final hit = map[key];
    if (hit == null) return null;
    if (DateTime.now().millisecondsSinceEpoch - hit.updatedAt > _ttlMs) {
      map.remove(key);
      return null;
    }
    return hit.tmdbKey;
  }

  Future<bool> bindAlias({
    required String canonicalWorkKey,
    required String tmdbMediaType,
    required String tmdbId,
    String workMediaKind = 'video',
    int? tmdbYear,
    int? workYear,
    Future<String?> Function(String)? getVar,
    Future<void> Function(String, String)? putVar,
  }) async {
    final normWork = canonicalWorkKey.trim().toLowerCase();
    if (!CanonicalMediaIdentity.isValidTmdbAliasBinding(
      tmdbMediaType: tmdbMediaType,
      tmdbId: tmdbId,
      workMediaKind: workMediaKind,
      tmdbYear: tmdbYear,
      workYear: workYear,
      canonicalWorkKey: normWork,
    )) {
      return false;
    }
    final map = await _ensureLoaded(getVar: getVar);
    final tmdbKey = 'tmdb:${tmdbMediaType.trim().toLowerCase()}:${tmdbId.trim()}';
    map[normWork] = (tmdbKey: tmdbKey, updatedAt: DateTime.now().millisecondsSinceEpoch);
    if (map.length > _maxEntries) {
      final sorted = map.entries.toList()..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
      map
        ..clear()
        ..addEntries(sorted.take(_maxEntries));
    }
    try {
      final encoded = jsonEncode({for (final e in map.entries) e.key: {'t': e.value.tmdbKey, 'u': e.value.updatedAt}});
      await (putVar ?? AppDatabase.instance.putVar)(_storageKey, encoded);
    } catch (_) {}
    return true;
  }
}
