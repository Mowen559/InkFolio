import 'dart:convert';
import '../database/app_database.dart';
import 'netdisk_episode_models.dart';

/// TMDB 官方分集引用（用于绝对集号 → 季集映射与标题回填）
class TmdbEpisodeRef {
  final int season;
  final int episode;
  final String title;

  const TmdbEpisodeRef({
    required this.season,
    required this.episode,
    this.title = '',
  });
}

/// 按目录指纹持久化的手动校正规则
class EpisodeCorrectionRule {
  final int? seasonOverride;
  final int episodeOffset;
  final Set<int> excludedIndices;
  final bool includeExtras;

  const EpisodeCorrectionRule({
    this.seasonOverride,
    this.episodeOffset = 0,
    this.excludedIndices = const {},
    this.includeExtras = false,
  });

  Map<String, dynamic> toJson() => {
        if (seasonOverride != null) 'seasonOverride': seasonOverride,
        'episodeOffset': episodeOffset,
        'excludedIndices': excludedIndices.toList()..sort(),
        'includeExtras': includeExtras,
      };

  factory EpisodeCorrectionRule.fromJson(Map<String, dynamic> json) =>
      EpisodeCorrectionRule(
        seasonOverride: int.tryParse('${json['seasonOverride'] ?? ''}'),
        episodeOffset: int.tryParse('${json['episodeOffset'] ?? 0}') ?? 0,
        excludedIndices: json['excludedIndices'] is List
            ? (json['excludedIndices'] as List)
                .map((e) => int.tryParse('$e'))
                .whereType<int>()
                .toSet()
            : const {},
        includeExtras: json['includeExtras'] == true,
      );
}

/// 手动校正记忆仓库（按目录指纹写入 `AppDatabase` KV，离线即时生效）
class EpisodeCorrectionStore {
  EpisodeCorrectionStore._();
  static final EpisodeCorrectionStore instance = EpisodeCorrectionStore._();

  static const String storageKey = 'sys_episode_correction_rules_v1';
  Map<String, EpisodeCorrectionRule>? _cache;

  Future<Map<String, EpisodeCorrectionRule>> _loadAll() async {
    if (_cache != null) return _cache!;
    final map = <String, EpisodeCorrectionRule>{};
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (v is Map) {
              map['$k'] = EpisodeCorrectionRule.fromJson(Map<String, dynamic>.from(v));
            }
          });
        }
      }
    } catch (_) {}
    _cache = map;
    return map;
  }

  Future<EpisodeCorrectionRule?> getRule(String folderKey) async =>
      (await _loadAll())[folderKey.trim()];

  Future<void> saveRule(String folderKey, EpisodeCorrectionRule rule) async {
    final key = folderKey.trim();
    if (key.isEmpty) return;
    final all = await _loadAll();
    all[key] = rule;
    try {
      await AppDatabase.instance.putVar(
        storageKey,
        jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
      );
    } catch (_) {}
  }

  Future<void> removeRule(String folderKey) async {
    final all = await _loadAll();
    all.remove(folderKey.trim());
    try {
      await AppDatabase.instance.putVar(
        storageKey,
        jsonEncode(all.map((k, v) => MapEntry(k, v.toJson()))),
      );
    } catch (_) {}
  }

  void clearCacheForTest() => _cache = null;
}

/// 第 2 层（TMDB 元数据对齐）与第 3 层（手动校正 / 低置信度 AI 整理）增强器
class EpisodeCatalogEnhancer {
  EpisodeCatalogEnhancer._();

  static const double lowConfidenceThreshold = 0.60;

  /// 计算整组主候选条目的平均置信度，判断是否建议触发 AI 整理兜底
  static double averageConfidence(List<CleanedEpisodeMeta> metas) {
    final main = metas.where((m) => m.kind.isMainPlaybackCandidate).toList();
    if (main.isEmpty) return 1.0;
    final sum = main.fold<double>(0.0, (acc, m) => acc + m.confidence);
    return sum / main.length;
  }

  static bool needsAiAssist(List<CleanedEpisodeMeta> metas) =>
      metas.isNotEmpty && averageConfidence(metas) < lowConfidenceThreshold;

  /// 第 2 层：利用 TMDB 季/集目录完成绝对集号 → `SxxEyy` 映射与官方分集标题回填
  static List<CleanedEpisodeMeta> applyTmdbSeasonMap(
    List<CleanedEpisodeMeta> metas, {
    required Map<int, List<TmdbEpisodeRef>> seasonEpisodes,
    String? officialSeriesTitle,
  }) {
    if (seasonEpisodes.isEmpty) return metas;

    final sortedSeasons = seasonEpisodes.keys.where((s) => s > 0).toList()..sort();
    final directLookup = <String, TmdbEpisodeRef>{};
    final absoluteLookup = <int, TmdbEpisodeRef>{};
    var runningAbs = 0;

    for (final s in sortedSeasons) {
      final eps = List<TmdbEpisodeRef>.from(seasonEpisodes[s]!)
        ..sort((a, b) => a.episode.compareTo(b.episode));
      for (final ep in eps) {
        directLookup['$s:${ep.episode}'] = ep;
        runningAbs++;
        absoluteLookup[runningAbs] = ep;
      }
    }

    return metas.map((m) {
      if (!m.kind.isMainPlaybackCandidate || m.episode == null) {
        return m;
      }
      TmdbEpisodeRef? matched;
      if (m.season != null) {
        matched = directLookup['${m.season}:${m.episode}'];
      }
      // 若无显式季号或未直接命中且像绝对集号（如动画第 13/55 集），尝试绝对集号跨季映射
      if (matched == null && !m.isExplicitSeasonEpisode) {
        matched = absoluteLookup[m.episode!];
      }
      if (matched == null) return m;
      return m.copyWith(
        seriesTitle: (officialSeriesTitle != null && officialSeriesTitle.trim().isNotEmpty)
            ? officialSeriesTitle.trim()
            : m.seriesTitle,
        season: matched.season,
        episode: matched.episode,
        officialEpisodeTitle: matched.title.trim().isNotEmpty ? matched.title.trim() : null,
        confidence: m.confidence < 0.95 ? 0.95 : m.confidence,
      );
    }).toList();
  }

  /// 第 3 层（手动校正）：应用用户季号覆盖、集号偏移与排除规则
  static List<CleanedEpisodeMeta> applyCorrectionRule(
    List<CleanedEpisodeMeta> metas,
    EpisodeCorrectionRule rule,
  ) {
    final out = <CleanedEpisodeMeta>[];
    for (var i = 0; i < metas.length; i++) {
      final m = metas[i];
      if (rule.excludedIndices.contains(i)) {
        out.add(m.copyWith(kind: EpisodeMediaKind.control));
        continue;
      }
      final nextKind = (rule.includeExtras &&
              (m.kind == EpisodeMediaKind.extra || m.kind == EpisodeMediaKind.trailer))
          ? EpisodeMediaKind.special
          : m.kind;
      final nextEp = m.episode != null ? (m.episode! + rule.episodeOffset) : null;
      final validEp = (nextEp != null && nextEp > 0) ? nextEp : m.episode;
      final nextEnd = (m.episodeEnd != null && validEp != null)
          ? (m.episodeEnd! + rule.episodeOffset)
          : m.episodeEnd;
      out.add(m.copyWith(
        season: rule.seasonOverride ?? m.season,
        episode: validEp,
        episodeEnd: (nextEnd != null && validEp != null && nextEnd > validEp) ? nextEnd : null,
        kind: nextKind,
      ));
    }
    return out;
  }

  /// 第 3 层（AI 兜底）：为低置信度目录生成紧凑结构化 JSON 清洗 Prompt（严禁要求模型输出多余说明）
  static String buildAiCleanupPrompt(List<String> filenames, {String? folderName}) {
    final lines = [
      for (var i = 0; i < filenames.length; i++) '$i: ${filenames[i]}',
    ].join('\n');
    return '请将以下网盘文件列表识别为结构化剧集 JSON 数组，只输出纯 JSON 数组，不要附加解释。\n'
        '每项格式：{"index":0,"season":1,"episode":1,"episodeEnd":null,"kind":"episode"}\n'
        'kind 仅允许：episode、special、extra、trailer、sample、promo、nonVideo、control。\n'
        '${folderName != null && folderName.trim().isNotEmpty ? "目录名：$folderName\n" : ""}'
        '文件列表：\n$lines';
  }

  /// 解析并严格校验 AI 返回的结构化映射 JSON（防越界索引、非法类型或负数集号幻觉）
  static List<CleanedEpisodeMeta> parseAiCleanupResponse(
    String rawResponse,
    List<CleanedEpisodeMeta> base,
  ) {
    final cleaned = rawResponse
        .trim()
        .replaceAll(RegExp(r'^```(?:json)?\s*', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*```$'), '')
        .trim();
    if (cleaned.isEmpty) return base;
    dynamic decoded;
    try {
      decoded = jsonDecode(cleaned);
    } catch (_) {
      return base;
    }
    if (decoded is! List) return base;

    final out = List<CleanedEpisodeMeta>.from(base);
    for (final item in decoded) {
      if (item is! Map) continue;
      final idx = int.tryParse('${item['index'] ?? ''}');
      if (idx == null || idx < 0 || idx >= out.length) continue;

      final season = int.tryParse('${item['season'] ?? ''}');
      final episode = int.tryParse('${item['episode'] ?? ''}');
      final episodeEnd = int.tryParse('${item['episodeEnd'] ?? ''}');
      final rawKind = '${item['kind'] ?? ''}'.trim();
      final matchedKind = EpisodeMediaKind.values
          .where((k) => k.name.toLowerCase() == rawKind.toLowerCase())
          .firstOrNull;

      final validSeason = (season != null && season > 0 && season <= 50) ? season : out[idx].season;
      final validEp = (episode != null && episode > 0 && episode < 5000) ? episode : out[idx].episode;
      final validEnd = (episodeEnd != null && validEp != null && episodeEnd > validEp && episodeEnd < 5000)
          ? episodeEnd
          : null;

      out[idx] = out[idx].copyWith(
        season: validSeason,
        episode: validEp,
        episodeEnd: validEnd,
        kind: matchedKind ?? out[idx].kind,
        confidence: 0.90,
      );
    }
    return out;
  }
}
