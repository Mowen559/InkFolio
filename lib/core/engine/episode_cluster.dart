import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'series_analyzer.dart';

/// 具有多线路备选的收敛剧集实体
class ClusteredEpisode {
  final int episodeIndex;
  final String episodeKey;
  final String displayTitle;
  final String primaryUrl;
  final RuleItem primaryItem;
  final List<RuleItem> backupSources;

  ClusteredEpisode({
    required this.episodeIndex,
    required this.episodeKey,
    required this.displayTitle,
    required this.primaryUrl,
    required this.primaryItem,
    this.backupSources = const [],
  });

  /// 获取所有可用线路数量
  int get lineCount => 1 + backupSources.length;
}

/// 海阔视界选集局域聚集与多线路聚合算法 (EpisodeCluster)
/// 100% 同构移植自 PC 端 episode-extractor.ts 与 hiker-turbo-fusion.ts
class EpisodeCluster {
  /// 判定条目是否为合法的播放选集
  static bool isPlayableEpisode(RuleItem item) {
    final col = item.colType;
    final url = (item.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return false;

    // flex_button 与 scroll_button 是海阔最标准的选集形态
    if (col == ArticleColType.flexButton || col == ArticleColType.scrollButton) {
      return true;
    }

    // 含有 @lazyRule= 或以播放流结尾的按钮
    if (url.contains('@lazyRule=') ||
        url.contains('.m3u8') ||
        url.contains('.mp4') ||
        url.contains('video://') ||
        url.contains('hiker://video')) {
      // 排除全宽大卡片 (pic_1_card 等往往是推荐卡片)
      if (col == ArticleColType.pic1Card ) {
        return false;
      }
      return true;
    }

    return false;
  }

  /// 提取自然语言通用集数 Key (如 "第01集" -> "1", "EP02" -> "2", "上集" -> "上集")
  static String extractUniversalEpisodeKey(String rawTitle) {
    final clean = SeriesAnalyzer.cleanEpisodeTitle(rawTitle);

    // 匹配数字集数: 第01集 / EP02 / 01 / 1
    final numMatch = RegExp(r'(?:第|EP|E|P)?\s*0*(\d+)\s*(?:集|话|期)?', caseSensitive: false).firstMatch(clean);
    if (numMatch != null && numMatch.group(1) != null) {
      return numMatch.group(1)!;
    }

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

  /// 同行重复集数折叠与多线路聚合算法
  /// 当多个线路的所有集数被混在一起输出时，按自然语言集数收敛折叠为 backupSources 备选线路
  static List<ClusteredEpisode> aggregateAndCollapseEpisodes(List<RuleItem> playableItems) {
    if (playableItems.isEmpty) return [];

    final Map<String, List<RuleItem>> grouping = {};

    for (final it in playableItems) {
      final key = extractUniversalEpisodeKey(it.title);
      grouping.putIfAbsent(key, () => []).add(it);
    }

    final List<ClusteredEpisode> result = [];
    int index = 0;

    grouping.forEach((key, items) {
      final primary = items.first;
      final backups = items.length > 1 ? items.sublist(1) : <RuleItem>[];

      result.add(ClusteredEpisode(
        episodeIndex: index++,
        episodeKey: key,
        displayTitle: SeriesAnalyzer.cleanEpisodeTitle(primary.title),
        primaryUrl: primary.url ?? '',
        primaryItem: primary,
        backupSources: backups,
      ));
    });

    return result;
  }
}
