import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../database/app_database.dart';

/// 单部剧集的片头片尾跳过记忆规则
class SeriesSkipRule {
  final String seriesKey;
  final String seriesName;
  final int? introSeconds;
  final int? outroSeconds;
  final bool autoSkipIntro;
  final bool autoSkipOutro;
  final int updatedAt;

  const SeriesSkipRule({
    required this.seriesKey,
    required this.seriesName,
    this.introSeconds,
    this.outroSeconds,
    this.autoSkipIntro = true,
    this.autoSkipOutro = true,
    required this.updatedAt,
  });

  bool get hasIntro => (introSeconds ?? 0) > 0;
  bool get hasOutro => (outroSeconds ?? 0) > 0;
  bool get hasAnyRule => hasIntro || hasOutro;

  SeriesSkipRule copyWith({
    String? seriesKey,
    String? seriesName,
    int? introSeconds,
    bool clearIntro = false,
    int? outroSeconds,
    bool clearOutro = false,
    bool? autoSkipIntro,
    bool? autoSkipOutro,
    int? updatedAt,
  }) {
    return SeriesSkipRule(
      seriesKey: seriesKey ?? this.seriesKey,
      seriesName: seriesName ?? this.seriesName,
      introSeconds: clearIntro ? null : (introSeconds ?? this.introSeconds),
      outroSeconds: clearOutro ? null : (outroSeconds ?? this.outroSeconds),
      autoSkipIntro: autoSkipIntro ?? this.autoSkipIntro,
      autoSkipOutro: autoSkipOutro ?? this.autoSkipOutro,
      updatedAt: updatedAt ?? DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() => {
        'seriesKey': seriesKey,
        'seriesName': seriesName,
        'introSeconds': introSeconds,
        'outroSeconds': outroSeconds,
        'autoSkipIntro': autoSkipIntro,
        'autoSkipOutro': autoSkipOutro,
        'updatedAt': updatedAt,
      };

  factory SeriesSkipRule.fromJson(Map<String, dynamic> json) {
    final rawIntro = (json['introSeconds'] as num?)?.toInt();
    final rawOutro = (json['outroSeconds'] as num?)?.toInt();
    return SeriesSkipRule(
      seriesKey: json['seriesKey']?.toString() ?? '',
      seriesName: json['seriesName']?.toString() ?? '',
      introSeconds: (rawIntro != null && rawIntro > 0) ? rawIntro : null,
      outroSeconds: (rawOutro != null && rawOutro > 0) ? rawOutro : null,
      autoSkipIntro: json['autoSkipIntro'] != false,
      autoSkipOutro: json['autoSkipOutro'] != false,
      updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 剧集片头片尾记忆仓库（基于 AppDatabase 变量表持久化，换源与全量备份自动保留）
class PlayerSkipRepository {
  PlayerSkipRepository._();

  static const String keyPrefix = 'series_skip_rule_v1:';

  /// 归一化剧集标题，去除画质/语言/年份/集数后缀，确保换线路、换源仍能命中同一记忆
  static String normalizeSeriesName(String rawTitle) {
    var cleaned = rawTitle.trim();
    if (cleaned.isEmpty) return '';
    cleaned = cleaned
        .replaceAll(RegExp(r'\[[^\]]*\]|【[^】]*】|\([^)]*\)|（[^）]*）'), ' ')
        .replaceAll(RegExp(r'第\s*\d+\s*[集话期章节回].*$'), '')
        .replaceAll(RegExp(r'\b(?:EP|E)\s*\d+\b.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\b(?:1080p|720p|4k|2160p|hd|bd|tc|ts|uhd|hdr)\b', caseSensitive: false), '')
        .replaceAll(RegExp(r'[\s\-_·•|/\\:;,.!?，。！？]+'), '')
        .toLowerCase();
    return cleaned;
  }

  static String? buildNameStorageKey(String seriesTitle) {
    final norm = normalizeSeriesName(seriesTitle);
    if (norm.isEmpty) return null;
    return '${keyPrefix}name:$norm';
  }

  static String? buildUrlStorageKey(String? detailUrl, {String? fallbackVideoUrl}) {
    final raw = (detailUrl?.trim().isNotEmpty ?? false)
        ? detailUrl!.trim()
        : (fallbackVideoUrl?.trim() ?? '');
    if (raw.isEmpty || raw == 'hiker://empty') return null;
    final clean = raw.split('@rule=').first.trim();
    if (clean.isEmpty) return null;
    final digest = sha1.convert(utf8.encode(clean)).toString().substring(0, 16);
    return '${keyPrefix}url:$digest';
  }

  static String resolvePrimaryKey({
    required String seriesTitle,
    String? detailUrl,
    String? fallbackVideoUrl,
  }) {
    return buildNameStorageKey(seriesTitle) ??
        buildUrlStorageKey(detailUrl, fallbackVideoUrl: fallbackVideoUrl) ??
        '${keyPrefix}misc:default';
  }

  static Future<SeriesSkipRule?> loadRule({
    required String seriesTitle,
    String? detailUrl,
    String? fallbackVideoUrl,
  }) async {
    final candidates = <String>[
      if (buildNameStorageKey(seriesTitle) != null) buildNameStorageKey(seriesTitle)!,
      if (buildUrlStorageKey(detailUrl, fallbackVideoUrl: fallbackVideoUrl) != null)
        buildUrlStorageKey(detailUrl, fallbackVideoUrl: fallbackVideoUrl)!,
    ];
    for (final key in candidates) {
      try {
        final raw = await AppDatabase.instance.getVar(key);
        if (raw == null || raw.trim().isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return SeriesSkipRule.fromJson(decoded);
        }
        if (decoded is Map) {
          return SeriesSkipRule.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    return null;
  }

  static Future<SeriesSkipRule?> saveRule(
    SeriesSkipRule rule, {
    String? detailUrl,
    String? fallbackVideoUrl,
  }) async {
    final nameKey = buildNameStorageKey(rule.seriesName);
    final urlKey = buildUrlStorageKey(detailUrl, fallbackVideoUrl: fallbackVideoUrl);
    if (!rule.hasAnyRule) {
      await clearRule(
        seriesTitle: rule.seriesName,
        detailUrl: detailUrl,
        fallbackVideoUrl: fallbackVideoUrl,
      );
      return null;
    }
    final normalized = rule.copyWith(
      seriesKey: nameKey ?? urlKey ?? rule.seriesKey,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    final payload = jsonEncode(normalized.toJson());
    if (nameKey != null) await AppDatabase.instance.putVar(nameKey, payload);
    if (urlKey != null && urlKey != nameKey) {
      await AppDatabase.instance.putVar(urlKey, payload);
    }
    return normalized;
  }

  static Future<void> clearRule({
    required String seriesTitle,
    String? detailUrl,
    String? fallbackVideoUrl,
  }) async {
    final nameKey = buildNameStorageKey(seriesTitle);
    final urlKey = buildUrlStorageKey(detailUrl, fallbackVideoUrl: fallbackVideoUrl);
    if (nameKey != null) await AppDatabase.instance.clearVar(nameKey);
    if (urlKey != null && urlKey != nameKey) {
      await AppDatabase.instance.clearVar(urlKey);
    }
  }
}

/// 单集片头片尾自动跳过状态机（每集防重复触发，与历史断点续播严格互斥）
class PlayerSkipEpisodeController {
  SeriesSkipRule? rule;
  bool hasSkippedIntroThisEpisode = false;
  bool hasSkippedOutroThisEpisode = false;

  void resetForNewEpisode() {
    hasSkippedIntroThisEpisode = false;
    hasSkippedOutroThisEpisode = false;
  }

  void markIntroHandledThisEpisode() {
    hasSkippedIntroThisEpisode = true;
  }

  void markOutroHandledThisEpisode() {
    hasSkippedOutroThisEpisode = true;
  }

  /// 评估是否应在当前播放进度自动跳过片头，返回目标位置或 null
  Duration? evaluateAutoSkipIntro({
    required Duration position,
    required Duration duration,
    required bool hasResumePosition,
    required bool isUserSeeking,
    required bool isResumePending,
    required bool isResolvingSource,
    required bool hasRenderedFirstFrame,
  }) {
    final r = rule;
    if (r == null || !r.autoSkipIntro || !r.hasIntro) return null;
    if (hasSkippedIntroThisEpisode || hasResumePosition || isUserSeeking || isResumePending || isResolvingSource) {
      return null;
    }
    if (!hasRenderedFirstFrame || duration <= Duration.zero) return null;

    final intro = r.introSeconds!;
    final total = duration.inSeconds;
    if (total <= intro + 10 || intro > (total * 0.5).floor()) return null;

    // 已经超过片头点时直接标记本集已过片头，避免后续手动拖回被强跳
    if (position.inSeconds >= intro - 1) {
      hasSkippedIntroThisEpisode = true;
      return null;
    }

    hasSkippedIntroThisEpisode = true;
    return Duration(seconds: intro);
  }

  /// 评估是否应在当前播放进度自动跳过片尾
  bool evaluateAutoSkipOutro({
    required Duration position,
    required Duration duration,
    required bool isUserSeeking,
    required bool isResumePending,
    required bool isResolvingSource,
  }) {
    final r = rule;
    if (r == null || !r.autoSkipOutro || !r.hasOutro) return false;
    if (hasSkippedOutroThisEpisode || isUserSeeking || isResumePending || isResolvingSource) {
      return false;
    }
    final total = duration.inSeconds;
    final outro = r.outroSeconds!;
    final intro = r.introSeconds ?? 0;
    if (total <= outro + intro + 15 || position.inSeconds <= 15) return false;

    final remaining = total - position.inSeconds;
    if (remaining <= outro && remaining > 0) {
      hasSkippedOutroThisEpisode = true;
      return true;
    }
    return false;
  }

  /// 是否显示进度条上方的「记为片头」快捷入口
  static bool shouldShowQuickIntroPill(Duration position, Duration duration) {
    final total = duration.inSeconds;
    final cur = position.inSeconds;
    if (total < 30 || cur < 3) return false;
    final maxIntroWindow = (total * 0.35).floor().clamp(15, 360);
    return cur <= maxIntroWindow;
  }

  /// 是否显示进度条上方的「跳过片尾并记忆」快捷入口
  static bool shouldShowQuickOutroPill(Duration position, Duration duration, {SeriesSkipRule? rule}) {
    final total = duration.inSeconds;
    final cur = position.inSeconds;
    final remaining = total - cur;
    if (total < 30 || cur <= 15 || remaining <= 2) return false;
    final defaultWindow = (total * 0.2).floor().clamp(15, 180);
    final ruleWindow = (rule?.outroSeconds ?? 0) > 0 ? (rule!.outroSeconds! + 15) : 0;
    final effectiveWindow = defaultWindow > ruleWindow ? defaultWindow : ruleWindow;
    return remaining <= effectiveWindow && remaining < (total * 0.5).floor();
  }
}
