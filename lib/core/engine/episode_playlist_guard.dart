import '../../domain/models/rule_item.dart';
import 'netdisk_episode_cleaner.dart';

/// 播放队列纯净度守卫：拦截网盘广告、推广、非视频文件、操作按钮及非正片杂项
class EpisodePlaylistGuard {
  EpisodePlaylistGuard._();

  static final RegExp _netdiskUrlNonVideoRegex = RegExp(
    r'\.(?:srt|ass|ssa|sub|idx|vtt|sup|lrc|nfo|txt|pdf|doc|docx|xls|xlsx|jpg|jpeg|png|gif|webp|zip|rar|7z|url|html|htm)(?:$|[?#])',
    caseSensitive: false,
  );

  /// 判断条目是否为网盘推广/非视频/操作按钮等绝对不应入播放队列的条目
  static bool isBlockedNonMediaItem(RuleItem item) {
    final title = item.title.trim();
    final url = (item.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return true;
    final lowerUrl = url.toLowerCase();
    final isComicPicsScheme =
        lowerUrl.startsWith('pics://') || lowerUrl.startsWith('hiker://pics');
    if (!isComicPicsScheme && _netdiskUrlNonVideoRegex.hasMatch(url)) return true;
    if (NetdiskNoiseDict.controlActionRegex.hasMatch(title)) return true;
    if (NetdiskNoiseDict.nonVideoExtRegex.hasMatch(title)) return true;
    if (NetdiskNoiseDict.promoKeywordRegex.hasMatch(title)) return true;
    final meta = NetdiskEpisodeCleaner.parse(title);
    return meta.kind == EpisodeMediaKind.nonVideo ||
        meta.kind == EpisodeMediaKind.promo ||
        meta.kind == EpisodeMediaKind.control ||
        meta.kind == EpisodeMediaKind.sample;
  }

  /// 判断条目是否为非正片视频（花絮/预告/PV/CM/NCOP/NCED/Sample）
  static bool isNonMainExtraItem(RuleItem item) {
    final meta = NetdiskEpisodeCleaner.parse(item.title);
    return !meta.kind.isMainPlaybackCandidate;
  }

  /// 净化播放队列：
  /// - 始终剔除非视频、广告推广、样本与网盘操作项；
  /// - 若队列中存在正片（`episode`/`special`）且用户并非直接点播某条花絮/预告，自动剔除花絮/预告；
  /// - 保障锚点始终在返回队列中（避免用户主动点击预告片时报错）。
  static ({List<RuleItem> items, int anchorIndex}) filterCleanPlaylist(
    List<RuleItem> cluster,
    RuleItem anchorItem,
  ) {
    if (cluster.isEmpty) return (items: const [], anchorIndex: 0);
    final anchorMeta = NetdiskEpisodeCleaner.parse(anchorItem.title);
    final anchorIsExtra = !anchorMeta.kind.isMainPlaybackCandidate;

    final hardFiltered = <RuleItem>[];
    for (final it in cluster) {
      if (identical(it, anchorItem) || (it.url == anchorItem.url && it.title == anchorItem.title)) {
        hardFiltered.add(it);
        continue;
      }
      if (isBlockedNonMediaItem(it)) continue;
      hardFiltered.add(it);
    }

    final hasMainEpisodes = hardFiltered.any(
      (it) => !isNonMainExtraItem(it),
    );
    final result = anchorIsExtra
        ? <RuleItem>[anchorItem]
        : (hasMainEpisodes
            ? hardFiltered
                .where((it) =>
                    identical(it, anchorItem) ||
                    (it.url == anchorItem.url && it.title == anchorItem.title) ||
                    !isNonMainExtraItem(it))
                .toList()
            : hardFiltered);

    final idx = result.indexWhere(
      (it) => identical(it, anchorItem) || (it.url == anchorItem.url && it.title == anchorItem.title),
    );
    return (items: result, anchorIndex: idx >= 0 ? idx : 0);
  }
}
