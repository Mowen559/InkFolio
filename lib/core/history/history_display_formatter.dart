import '../engine/netdisk_episode_cleaner.dart';
import 'history_replay_service.dart';

/// 足迹卡片结构化展示模型（剧名与集数优先，小程序来源弱化次要展示）
class HistoryDisplayInfo {
  final String title;
  final String episodeBadge;
  final String artistSubtitle;
  final String ruleLabel;

  const HistoryDisplayInfo({
    required this.title,
    this.episodeBadge = '',
    this.artistSubtitle = '',
    this.ruleLabel = '',
  });
}

/// 历史记录剧名、集数提取与展示纠偏工具（纯逻辑，零 UI 依赖）
class HistoryDisplayFormatter {
  HistoryDisplayFormatter._();

  static final RegExp _htmlTagRegex = RegExp(r'<[^>]+>');
  static final RegExp _pureNumberRegex = RegExp(r'^0*(\d{1,4})$');
  static final RegExp _trailingEpisodeRegex = RegExp(
    r'^(.*?)(?:\s*[-·—]\s*|\s+)((?:第\s*\d+\s*[集话期回卷章节]|EP\s*\d+|E\s*\d+|P\s*\d+|OVA\s*\d*|SP\s*\d*|全集|正片|HD|BD|抢先版|未删减版).*)$',
    caseSensitive: false,
  );
  static final RegExp _separatorNumericSuffixRegex = RegExp(r'^(.*?)\s*[-·—]\s*(0*\d{1,4})$');
  static final RegExp _episodeLikeOnlyRegex = RegExp(
    r'^(?:第\s*\d+\s*[集话期回卷章节]|EP\s*\d+|E\s*\d+|P\s*\d+|0*\d{1,4}|正片|全集|选集播放\d*)$',
    caseSensitive: false,
  );

  static String cleanText(String? raw) {
    if (raw == null || raw.isEmpty) return '';
    return raw
        .replaceAll(_htmlTagRegex, '')
        .replaceAll('"', '')
        .replaceAll('“', '')
        .replaceAll('”', '')
        .trim();
  }

  /// 写入侧：稳定分离剧集名与当前集数，避免切集后残留旧集数后缀
  static ({String seriesTitle, String episodeTitle}) extractSeriesAndEpisode({
    required String rawTitle,
    String? explicitSeriesTitle,
    String? episodeTitle,
    String? initialEpisodeTitle,
    String? ruleTitle,
    int episodeIndex = 0,
    int episodeCount = 0,
  }) {
    final cleanRule = cleanText(ruleTitle);
    String cleanEp = cleanText(episodeTitle);
    final cleanInitialEp = cleanText(initialEpisodeTitle);
    String series = cleanText(explicitSeriesTitle);
    final fallbackTitle = cleanText(rawTitle);

    if (cleanEp.isEmpty && episodeCount > 1 && episodeIndex >= 0) {
      cleanEp = '第${episodeIndex + 1}集';
    }

    if (series.isEmpty) {
      series = fallbackTitle;
    }
    if (series.toLowerCase().startsWith('x5play://') ||
        series.toLowerCase().startsWith('video://') ||
        series.startsWith('{urls:')) {
      series = cleanRule.isNotEmpty ? cleanRule : '正在播放';
    }
    for (final suffix in [cleanEp, cleanInitialEp]) {
      series = _stripEpisodeSuffix(series, suffix);
    }
    final matched = _trailingEpisodeRegex.firstMatch(series);
    if (matched != null) {
      final head = (matched.group(1) ?? '').trim();
      final tail = (matched.group(2) ?? '').trim();
      if (head.isNotEmpty && !_episodeLikeOnlyRegex.hasMatch(head)) {
        series = head;
        if (cleanEp.isEmpty || cleanEp == fallbackTitle || cleanEp == series) {
          cleanEp = tail;
        }
      }
    } else {
      final numTail = _separatorNumericSuffixRegex.firstMatch(series);
      if (numTail != null) {
        final head = (numTail.group(1) ?? '').trim();
        final tail = (numTail.group(2) ?? '').trim();
        if (head.isNotEmpty && !_episodeLikeOnlyRegex.hasMatch(head)) {
          series = head;
          if (cleanEp.isEmpty || cleanEp == fallbackTitle || cleanEp == series) {
            cleanEp = tail;
          }
        }
      } else {
        final netdisk = NetdiskEpisodeCleaner.parse(series);
        if (netdisk.episode != null && netdisk.seriesTitle.isNotEmpty) {
          series = netdisk.seriesTitle;
          if (cleanEp.isEmpty || cleanEp == fallbackTitle || cleanEp == series) {
            cleanEp = netdisk.formattedEpisodeLabel;
          }
        }
      }
    }

    series = _stripRulePrefix(series, cleanRule);
    cleanEp = _stripRuleSuffix(cleanEp, cleanRule);

    if (cleanRule.isNotEmpty &&
        series.toLowerCase() == cleanRule.toLowerCase() &&
        cleanEp.isNotEmpty &&
        cleanEp.toLowerCase() != cleanRule.toLowerCase()) {
      series = cleanEp;
    }

    if (series.isEmpty) {
      series = fallbackTitle.isNotEmpty ? fallbackTitle : (cleanEp.isNotEmpty ? cleanEp : '未知影片');
    }
    return (seriesTitle: series, episodeTitle: cleanEp);
  }

  /// 展示侧：生成主标题（剧名/歌名）、独立集数徽章、歌手副标题与次要小程序标签
  static HistoryDisplayInfo format(
    Map<String, dynamic> row, {
    required HistoryMediaKind kind,
  }) {
    final cleanRule = cleanText(row['rule_title']?.toString());
    final extra = HistoryReplayService.parseExtraJson(row['extra_json']);
    String series = cleanText(row['series_title']?.toString());
    String episode = cleanText(row['episode_title']?.toString());

    series = _stripRulePrefix(series, cleanRule);
    episode = _stripRuleSuffix(episode, cleanRule);
    if (series.isNotEmpty && episode.endsWith(' · $series')) {
      episode = episode.substring(0, episode.length - (' · $series').length).trim();
    }

    if (kind == HistoryMediaKind.audio) {
      final artistCandidate = cleanText(extra['artist']?.toString());
      final songTitle = episode.isNotEmpty && episode.toLowerCase() != cleanRule.toLowerCase()
          ? episode
          : (series.isNotEmpty ? series : '未知曲目');
      String artist = artistCandidate.isNotEmpty ? artistCandidate : series;
      if (artist.toLowerCase() == songTitle.toLowerCase() ||
          artist.toLowerCase() == cleanRule.toLowerCase()) {
        artist = '';
      }
      return HistoryDisplayInfo(
        title: songTitle,
        artistSubtitle: artist,
        ruleLabel: cleanRule,
      );
    }

    if (cleanRule.isNotEmpty &&
        series.toLowerCase() == cleanRule.toLowerCase() &&
        episode.isNotEmpty &&
        episode.toLowerCase() != cleanRule.toLowerCase()) {
      series = episode;
      episode = '';
    }

    if (episode.isNotEmpty) {
      series = _stripEpisodeSuffix(series, episode);
    }

    // 拆解存量记录中混写在同一字段里的 "庆余年 - 第12集" / "庆余年 第12集"
    final splitMatch = _trailingEpisodeRegex.firstMatch(series);
    if (splitMatch != null) {
      final head = (splitMatch.group(1) ?? '').trim();
      final tail = (splitMatch.group(2) ?? '').trim();
      if (head.isNotEmpty && !_episodeLikeOnlyRegex.hasMatch(head)) {
        series = head;
        if (episode.isEmpty || episode == row['series_title']?.toString().trim()) {
          episode = tail;
        }
      }
    } else {
      final netdisk = NetdiskEpisodeCleaner.parse(series);
      if (netdisk.episode != null && netdisk.seriesTitle.isNotEmpty) {
        series = netdisk.seriesTitle;
        if (episode.isEmpty || episode == row['series_title']?.toString().trim()) {
          episode = netdisk.formattedEpisodeLabel;
        }
      }
    }

    if (series == episode) {
      if (_episodeLikeOnlyRegex.hasMatch(series)) {
        episode = _formatEpisodeBadge(episode, isAudiobook: kind == HistoryMediaKind.audiobook);
      } else {
        episode = '';
      }
    }

    final badge = _formatEpisodeBadge(episode, isAudiobook: kind == HistoryMediaKind.audiobook);
    final finalTitle = series.isNotEmpty ? series : (badge.isNotEmpty ? badge : '未知影片');
    final effectiveBadge = finalTitle == badge ? '' : badge;

    return HistoryDisplayInfo(
      title: finalTitle,
      episodeBadge: effectiveBadge,
      ruleLabel: cleanRule,
    );
  }

  static String _formatEpisodeBadge(String rawEp, {required bool isAudiobook}) {
    final trimmed = rawEp.trim();
    if (trimmed.isEmpty) return '';
    final numMatch = _pureNumberRegex.firstMatch(trimmed);
    if (numMatch != null) {
      final numStr = numMatch.group(1)!;
      return isAudiobook ? '第$numStr回' : '第$numStr集';
    }
    return trimmed;
  }

  static String _stripEpisodeSuffix(String source, String ep) {
    if (ep.isEmpty || source.isEmpty) return source;
    for (final sep in const [' - ', ' · ', ' — ', ' ']) {
      final suffix = '$sep$ep';
      if (source.endsWith(suffix) && source.length > suffix.length) {
        return source.substring(0, source.length - suffix.length).trim();
      }
    }
    return source;
  }

  static String _stripRulePrefix(String value, String rule) {
    if (rule.isEmpty || value.isEmpty) return value;
    for (final sep in const [' · ', ' - ', ':', '：']) {
      final prefix = '$rule$sep';
      if (value.startsWith(prefix)) {
        return value.substring(prefix.length).trim();
      }
    }
    return value;
  }

  static String _stripRuleSuffix(String value, String rule) {
    if (rule.isEmpty || value.isEmpty) return value;
    for (final sep in const [' · ', ' - ']) {
      final suffix = '$sep$rule';
      if (value.endsWith(suffix)) {
        return value.substring(0, value.length - suffix.length).trim();
      }
    }
    return value;
  }
}
