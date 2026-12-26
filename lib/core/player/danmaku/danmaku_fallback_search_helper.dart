import '../../toolkits/danmaku_source_bridge.dart';
import '../danmaku_service.dart';
import 'bilibili_danmaku_client.dart';
import 'danmaku_matcher_utils.dart';
import 'dynamic_danmaku_plugin_coordinator.dart';

/// 中立兜底弹幕搜索辅助器（仅在用户未安装或未命中外部弹幕小程序时启用，对外隐藏三方品牌名）
class DanmakuFallbackSearchHelper {
  DanmakuFallbackSearchHelper._();

  static const String fallbackProviderId = '__builtin_fallback__';
  static const String neutralSourceLabel = '默认弹幕库';

  static Future<List<DanmakuPluginSearchCandidate>> searchCandidates({
    required String keyword,
    String? episodeTitle,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final epNum = DanmakuMatcherUtils.extractEpisodeNumber(episodeTitle ?? '');
    final out = <DanmakuPluginSearchCandidate>[];

    // 聚合检索用户在源管理启用的全部自定义 LogVar/DDP 接口（不因首个接口命中而丢失其余可用通道）
    final seenCustomKeys = <String>{};
    for (final ep in DanmakuSourceBridge.customApiEndpoints) {
      for (final base in ep.candidateUrls) {
        try {
          final list = await DanmakuService.instance.searchCandidatesForUi(
            kw,
            episode: epNum,
            baseUrlOverride: base,
            sourceLabel: ep.title,
          );
          if (list.isNotEmpty) {
            for (final c in list.take(16)) {
              final dedupKey = '${c.source}:${c.episodeId}:${c.animeTitle}';
              if (seenCustomKeys.add(dedupKey)) {
                out.add(_fromEpisodeCandidate(c));
              }
            }
            break;
          }
        } catch (_) {}
      }
    }
    if (out.isNotEmpty) return out;

    if (DanmakuSourceBridge.isFallbackAEnabled) {
      try {
        final list = await DanmakuService.instance.searchCandidatesForUi(kw, episode: epNum);
        for (final c in list.take(24)) {
          out.add(_fromEpisodeCandidate(c));
        }
      } catch (_) {}
    }

    if (out.isEmpty && DanmakuSourceBridge.isFallbackBEnabled) {
      try {
        final videos = await BilibiliDanmakuClient.instance.searchVideos(kw);
        for (final v in videos.take(3)) {
          final bvid = v['bvid'] ?? '';
          if (bvid.isEmpty) continue;
          final eps = await BilibiliDanmakuClient.instance.fetchEpisodes(bvid);
          for (final ep in eps.take(8)) {
            final cand = DanmakuEpisodeCandidate(
              source: 'bilibili',
              sourceLabel: neutralSourceLabel,
              episodeId: ep.cid,
              animeTitle: v['title'] ?? kw,
              episodeTitle: ep.part,
            );
            out.add(_fromEpisodeCandidate(cand));
          }
        }
      } catch (_) {}
    }

    return out;
  }

  static DanmakuEpisodeCandidate? toEpisodeCandidate(DanmakuPluginSearchCandidate candidate) {
    if (candidate.providerId != fallbackProviderId) return null;
    final payload = candidate.rawPayload;
    final epId = (payload['__episodeId'] is num) ? (payload['__episodeId'] as num).toInt() : 0;
    if (epId <= 0) return null;
    final customBase = payload['__customBaseUrl']?.toString().trim();
    return DanmakuEpisodeCandidate(
      source: '${payload['__fallbackSource'] ?? 'dandanplay'}',
      sourceLabel: (customBase != null && customBase.isNotEmpty) ? candidate.sourceLabel : neutralSourceLabel,
      episodeId: epId,
      animeTitle: '${payload['__animeTitle'] ?? candidate.title}',
      episodeTitle: '${payload['__episodeTitle'] ?? candidate.episodeTitle}',
      customBaseUrl: (customBase != null && customBase.isNotEmpty) ? customBase : null,
    );
  }

  static DanmakuPluginSearchCandidate _fromEpisodeCandidate(DanmakuEpisodeCandidate c) {
    final isCustom = c.customBaseUrl != null && c.customBaseUrl!.trim().isNotEmpty;
    return DanmakuPluginSearchCandidate(
      providerId: fallbackProviderId,
      sourceLabel: isCustom ? c.sourceLabel : neutralSourceLabel,
      title: c.animeTitle,
      episodeTitle: c.episodeTitle,
      subtitle: c.animeTitle,
      expandable: false,
      rawPayload: {
        '__fallbackSource': c.source,
        '__episodeId': c.episodeId,
        '__animeTitle': c.animeTitle,
        '__episodeTitle': c.episodeTitle,
        if (isCustom) '__customBaseUrl': c.customBaseUrl,
      },
    );
  }
}
