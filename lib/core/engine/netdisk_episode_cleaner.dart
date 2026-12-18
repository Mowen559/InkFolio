import '../player/line_aggregator_helpers.dart';
import 'series_analyzer.dart';

/// 基于 MoviePilot / guessit / Anitopy 分层去噪与词法边界理念的剧集/网盘命名清洗结果
class CleanedEpisodeMeta {
  final String rawTitle;
  final String seriesTitle;
  final int? season;
  final int? episode;
  final int? year;
  final String? specialTag;
  final bool isExplicitSeasonEpisode;

  const CleanedEpisodeMeta({
    required this.rawTitle,
    required this.seriesTitle,
    this.season,
    this.episode,
    this.year,
    this.specialTag,
    this.isExplicitSeasonEpisode = false,
  });

  String get episodeKey {
    final suffix = specialTag != null ? '_$specialTag' : '';
    if (season != null && episode != null) return 'S$season-E$episode$suffix';
    if (episode != null) return '$episode$suffix';
    if (specialTag != null && season != null) return 'S$season$suffix';
    return specialTag ?? '';
  }

  String get formattedEpisodeLabel {
    if (season != null && episode != null) return 'S$season·第${episode.toString().padLeft(2, '0')}集';
    if (episode != null) return '第${episode.toString().padLeft(2, '0')}集';
    if (specialTag != null) return specialTag!;
    return seriesTitle;
  }
}

/// 剧集与网盘不规则命名分层清洗解析器（零外部依赖，支持跨端纯 Dart 运行）
class NetdiskEpisodeCleaner {
  NetdiskEpisodeCleaner._();

  static final RegExp _videoExtRegex = RegExp(
    r'\.(?:mkv|mp4|avi|flv|ts|m2ts|mov|wmv|rmvb|webm|m3u8|iso|strm)$',
    caseSensitive: false,
  );
  static final RegExp _crcHashRegex = RegExp(r'[\[\(（][0-9A-Fa-f]{8}[\]\)）]');
  static final RegExp _yearTokenRegex = RegExp(r'(?:^|[\s.\-_(\[（【])((?:19[5-9]\d|20[0-3]\d))(?=$|[\s.\-_)\]）】])');
  static final RegExp _date8Regex = RegExp(r'\b20\d{6}\b');

  /// 技术参数、码率、编码、音轨、HDR、封装、字幕与网盘渠道噪音词典（解析集号前优先剥离）
  static final RegExp _techNoiseRegex = RegExp(
    r'(?:^|(?<=[\s.\-_\[(\【（/]))(?:'
    r'(?:x|h)\.?(?:264|265)|hevc|avc|av1|vp9|mpeg[24]?|xvid|divx|'
    r'(?:hi)?(?:8|10|12)\s*bits?|'
    r'(?:4|8)k|2160[pi]?|1440[pi]?|1080[pi]?|720[pi]?|480[pi]?|360[pi]?|uhd|fhd|hd|bd|sd|'
    r'\d{2,3}\s*fps|\d{2,3}帧|高码率?|杜比视界|dolby[\s._-]*vision|dovi|dv|hdr10\+?|hdr|sdr|'
    r'ddp?\+?[\s._-]*(?:5\.1|7\.1|2\.0)|eac3|ac3|aac(?:[\s._-]*2\.0)?|dts(?:-?hd)?(?:\s*ma)?|truehd|atmos|flac|opus|mp3|'
    r'web-?dl|webrip|bdrip|remux|blu-?ray|dvdrip|hdtv|hdrip|'
    r'chs|cht|gb|big5|sub|dub|multi|raw|uncut|unrated|'
    r'国语|粤语|台配|中字|简繁|简体|繁体|双语|内嵌|内封|外挂|特效字幕|无水印|未删减|加长版|导演剪辑版|修复版|高画质|原画|蓝光|'
    r'夸克|阿里云?盘?|百度云?盘?|迅雷|115|uc|天翼|移动云?盘?|玩偶|资源合集'
    r')(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp _seasonEpCombinedRegex = RegExp(
    r'(?:S|Season)[\s._-]*0*(\d{1,2})[\s._·-]*(?:EP?|第)[\s._-]*0*(\d{1,4})(?:v\d+)?\b',
    caseSensitive: false,
  );
  static final RegExp _chnSeasonEpCombinedRegex = RegExp(
    r'第\s*([零一二两三四五六七八九十百\d]{1,4})\s*[季部][\s.\-_·]*第\s*([零一二两三四五六七八九十百\d]{1,4})\s*[集话期回章]',
  );
  static final RegExp _seasonNumRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（/])(?:S|Season)[\s._-]*0*(\d{1,2})(?=$|[\s.\-_·\]\)】）/E])',
    caseSensitive: false,
  );
  static final RegExp _seasonChnRegex = RegExp(r'第\s*([零一二两三四五六七八九十百\d]{1,4})\s*[季部]');
  static final RegExp _epChnNumRegex = RegExp(r'第\s*0*(\d{1,4})\s*[集话期回章段节]');
  static final RegExp _epChnWordRegex = RegExp(r'第\s*([零一二两三四五六七八九十百千]{1,6})\s*[集话期回章段节]');
  static final RegExp _epPrefixRegex = RegExp(r'(?:^|[\s.\-_\[(\【（])(?:EP|E|P)[\s._-]*0*(\d{1,4})(?:v\d+)?(?=$|[\s.\-_\]\)】）])', caseSensitive: false);
  static final RegExp _bracketNumRegex = RegExp(r'[\[\【（(]\s*0*(\d{1,4})(?:v\d+)?\s*[\]\】）)]');
  static final RegExp _sepNumRegex = RegExp(r'(?:^|[\s.\-_])\s*0*(\d{1,4})(?:v\d+)?\s*(?=$|[\s.\-_])');
  static final RegExp _hyphenSeRegex = RegExp(r'^(?:第)?\s*(\d{1,2})\s*[-–]\s*(\d{1,4})\s*(?:集|话)?$');
  static final RegExp _trailingGroupRegex = RegExp(r'[\s._]*[-@][A-Za-z0-9_]{2,16}$');

  static int? _parseCnOrInt(String token) {
    final clean = token.trim();
    return int.tryParse(clean) ?? LineAggregatorHelpers.parseChineseNumber(clean);
  }

  static int? _extractSeasonOnly(String text) {
    final sNum = _seasonNumRegex.firstMatch(text);
    if (sNum != null) {
      final s = int.tryParse(sNum.group(1)!);
      if (s != null && s > 0 && s <= 50) return s;
    }
    final sChn = _seasonChnRegex.firstMatch(text);
    if (sChn != null) {
      final s = _parseCnOrInt(sChn.group(1)!);
      if (s != null && s > 0 && s <= 50) return s;
    }
    return null;
  }

  static String _stripTechAndBrackets(String input) {
    var out = input.replaceAll(_crcHashRegex, ' ');
    for (var i = 0; i < 3; i++) {
      final next = out.replaceAll(_techNoiseRegex, ' ');
      if (next == out) break;
      out = next;
    }
    out = out.replaceAll(RegExp(r'[\[\(\【（][\s.\-_/|]*[\]\)\】）]'), ' ');
    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static ({String title, int? year}) _extractAndRemoveYear(String text) {
    final m = _yearTokenRegex.firstMatch(text);
    if (m == null) return (title: text, year: null);
    final yr = int.tryParse(m.group(1)!);
    // 若仅有年份无其他剧名主体，保留数字避免误伤纯年份片名（如 2012）
    final without = ('${text.substring(0, m.start)} ${text.substring(m.end)}').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (without.replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fa5]'), '').isEmpty) {
      return (title: text, year: null);
    }
    return (title: without, year: yr);
  }

  static String _normalizeSeriesTitle(String raw) {
    var s = raw.replaceAll(_trailingGroupRegex, '');
    s = s.replaceAll(RegExp(r'[\[\(\【（][^\]\)\】）]*[\]\)\】）]'), ' ');
    // 把英文/网盘常见点号与下划线分隔转为可读空格，保留中文句中点（如 ·）
    s = s.replaceAll(RegExp(r'[._]+'), ' ').replaceAll(RegExp(r'[-—|\s]+$'), '').replaceAll(RegExp(r'^[-—|\s]+'), '').trim();
    s = s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
    return s;
  }

  /// 解析单条剧集名称或含路径的文件名，提取结构化剧名、季号、集号与特辑标记
  static CleanedEpisodeMeta parse(String rawInput, {String? parentPath}) {
    final raw = SeriesAnalyzer.stripHtmlAndDecorations(rawInput);
    if (raw.isEmpty) {
      return CleanedEpisodeMeta(rawTitle: rawInput, seriesTitle: '');
    }

    // 1. 解析路径层级（如果 rawInput 带斜杠则同时拆分目录层与文件名）
    final normalizedPath = raw.replaceAll('\\', '/');
    final segments = normalizedPath.contains('/')
        ? normalizedPath.split('/').where((e) => e.trim().isNotEmpty).toList()
        : <String>[normalizedPath];
    final fileNameRaw = segments.isNotEmpty ? segments.last : normalizedPath;
    final folderSegments = <String>[
      if (parentPath != null && parentPath.trim().isNotEmpty)
        ...parentPath.replaceAll('\\', '/').split('/').where((e) => e.trim().isNotEmpty),
      if (segments.length > 1) ...segments.sublist(0, segments.length - 1),
    ];

    int? folderSeason;
    String? folderSeriesHint;
    for (final seg in folderSegments.reversed) {
      final cleanSeg = _stripTechAndBrackets(seg);
      folderSeason ??= _extractSeasonOnly(cleanSeg);
      final strippedSeason = cleanSeg.replaceAll(_seasonNumRegex, ' ').replaceAll(_seasonChnRegex, ' ');
      final candSeries = _normalizeSeriesTitle(_extractAndRemoveYear(strippedSeason).title);
      if (folderSeriesHint == null && candSeries.isNotEmpty && !SeriesAnalyzer.isInvalidSeriesName(candSeries)) {
        folderSeriesHint = candSeries;
      }
    }

    // 2. 剥离视频后缀、CRC、已知编码/网盘噪点
    final noExt = fileNameRaw.replaceFirst(_videoExtRegex, '').trim();
    final specialTag = LineAggregatorHelpers.extractSpecialTag(noExt);
    final noTech = _stripTechAndBrackets(noExt);
    final yrRes = _extractAndRemoveYear(noTech);
    var work = yrRes.title;

    int? season;
    int? episode;
    var explicitSe = false;

    void cutSpan(RegExpMatch m) {
      work = ('${work.substring(0, m.start)} ${work.substring(m.end)}').replaceAll(RegExp(r'\s+'), ' ').trim();
    }

    // 3. 优先级提取 季 + 集
    final seComb = _seasonEpCombinedRegex.firstMatch(work);
    final chnComb = seComb == null ? _chnSeasonEpCombinedRegex.firstMatch(work) : null;
    if (seComb != null) {
      season = int.tryParse(seComb.group(1)!);
      episode = int.tryParse(seComb.group(2)!);
      explicitSe = season != null && episode != null;
      cutSpan(seComb);
    } else if (chnComb != null) {
      season = _parseCnOrInt(chnComb.group(1)!);
      episode = _parseCnOrInt(chnComb.group(2)!);
      explicitSe = season != null && episode != null;
      cutSpan(chnComb);
    } else {
      final sNum = _seasonNumRegex.firstMatch(work);
      if (sNum != null) {
        final s = int.tryParse(sNum.group(1)!);
        if (s != null && s > 0 && s <= 50) {
          season = s;
          cutSpan(sNum);
        }
      } else {
        final sChn = _seasonChnRegex.firstMatch(work);
        if (sChn != null) {
          final s = _parseCnOrInt(sChn.group(1)!);
          if (s != null && s > 0 && s <= 50) {
            season = s;
            cutSpan(sChn);
          }
        }
      }

      final hyMatch = season == null ? _hyphenSeRegex.firstMatch(work) : null;
      if (hyMatch != null) {
        final s = int.tryParse(hyMatch.group(1)!);
        final e = int.tryParse(hyMatch.group(2)!);
        if (s != null && e != null && s > 0 && s <= 20 && e > 0) {
          season = s;
          episode = e;
          cutSpan(hyMatch);
        }
      }

      if (episode == null) {
        final epMatcher = _epChnNumRegex.firstMatch(work) ?? _epPrefixRegex.firstMatch(work);
        if (epMatcher != null) {
          episode = int.tryParse(epMatcher.group(1)!);
          cutSpan(epMatcher);
        } else {
          final chnWord = _epChnWordRegex.firstMatch(work);
          if (chnWord != null) {
            episode = LineAggregatorHelpers.parseChineseNumber(chnWord.group(1)!);
            cutSpan(chnWord);
          }
        }
      }

      // 若仍无集号，在去除 8 位日期与技术噪音后匹配括号集号或孤立数字
      if (episode == null && !_date8Regex.hasMatch(work)) {
        final brk = _bracketNumRegex.firstMatch(work);
        if (brk != null) {
          final n = int.tryParse(brk.group(1)!);
          if (n != null && n > 0 && n < 2000) {
            episode = n;
            cutSpan(brk);
          }
        } else {
          final sepMatches = _sepNumRegex.allMatches(work).toList();
          if (sepMatches.isNotEmpty) {
            final lastNum = sepMatches.last;
            final n = int.tryParse(lastNum.group(1)!);
            if (n != null && n > 0 && n < 1900) {
              episode = n;
              cutSpan(lastNum);
            }
          }
        }
      }
      if (season != null && episode != null && hyMatch == null) {
        explicitSe = true;
      }
    }

    season ??= folderSeason;
    var series = _normalizeSeriesTitle(work);
    if (series.isEmpty || SeriesAnalyzer.isInvalidSeriesName(series)) {
      series = folderSeriesHint ?? series;
    }

    return CleanedEpisodeMeta(
      rawTitle: rawInput,
      seriesTitle: series,
      season: season,
      episode: episode,
      year: yrRes.year,
      specialTag: specialTag,
      isExplicitSeasonEpisode: explicitSe,
    );
  }

  /// 仅提纯干净的剧集作品名
  static String cleanSeriesTitle(String raw, {String? parentPath}) =>
      parse(raw, parentPath: parentPath).seriesTitle;

  /// 同组批量校准：当同目录下仅部分文件含剧名/季号时，基于同组众数向缺省文件补全
  static List<CleanedEpisodeMeta> cleanBatch(List<String> rawInputs, {String? parentPath}) {
    final parsed = rawInputs.map((e) => parse(e, parentPath: parentPath)).toList();
    if (parsed.length <= 1) return parsed;

    final seasonCounts = <int, int>{};
    final seriesCounts = <String, int>{};
    for (final m in parsed) {
      if (m.season != null) seasonCounts[m.season!] = (seasonCounts[m.season!] ?? 0) + 1;
      if (m.seriesTitle.isNotEmpty && !SeriesAnalyzer.isInvalidSeriesName(m.seriesTitle)) {
        seriesCounts[m.seriesTitle] = (seriesCounts[m.seriesTitle] ?? 0) + 1;
      }
    }
    int? consensusSeason;
    if (seasonCounts.length == 1) {
      consensusSeason = seasonCounts.keys.first;
    }
    String? consensusSeries;
    if (seriesCounts.isNotEmpty) {
      consensusSeries = (seriesCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
    }

    return parsed.map((m) {
      final resolvedSeason = m.season ?? consensusSeason;
      final resolvedSeries = (m.seriesTitle.isEmpty || SeriesAnalyzer.isInvalidSeriesName(m.seriesTitle))
          ? (consensusSeries ?? m.seriesTitle)
          : m.seriesTitle;
      return CleanedEpisodeMeta(
        rawTitle: m.rawTitle,
        seriesTitle: resolvedSeries,
        season: resolvedSeason,
        episode: m.episode,
        year: m.year,
        specialTag: m.specialTag,
        isExplicitSeasonEpisode: m.isExplicitSeasonEpisode,
      );
    }).toList();
  }
}
