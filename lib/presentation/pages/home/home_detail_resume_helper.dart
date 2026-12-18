import 'package:flutter/foundation.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/history/history_episode_matcher.dart';
import '../../../core/player/multi_line_tab_extractor.dart';
import '../../../core/rules/comic_media_detector.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';
import '../detail/detail_auto_play_resolver.dart';
import 'home_inline_player_host.dart';

/// Home 内嵌详情页选集历史高亮与单线/聚合解耦自动起播辅助工具
class HomeDetailResumeHelper {
  HomeDetailResumeHelper._();

  static bool isDetailEntry(PageFrame frame) =>
      frame.entry == 'detail' || frame.entry == 'sdetail' || frame.entry == 'subpage';

  /// 判定 Home 详情帧是否具备自动续播/起播条件（已与多线聚合开关解耦，受 autoPlayOnDetailEnter 控制）
  static bool canAutoPlayHomeDetail(PageFrame frame, List<RuleItem> items, String? ruleTitle) {
    if (!AppSettings.instance.autoPlayOnDetailEnter) return false;
    if (ComicMediaDetector.isNonVideoDetailFrame(rule: frame.rule, frame: frame, items: items)) {
      return false;
    }
    if (!isDetailEntry(frame)) return false;
    final cleanUrl = frame.targetUrl.trim().toLowerCase();
    if (cleanUrl.contains('#immersivetheme#') == false &&
        (cleanUrl.contains('hiker://bookmark') || cleanUrl.contains('hiker://history'))) {
      return false;
    }
    if (frame.multiLineData != null) {
      final fused = MultiLineTabExtractor.buildUnifiedViewportItems(
        items,
        enabled: true,
        multiLineData: frame.multiLineData,
      ).fusedEpisodes;
      if (fused.isNotEmpty) return true;
    }
    final agg = AppSettings.instance.isAggregationEnabledForRule(ruleTitle ?? frame.rule.title);
    return HomeInlinePlayerHost.findFirstAutoPlayableEpisode(
          items,
          multiLineAggregation: agg,
        ) !=
        null;
  }

  /// 解析当前 Home 详情帧对应的历史最近观看剧集标识（优先返回可直匹配条目 URL，回退 episode_title: 令牌）
  static Future<String?> resolveFrameResumeKey(
    PageFrame frame,
    List<RuleItem> items, {
    DetailHistoryLookup? historyLookupOverride,
  }) async {
    if (!isDetailEntry(frame) ||
        items.isEmpty ||
        ComicMediaDetector.isNonVideoDetailFrame(rule: frame.rule, frame: frame, items: items)) {
      return null;
    }
    final series = HomeInlinePlayerHost.resolveSeriesTitle(frame);
    final hist = await (historyLookupOverride != null
        ? historyLookupOverride(frame.rule.title, frame.targetUrl)
        : AppDatabase.instance.getDetailHistory(
            frame.rule.title,
            frame.targetUrl,
            seriesTitle: series.isNotEmpty ? series : null,
          ));
    if (hist == null) return null;

    final epTitle = (hist['episode_title'] ?? hist['subtitle'] ?? '').toString().trim();
    if (epTitle.isNotEmpty) {
      final candidateMaps = <Map<String, String>>[];
      final candidateUrls = <String>[];
      for (final it in items) {
        final url = (it.url ?? '').trim();
        if (url.isEmpty || url == 'hiker://empty') continue;
        final isEpCol = it.colType == ArticleColType.flexButton ||
            it.colType == ArticleColType.scrollButton ||
            it.colType == ArticleColType.text1 ||
            it.colType == ArticleColType.text2 ||
            it.colType == ArticleColType.text3 ||
            it.colType == ArticleColType.text4 ||
            it.colType == ArticleColType.text5 ||
            it.colType == ArticleColType.textCenter1;
        if (!isEpCol) continue;
        candidateMaps.add({'title': HikerRichText.getPlainText(it.title), 'url': url});
        candidateUrls.add(url);
      }
      final idx = HistoryEpisodeMatcher.findBestEpisodeIndex(
        candidateMaps,
        episodeTitle: epTitle,
        sourceUrl: hist['video_url']?.toString(),
      );
      if (idx >= 0 && idx < candidateUrls.length && candidateUrls[idx].isNotEmpty) {
        return candidateUrls[idx];
      }
      return 'episode_title:$epTitle';
    }

    final videoUrl = hist['video_url']?.toString().trim() ?? '';
    return videoUrl.isNotEmpty ? videoUrl : null;
  }
}

/// Home 详情帧历史选集高亮惰性加载与失效刷新控制器
class HomeDetailResumeTracker {
  final Map<String, String?> _cache = {};
  final Set<String> _pending = {};

  String? resolveOrLoad(PageFrame? frame, List<RuleItem> items, VoidCallback onLoaded) {
    if (frame == null || !HomeDetailResumeHelper.isDetailEntry(frame) || items.isEmpty) return null;
    final sid = frame.sessionId;
    if (_cache.containsKey(sid)) return _cache[sid];
    if (_pending.add(sid)) {
      HomeDetailResumeHelper.resolveFrameResumeKey(frame, items).then((key) {
        _pending.remove(sid);
        if (_cache[sid] != key || !_cache.containsKey(sid)) {
          _cache[sid] = key;
          onLoaded();
        } else {
          _cache[sid] = key;
        }
      });
    }
    return null;
  }

  void invalidate(String? sessionId, [VoidCallback? onRefresh]) {
    if (sessionId == null || sessionId.isEmpty) return;
    _cache.remove(sessionId);
    _pending.remove(sessionId);
    onRefresh?.call();
  }

  void clear() {
    _cache.clear();
    _pending.clear();
  }
}
