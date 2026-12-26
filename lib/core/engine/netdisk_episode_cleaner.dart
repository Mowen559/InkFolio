import '../player/line_aggregator_helpers.dart';
import 'netdisk_batch_aligner.dart';
import 'netdisk_episode_models.dart';
import 'series_analyzer.dart';

export 'netdisk_episode_models.dart';

/// 剧集与网盘不规则命名分层清洗解析器（零外部依赖，支持跨端纯 Dart 运行）
class NetdiskEpisodeCleaner {
  NetdiskEpisodeCleaner._();

  static final RegExp _crcHashRegex = RegExp(r'[\[\(（][0-9A-Fa-f]{8}[\]\)）]');
  static final RegExp _yearTokenRegex = RegExp(r'(?:^|[\s.\-_(\[（【])((?:19[5-9]\d|20[0-3]\d))(?=$|[\s.\-_)\]）】])');
  static final RegExp _date8Regex = RegExp(r'\b20\d{6}\b');

  /// 技术参数、码率、编码、音轨、HDR、封装、字幕与网盘渠道噪音词典（解析集号前优先剥离）
  static final RegExp _techNoiseRegex = RegExp(
    r'(?:^|(?<=[\s.\-_\[(\【（/]))(?:'
    r'(?:x|h)\.?(?:264|265)|hevc|avc|av1|vp9|mpeg[24]?|xvid|divx|'
    r'(?:hi)?(?:8|10|12)\s*bits?|'
    r'(?:(?:4|8)k|2160[pi]?|1440[pi]?|1080[pi]?|720[pi]?|480[pi]?|360[pi]?)(?:高码率?|高帧率?|臻彩|原画|蓝光|原盘|杜比视界?)?|uhd|fhd|hd|bd|sd|hq|'
    r'\d{2,3}\s*fps|\d{2,3}帧|高码率?|高帧率?|杜比视界|杜比音效|dolby[\s._-]*(?:vision|atmos)|dovi|dv|hdr10\+?|hdr|sdr|vivid|臻彩|'
    r'ddp?\+?[\s._-]*(?:5\.1|7\.1|2\.0)|eac3|ac3|aac(?:[\s._-]*2\.0)?|\dch|dts(?:-?hd)?(?:\s*ma)?|truehd|atmos|flac|opus|mp3|'
    r'web-?dl|webrip|web|bdrip|remux|blu-?ray|dvdrip|hdtv|hdrip|remastered|imax|nf|dsnp|amzn|atvp|bglobal|'
    r'chs|cht|gb|big5|sub|dub|multi|raw|uncut|unrated|v[2-9]|'
    r'国语|粤语|台配|日配|国日双语|国粤双语|中英双语|中字|简繁日?|简体|繁体|双语|官中|内嵌|内封|外挂|特效字幕|无水印|无台标|未删减|加长版|导演剪辑版|修复版?|修正版?|重制版?|高画质|原画|蓝光|原盘|'
    r'夸克|阿里云?盘?|百度云?盘?|迅雷|115|uc|天翼|移动云?盘?|玩偶|资源合集|全集|完结'
    r')(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp _seasonEpRangeRegex = RegExp(
    r'(?:S|Season)[\s._-]*0*(\d{1,2})[\s._·-]*(?:EP?|第)[\s._-]*0*(\d{1,4})(?:v\d+)?\s*[-–~]\s*(?:EP?)?0*(\d{1,4})(?:v\d+)?\b',
    caseSensitive: false,
  );
  static final RegExp _seasonEpCombinedRegex = RegExp(
    r'(?:S|Season)[\s._-]*0*(\d{1,2})[\s._·-]*(?:EP?|第)[\s._-]*0*(\d{1,4})(?:v\d+)?\b',
    caseSensitive: false,
  );
  static final RegExp _chnSeasonEpCombinedRegex = RegExp(
    r'第\s*([零一二两三四五六七八九十百\d]{1,4})\s*[季部][\s.\-_·]*第\s*([零一二两三四五六七八九十百\d]{1,4})\s*[集话期回章]',
  );
  static final RegExp _epRangePrefixRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（])(?:EP|E)[\s._-]*0*(\d{1,4})\s*[-–~]\s*(?:EP|E)?0*(\d{1,4})(?:v\d+)?(?=$|[\s.\-_\]\)】）])',
    caseSensitive: false,
  );
  static final RegExp _seasonNumRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（/])(?:S|Season)[\s._-]*0*(\d{1,2})(?=$|[\s.\-_·\]\)】）/E])',
    caseSensitive: false,
  );
  static final RegExp _seasonChnRegex = RegExp(r'第\s*([零一二两三四五六七八九十百\d]{1,4})\s*[季部]');
  static final RegExp _epChnNumRegex = RegExp(r'第\s*0*(\d{1,4})\s*[集话期回章段节]');
  static final RegExp _epChnWordRegex = RegExp(r'第\s*([零一二两三四五六七八九十百千]{1,6})\s*[集话期回章段节]');
  static final RegExp _epPrefixRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（])(?:EP|E|P)[\s._-]*0*(\d{1,4})(?:v\d+)?(?=$|[\s.\-_\]\)】）])',
    caseSensitive: false,
  );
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

  static final RegExp _shortTitleSafeWordRegex =
      RegExp(r'^(?:web|hd|bd|sd|hq|dv|nf)$', caseSensitive: false);

  static String _stripTechAndBrackets(String input) {
    var out = NetdiskNoiseDict.stripExtraNoise(
      input
          .replaceAll(_crcHashRegex, ' ')
          .replaceAll(NetdiskNoiseDict.softPromoRemarkRegex, ' '),
    );
    final firstLeadMatch = RegExp(r'^([A-Za-z]{2,4})(?=[\s.\-_]|$)').firstMatch(out.trim());
    final leadWord = firstLeadMatch?.group(1);
    for (var i = 0; i < 3; i++) {
      final next = out.replaceAll(_techNoiseRegex, ' ');
      if (next == out) break;
      out = next;
    }
    out = out.replaceAll(RegExp(r'[\[\(\【（][\s.\-_/|]*[\]\)\】）]'), ' ');
    out = out.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 保护短词剧名（如 Web.2025.01.mp4）：若剥离技术词后不再包含任何字母或汉字，则保留首部短词
    if (leadWord != null &&
        _shortTitleSafeWordRegex.hasMatch(leadWord) &&
        !RegExp(r'[A-Za-z\u4e00-\u9fa5]').hasMatch(out)) {
      out = '$leadWord $out'.trim();
    }
    return out;
  }

  static ({String title, int? year}) _extractAndRemoveYear(String text) {
    final m = _yearTokenRegex.firstMatch(text);
    if (m == null) return (title: text, year: null);
    final yr = int.tryParse(m.group(1)!);
    final without = ('${text.substring(0, m.start)} ${text.substring(m.end)}')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (without.replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fa5]'), '').isEmpty) {
      return (title: text, year: null);
    }
    return (title: without, year: yr);
  }

  static String _normalizeSeriesTitle(String raw) {
    var s = raw.replaceAll(_trailingGroupRegex, '');
    s = s.replaceAll(RegExp(r'[\[\(\【（][^\]\)\】）]*[\]\)\】）]'), ' ');
    s = s
        .replaceAll(RegExp(r'[._]+'), ' ')
        .replaceAll(RegExp(r'[-—|\s]+$'), '')
        .replaceAll(RegExp(r'^[-—|\s]+'), '')
        .trim();
    return s.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }

  static EpisodeMediaKind _classifyKind({
    required String rawFileName,
    required String noExt,
    required bool hasExplicitMainEpisode,
    required String? specialTag,
    required EpisodeMediaKind? folderKindHint,
  }) {
    final trimmed = rawFileName.trim();
    if (NetdiskNoiseDict.controlActionRegex.hasMatch(trimmed)) {
      return EpisodeMediaKind.control;
    }
    if (NetdiskNoiseDict.nonVideoExtRegex.hasMatch(trimmed)) {
      return EpisodeMediaKind.nonVideo;
    }
    if (NetdiskNoiseDict.promoKeywordRegex.hasMatch(noExt)) {
      return EpisodeMediaKind.promo;
    }
    if (NetdiskNoiseDict.sampleRegex.hasMatch(noExt)) {
      return EpisodeMediaKind.sample;
    }
    if (!hasExplicitMainEpisode) {
      if (NetdiskNoiseDict.trailerRegex.hasMatch(noExt)) return EpisodeMediaKind.trailer;
      if (NetdiskNoiseDict.extraRegex.hasMatch(noExt)) return EpisodeMediaKind.extra;
    }
    if (folderKindHint != null && folderKindHint != EpisodeMediaKind.episode) {
      return folderKindHint;
    }
    if (specialTag != null && !hasExplicitMainEpisode) {
      if (specialTag.contains('预告') || specialTag.contains('先导')) {
        return EpisodeMediaKind.trailer;
      }
      if (specialTag.contains('花絮') || specialTag.contains('彩蛋') || specialTag.contains('特辑')) {
        return EpisodeMediaKind.extra;
      }
      return EpisodeMediaKind.special;
    }
    if (specialTag != null &&
        RegExp(r'^(?:SP\d*|OVA\d*|OAD\d*|番外)$', caseSensitive: false).hasMatch(specialTag)) {
      return EpisodeMediaKind.special;
    }
    return EpisodeMediaKind.episode;
  }

  static bool _hasExplicitMainEpMarker(String text) =>
      _seasonEpRangeRegex.hasMatch(text) ||
      _seasonEpCombinedRegex.hasMatch(text) ||
      _chnSeasonEpCombinedRegex.hasMatch(text) ||
      _epChnNumRegex.hasMatch(text) ||
      _epPrefixRegex.hasMatch(text) ||
      _bracketNumRegex.hasMatch(text);

  /// 解析单条剧集名称或含路径的文件名，提取结构化剧名、季集号、变体标签与语义分类
  static CleanedEpisodeMeta parse(String rawInput, {String? parentPath}) {
    final raw = SeriesAnalyzer.stripHtmlAndDecorations(rawInput);
    if (raw.isEmpty) {
      return CleanedEpisodeMeta(rawTitle: rawInput, seriesTitle: '');
    }

    // 1. 解析路径层级并分类目录语义（避免把 4K/国语/Extras 当剧名）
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
    EpisodeMediaKind? folderKindHint;
    for (final seg in folderSegments.reversed) {
      final role = NetdiskNoiseDict.classifyDirectorySegment(seg);
      if (role == DirectorySegmentRole.sample) folderKindHint ??= EpisodeMediaKind.sample;
      if (role == DirectorySegmentRole.trailer) folderKindHint ??= EpisodeMediaKind.trailer;
      if (role == DirectorySegmentRole.extra) folderKindHint ??= EpisodeMediaKind.extra;
      if (role == DirectorySegmentRole.promo) folderKindHint ??= EpisodeMediaKind.promo;
      final cleanSeg = _stripTechAndBrackets(seg);
      folderSeason ??= _extractSeasonOnly(cleanSeg);
      if (role == DirectorySegmentRole.series && folderSeriesHint == null) {
        final strippedSeason = cleanSeg
            .replaceAll(_seasonNumRegex, ' ')
            .replaceAll(_seasonChnRegex, ' ');
        final cand = _normalizeSeriesTitle(_extractAndRemoveYear(strippedSeason).title);
        if (cand.isNotEmpty && !SeriesAnalyzer.isInvalidSeriesName(cand)) {
          folderSeriesHint = cand;
        }
      }
    }

    // 2. 在去噪前保留结构化变体信息（分辨率 / HDR / 语言 / 字幕 / 版本 / 压制组）
    final noExt = fileNameRaw.replaceFirst(NetdiskNoiseDict.videoExtRegex, '').trim();
    final resolution = NetdiskNoiseDict.normalizeResolution(
      NetdiskNoiseDict.resolutionRegex.firstMatch(noExt)?.group(1),
    );
    final hdr = NetdiskNoiseDict.hdrRegex.firstMatch(noExt)?.group(1);
    final audioLang = NetdiskNoiseDict.audioLangRegex.firstMatch(noExt)?.group(1);
    final subtitle = NetdiskNoiseDict.subtitleRegex.firstMatch(noExt)?.group(1);
    final version = NetdiskNoiseDict.versionTagRegex.firstMatch(noExt)?.group(1);
    final releaseGroup = _trailingGroupRegex.firstMatch(noExt)?.group(0)?.replaceFirst(RegExp(r'^[\s._\-@]+'), '');

    final specialTag = LineAggregatorHelpers.extractSpecialTag(noExt);
    final noTech = _stripTechAndBrackets(noExt);
    final yrRes = _extractAndRemoveYear(noTech);
    var work = yrRes.title;

    final hasExplicitMarker = _hasExplicitMainEpMarker(work);
    final kind = _classifyKind(
      rawFileName: fileNameRaw,
      noExt: noExt,
      hasExplicitMainEpisode: hasExplicitMarker,
      specialTag: specialTag,
      folderKindHint: folderKindHint,
    );

    int? season;
    int? episode;
    int? episodeEnd;
    var explicitSe = false;
    var confidence = 0.0;

    void cutSpan(RegExpMatch m) {
      work = ('${work.substring(0, m.start)} ${work.substring(m.end)}')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
    }

    // 3. 优先级提取 季 + 集 / 合并集 (E01-E02)
    final seRange = _seasonEpRangeRegex.firstMatch(work);
    final seComb = seRange == null ? _seasonEpCombinedRegex.firstMatch(work) : null;
    final chnComb = (seRange == null && seComb == null) ? _chnSeasonEpCombinedRegex.firstMatch(work) : null;
    if (seRange != null) {
      season = int.tryParse(seRange.group(1)!);
      episode = int.tryParse(seRange.group(2)!);
      episodeEnd = int.tryParse(seRange.group(3)!);
      explicitSe = season != null && episode != null;
      confidence = 0.98;
      cutSpan(seRange);
      work = work.replaceAll(_seasonChnRegex, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    } else if (seComb != null) {
      season = int.tryParse(seComb.group(1)!);
      episode = int.tryParse(seComb.group(2)!);
      explicitSe = season != null && episode != null;
      confidence = 0.96;
      cutSpan(seComb);
      work = work.replaceAll(_seasonChnRegex, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    } else if (chnComb != null) {
      season = _parseCnOrInt(chnComb.group(1)!);
      episode = _parseCnOrInt(chnComb.group(2)!);
      explicitSe = season != null && episode != null;
      confidence = 0.95;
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
          confidence = 0.85;
          cutSpan(hyMatch);
        }
      }

      if (episode == null) {
        final epRange = _epRangePrefixRegex.firstMatch(work);
        final epMatcher = epRange == null
            ? (_epChnNumRegex.firstMatch(work) ?? _epPrefixRegex.firstMatch(work))
            : null;
        if (epRange != null) {
          episode = int.tryParse(epRange.group(1)!);
          episodeEnd = int.tryParse(epRange.group(2)!);
          confidence = 0.92;
          cutSpan(epRange);
        } else if (epMatcher != null) {
          episode = int.tryParse(epMatcher.group(1)!);
          confidence = 0.90;
          cutSpan(epMatcher);
        } else {
          final chnWord = _epChnWordRegex.firstMatch(work);
          if (chnWord != null) {
            episode = LineAggregatorHelpers.parseChineseNumber(chnWord.group(1)!);
            confidence = 0.88;
            cutSpan(chnWord);
          }
        }
      }

      // 4. 多候选打分（替代盲取最后一个孤立数字，避免被帧率/声道等残余噪音数字劫持）
      if (episode == null && !_date8Regex.hasMatch(work)) {
        final brk = _bracketNumRegex.firstMatch(work);
        if (brk != null) {
          final n = int.tryParse(brk.group(1)!);
          if (n != null && n > 0 && n < 2000) {
            episode = n;
            confidence = 0.72;
            cutSpan(brk);
          }
        } else {
          final picked = _pickBestNumericCandidate(work);
          if (picked != null) {
            episode = picked.value;
            confidence = picked.score;
            cutSpan(picked.match);
          }
        }
      }
      if (season != null && episode != null && hyMatch == null) {
        explicitSe = true;
        if (confidence < 0.90) confidence = 0.90;
      }
    }

    season ??= folderSeason;
    // 日期型综艺（如 奔跑吧第12季 20240426.mp4）：若去除 8 位日期后仍有剧名主体，剥离日期以便聚合
    if (_date8Regex.hasMatch(work)) {
      final withoutDate = work.replaceAll(_date8Regex, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
      if (withoutDate.replaceAll(RegExp(r'[^a-zA-Z0-9\u4e00-\u9fa5]'), '').isNotEmpty) {
        work = withoutDate;
      }
    }
    var series = _normalizeSeriesTitle(work);
    if (series.isEmpty || SeriesAnalyzer.isInvalidSeriesName(series)) {
      series = folderSeriesHint ?? series;
    }
    if (episode != null && series.isEmpty && confidence > 0.6) {
      confidence = 0.6;
    }

    return CleanedEpisodeMeta(
      rawTitle: rawInput,
      seriesTitle: series,
      season: season,
      episode: episode,
      episodeEnd: episodeEnd,
      year: yrRes.year,
      specialTag: specialTag,
      isExplicitSeasonEpisode: explicitSe,
      kind: kind,
      resolution: resolution,
      hdr: hdr,
      audioLang: audioLang,
      subtitle: subtitle,
      releaseGroup: releaseGroup,
      version: version,
      confidence: kind.isMainPlaybackCandidate ? confidence : 0.95,
    );
  }

  /// 对孤立数字候选进行打分：偏好带前导零、合理集号范围及靠近末尾但非典型技术数字（60/120/264/265/1080/2160）
  static ({RegExpMatch match, int value, double score})? _pickBestNumericCandidate(String work) {
    final matches = _sepNumRegex.allMatches(work).toList();
    if (matches.isEmpty) return null;
    const suspectTechNums = {24, 25, 30, 50, 60, 120, 264, 265, 360, 480, 720, 1080, 1440, 2160};
    ({RegExpMatch match, int value, double score})? best;
    for (var i = 0; i < matches.length; i++) {
      final m = matches[i];
      final rawToken = m.group(0)!.trim().replaceAll(RegExp(r'^[\s.\-_]+|[\s.\-_]+$'), '');
      final n = int.tryParse(m.group(1)!);
      if (n == null || n <= 0 || n >= 1900) continue;
      var score = 0.45;
      if (rawToken.startsWith('0') && rawToken.length >= 2) score += 0.22;
      if (n <= 200) score += 0.12;
      if (matches.length == 1) score += 0.08;
      if (suspectTechNums.contains(n) && !rawToken.startsWith('0')) score -= 0.28;
      if (i == matches.length - 1 && !suspectTechNums.contains(n)) score += 0.05;
      if (best == null || score > best.score) {
        best = (match: m, value: n, score: score.clamp(0.1, 0.76));
      }
    }
    return best;
  }

  /// 仅提纯干净的剧集作品名
  static String cleanSeriesTitle(String raw, {String? parentPath}) =>
      parse(raw, parentPath: parentPath).seriesTitle;

  /// 同组批量校准：逐条解析后执行 LCP/LCS 跨文件差分、递增数字列纠偏与剧名/季号众数补全
  static List<CleanedEpisodeMeta> cleanBatch(List<String> rawInputs, {String? parentPath}) {
    final parsed = rawInputs.map((e) => parse(e, parentPath: parentPath)).toList();
    return NetdiskBatchAligner.alignBatch(parsed);
  }

  /// 同组清洗并按同集多版本折叠排序（自动排除非正片与广告/非视频文件）
  static List<EpisodeVersionGroup> groupBatchByEpisode(
    List<String> rawInputs, {
    String? parentPath,
  }) =>
      NetdiskBatchAligner.groupVersions(cleanBatch(rawInputs, parentPath: parentPath));
}
