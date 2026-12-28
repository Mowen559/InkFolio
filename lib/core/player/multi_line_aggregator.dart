import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../engine/netdisk_episode_cleaner.dart';
import '../engine/series_analyzer.dart';
import 'episode_token_index.dart';
import 'line_aggregator_helpers.dart';
import 'multi_line_models.dart';
import 'multi_line_tab_extractor.dart';

export 'multi_line_models.dart' show AggregatedLineSource, FusedEpisodeItem;

/// 通用多线路拓扑聚合与页面单线净化引擎 (MultiLineAggregator)
class MultiLineAggregator {
  static final RegExp _lineSemanticRegex = RegExp(r'(?:线|专线|线路|播放源|路线|通道|源\d+|画质|切片|自建|原画|1080P|4K|2160P|蓝光|官源|官方|秒播|直连|备用|HD|BD|超清|推荐|量子|非凡|红牛|暴风|卧龙|快看|金鹰|索尼|光速|极速|豪华|闪电|虎牙|酷点|无尽|魔都|腾讯|爱奇艺|优酷|芒果|B站|哔哩|AcFun|西瓜|樱花|风车|AGE|次元|阿里|夸克|百度|115|Line|Route|Source|默认源|分线|云播|专区|网盘)', caseSensitive: false);
  static final RegExp _controlButtonRegex = RegExp(r'^(?:上一页|下一页|点击加载|下拉刷新|加载更多|选集排序|选集正序|选集倒序|线路正序|线路倒序|正序|倒序|升序|降序|逆序|反序|排序|换源|切源|切换线路|线路切换|刷新|重置|清空)$', caseSensitive: false);
  static final RegExp _movieFeatureRegex = RegExp(r'^(?:正片|全集|电影|高清|超清|1080P|4K|原画|蓝光|HD|BD|播放|立即播放|国语|粤语|中字)$', caseSensitive: false);
  static final RegExp _explicitEpNumRegex = RegExp(r'^(?:第)?\s*\d+\s*(?:集|话|期|回|章|段|节|首)?$|^(?:EP|E|P)\s*\d+$|^\d+(?:[-_\s]+(?:4K|2160P|1080P|720P|HD|BD))$', caseSensitive: false);
  static final RegExp _leadingBulletRegex = RegExp(r'^[•·●○▸▶✓✔]');
  static final RegExp _epSemanticKeywordRegex = RegExp(r'\d+|正片|预告|全集|第.+[集话期]|[上下中]集|[上下]篇', caseSensitive: false);
  static final RegExp _epColTitleRegex = RegExp(r'^(?:第)?\s*\d+\s*(?:集|话|期|回|章|段|节|首)?$|^(?:上|中|下|前|后)集?$|^(?:EP|P|E|vol)?\s*\d+$|^(?:HD|BD|正片|预告|全集|抢先版|国语|粤语)$', caseSensitive: false);
  static final RegExp _playUrlPatternRegex = RegExp(r'(?:/play/|/play-|/vodplay/|/vod-play/|play\.html|\.m3u8|\.mp4)', caseSensitive: false);
  static final RegExp _nonLineSectionRegex = RegExp(r'^(?:剧情简介|影片简介|简介|免责声明|猜你喜欢|相关推荐|为您推荐|热门推荐|同类|相关作品|评论区?|讨论|留言)', caseSensitive: false);
  static final RegExp _arabicEpRegex = RegExp(r'(?:第)?\s*(\d+)\s*(?:集|话|期|节|首|回|卷|部)?', caseSensitive: false);
  static final RegExp _prefixedEpRegex = RegExp(r'(?:EP|E|P)\s*(\d+)', caseSensitive: false);
  static final RegExp _pureDigitsRegex = RegExp(r'^(\d+)$');
  static final RegExp _chnEpRegex = RegExp(r'第\s*([一二两三四五六七八九十百千万零〇]+)\s*(?:集|话|期|节|首|回)?');
  static final RegExp _dateEpRegex = RegExp(r'(\d{4})[-/._]?(\d{2})[-/._]?(\d{2})');
  static final RegExp _partUpRegex = RegExp(r'^上(?:篇|集|卷)?$', caseSensitive: false);
  static final RegExp _partMidRegex = RegExp(r'^中(?:篇|集|卷)?$', caseSensitive: false);
  static final RegExp _partDownRegex = RegExp(r'^下(?:篇|集|卷)?$', caseSensitive: false);
  static const Set<ArticleColType> _episodeColTypes = {
    ArticleColType.flexButton, ArticleColType.scrollButton,
    ArticleColType.text2, ArticleColType.text3, ArticleColType.text4, ArticleColType.text5,
    ArticleColType.textCenter1,
  };

  static String stripDecorations(String raw) => LineAggregatorHelpers.stripDecorations(raw);
  static int? parseChineseNumber(String str) => LineAggregatorHelpers.parseChineseNumber(str);

  /// 海报/列表网格卡片列类型（非选集控件，不得参与自动起播探测）
  static bool _isPosterGridCardCol(ArticleColType col) => switch (col) {
        ArticleColType.movie1 ||
        ArticleColType.movie2 ||
        ArticleColType.movie3 ||
        ArticleColType.movie3Marquee ||
        ArticleColType.movie1LeftPic ||
        ArticleColType.movie1VerticalPic ||
        ArticleColType.movie1VerticalPicBlur ||
        ArticleColType.pic1 ||
        ArticleColType.pic2 ||
        ArticleColType.pic3 ||
        ArticleColType.pic1Full ||
        ArticleColType.pic1Center ||
        ArticleColType.pic1Card ||
        ArticleColType.pic2Card ||
        ArticleColType.pic3Square ||
        ArticleColType.cardPic1 ||
        ArticleColType.cardPic2 ||
        ArticleColType.cardPic3 ||
        ArticleColType.cardPic3Center ||
        ArticleColType.cardPic22 ||
        ArticleColType.cardPic22Left ||
        ArticleColType.icon1Search ||
        ArticleColType.icon1LeftPic ||
        ArticleColType.icon2 ||
        ArticleColType.icon2Round ||
        ArticleColType.icon3RoundFill ||
        ArticleColType.icon3Fill ||
        ArticleColType.icon3Small ||
        ArticleColType.icon4 ||
        ArticleColType.icon4Card ||
        ArticleColType.icon4Small ||
        ArticleColType.icon4Round ||
        ArticleColType.icon4RoundSmall ||
        ArticleColType.icon5 ||
        ArticleColType.icon5NoCrop ||
        ArticleColType.avatar ||
        ArticleColType.bannerCarousel => true,
        _ => false,
      };

  /// 判定条目是否为合法的播放选集
  static bool isPlayableEpisode(RuleItem item) {
    final url = (item.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return false;

    final title = SeriesAnalyzer.cleanEpisodeTitle(item.title);
    if (title.isEmpty) return false;

    final col = item.colType;
    if (col == ArticleColType.input || col == ArticleColType.blankBlock ||
        LineAggregatorHelpers.isNonMediaActionOrControl(item, title, url) ||
        LineAggregatorHelpers.isSeasonSectionSummaryItem(item)) {
      return false;
    }

    final stripped = stripDecorations(title);
    if (_controlButtonRegex.hasMatch(stripped) ||
        _controlButtonRegex.hasMatch(title) ||
        LineAggregatorHelpers.isOrderOrPageControlTitle(item.title, _controlButtonRegex, url: url) ||
        LineAggregatorHelpers.isRefreshUiLazyUrl(url)) {
      return false;
    }

    if (col == ArticleColType.scrollButton || col == ArticleColType.flexButton) {
      final isExplicitEpNum = _explicitEpNumRegex.hasMatch(stripped) || LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(title);
      if (_leadingBulletRegex.hasMatch(title.trim()) && !isExplicitEpNum) return false;
      if (col == ArticleColType.scrollButton && !isExplicitEpNum) {
        if (_lineSemanticRegex.hasMatch(stripped) || !_epSemanticKeywordRegex.hasMatch(stripped)) return false;
      }
    }

    // 1. 动态嗅探或媒体流（海报/卡片列表条目不是选集，避免带 m3u8 载荷的列表卡片被误判为可自动起播剧集）
    if (_isPosterGridCardCol(col)) return false;
    if (url.contains('@lazyRule=') || url.contains('lazyRule=') || url.contains('.m3u8') ||
        url.contains('.mp4') || url.contains('video://') || url.contains('hiker://video')) {
      return col != ArticleColType.pic1Card;
    }

    // 2. 网格与按钮形态，及明确含集数前缀的 text_1 剧集行
    if (col == ArticleColType.text1 && LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(title) && !_nonLineSectionRegex.hasMatch(stripped)) {
      return true;
    }
    if (_episodeColTypes.contains(col) && (_epColTitleRegex.hasMatch(title) || _playUrlPatternRegex.hasMatch(url) ||
        LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(title) ||
        (title.length <= 18 && !_lineSemanticRegex.hasMatch(stripped) && !_nonLineSectionRegex.hasMatch(stripped) && col != ArticleColType.textCenter1))) {
      return true;
    }

    return false;
  }

  /// 智能拓扑探查：判定当前 Item 是否为线路头部
  static bool isUniversalLineHeader(RuleItem item, int index, List<RuleItem> allItems) {
    if (isPlayableEpisode(item)) return false;

    final rawTitle = item.title.trim();
    if (rawTitle.isEmpty) return false;

    final stripped = stripDecorations(rawTitle);
    final col = item.colType;

    if (col == ArticleColType.input || col == ArticleColType.blankBlock || _controlButtonRegex.hasMatch(stripped) || _controlButtonRegex.hasMatch(rawTitle)) {
      return false;
    }

    // 排除正文与推荐模块标题
    if (_nonLineSectionRegex.hasMatch(stripped)) {
      return false;
    }

    // 前向探查后随剧集数量（容忍最多 2 个分隔/排序/分页控件）
    int followingCount = 0, skippedGaps = 0;
    for (int probe = index + 1; probe < index + 9 && probe < allItems.length; probe++) {
      final candidate = allItems[probe];
      if (isPlayableEpisode(candidate)) {
        if (++followingCount >= 5) break;
      } else if (skippedGaps < 2 && LineAggregatorHelpers.isToleratedSectionGap(candidate, _controlButtonRegex, _nonLineSectionRegex)) {
        skippedGaps++;
      } else { break; }
    }
    if (followingCount == 0) return false;

    // 判定 A: 命中线路关键词且后随剧集
    if (_lineSemanticRegex.hasMatch(rawTitle) || _lineSemanticRegex.hasMatch(stripped)) {
      return true;
    }

    // 判定 B: 拓扑强命中（样式组件类 + 短文本 + 后面紧随连续剧集）
    final isHeaderCol = col == ArticleColType.text1 || col == ArticleColType.text2 ||
        col == ArticleColType.line || col == ArticleColType.lineBlank ||
        col == ArticleColType.scrollButton || col == ArticleColType.flexButton;
    return isHeaderCol && stripped.isNotEmpty && stripped.length <= 30;
  }

  /// 自然语言全模态集数归一化
  static ({String key, String displayTitle, int sortOrder}) extractUniversalEpisodeKey(
    String rawTitle, [int fallbackIndex = 0, int totalInSection = 0,]
  ) {
    if (rawTitle.isEmpty) {
      return (key: '${fallbackIndex + 1}', displayTitle: '第 ${fallbackIndex + 1} 集', sortOrder: fallbackIndex + 1);
    }
    final clean = stripDecorations(LineAggregatorHelpers.stripTrailingQualitySuffix(rawTitle));

    // 1. 电影与画质单集特征自适应归一化 + 特辑/番外标签隔离
    if ((totalInSection <= 2 || fallbackIndex == 0) && _movieFeatureRegex.hasMatch(clean)) {
      return (key: 'MOVIE_MAIN', displayTitle: '正片', sortOrder: 1);
    }
    final specialTag = LineAggregatorHelpers.extractSpecialTag(rawTitle);
    final keySuffix = specialTag != null ? '_$specialTag' : '';
    final richDisplay = SeriesAnalyzer.cleanEpisodeTitle(rawTitle);

    final cleanedMeta = NetdiskEpisodeCleaner.parse(rawTitle);
    final sePair = LineAggregatorHelpers.parseSeasonEpisodePair(rawTitle);
    if (sePair != null) {
      final useCleanLabel = cleanedMeta.isExplicitSeasonEpisode &&
          (richDisplay.isEmpty || richDisplay.length > 14 || rawTitle.contains('.'));
      return (
        key: 'S${sePair.season}-E${sePair.episode}$keySuffix',
        displayTitle: useCleanLabel
            ? cleanedMeta.formattedEpisodeLabel
            : (richDisplay.isNotEmpty ? richDisplay : '${sePair.season}-${sePair.episode}'),
        sortOrder: sePair.season * 10000 + sePair.episode,
      );
    }

    // 2. 网盘去噪后集号 + 阿拉伯数字 / 中文数字标准匹配
    if ((cleanedMeta.isExplicitSeasonEpisode || !_dateEpRegex.hasMatch(clean)) &&
        cleanedMeta.episode != null &&
        cleanedMeta.episode! > 0 &&
        cleanedMeta.episode! < 10000) {
      final epNum = cleanedMeta.episode!;
      if (cleanedMeta.season != null) {
        return (
          key: 'S${cleanedMeta.season}-E$epNum$keySuffix',
          displayTitle: cleanedMeta.formattedEpisodeLabel,
          sortOrder: cleanedMeta.season! * 10000 + epNum,
        );
      }
      return (
        key: '$epNum$keySuffix',
        displayTitle: specialTag != null && richDisplay.isNotEmpty ? richDisplay : '第 $epNum 集',
        sortOrder: epNum,
      );
    }
    final arabicMatch = _arabicEpRegex.firstMatch(clean) ?? _prefixedEpRegex.firstMatch(clean) ?? _pureDigitsRegex.firstMatch(clean);
    final num = arabicMatch?.group(1) != null ? int.tryParse(arabicMatch!.group(1)!) : null;
    if (num != null && num > 0 && num < 10000) {
      return (key: '$num$keySuffix', displayTitle: specialTag != null && richDisplay.isNotEmpty ? richDisplay : '第 $num 集', sortOrder: num);
    }
    final chnMatch = _chnEpRegex.firstMatch(clean);
    final parsedChn = chnMatch?.group(1) != null ? parseChineseNumber(chnMatch!.group(1)!) : null;
    if (parsedChn != null && parsedChn > 0) {
      return (key: '$parsedChn$keySuffix', displayTitle: specialTag != null && richDisplay.isNotEmpty ? richDisplay : '第 $parsedChn 集', sortOrder: parsedChn);
    }

    // 4. 日期分期匹配 (20261103)
    final dateMatch = _dateEpRegex.firstMatch(clean);
    if (dateMatch != null) {
      final dateNum = int.tryParse('${dateMatch.group(1)}${dateMatch.group(2)}${dateMatch.group(3)}') ?? fallbackIndex;
      return (key: '$dateNum', displayTitle: '${dateMatch.group(1)}-${dateMatch.group(2)}-${dateMatch.group(3)}', sortOrder: dateNum);
    }

    // 5. 篇章与上下卷
    if (_partUpRegex.hasMatch(clean)) return (key: '1', displayTitle: '上篇', sortOrder: 1);
    if (_partMidRegex.hasMatch(clean)) return (key: '2', displayTitle: '中篇', sortOrder: 2);
    if (_partDownRegex.hasMatch(clean)) return (key: '3', displayTitle: '下篇', sortOrder: 3);

    return (key: clean.isNotEmpty ? clean : '${fallbackIndex + 1}', displayTitle: clean.isNotEmpty ? clean : '第 ${fallbackIndex + 1} 集', sortOrder: fallbackIndex + 1);
  }

  /// 线路加权评分
  static int calculateLineScore(String lineTitle, [int index = 0]) =>
      LineAggregatorHelpers.calculateLineScore(lineTitle, index);

  /// 探测页面实际存在的可聚合线路数（即使聚合模式关闭也返回真实潜在数量）
  static int countPotentialLines(List<RuleItem> items, {MultiLineTabPayload? multiLineData}) =>
      LineAggregatorHelpers.countPotentialLines(
        items,
        isPlayableEpisode: isPlayableEpisode,
        isUniversalLineHeader: isUniversalLineHeader,
        extractEpisodeKey: (it, idx) => extractUniversalEpisodeKey(it.title, idx).key,
        multiLineData: multiLineData,
      );

  static final List<({List<RuleItem> items, bool enabled, MultiLineTabPayload? multiLineData, List<FusedEpisodeItem> result})> _aggCache = [];

  /// 查询已缓存的多线路收敛结果（零重新聚类开销）
  static List<FusedEpisodeItem>? peekCachedEpisodes(
    List<RuleItem> items, {
    bool enabled = true,
    MultiLineTabPayload? multiLineData,
  }) {
    for (int i = _aggCache.length - 1; i >= 0; i--) {
      final entry = _aggCache[i];
      if (entry.enabled == enabled &&
          identical(entry.multiLineData, multiLineData) &&
          LineAggregatorHelpers.sameRuleItemRefs(entry.items, items)) {
        return List<FusedEpisodeItem>.of(entry.result);
      }
    }
    return null;
  }

  /// 多线路聚合并收敛为唯一单线路选集
  static List<FusedEpisodeItem> aggregateAndCollapseEpisodes(
    List<RuleItem> items, {
    bool enabled = true,
    MultiLineTabPayload? multiLineData,
    EpisodeTokenIndex? tokenIndex,
  }) {
    final hit = peekCachedEpisodes(items, enabled: enabled, multiLineData: multiLineData);
    if (hit != null) return hit;

    final List<FusedEpisodeItem> computed;
    if (enabled && multiLineData != null && multiLineData.isValid) {
      computed = MultiLineTabExtractor.aggregateTabLinesWithPayload(multiLineData, rawItems: items);
    } else if (items.isEmpty) {
      computed = const [];
    } else {
      computed = _computeAggregateAndCollapseEpisodes(items, enabled: enabled, multiLineData: multiLineData, tokenIndex: tokenIndex);
    }
    _aggCache.add((
      items: List<RuleItem>.of(items, growable: false),
      enabled: enabled,
      multiLineData: multiLineData,
      result: List<FusedEpisodeItem>.unmodifiable(computed),
    ));
    if (_aggCache.length > 6) _aggCache.removeAt(0);
    return List<FusedEpisodeItem>.of(computed);
  }

  /// 为同帧别名列表（如去除 Banner 前后的 `frame.items`）共享同一份收敛缓存，避免二次重聚
  static void registerCacheAlias(
    List<RuleItem> aliasItems, {
    required bool enabled,
    MultiLineTabPayload? multiLineData,
    required List<FusedEpisodeItem> result,
  }) {
    if (peekCachedEpisodes(aliasItems, enabled: enabled, multiLineData: multiLineData) != null) return;
    _aggCache.add((
      items: List<RuleItem>.of(aliasItems, growable: false),
      enabled: enabled,
      multiLineData: multiLineData,
      result: List<FusedEpisodeItem>.unmodifiable(result),
    ));
    if (_aggCache.length > 6) _aggCache.removeAt(0);
  }

  static List<FusedEpisodeItem> _computeAggregateAndCollapseEpisodes(
    List<RuleItem> items, {
    required bool enabled,
    MultiLineTabPayload? multiLineData,
    EpisodeTokenIndex? tokenIndex,
  }) {
    final idxSnap = tokenIndex ?? EpisodeTokenIndex.build(items, multiLineData: multiLineData);
    final cleanEntries = idxSnap.entries.where(idxSnap.isCleanPlayableEntry).toList();
    final cleanPlayableItems = cleanEntries.map((e) => e.item).toList();
    final cleanPlayableSet = cleanPlayableItems.toSet();

    // 若用户未启用聚合 (可选项)，直接提取已剥离换线 Tab 后的真实选集独立展示
    if (!enabled) {
      return List.generate(cleanEntries.length, (idx) {
        final e = cleanEntries[idx];
        return FusedEpisodeItem(episodeIndex: idx, episodeKey: e.episodeKey, displayTitle: e.cleanTitle, primaryUrl: (e.item.url ?? '').trim(), primaryItem: e.item);
      });
    }

    // 1. 扫描提炼线路区间 (sections)
    final sections = <({String title, int score, int headerIndex, List<RuleItem> episodes})>[];
    String? currentTitle;
    int currentScore = 100;
    int currentHeaderIdx = -1;
    List<RuleItem> currentEpisodes = [];

    void flush() {
      if (currentTitle != null && currentEpisodes.isNotEmpty) {
        sections.add((
          title: currentTitle,
          score: currentScore,
          headerIndex: currentHeaderIdx,
          episodes: List.from(currentEpisodes),
        ));
      }
    }

    int gapRun = 0;
    for (int i = 0; i < items.length; i++) {
      final it = items[i];
      if (isUniversalLineHeader(it, i, items)) {
        flush();
        currentTitle = it.title.trim();
        currentScore = calculateLineScore(currentTitle, sections.length);
        currentHeaderIdx = i;
        currentEpisodes = [];
        gapRun = 0;
        continue;
      }
      if (cleanPlayableSet.contains(it)) {
        gapRun = 0;
        currentEpisodes.add(it);
      } else if (currentTitle != null && gapRun < 4 && LineAggregatorHelpers.isToleratedSectionGap(it, _controlButtonRegex, _nonLineSectionRegex)) {
        gapRun++;
      } else {
        flush(); currentTitle = null; currentEpisodes = []; gapRun = 0;
      }
    }
    flush();

    // 若未通过线路头检测到多线路，但数据流中存在相同集数 Key（纯平铺多线路），亦自动按集数折叠收敛
    final episodeCandidates = <String, List<({RuleItem item, String lineTitle, int score})>>{};
    final fallbackSecTitle = sections.length == 1 ? sections.first.title : '默认线路';
    for (int i = 0; i < cleanPlayableItems.length; i++) {
      final it = cleanPlayableItems[i];
      final norm = extractUniversalEpisodeKey(it.title, i, cleanPlayableItems.length);
      episodeCandidates.putIfAbsent(norm.key, () => []).add((item: it, lineTitle: fallbackSecTitle, score: 100));
    }

    final hasDuplicateEpisodeKeys = episodeCandidates.values.any((list) => list.length > 1);

    if (sections.length < 2 && !hasDuplicateEpisodeKeys) {
      return List.generate(cleanEntries.length, (idx) {
        final e = cleanEntries[idx];
        return FusedEpisodeItem(episodeIndex: idx, episodeKey: e.episodeKey, displayTitle: e.cleanTitle, primaryUrl: (e.item.url ?? '').trim(), primaryItem: e.item);
      });
    }

    // 2. 按自然语言集数聚合归一化
    final episodeMap = <String, ({String displayTitle, int sortOrder, List<({RuleItem item, String lineTitle, int score})> candidates})>{};

    if (sections.length >= 2) {
      for (final sec in sections) {
        for (int idx = 0; idx < sec.episodes.length; idx++) {
          final ep = sec.episodes[idx];
          final norm = extractUniversalEpisodeKey(ep.title, idx, sec.episodes.length);

          final entry = episodeMap.putIfAbsent(norm.key, () => (
            displayTitle: SeriesAnalyzer.cleanEpisodeTitle(ep.title),
            sortOrder: norm.sortOrder,
            candidates: [],
          ));
          entry.candidates.add((item: ep, lineTitle: sec.title, score: sec.score));
        }
      }
    } else {
      // 纯平铺多线路聚合
      episodeCandidates.forEach((key, list) {
        final first = list.first;
        final norm = extractUniversalEpisodeKey(first.item.title);
        final entry = episodeMap.putIfAbsent(key, () => (
          displayTitle: SeriesAnalyzer.cleanEpisodeTitle(first.item.title),
          sortOrder: norm.sortOrder,
          candidates: [],
        ));
        for (int idx = 0; idx < list.length; idx++) {
          entry.candidates.add((
            item: list[idx].item,
            lineTitle: idx == 0 ? list[idx].lineTitle : '线路 ${idx + 1}',
            score: 100 - idx * 2,
          ));
        }
      });
    }

    final sortedKeys = episodeMap.keys.toList()
      ..sort((a, b) {
        final orderA = episodeMap[a]!.sortOrder;
        final orderB = episodeMap[b]!.sortOrder;
        if (orderA != orderB) return orderA.compareTo(orderB);
        return a.compareTo(b);
      });

    final result = <FusedEpisodeItem>[];
    int index = 0;

    for (final key in sortedKeys) {
      final entry = episodeMap[key]!;

      // 对齐 Electron：按质量评分降序挑选最优主选源，备线依次保留供并发赛马与失败变轨
      final rankedCandidates = List.of(entry.candidates)
        ..sort((a, b) => b.score.compareTo(a.score));
      final primary = rankedCandidates.first;
      final sources = <AggregatedLineSource>[];
      final backupSources = <RuleItem>[];

      for (int i = 0; i < rankedCandidates.length; i++) {
        final c = rankedCandidates[i];
        final u = (c.item.url ?? '').trim();
        sources.add(AggregatedLineSource(name: c.lineTitle, url: u, rawItem: c.item));
        if (i > 0) backupSources.add(c.item);
      }

      result.add(FusedEpisodeItem(
        episodeIndex: index++, episodeKey: key, displayTitle: entry.displayTitle,
        primaryUrl: (primary.item.url ?? '').trim(), primaryItem: primary.item,
        backupSources: backupSources, sources: sources,
      ));
    }
    return result;
  }

  /// 过滤详情页瀑布流残存杂质 (严格收拢为单一剧集展示)
  static List<RuleItem> filterDetailRemainingItems(List<RuleItem> allItems, List<FusedEpisodeItem> episodes) {
    if (allItems.isEmpty) return [];
    if (episodes.isEmpty) return allItems;
    final aggregatedItems = <RuleItem>{};
    for (final ep in episodes) {
      aggregatedItems.add(ep.primaryItem);
      aggregatedItems.addAll(ep.backupSources);
      for (final s in ep.sources) {
        aggregatedItems.add(s.rawItem);
      }
    }
    final tabButtonSet = MultiLineTabExtractor.detectTabLineControls(allItems).tabButtons.toSet();
    final remaining = <RuleItem>[];
    for (int i = 0; i < allItems.length; i++) {
      final it = allItems[i];
      if (aggregatedItems.contains(it) || tabButtonSet.contains(it)) continue;
      if (it.colType == ArticleColType.flexButton || it.colType == ArticleColType.scrollButton) continue;
      if (isUniversalLineHeader(it, i, allItems) || MultiLineTabExtractor.isTabLineSectionHeader(it, i, allItems)) continue;
      if (LineAggregatorHelpers.isOrderOrPageControlTitle(it.title, _controlButtonRegex, url: it.url ?? '')) continue;
      remaining.add(it);
    }
    return remaining;
  }
}
