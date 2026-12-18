import 'dart:async';
import '../dsl/dsl_episode_play_resolver.dart';
import '../router/hiker_action_parser.dart';
import 'hiker_media_action.dart';

/// 片内离线下载目标地址解析与剧名徽章匹配助手
class PlayerDownloadUrlResolver {
  const PlayerDownloadUrlResolver._();

  /// 判断剧集原始地址是否可直接作为 HTTP(S) 离线下载直链
  static bool isDirectDownloadableUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) return false;
    if (trimmed.contains('@lazyRule=') || trimmed.contains('js:') || trimmed.contains('\n')) return false;
    if (DslEpisodePlayResolver.isOpaqueNetdiskToken(trimmed)) return false;
    return true;
  }

  /// 对非当前正在播放集的剧集地址执行前置解析（支持海阔规则 lazyRule / js / 网盘 DSL）
  static Future<String?> resolveEpisodeDownloadUrl({
    required String rawUrl,
    required String episodeTitle,
    required String? ruleTitle,
    required String? detailUrl,
    required Map<String, dynamic>? detailExtra,
    required List<dynamic>? episodes,
    required int episodeIndex,
  }) async {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    if (isDirectDownloadableUrl(trimmed)) return trimmed;

    final effParams = DslEpisodePlayResolver.withEpisodeParams(detailExtra, episodes, episodeIndex);
    final cancelGate = Completer<void>();
    try {
      final choices = await resolveHikerVideoSource(
        HikerPlaybackEntry(label: episodeTitle, url: trimmed),
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        pageParams: effParams,
        position: episodeIndex,
        cancelled: cancelGate.future,
      ).timeout(const Duration(seconds: 12), onTimeout: () {
        if (!cancelGate.isCompleted) cancelGate.complete();
        return const [];
      });
      for (final c in choices) {
        final candidate = c.url.trim();
        if (candidate.startsWith('http://') || candidate.startsWith('https://')) {
          return candidate;
        }
      }
      if (DslEpisodePlayResolver.needsDslResolution(trimmed, pageParams: effParams)) {
        final resolved = await DslEpisodePlayResolver.resolveSingleUrl(
          trimmed,
          pageParams: effParams,
        ).timeout(const Duration(seconds: 12), onTimeout: () => null);
        final u = resolved?.url.trim() ?? '';
        if ((u.startsWith('http://') || u.startsWith('https://')) &&
            !DslEpisodePlayResolver.isOpaqueNetdiskToken(u)) {
          return u;
        }
      }
    } catch (_) {}
    return null;
  }

  /// 兼容归一化剧名与历史原始标题，匹配已缓存剧集状态
  static Map<String, String> collectEpisodeStatuses(
    List<Map<String, dynamic>> tasks, {
    required String normalizedSeriesTitle,
    required String fallbackRawTitle,
  }) {
    final map = <String, String>{};
    for (final t in tasks) {
      final st = t['series_title']?.toString();
      if (st == normalizedSeriesTitle || st == fallbackRawTitle) {
        final ep = t['episode_title'] as String?;
        final status = t['status'] as String?;
        if (ep != null && status != null) map[ep] = status;
      }
    }
    return map;
  }
}
