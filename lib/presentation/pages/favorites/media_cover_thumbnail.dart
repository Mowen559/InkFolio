import 'package:flutter/material.dart';
import '../../../core/history/history_episode_snapshot.dart';
import '../../../core/history/history_replay_service.dart';
import '../../components/hiker_image.dart';

/// 足迹与收藏统一封面解析与缩略图组件
class MediaCoverThumbnail extends StatelessWidget {
  final String? coverUrl;
  final double size;
  final double borderRadius;
  final IconData fallbackIcon;
  final double fallbackIconSize;

  const MediaCoverThumbnail({
    super.key,
    required this.coverUrl,
    required this.size,
    this.borderRadius = 10,
    required this.fallbackIcon,
    required this.fallbackIconSize,
  });

  /// 从历史/收藏行 Map 中统一提取封面 URL（兼容 `pic_url` / `coverUrl` / `cover` / `extra_json`）
  static String resolveCoverUrl(Map<String, dynamic> row) {
    final direct = (row['pic_url']?.toString().trim() ?? '').isNotEmpty
        ? row['pic_url'].toString().trim()
        : ((row['coverUrl']?.toString().trim() ?? '').isNotEmpty
            ? row['coverUrl'].toString().trim()
            : (row['cover']?.toString().trim() ?? ''));
    final extra = HistoryReplayService.parseExtraJson(row['extra_json']);
    return HistoryEpisodeSnapshot.extractPersistedCoverUrl(
          extra,
          rowPicUrl: direct.isNotEmpty ? direct : null,
        ) ??
        '';
  }

  /// 为缺失 `pic_url` 的收藏条目，从已有历史记录中按 `detail_url` 或标题静默补全封面
  static List<Map<String, dynamic>> backfillFavoriteCovers(
    List<Map<String, dynamic>> favorites,
    List<Map<String, dynamic>> history,
  ) {
    if (favorites.isEmpty || history.isEmpty) return favorites;
    final byDetail = <String, String>{};
    final byTitle = <String, String>{};
    for (final h in history) {
      final cover = resolveCoverUrl(h);
      if (cover.isEmpty) continue;
      final d = h['detail_url']?.toString().trim() ?? '';
      if (d.isNotEmpty) byDetail.putIfAbsent(d, () => cover);
      final t = h['series_title']?.toString().trim().toLowerCase() ?? '';
      if (t.isNotEmpty) byTitle.putIfAbsent(t, () => cover);
    }
    if (byDetail.isEmpty && byTitle.isEmpty) return favorites;
    return [
      for (final f in favorites)
        if (resolveCoverUrl(f).isNotEmpty)
          f
        else
          () {
            final d = f['detail_url']?.toString().trim() ?? '';
            final id = f['id']?.toString().trim() ?? '';
            final t = f['title']?.toString().trim().toLowerCase() ?? '';
            final hit = byDetail[d] ?? byDetail[id] ?? byTitle[t];
            return (hit != null && hit.isNotEmpty)
                ? <String, dynamic>{...f, 'pic_url': hit}
                : f;
          }(),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final url = (coverUrl ?? '').trim();
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: cs.primaryContainer.withOpacity(0.42),
        borderRadius: BorderRadius.circular(borderRadius),
      ),
      alignment: Alignment.center,
      child: Icon(fallbackIcon, color: cs.primary, size: fallbackIconSize),
    );
    if (url.isEmpty) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: SizedBox(
        width: size,
        height: size,
        child: HikerImage(
          imageUrl: url,
          width: size,
          height: size,
          fit: BoxFit.cover,
          placeholder: fallback,
          errorWidget: fallback,
        ),
      ),
    );
  }
}
