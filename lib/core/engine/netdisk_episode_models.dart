/// 剧集与网盘文件语义分类
enum EpisodeMediaKind {
  episode,
  special,
  extra,
  trailer,
  sample,
  promo,
  nonVideo,
  control;

  /// 是否允许默认进入正片自动连播队列
  bool get isMainPlaybackCandidate =>
      this == EpisodeMediaKind.episode || this == EpisodeMediaKind.special;
}

/// 路径目录层级语义角色
enum DirectorySegmentRole { series, season, version, extra, trailer, sample, promo, trash }

/// 基于 MoviePilot / guessit / Anitopy 分层去噪与跨文件差分理念的剧集清洗结果
class CleanedEpisodeMeta {
  final String rawTitle;
  final String seriesTitle;
  final int? season;
  final int? episode;
  final int? episodeEnd;
  final int? year;
  final String? specialTag;
  final bool isExplicitSeasonEpisode;
  final EpisodeMediaKind kind;
  final String? resolution;
  final String? hdr;
  final String? audioLang;
  final String? subtitle;
  final String? releaseGroup;
  final String? version;
  final double confidence;
  final String? officialEpisodeTitle;

  const CleanedEpisodeMeta({
    required this.rawTitle,
    required this.seriesTitle,
    this.season,
    this.episode,
    this.episodeEnd,
    this.year,
    this.specialTag,
    this.isExplicitSeasonEpisode = false,
    this.kind = EpisodeMediaKind.episode,
    this.resolution,
    this.hdr,
    this.audioLang,
    this.subtitle,
    this.releaseGroup,
    this.version,
    this.confidence = 0.0,
    this.officialEpisodeTitle,
  });

  bool get isMergedEpisode =>
      episode != null && episodeEnd != null && episodeEnd! > episode!;

  String get episodeKey {
    final suffix = specialTag != null ? '_$specialTag' : '';
    final rangePart = isMergedEpisode ? '-$episodeEnd' : '';
    if (season != null && episode != null) return 'S$season-E$episode$rangePart$suffix';
    if (episode != null) return '$episode$rangePart$suffix';
    if (specialTag != null && season != null) return 'S$season$suffix';
    return specialTag ?? '';
  }

  String get formattedEpisodeLabel {
    String base;
    if (season != null && episode != null) {
      final start = episode.toString().padLeft(2, '0');
      base = isMergedEpisode
          ? 'S$season·第$start-${episodeEnd.toString().padLeft(2, '0')}集'
          : 'S$season·第$start集';
    } else if (episode != null) {
      final start = episode.toString().padLeft(2, '0');
      base = isMergedEpisode
          ? '第$start-${episodeEnd.toString().padLeft(2, '0')}集'
          : '第$start集';
    } else if (specialTag != null) {
      base = specialTag!;
    } else {
      base = seriesTitle;
    }
    if (officialEpisodeTitle != null && officialEpisodeTitle!.trim().isNotEmpty) {
      return '$base · ${officialEpisodeTitle!.trim()}';
    }
    return base;
  }

  /// 同集多版本展示短标签（如 `2160P · HDR10 · 国语`）
  String get variantBadge {
    final parts = <String>[
      if (resolution != null) resolution!,
      if (hdr != null) hdr!,
      if (audioLang != null) audioLang!,
      if (version != null) version!,
    ];
    return parts.join(' · ');
  }

  /// 版本优选质量分（供同集多版本折叠排序）
  int get qualityScore {
    var score = 0;
    score += switch (resolution) {
      '8K' => 120,
      '2160P' => 100,
      '1440P' => 75,
      '1080P' => 60,
      '720P' => 35,
      '480P' => 15,
      _ => 20,
    };
    if (hdr != null) score += hdr!.toUpperCase().contains('DOVI') || hdr!.contains('杜比') ? 18 : 12;
    if (audioLang != null && audioLang!.contains('国语')) score += 6;
    if (subtitle != null && subtitle!.contains('中')) score += 4;
    if (version != null) {
      final vn = int.tryParse(version!.replaceAll(RegExp(r'\D'), '')) ?? 1;
      score += vn * 3;
    }
    return score;
  }

  CleanedEpisodeMeta copyWith({
    String? rawTitle,
    String? seriesTitle,
    int? season,
    int? episode,
    int? episodeEnd,
    int? year,
    String? specialTag,
    bool? isExplicitSeasonEpisode,
    EpisodeMediaKind? kind,
    String? resolution,
    String? hdr,
    String? audioLang,
    String? subtitle,
    String? releaseGroup,
    String? version,
    double? confidence,
    String? officialEpisodeTitle,
  }) =>
      CleanedEpisodeMeta(
        rawTitle: rawTitle ?? this.rawTitle,
        seriesTitle: seriesTitle ?? this.seriesTitle,
        season: season ?? this.season,
        episode: episode ?? this.episode,
        episodeEnd: episodeEnd ?? this.episodeEnd,
        year: year ?? this.year,
        specialTag: specialTag ?? this.specialTag,
        isExplicitSeasonEpisode: isExplicitSeasonEpisode ?? this.isExplicitSeasonEpisode,
        kind: kind ?? this.kind,
        resolution: resolution ?? this.resolution,
        hdr: hdr ?? this.hdr,
        audioLang: audioLang ?? this.audioLang,
        subtitle: subtitle ?? this.subtitle,
        releaseGroup: releaseGroup ?? this.releaseGroup,
        version: version ?? this.version,
        confidence: confidence ?? this.confidence,
        officialEpisodeTitle: officialEpisodeTitle ?? this.officialEpisodeTitle,
      );
}

/// 同集多版本折叠结果
class EpisodeVersionGroup {
  final String episodeKey;
  final CleanedEpisodeMeta primary;
  final List<CleanedEpisodeMeta> variants;

  const EpisodeVersionGroup({
    required this.episodeKey,
    required this.primary,
    required this.variants,
  });

  int get versionCount => variants.length;
}

/// 网盘目录语义与噪音词典（支持运行时动态扩充推广词）
class NetdiskNoiseDict {
  NetdiskNoiseDict._();

  static final Set<String> _extraNoiseTerms = {};

  static void setExtraNoiseTerms(Iterable<String> terms) {
    _extraNoiseTerms
      ..clear()
      ..addAll(terms.map((e) => e.trim()).where((e) => e.isNotEmpty));
  }

  static final RegExp videoExtRegex = RegExp(
    r'\.(?:mkv|mp4|avi|flv|ts|m2ts|mov|wmv|rmvb|webm|m3u8|iso|strm)$',
    caseSensitive: false,
  );

  static final RegExp nonVideoExtRegex = RegExp(
    r'\.(?:srt|ass|ssa|sub|idx|vtt|sup|lrc|nfo|txt|pdf|doc|docx|xls|xlsx|ppt|md|jpg|jpeg|png|gif|webp|bmp|svg|ico|zip|rar|7z|tar|gz|bz2|xz|exe|apk|dmg|msi|url|html|htm|json|xml|torrent|magnet|db|ini|cfg)$',
    caseSensitive: false,
  );

  static final RegExp promoKeywordRegex = RegExp(
    r'(?:关注公众号|更多(?:免费|高清|4k|蓝光)?资源|防失联|防和谐|解压密码|扫码加群|进群领|qq群|微信号?|tg@|telegram|永久地址|发布页|备用地址|免责声明|版权说明|群二维码|网盘群|资源分享群|必看说明|广告勿点|资源合集说明)',
    caseSensitive: false,
  );

  /// 常见于正片标题/备注的软性修饰词（仅用于剧名去噪，不得单独触发广告拦截）
  static final RegExp softPromoRemarkRegex = RegExp(
    r'(?:每日更新|提取码\s*[A-Za-z0-9]{0,8}|片源说明[:：]?)',
    caseSensitive: false,
  );

  static final RegExp controlActionRegex = RegExp(
    r'^(?:返回上一级|上一级|上级目录|根目录|全部转存|批量转存|一键转存|转存合集|转存全部|保存全部|保存整文件夹|网盘转存|复制链接|复制口令|提取码|查看原文件|查看全部|加载更多|刷新目录|下载全部)$',
    caseSensitive: false,
  );

  static final RegExp sampleRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（/])(?:sample|样片|试看片?段|片段测试|preview[\s._-]*sample)(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp trailerRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（/])(?:trailer|teaser|pv\d*|cm\d*|先导预告|官方预告|预告片?|宣传片|定档预告|终极预告|片花)(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp extraRegex = RegExp(
    r'(?:^|[\s.\-_\[(\【（/])(?:ncop\d*|nced\d*|menu\d*|extras?|bonus|behind[\s._-]*the[\s._-]*scenes|making[\s._-]*of|interview|featurette|deleted[\s._-]*scenes?|bloopers?|花絮|幕后花絮?|采访|访谈|制作特辑|主创访谈|特辑|开机仪式|杀青特辑|片头曲|片尾曲|mv|ost|原声带)(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp resolutionRegex = RegExp(
    r'(?:^|(?<=[\s.\-_\[(\【（/]))(8k|4k|2160[pi]?|1440[pi]?|1080[pi]?|720[pi]?|480[pi]?|360[pi]?)(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp hdrRegex = RegExp(
    r'(?:^|(?<=[\s.\-_\[(\【（/]))(dolby[\s._-]*vision|杜比视界|dovi|dv|hdr10\+|hdr10|hdr|sdr|vivid|臻彩)(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp audioLangRegex = RegExp(
    r'(国语|粤语|台配|日语|韩语|英语|法语|国日双语|国粤双语|中英双语|双语|多音轨|原声)',
    caseSensitive: false,
  );

  static final RegExp subtitleRegex = RegExp(
    r'(简繁日|简繁英|简日双语|简繁|简体|繁体|中字|特效字幕|内封|内嵌|外挂|官中|chs|cht|gb|big5|sub)',
    caseSensitive: false,
  );

  static final RegExp versionTagRegex = RegExp(
    r'(?:^|(?<=[\s.\-_\[(\【（/]))(v[2-9]|修复版?|修正版?|重制版?|remastered|director.?s[\s._-]*cut|unrated|uncut|imax|加长版|导演剪辑版|未删减)(?=$|[\s.\-_\]\)】）/])',
    caseSensitive: false,
  );

  static final RegExp _versionFolderOnlyRegex = RegExp(
    r'^(?:(?:4k|8k|2160p|1440p|1080p|720p|480p|uhd|fhd|hd|bd|sd|sdr|hdr10\+?|hdr|dv|dovi|杜比视界?|杜比|高码率?|高码|高帧率?|\d{2,3}帧|\d{2,3}fps|蓝光|原盘|原画|remux|web-?dl|hevc|x265|h265|x264|h264|10bit|8bit|国语|粤语|日语|原声|中字|双语|简繁|内封|未删减|修复|修正|高画质|合集|全集|完结|正片|剧集|视频|影片|资源|分享|夸克|阿里|百度|迅雷|115|uc|天翼|网盘)版?[\s.\-_/（）()【】\[\]]*)+$',
    caseSensitive: false,
  );

  static final RegExp _seasonFolderRegex = RegExp(
    r'^(?:s|season)[\s._-]*0*\d{1,2}$|^第\s*[零一二两三四五六七八九十百\d]{1,4}\s*[季部]$',
    caseSensitive: false,
  );

  static String stripExtraNoise(String input) {
    var out = input;
    for (final term in _extraNoiseTerms) {
      out = out.replaceAll(term, ' ');
    }
    return out;
  }

  static DirectorySegmentRole classifyDirectorySegment(String segment) {
    final clean = segment.trim();
    if (clean.isEmpty) return DirectorySegmentRole.trash;
    if (promoKeywordRegex.hasMatch(clean) || controlActionRegex.hasMatch(clean)) {
      return DirectorySegmentRole.promo;
    }
    if (sampleRegex.hasMatch(clean)) return DirectorySegmentRole.sample;
    if (trailerRegex.hasMatch(clean)) return DirectorySegmentRole.trailer;
    if (extraRegex.hasMatch(clean)) return DirectorySegmentRole.extra;
    if (_seasonFolderRegex.hasMatch(clean)) return DirectorySegmentRole.season;
    if (_versionFolderOnlyRegex.hasMatch(clean)) return DirectorySegmentRole.version;
    return DirectorySegmentRole.series;
  }

  static String? normalizeResolution(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final up = raw.toUpperCase().replaceAll(RegExp(r'[PI]$'), 'P');
    if (up == '4K') return '2160P';
    if (up == '8K') return '8K';
    if (RegExp(r'^\d+$').hasMatch(up)) return '${up}P';
    return up;
  }
}
