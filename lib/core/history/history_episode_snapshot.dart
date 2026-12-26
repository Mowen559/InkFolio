import 'dart:convert';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../player/models/music_track.dart';
import 'history_cover_resolver.dart';
import 'history_episode_sanitizer.dart';

/// 播放足迹全集选集快照与详情页上下文序列化工具
///
/// 解决从历史记录回溯时仅恢复单集（缺失选集列表、上下集切换与 `@rule=` / `pageParams`）的问题。
class HistoryEpisodeSnapshot {
  HistoryEpisodeSnapshot._();

  static const int maxPersistedEpisodes = 400;

  /// 将剧集选集列表、当前集索引与详情页上下文压缩编码为 `hk_history.extra_json`
  static String encodeVideoExtra({
    List<Map<String, String>>? episodes,
    int episodeIndex = 0,
    String? inlineRule,
    Map<String, dynamic>? detailExtra,
  }) {
    final payload = <String, dynamic>{
      'mediaType': 'video',
      'episodeIndex': episodeIndex,
    };

    if (episodes != null && episodes.isNotEmpty) {
      final compact = <Map<String, String>>[];
      final limit = episodes.length > maxPersistedEpisodes ? maxPersistedEpisodes : episodes.length;
      for (var i = 0; i < limit; i++) {
        final ep = episodes[i];
        final url = (ep['url'] ?? '').trim();
        if (url.isEmpty) continue;
        final title = (ep['title'] ?? '').trim();
        final primaryUrl = (ep['primaryUrl'] ?? '').trim();
        compact.add({
          'title': title.isNotEmpty ? title : '第${i + 1}集',
          'url': url,
          if (primaryUrl.isNotEmpty && primaryUrl != url) 'primaryUrl': primaryUrl,
        });
      }
      final cleaned = HistoryEpisodeSanitizer.sanitizeSnapshotList(
        compact,
        originalIndex: episodeIndex,
      );
      payload['episodeIndex'] = cleaned.index;
      if (cleaned.episodes.isNotEmpty) {
        payload['episodes'] = cleaned.episodes;
      }
    }

    final cleanInline = inlineRule?.trim() ?? '';
    if (cleanInline.isNotEmpty) {
      payload['inlineRule'] = cleanInline;
    }

    if (detailExtra != null && detailExtra.isNotEmpty) {
      final safeExtra = _sanitizeJsonMap(detailExtra);
      if (safeExtra.isNotEmpty) {
        payload['detailExtra'] = safeExtra;
      }
    }

    return jsonEncode(payload);
  }

  /// 将音频/听书播放队列切片压缩入 `extra_json` 供离线或直连回溯恢复完整队列
  static Map<String, dynamic> encodeAudioPlaylistSlice(
    List<AudioTrack> playlist, {
    int currentIndex = 0,
  }) {
    if (playlist.length <= 1) return const {};
    final safeIdx = currentIndex.clamp(0, playlist.length - 1);
    final int start = playlist.length <= maxPersistedEpisodes
        ? 0
        : (safeIdx - (maxPersistedEpisodes ~/ 2))
            .clamp(0, playlist.length - maxPersistedEpisodes);
    final int end = (start + maxPersistedEpisodes).clamp(0, playlist.length);
    final items = <Map<String, dynamic>>[];
    for (var i = start; i < end; i++) {
      final t = playlist[i];
      final rawUrl = (t.sourceUrl != null && t.sourceUrl!.trim().isNotEmpty)
          ? t.sourceUrl!.trim()
          : t.url.trim();
      if (rawUrl.isEmpty) continue;
      items.add({
        'title': t.title,
        'url': rawUrl,
        if (t.chapterIndex != null) 'ch': t.chapterIndex,
        if (t.coverUrl != null && t.coverUrl!.trim().isNotEmpty) 'pic': t.coverUrl!.trim(),
        if (t.artist.trim().isNotEmpty && t.artist != '未知歌手') 'artist': t.artist.trim(),
      });
    }
    if (items.isEmpty) return const {};
    return {
      'episodeIndex': (safeIdx - start).clamp(0, items.length - 1),
      'episodes': items,
    };
  }

  /// 从持久化快照还原完整音频队列并定位当前曲目
  static ({List<AudioTrack> playlist, AudioTrack activeTrack}) restoreAudioPlaylist(
    Map<String, dynamic> extra, {
    required AudioTrack activeTrack,
    HikerRule? matchedRule,
    String? ruleTitle,
    String? detailUrl,
    String? cleanSeries,
    String? picUrl,
    required bool isAudiobook,
  }) {
    final raw = extra['episodes'];
    if (raw is! List || raw.isEmpty) {
      return (playlist: const <AudioTrack>[], activeTrack: activeTrack);
    }
    final cleanDetail = detailUrl?.trim() ?? '';
    final bookId = (isAudiobook && cleanDetail.isNotEmpty) ? cleanDetail : activeTrack.bookId;
    final list = <AudioTrack>[];
    final epMaps = <Map<String, String>>[];
    for (final entry in raw.whereType<Map>()) {
      final url = entry['url']?.toString().trim() ?? '';
      if (url.isEmpty) continue;
      final title = entry['title']?.toString().trim() ?? '第${list.length + 1}集';
      final ch = (entry['ch'] as num?)?.toInt() ?? list.length;
      final itemPic = entry['pic']?.toString().trim();
      final artist = entry['artist']?.toString().trim();
      list.add(AudioTrack(
        id: url,
        title: title,
        artist: (artist != null && artist.isNotEmpty) ? artist : activeTrack.artist,
        album: isAudiobook ? (cleanSeries ?? activeTrack.album) : activeTrack.album,
        url: url,
        coverUrl: (itemPic != null && itemPic.isNotEmpty) ? itemPic : picUrl,
        isAudiobook: isAudiobook,
        bookId: bookId,
        chapterIndex: ch,
        ruleTitle: ruleTitle?.isNotEmpty == true ? ruleTitle : activeTrack.ruleTitle,
        detailUrl: cleanDetail.isNotEmpty ? cleanDetail : activeTrack.detailUrl,
        sourceUrl: url,
        rule: matchedRule ?? activeTrack.rule,
        pageParams: activeTrack.pageParams,
      ));
      epMaps.add({'title': title, 'url': url});
    }
    if (list.isEmpty) return (playlist: const <AudioTrack>[], activeTrack: activeTrack);
    final idx = resolveEpisodeIndex(
      extra,
      episodes: epMaps,
      episodeTitle: activeTrack.title,
      sourceUrl: activeTrack.sourceUrl ?? activeTrack.url,
    ).clamp(0, list.length - 1);
    final aligned = activeTrack.copyWith(
      id: list[idx].id,
      bookId: list[idx].bookId,
      chapterIndex: list[idx].chapterIndex,
    );
    list[idx] = aligned;
    return (playlist: list, activeTrack: aligned);
  }

  /// 从 `extra` 字典提取持久化的全集选集列表
  static List<Map<String, String>> extractEpisodes(Map<String, dynamic> extra) {
    final raw = extra['episodes'];
    if (raw is! List) return const [];
    final out = <Map<String, String>>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final url = item['url']?.toString().trim() ?? '';
      if (url.isEmpty) continue;
      final title = item['title']?.toString().trim() ?? '';
      final primaryUrl = item['primaryUrl']?.toString().trim() ?? '';
      out.add({
        'title': title.isNotEmpty ? title : '第${out.length + 1}集',
        'url': url,
        if (primaryUrl.isNotEmpty) 'primaryUrl': primaryUrl,
      });
    }
    return HistoryEpisodeSanitizer.sanitizeSnapshotList(out).episodes;
  }

  /// 在已恢复的选集列表中精准定位上次观看的集数索引
  static int resolveEpisodeIndex(
    Map<String, dynamic> extra, {
    required List<Map<String, String>> episodes,
    String? episodeTitle,
    String? sourceUrl,
  }) {
    if (episodes.isEmpty) return 0;

    final targetSource = sourceUrl?.trim() ?? '';
    if (targetSource.isNotEmpty) {
      final byUrl = episodes.indexWhere(
        (ep) => ep['url'] == targetSource || ep['primaryUrl'] == targetSource,
      );
      if (byUrl >= 0) return byUrl;
    }

    final storedIdx = (extra['episodeIndex'] as num?)?.toInt();
    final cleanTargetTitle = _stripHtml(episodeTitle ?? '');
    if (storedIdx != null && storedIdx >= 0 && storedIdx < episodes.length) {
      if (cleanTargetTitle.isEmpty) return storedIdx;
      final storedTitle = _stripHtml(episodes[storedIdx]['title'] ?? '');
      if (storedTitle == cleanTargetTitle ||
          storedTitle.contains(cleanTargetTitle) ||
          cleanTargetTitle.contains(storedTitle)) {
        return storedIdx;
      }
    }

    if (cleanTargetTitle.isNotEmpty) {
      final exact = episodes.indexWhere(
        (ep) => _stripHtml(ep['title'] ?? '') == cleanTargetTitle,
      );
      if (exact >= 0) return exact;

      final fuzzy = episodes.indexWhere((ep) {
        final t = _stripHtml(ep['title'] ?? '');
        return t.isNotEmpty && (t.contains(cleanTargetTitle) || cleanTargetTitle.contains(t));
      });
      if (fuzzy >= 0) return fuzzy;
    }

    if (storedIdx != null && storedIdx >= 0 && storedIdx < episodes.length) {
      return storedIdx;
    }
    return 0;
  }

  static String? extractInlineRule(Map<String, dynamic> extra) {
    final v = extra['inlineRule']?.toString().trim() ?? '';
    return v.isNotEmpty ? v : null;
  }

  static Map<String, dynamic>? extractDetailExtra(Map<String, dynamic> extra) {
    final raw = extra['detailExtra'] ?? extra['pageParams'];
    if (raw is Map && raw.isNotEmpty) {
      final cleaned = Map<String, dynamic>.from(raw)
        ..remove('__coverUrl')
        ..remove('__desc');
      return cleaned.isNotEmpty ? cleaned : null;
    }
    return null;
  }

  static String? extractPersistedCoverUrl(Map<String, dynamic> extra, {String? rowPicUrl}) =>
      HistoryCoverResolver.extractPersistedCoverUrl(extra, rowPicUrl: rowPicUrl);

  static String? extractCoverFromExtraJson(String? extraJson) =>
      HistoryCoverResolver.extractCoverFromExtraJson(extraJson);

  static String? resolveDetailCoverUrl(RuleItem rootItem, List<RuleItem> detailItems) =>
      HistoryCoverResolver.resolveDetailCoverUrl(rootItem, detailItems);

  static RuleItem withResolvedCover(RuleItem rootItem, List<RuleItem> detailItems) =>
      HistoryCoverResolver.withResolvedCover(rootItem, detailItems);

  static String? extractPersistedDesc(Map<String, dynamic> extra) {
    final rawDetail = extra['detailExtra'];
    if (rawDetail is Map) {
      final desc = rawDetail['__desc']?.toString().trim() ?? '';
      if (desc.isNotEmpty) return desc;
    }
    return null;
  }

  /// 构建恢复后的 `RuleItem`（带回原始封面、简介与 `extra` 参数）
  static RuleItem buildDetailRuleItem({
    required String title,
    required String detailUrl,
    String? picUrl,
    required Map<String, dynamic> extra,
  }) {
    return RuleItem(
      title: title,
      desc: extractPersistedDesc(extra),
      img: extractPersistedCoverUrl(extra, rowPicUrl: picUrl),
      url: detailUrl,
      colType: ArticleColType.movie1VerticalPic,
      extra: extractDetailExtra(extra) ?? const {},
    );
  }

  /// 构建 `/detail` 历史回溯路由参数（携带完整 `inlineRule`、`detailExtra` 与兜底全集选集）
  static Map<String, dynamic> buildDetailRouteArgs({
    required HikerRule? matchedRule,
    required String ruleTitle,
    required String seriesTitle,
    required String detailUrl,
    required String episodeTitle,
    required int progressSec,
    required String sourceUrl,
    String? picUrl,
    String? videoUrl,
    required Map<String, dynamic> extra,
  }) {
    final savedEps = extractEpisodes(extra);
    final savedIdx = resolveEpisodeIndex(
      extra,
      episodes: savedEps,
      episodeTitle: episodeTitle,
      sourceUrl: sourceUrl,
    );
    final inlineRule = extractInlineRule(extra);
    final fallbackUrl = sourceUrl.isNotEmpty ? sourceUrl : videoUrl;
    final effectiveRule = matchedRule ??
        HikerRule(
          id: 'hist_${detailUrl.hashCode}',
          title: ruleTitle.isNotEmpty ? ruleTitle : '默认',
          url: detailUrl,
        );
    return {
      'rule': effectiveRule,
      'item': buildDetailRuleItem(
        title: seriesTitle,
        detailUrl: detailUrl,
        picUrl: picUrl,
        extra: extra,
      ),
      'targetUrl': detailUrl,
      if (inlineRule != null) 'inlineRule': inlineRule,
      if (episodeTitle.isNotEmpty) 'autoPlayEpisodeTitle': episodeTitle,
      if (progressSec > 3) 'initialProgress': progressSec,
      if (savedEps.isNotEmpty) 'fallbackEpisodes': savedEps,
      if (savedEps.isNotEmpty) 'fallbackEpisodeIndex': savedIdx,
      if (fallbackUrl != null && fallbackUrl.trim().isNotEmpty) 'fallbackVideoUrl': fallbackUrl,
    };
  }

  /// 构建 `/player` 历史回溯路由参数（恢复全集选集列表、集数索引与详情上下文）
  static Map<String, dynamic> buildPlayerRouteArgs({
    required String targetUrl,
    required String displayTitle,
    required String seriesTitle,
    required String ruleTitle,
    required String detailUrl,
    required String episodeTitle,
    required String sourceUrl,
    required Duration? initialPosition,
    required Map<String, dynamic> extra,
  }) {
    final savedEps = extractEpisodes(extra);
    final savedIdx = resolveEpisodeIndex(
      extra,
      episodes: savedEps,
      episodeTitle: episodeTitle,
      sourceUrl: sourceUrl,
    );
    final inlineRule = extractInlineRule(extra);
    final detailExtra = extractDetailExtra(extra);
    return {
      'videoUrl': targetUrl,
      'title': displayTitle,
      if (seriesTitle.isNotEmpty) 'seriesTitle': seriesTitle,
      'ruleTitle': ruleTitle,
      'detailUrl': detailUrl.isNotEmpty ? detailUrl : null,
      if (inlineRule != null) 'detailInlineRule': inlineRule,
      if (detailExtra != null) 'detailExtra': detailExtra,
      if (savedEps.isNotEmpty) 'episodes': savedEps,
      if (savedEps.isNotEmpty) 'initialEpisodeIndex': savedIdx,
      if (sourceUrl.isNotEmpty) 'sourceUrl': sourceUrl,
      if (initialPosition != null) 'initialPosition': initialPosition,
    };
  }

  static String _stripHtml(String raw) =>
      raw.replaceAll(RegExp(r'<[^>]+>'), '').replaceAll(RegExp(r'\s+'), ' ').trim();

  static Map<String, dynamic> _sanitizeJsonMap(Map<String, dynamic> raw) {
    final result = <String, dynamic>{};
    for (final entry in raw.entries) {
      final k = entry.key.trim();
      final v = entry.value;
      if (k.isEmpty || v == null) continue;
      if (v is String || v is num || v is bool) {
        result[k] = v;
      } else if (v is List || v is Map) {
        try {
          jsonEncode(v);
          result[k] = v;
        } catch (_) {}
      }
    }
    return result;
  }
}
