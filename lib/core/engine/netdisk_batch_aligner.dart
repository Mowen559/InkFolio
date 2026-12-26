import 'netdisk_episode_models.dart';
import 'series_analyzer.dart';

/// 同目录跨文件分词差分对齐器（LCP/LCS + 递增数字列检测 + 多版本折叠）
class NetdiskBatchAligner {
  NetdiskBatchAligner._();

  static final RegExp _splitRegex = RegExp(r'[\s.\-_\[\]\(\)【】（）/\\|,;]+');
  static final RegExp _chunkRegex = RegExp(r'\d+|[A-Za-z]+|[\u4e00-\u9fa5]+');
  static final RegExp _extRegex = NetdiskNoiseDict.videoExtRegex;
  static final RegExp _pureDigitsRegex = RegExp(r'^0*(\d{1,4})$');

  /// 对同一文件名做细粒度词法切分（把 `E01` / `01集` 拆开，便于定位变化数字列）
  static List<String> tokenizeFileName(String raw) {
    final base = raw.contains('/') || raw.contains('\\')
        ? raw.replaceAll('\\', '/').split('/').last
        : raw;
    final noExt = SeriesAnalyzer.stripHtmlAndDecorations(base)
        .replaceFirst(_extRegex, '')
        .trim();
    if (noExt.isEmpty) return const [];
    final out = <String>[];
    for (final part in noExt.split(_splitRegex)) {
      if (part.isEmpty) continue;
      for (final m in _chunkRegex.allMatches(part)) {
        out.add(m.group(0)!);
      }
    }
    return out;
  }

  /// 同目录批量差分校准（≥ 3 个主候选条目时启用 LCP/LCS + 递增数字列检测）
  static List<CleanedEpisodeMeta> alignBatch(List<CleanedEpisodeMeta> parsed) {
    if (parsed.length <= 1) return parsed;

    final seasonCounts = <int, int>{};
    final seriesCounts = <String, int>{};
    final mainIndices = <int>[];
    for (var i = 0; i < parsed.length; i++) {
      final m = parsed[i];
      if (m.season != null && m.kind.isMainPlaybackCandidate) {
        seasonCounts[m.season!] = (seasonCounts[m.season!] ?? 0) + 1;
      }
      if (m.kind.isMainPlaybackCandidate &&
          m.seriesTitle.isNotEmpty &&
          !SeriesAnalyzer.isInvalidSeriesName(m.seriesTitle)) {
        seriesCounts[m.seriesTitle] = (seriesCounts[m.seriesTitle] ?? 0) + 1;
      }
      if (m.kind.isMainPlaybackCandidate) {
        mainIndices.add(i);
      }
    }

    final consensusSeason = seasonCounts.length == 1 ? seasonCounts.keys.first : null;
    final consensusSeries = seriesCounts.isEmpty
        ? null
        : (seriesCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;

    final diffEpisodes = mainIndices.length >= 3
        ? _detectMonotonicEpisodeColumn(parsed, mainIndices)
        : const <int, int>{};

    final out = <CleanedEpisodeMeta>[];
    for (var i = 0; i < parsed.length; i++) {
      final m = parsed[i];
      if (!m.kind.isMainPlaybackCandidate) {
        out.add(m);
        continue;
      }
      final diffEp = diffEpisodes[i];
      var resolvedEp = m.episode;
      var resolvedConf = m.confidence;
      if (diffEp != null) {
        final shouldOverride = m.episode == null ||
            (!m.isExplicitSeasonEpisode && m.confidence < 0.78 && m.episode != diffEp);
        if (shouldOverride && !m.isExplicitSeasonEpisode && m.confidence < 0.85) {
          resolvedEp = diffEp;
          resolvedConf = resolvedConf < 0.88 ? 0.88 : resolvedConf;
        }
      }
      final resolvedSeason = m.season ?? consensusSeason;
      final resolvedSeries = (m.seriesTitle.isEmpty || SeriesAnalyzer.isInvalidSeriesName(m.seriesTitle))
          ? (consensusSeries ?? m.seriesTitle)
          : m.seriesTitle;
      out.add(m.copyWith(
        seriesTitle: resolvedSeries,
        season: resolvedSeason,
        episode: resolvedEp,
        confidence: resolvedConf,
      ));
    }
    return out;
  }

  /// 在公共前后缀之间的差异区探测最可能的单调递增集号列
  static Map<int, int> _detectMonotonicEpisodeColumn(
    List<CleanedEpisodeMeta> parsed,
    List<int> mainIndices,
  ) {
    final tokenRows = <int, List<String>>{};
    for (final idx in mainIndices) {
      final toks = tokenizeFileName(parsed[idx].rawTitle);
      if (toks.isNotEmpty) tokenRows[idx] = toks;
    }
    if (tokenRows.length < 3) return const {};

    final rows = tokenRows.values.toList();
    final minLen = rows.map((r) => r.length).reduce((a, b) => a < b ? a : b);

    var lcp = 0;
    while (lcp < minLen && rows.every((r) => r[lcp].toLowerCase() == rows.first[lcp].toLowerCase())) {
      lcp++;
    }
    var lcs = 0;
    while (lcs < minLen - lcp &&
        rows.every((r) =>
            r[r.length - 1 - lcs].toLowerCase() ==
            rows.first[rows.first.length - 1 - lcs].toLowerCase())) {
      lcs++;
    }

    // 尝试每行在 [lcp, len - lcs) 区间内的数字列索引（支持左侧相对偏移）
    final maxDiffLen = rows
        .map((r) => r.length - lcp - lcs)
        .reduce((a, b) => a > b ? a : b);
    if (maxDiffLen <= 0) return const {};

    double bestScore = -1;
    Map<int, int> bestMapping = const {};

    const techNoiseNums = {264, 265, 360, 480, 720, 1080, 1440, 2160};
    for (var col = 0; col < maxDiffLen; col++) {
      final candidateMap = <int, int>{};
      final values = <int>[];
      for (final entry in tokenRows.entries) {
        final toks = entry.value;
        final pos = lcp + col;
        if (pos >= toks.length - lcs) continue;
        final m = _pureDigitsRegex.firstMatch(toks[pos]);
        if (m == null) continue;
        final rawTok = toks[pos];
        final n = int.tryParse(m.group(1)!);
        if (n == null || n <= 0 || n >= 1900) continue;
        if (techNoiseNums.contains(n) && !rawTok.startsWith('0')) continue;
        candidateMap[entry.key] = n;
        values.add(n);
      }
      if (values.length < 3) continue;
      final score = _scoreNumericColumn(values, tokenRows.length);
      if (score > bestScore) {
        bestScore = score;
        bestMapping = candidateMap;
      }
    }

    if (lcp == 0 && lcs == 0 && bestScore < 0.82) return const {};
    return bestScore >= 0.55 ? bestMapping : const {};
  }

  static double _scoreNumericColumn(List<int> values, int totalRows) {
    final coverage = values.length / totalRows;
    if (coverage < 0.6) return 0;
    final uniqueSet = values.toSet();
    final uniqueness = uniqueSet.length / values.length;
    if (uniqueSet.length < 2) return 0; // 常量数字列（如 1080/60/2024）直接淘汰

    final sorted = uniqueSet.toList()..sort();
    var smoothSteps = 0;
    for (var i = 1; i < sorted.length; i++) {
      final diff = sorted[i] - sorted[i - 1];
      if (diff >= 1 && diff <= 3) smoothSteps++;
    }
    final continuity = smoothSteps / (sorted.length - 1);
    final startsReasonably = sorted.first <= 50 ? 0.1 : 0.0;
    return coverage * 0.35 + uniqueness * 0.25 + continuity * 0.30 + startsReasonably;
  }

  /// 将同集多版本（如 4K / 1080P / 国语 / 粤语）折叠分组并按质量排序优选主版本
  static List<EpisodeVersionGroup> groupVersions(List<CleanedEpisodeMeta> metas) {
    final buckets = <String, List<CleanedEpisodeMeta>>{};
    final order = <String>[];
    for (final m in metas) {
      if (!m.kind.isMainPlaybackCandidate) continue;
      final key = m.episodeKey.isNotEmpty ? m.episodeKey : m.rawTitle;
      if (!buckets.containsKey(key)) {
        buckets[key] = [];
        order.add(key);
      }
      buckets[key]!.add(m);
    }

    return [
      for (final key in order)
        () {
          final list = List<CleanedEpisodeMeta>.from(buckets[key]!)
            ..sort((a, b) => b.qualityScore.compareTo(a.qualityScore));
          return EpisodeVersionGroup(
            episodeKey: key,
            primary: list.first,
            variants: list,
          );
        }(),
    ];
  }
}
