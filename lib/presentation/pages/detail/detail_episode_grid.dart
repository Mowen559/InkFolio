import 'package:flutter/material.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';
import '../../../core/device/device_profile.dart';

/// 详情页选集矩阵与多线路聚合卡片组件 (DetailEpisodeGrid)
///
/// 专职负责：
/// 1. 章节/话数/曲目/剧集标题与总量展示；
/// 2. 多线路并发秒播聚合标识徽章；
/// 3. 正序/倒序切换与离线缓存入口；
/// 4. 响应式跨列 GridView 渲染（带起播旋转 Loading 状态机与 TV 焦点支持）。
class DetailEpisodeGrid extends StatelessWidget {
  final List<Map<String, String>> episodes;
  final bool isEpisodesReversed;
  final int maxLineCount;
  final bool isNovel;
  final bool isComic;
  final bool isAudio;
  final bool isOpeningMedia;
  final int? openingEpisodeIndex;
  final VoidCallback onToggleReversed;
  final VoidCallback onOpenBatchDownload;
  final void Function(Map<String, String> episode, int realIndex) onSelectEpisode;

  const DetailEpisodeGrid({
    super.key,
    required this.episodes,
    required this.isEpisodesReversed,
    required this.maxLineCount,
    required this.isNovel,
    required this.isComic,
    required this.isAudio,
    required this.isOpeningMedia,
    required this.openingEpisodeIndex,
    required this.onToggleReversed,
    required this.onOpenBatchDownload,
    required this.onSelectEpisode,
  });

  @override
  Widget build(BuildContext context) {
    if (episodes.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isExpanded = DeviceProfile.isExpanded(context);
    final isMedium = DeviceProfile.isMedium(context);
    final isTv = DeviceProfile.isTv(context);
    final epCrossCount = isTv ? 6 : (isExpanded ? 6 : (isMedium ? 5 : 3));
    final displayedEpisodes =
        isEpisodesReversed ? episodes.reversed.toList() : episodes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isNovel
                  ? Icons.menu_book
                  : (isComic
                      ? Icons.auto_stories
                      : (isAudio
                          ? Icons.queue_music
                          : Icons.playlist_play)),
              color: theme.colorScheme.primary,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      isNovel
                          ? '章节目录 (共 ${episodes.length} 章)'
                          : (isComic
                              ? '选集话数 (共 ${episodes.length} 话)'
                              : (isAudio
                                  ? '曲目列表 (共 ${episodes.length} 首)'
                                  : '选集播放 (共 ${episodes.length} 集)')),
                      style: const TextStyle(
                          fontSize: 16.5, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (maxLineCount > 1) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color:
                            theme.colorScheme.primary.withOpacity(0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: theme.colorScheme.primary
                              .withOpacity(0.3),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.bolt,
                              size: 13,
                              color: theme.colorScheme.primary),
                          const SizedBox(width: 2),
                          Text(
                            '已聚合 $maxLineCount 条线路 (秒播)',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: Icon(
                isEpisodesReversed
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded,
                size: 16,
              ),
              label: Text(isEpisodesReversed ? '倒序' : '正序',
                  style: const TextStyle(fontSize: 12.5)),
              onPressed: onToggleReversed,
            ),
            TextButton.icon(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              icon: const Icon(Icons.download_rounded, size: 17),
              label: const Text('缓存', style: TextStyle(fontSize: 12.5)),
              onPressed: onOpenBatchDownload,
            ),
          ],
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: epCrossCount,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 2.35,
          ),
          itemCount: displayedEpisodes.length,
          itemBuilder: (ctx, idx) {
            final ep = displayedEpisodes[idx];
            final realIndex = isEpisodesReversed
                ? (episodes.length - 1 - idx)
                : idx;
            final epTitle = ep['title'] ?? '${realIndex + 1}';
            final cleanTitle = HikerRichText.getPlainText(epTitle);
            final isHighlighted = HikerRichText.isHighlighted(epTitle);
            final isOpening =
                isOpeningMedia && openingEpisodeIndex == realIndex;

            return TvFocusable(
              key: ValueKey('hiker-detail-episode-$realIndex'),
              onTap: isOpeningMedia ? null : () => onSelectEpisode(ep, realIndex),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                decoration: BoxDecoration(
                  color: isOpening
                      ? theme.colorScheme.primary
                      : (isHighlighted
                          ? theme.colorScheme.primary
                          : theme.colorScheme.primaryContainer
                              .withOpacity(0.5)),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isOpening
                        ? theme.colorScheme.primary
                        : (isHighlighted
                            ? theme.colorScheme.primary
                            : theme.colorScheme.primary
                                .withOpacity(0.2)),
                    width: isOpening ? 1.5 : 1.0,
                  ),
                  boxShadow: isOpening
                      ? [
                          BoxShadow(
                            color: theme.colorScheme.primary
                                .withOpacity(0.4),
                            blurRadius: 8,
                          ),
                        ]
                      : null,
                ),
                child: isOpening
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              cleanTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Text(
                        cleanTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: isHighlighted
                              ? Colors.white
                              : theme.colorScheme.primary,
                        ),
                      ),
              ),
            );
          },
        ),
        const Divider(height: 36),
      ],
    );
  }
}
