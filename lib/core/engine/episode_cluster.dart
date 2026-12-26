import 'dart:convert';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'episode_playlist_guard.dart';
import 'netdisk_episode_cleaner.dart';
import 'series_analyzer.dart';
import '../history/history_episode_sanitizer.dart';
import '../player/line_aggregator_helpers.dart';
import '../player/multi_line_aggregator.dart';
import '../player/multi_line_tab_extractor.dart';

/// 单个选集线路来源实体
class EpisodeLineSource {
  final String name;
  final String url;
  final RuleItem rawItem;

  const EpisodeLineSource({
    required this.name,
    required this.url,
    required this.rawItem,
  });

  Map<String, String> toJson() => {
    'name': name,
    'url': url,
  };
}

/// 具有多线路备选的收敛剧集实体
class ClusteredEpisode {
  final int episodeIndex;
  final String episodeKey;
  final String displayTitle;
  final String primaryUrl;
  final RuleItem primaryItem;
  final List<RuleItem> backupSources;
  final List<EpisodeLineSource> sources;

  ClusteredEpisode({
    required this.episodeIndex,
    required this.episodeKey,
    required this.displayTitle,
    required this.primaryUrl,
    required this.primaryItem,
    this.backupSources = const [],
    this.sources = const [],
  });

  /// 获取所有可用线路数量
  int get lineCount => sources.isNotEmpty ? sources.length : (1 + backupSources.length);

  /// 转换为多线路融合播放载荷 (JSON {"urls":[...],"names":[...]})
  String toFusedPlaybackPayload() {
    if (sources.isEmpty) {
      if (backupSources.isEmpty) return primaryUrl;
      final urls = [primaryUrl, ...backupSources.map((b) => (b.url ?? '').trim()).where((u) => u.isNotEmpty)];
      final names = ['默认线路', ...List.generate(backupSources.length, (i) => '线路 ${i + 2}')];
      return jsonEncode({'urls': urls, 'names': names});
    }

    if (sources.length == 1) {
      return sources.first.url;
    }

    final urls = <String>[];
    final names = <String>[];
    for (final s in sources) {
      final u = s.url.trim();
      if (u.isNotEmpty && !urls.contains(u)) {
        urls.add(u);
        names.add(s.name);
      }
    }

    if (urls.length <= 1) {
      return urls.isNotEmpty ? urls.first : primaryUrl;
    }

    return jsonEncode({
      'urls': urls,
      'names': names,
    });
  }
}

/// 海阔视界选集局域聚集与多线路聚合算法 (EpisodeCluster)
/// 100% 同构移植自 PC 端 episode-extractor.ts 与 hiker-turbo-fusion.ts
class EpisodeCluster {
  /// 判定条目是否为合法的播放选集
  static bool isPlayableEpisode(RuleItem item) {
    final col = item.colType;
    final url = (item.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return false;

    final title = SeriesAnalyzer.cleanEpisodeTitle(item.title);
    if (title.isEmpty ||
        isNonEpisodeControlItem(item) ||
        EpisodePlaylistGuard.isBlockedNonMediaItem(item) ||
        HistoryEpisodeSanitizer.isSynopsisTitle(item.title) ||
        HistoryEpisodeSanitizer.isRangeOrSeasonDividerTitle(item.title, url: url) ||
        LineAggregatorHelpers.isSeasonSectionSummaryItem(item) ||
        LineAggregatorHelpers.isRefreshUiLazyUrl(url)) {
      return false;
    }

    // 排除明确的多线路 Tab 或播放源切换标题
    if (isLineHeaderItem(item)) {
      return false;
    }

    // 1. 显式带有海阔动态播放嗅探/解析、流媒体或漫画图集特征
    if (url.contains('@lazyRule=') ||
        url.contains('lazyRule=') ||
        url.contains('x5Lazy://') ||
        url.contains('.m3u8') ||
        url.contains('.mp4') ||
        url.contains('video://') ||
        url.contains('hiker://video') ||
        url.contains('pics://') ||
        url.contains('hiker://pics')) {
      // 排除全宽大卡片 (pic_1_card 等往往是推荐卡片)，但保留明确的选集章节标题
      final isExplicitTitle = RegExp(
        r'^(?:第)?\s*\d+\s*(?:集|话|期|回|章|段|节|首)?$|^(?:EP|P|E|vol)\s*\d+$',
        caseSensitive: false,
      ).hasMatch(title);
      if (col == ArticleColType.pic1Card && !isExplicitTitle) {
        return false;
      }
      return true;
    }

    // 2. 属于海阔标准选集网格类型 (flex_button, scroll_button, text_2, text_3, text_4, text_5, text_center_1)
    final isEpisodeColType = col == ArticleColType.flexButton ||
        col == ArticleColType.scrollButton ||
        col == ArticleColType.text2 ||
        col == ArticleColType.text3 ||
        col == ArticleColType.text4 ||
        col == ArticleColType.text5 ||
        col == ArticleColType.textCenter1;

    if (isEpisodeColType) {
      // 检查标题是否具备剧集特征 (例如 "1", "01", "第1集", "第10期", "上集", "前篇")
      // 或者 URL 具备播放路径特征 (如 /play/, /vodplay/, play.html)
      final isEpisodeTitlePattern = RegExp(
        r'^(?:第)?\s*\d+\s*(?:集|话|期|回|章|段|节|首)?$|^(?:上|中|下|前|后)集?$|^(?:EP|P|E|vol)?\s*\d+$|^(?:HD|BD|正片|预告|花絮|全集|抢先版|国语|粤语|原声)$',
        caseSensitive: false,
      ).hasMatch(title);

      final isPlayUrlPattern = RegExp(
        r'(?:/play/|/play-|/vodplay/|/vod-play/|play\.html|\.m3u8|\.mp4)',
        caseSensitive: false,
      ).hasMatch(url);

      if (isEpisodeTitlePattern ||
          isPlayUrlPattern ||
          LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(title)) {
        return true;
      }

      // 若短标题 (长度 <= 6) 且为典型网格形态，默认作为有效选集
      if (title.length <= 6 &&
          (col == ArticleColType.text3 ||
              col == ArticleColType.text4 ||
              col == ArticleColType.flexButton)) {
        return true;
      }
    }

    if (col == ArticleColType.text1 &&
        LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(title)) {
      return true;
    }

    return false;
  }

  static const Set<String> _nonEpisodeButtonTitles = {
    '搜索',
    '确定',
    '提交',
    '重置',
    '清空',
    '刷新',
    '设置',
    '正序',
    '倒序',
    '升序',
    '降序',
    '排序',
    '逆序',
    '反序',
  };

  static final RegExp _explicitEpisodeMarkerRegex = RegExp(
    r'第\s*\d+\s*[集话期回章段节首]|^(?:EP|E|P|vol)\s*\d+$|^\d{1,4}$',
    caseSensitive: false,
  );

  static final RegExp _controlButtonKeywordRegex = RegExp(
    r'(?:正序|倒序|升序|降序|逆序|反序|排序|换源|切源|切换线路|线路切换|刷新|重置|清空|搜索|筛选|折叠|展开|收起|简介|详情|更多|全部|收藏|追剧|分享|下载|缓存|报错|反馈|求片|评论|弹幕|投屏|倍速|跳过片头|设置|返回|首页|历史|足迹|登录|签到|说明|声明|公告|上一页|下一页|转存|保存全部|上一级|根目录|复制链接|复制口令|解压|提取码|关注公众号|加群)',
    caseSensitive: false,
  );

  static final RegExp _nonMediaSchemeRegex = RegExp(
    r'^(?:toast|copy|share|confirm|input|select|captcha|challenge|rule|search):\/\/',
    caseSensitive: false,
  );

  /// 判定条目是否为「正序 / 倒序 / 换源 / 收藏 / 刷新」等非选集 UI 控制按钮
  static bool isNonEpisodeControlItem(RuleItem item) {
    final rawTitle = SeriesAnalyzer.cleanEpisodeTitle(item.title);
    final strippedTitle = rawTitle
        .replaceAll(
          RegExp(
            r'[\u{1F300}-\u{1F9FF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\s↑↓⇅▲▼◀▶→←【】\[\]()（）·•|/\\_-]+',
            unicode: true,
          ),
          '',
        )
        .trim();

    if (strippedTitle.isEmpty || LineAggregatorHelpers.isCompositeControlBar(rawTitle, url: item.url ?? '')) return true;
    if (_nonEpisodeButtonTitles.contains(rawTitle) ||
        _nonEpisodeButtonTitles.contains(strippedTitle)) {
      return true;
    }

    // 保护明确包含集数编号的真实剧集（如「第1集 倒序人生」）绝不误杀
    final hasExplicitEpisodeMarker =
        _explicitEpisodeMarkerRegex.hasMatch(rawTitle) ||
            _explicitEpisodeMarkerRegex.hasMatch(strippedTitle);
    if (!hasExplicitEpisodeMarker &&
        strippedTitle.length <= 12 &&
        _controlButtonKeywordRegex.hasMatch(strippedTitle)) {
      return true;
    }

    final url = (item.url ?? '').trim();
    if (_nonMediaSchemeRegex.hasMatch(url)) return true;

    // 拦截纯 UI 状态切换脚本（如 hiker://empty@lazyRule= 内调用 refreshPage 切换正倒序/展开/换源）
    final lowerUrl = url.toLowerCase();
    final isEmptyBaseLazy = lowerUrl.startsWith('hiker://empty@lazy') ||
        lowerUrl.startsWith('hiker://empty;lazy') ||
        lowerUrl.startsWith('lazyrule=') ||
        lowerUrl.startsWith('@lazyrule=');
    if (isEmptyBaseLazy &&
        lowerUrl.contains('refreshpage') &&
        !lowerUrl.contains('.m3u8') &&
        !lowerUrl.contains('.mp4') &&
        !lowerUrl.contains('video://')) {
      return true;
    }

    return false;
  }

  /// 根据当前页面条目与被点击的集数锚点，提取所属线路的连续剧集列表及当前集索引
  static ({List<Map<String, String>> episodes, int initialIndex}) buildPlayerPlaylist(
    List<RuleItem> frameItems,
    RuleItem anchorItem,
  ) {
    if (frameItems.isEmpty) {
      return (episodes: const [], initialIndex: 0);
    }

    int anchorIdx = frameItems.indexWhere((it) => identical(it, anchorItem));
    if (anchorIdx < 0) {
      anchorIdx = frameItems.indexWhere(
        (it) => it.url == anchorItem.url && it.title == anchorItem.title,
      );
    }
    if (anchorIdx < 0) {
      return (episodes: const [], initialIndex: 0);
    }

    bool isEpisodeSibling(RuleItem it) {
      final url = (it.url ?? '').trim();
      if (url.isEmpty || url == 'hiker://empty') return false;
      if (HistoryEpisodeSanitizer.isPollutedSnapshotEntry(it.title, url: url)) return false;
      if (isNonEpisodeControlItem(it) || isLineHeaderItem(it)) return false;
      return isPlayableEpisode(it);
    }
    final cluster = <RuleItem>[frameItems[anchorIdx]];
    for (int i = anchorIdx - 1; i >= 0; i--) {
      final it = frameItems[i];
      if (isEpisodeSibling(it)) {
        cluster.insert(0, it);
      } else if (HistoryEpisodeSanitizer.isToleratedPlaylistGap(it) && !isLineHeaderItem(it)) {
        continue;
      } else {
        break;
      }
    }
    for (int i = anchorIdx + 1; i < frameItems.length; i++) {
      final it = frameItems[i];
      if (isEpisodeSibling(it)) {
        cluster.add(it);
      } else if (HistoryEpisodeSanitizer.isToleratedPlaylistGap(it) && !isLineHeaderItem(it)) {
        continue;
      } else {
        break;
      }
    }

    final cleaned = EpisodePlaylistGuard.filterCleanPlaylist(cluster, frameItems[anchorIdx]);
    final episodes = cleaned.items
        .map((it) => <String, String>{
              'title': it.title,
              'url': (it.url ?? '').trim(),
            })
        .toList();

    return (episodes: episodes, initialIndex: cleaned.anchorIndex);
  }

  /// 提取多线路融合播放地址 (对标动漫共和国多线并发融合秒播)
  /// 若页面中存在来自不同线路/播放源的相同集数，自动将其融合成包含多 urls/names 的并发赛马载荷
  static String resolveFusedVideoUrl(
    List<RuleItem> frameItems,
    RuleItem anchorItem, {
    String? resolvedUrl,
  }) {
    final originalUrl = (anchorItem.url ?? '').trim();
    final primaryUrl = resolvedUrl?.trim() ?? originalUrl;
    if (primaryUrl.isEmpty) return primaryUrl;

    // 若原 URL 已经自带多线路 JSON 载荷，直接返回
    if (primaryUrl.startsWith('{') || primaryUrl.startsWith('[')) {
      return primaryUrl;
    }

    if (frameItems.isEmpty) return primaryUrl;

    final anchorKey = extractUniversalEpisodeKey(anchorItem.title);
    final siblings = frameItems.where((it) {
      if (identical(it, anchorItem) || (it.url ?? '').trim() == originalUrl) {
        return false;
      }
      if (!isPlayableEpisode(it)) return false;
      return extractUniversalEpisodeKey(it.title) == anchorKey;
    }).toList();

    if (siblings.isEmpty) {
      return primaryUrl;
    }

    final List<String> urls = [primaryUrl];
    final List<String> names = ['默认线路'];

    for (int i = 0; i < siblings.length; i++) {
      final sUrl = (siblings[i].url ?? '').trim();
      if (sUrl.isNotEmpty && !urls.contains(sUrl)) {
        urls.add(sUrl);
        names.add('线路 ${i + 2}');
      }
    }

    if (urls.length <= 1) return primaryUrl;
    return jsonEncode({'urls': urls, 'names': names});
  }

  /// 提取自然语言通用集数 Key (如 "第01集" -> "1", "EP02" -> "2", "S02E05"/"1-12" -> "S1-E12")
  static String extractUniversalEpisodeKey(String rawTitle) {
    final sePair = LineAggregatorHelpers.parseSeasonEpisodePair(rawTitle);
    if (sePair != null) return 'S${sePair.season}-E${sePair.episode}';
    final parsed = NetdiskEpisodeCleaner.parse(rawTitle);
    if (parsed.episode != null) return parsed.episodeKey;
    final clean = SeriesAnalyzer.cleanEpisodeTitle(rawTitle);
    final numMatch = RegExp(r'(?:第|EP|E|P)?\s*0*(\d+)\s*(?:集|话|期)?', caseSensitive: false).firstMatch(clean);
    if (numMatch != null && numMatch.group(1) != null) return numMatch.group(1)!;
    return clean;
  }

  /// 局域聚集算法 (Cluster Extraction)
  /// 以锚点项为中心向前向后连续扩散收集选集，一旦遇到海报推荐或分类标题立即截断边界
  static List<RuleItem> extractCluster(List<RuleItem> allItems, {RuleItem? anchorItem}) {
    if (allItems.isEmpty) return [];

    int anchorIdx = -1;
    if (anchorItem != null) {
      anchorIdx = allItems.indexOf(anchorItem);
    }
    if (anchorIdx < 0) {
      // 若未指定锚点，寻找首个满足 isPlayableEpisode 的条目
      anchorIdx = allItems.indexWhere(isPlayableEpisode);
    }
    if (anchorIdx < 0) return [];

    final List<RuleItem> cluster = [allItems[anchorIdx]];

    // 向前扫描连续集数
    for (int i = anchorIdx - 1; i >= 0; i--) {
      final it = allItems[i];
      if (isPlayableEpisode(it)) {
        cluster.insert(0, it);
      } else {
        // 遇到非选集，向前截断
        break;
      }
    }

    // 向后扫描连续集数
    for (int i = anchorIdx + 1; i < allItems.length; i++) {
      final it = allItems[i];
      if (isPlayableEpisode(it)) {
        cluster.add(it);
      } else {
        // 遇到非选集（如 "猜你喜欢" 标题或相关大图推荐），向后截断！
        break;
      }
    }

    return cluster;
  }

  /// 判定条目是否为多线路选择/播放源标题标识文本
  static bool isLineHeaderItem(RuleItem it) {
    final title = it.title.trim();
    if (title.isEmpty) return false;
    final clean = SeriesAnalyzer.stripHtmlAndDecorations(title);
    if (LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(clean)) return false;
    if (HistoryEpisodeSanitizer.isRouteHeaderTitle(clean)) return true;

    // 含有典型线路/播放源标识
    final lineKeywords = RegExp(
      r'(?:线路|播放源|播放列表|播放地址|选集列表|资源列表|切换线路|备用源|极速源|秒播|蓝光|超清|高清|专线|直连|官源|解析源)',
      caseSensitive: false,
    );
    if (lineKeywords.hasMatch(clean)) return true;

    // 常见资源站源名
    if (RegExp(r'^(?:量子|红牛|暴风|非凡|索尼|魔都|光速|快看|快车|樱花|风车|优酷|腾讯|爱奇艺|芒果|哔哩哔哩|B站|1080P|4K|HD)(?:线路|专线|源)?$', caseSensitive: false).hasMatch(clean)) {
      return true;
    }

    return false;
  }

  /// 同行重复集数折叠与多线路聚合算法
  /// 
  /// [playableOrAllItems]: 可以是纯选集列表，也可以是包含上下文标题的完整详情页 items 列表
  /// 当多个线路的所有集数被混在一起输出时，按自然语言集数收敛折叠，并将所属线路信息打包为 backupSources 与 sources
  static List<ClusteredEpisode> aggregateAndCollapseEpisodes(
    List<RuleItem> playableOrAllItems, {
    bool enabled = true,
    MultiLineTabPayload? multiLineData,
  }) {
    if (playableOrAllItems.isEmpty && (multiLineData == null || !multiLineData.isValid)) return [];
    final fused = MultiLineAggregator.aggregateAndCollapseEpisodes(
      playableOrAllItems,
      enabled: enabled,
      multiLineData: multiLineData,
    );
    return fused.map((f) => ClusteredEpisode(
      episodeIndex: f.episodeIndex,
      episodeKey: f.episodeKey,
      displayTitle: f.displayTitle,
      primaryUrl: f.primaryUrl,
      primaryItem: f.primaryItem,
      backupSources: f.backupSources,
      sources: f.sources.map((s) => EpisodeLineSource(name: s.name, url: s.url, rawItem: s.rawItem)).toList(),
    )).toList();
  }

  static List<RuleItem> filterDetailRemainingItems(
    List<RuleItem> allItems,
    List<ClusteredEpisode> episodes,
  ) {
    if (allItems.isEmpty) return [];
    if (episodes.isEmpty) return allItems;

    final fusedList = episodes.map((e) => FusedEpisodeItem(
      episodeIndex: e.episodeIndex,
      episodeKey: e.episodeKey,
      displayTitle: e.displayTitle,
      primaryUrl: e.primaryUrl,
      primaryItem: e.primaryItem,
      backupSources: e.backupSources,
      sources: e.sources.map((s) => AggregatedLineSource(name: s.name, url: s.url, rawItem: s.rawItem)).toList(),
    )).toList();

    return MultiLineAggregator.filterDetailRemainingItems(allItems, fusedList);
  }

  /// 探测页面潜在多线路数，用于聚合关闭态下保持转换胶囊可见
  static int countPotentialLines(List<RuleItem> items, {MultiLineTabPayload? multiLineData}) =>
      MultiLineAggregator.countPotentialLines(items, multiLineData: multiLineData);
}
