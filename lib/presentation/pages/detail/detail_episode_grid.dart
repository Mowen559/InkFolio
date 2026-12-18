import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/device/device_profile.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';

/// 详情页选集矩阵与多线路聚合卡片组件 (DetailEpisodeGrid)
class DetailEpisodeGrid extends StatelessWidget {
  final List<Map<String, String>> episodes;
  final bool isEpisodesReversed;
  final int maxLineCount;
  final String? ruleTitle;
  final bool isNovel;
  final bool isComic;
  final bool isAudio;
  final bool isOpeningMedia;
  final int? openingEpisodeIndex;
  final int? playingEpisodeIndex;
  final int? resumeEpisodeIndex;
  final int? resumeProgressSeconds;
  final VoidCallback onToggleReversed;
  final VoidCallback onOpenBatchDownload;
  final VoidCallback? onToggleMultiLineAggregation;
  final void Function(Map<String, String> episode, int realIndex) onSelectEpisode;

  const DetailEpisodeGrid({
    super.key,
    required this.episodes,
    required this.isEpisodesReversed,
    required this.maxLineCount,
    this.ruleTitle,
    required this.isNovel,
    required this.isComic,
    required this.isAudio,
    required this.isOpeningMedia,
    required this.openingEpisodeIndex,
    this.playingEpisodeIndex,
    this.resumeEpisodeIndex,
    this.resumeProgressSeconds,
    required this.onToggleReversed,
    required this.onOpenBatchDownload,
    this.onToggleMultiLineAggregation,
    required this.onSelectEpisode,
  });

  @override
  Widget build(BuildContext context) {
    if (episodes.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final displayedEpisodes = isEpisodesReversed ? episodes.reversed.toList() : episodes;

    return LayoutBuilder(
      builder: (ctx, constraints) {
        final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(ctx).width;
        final epCrossCount = isTv
            ? 6
            : (availW >= 920 ? 6 : (availW >= 680 ? 5 : (availW >= 480 ? 4 : 3)));
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeaderRow(context, theme),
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
                final realIndex = isEpisodesReversed ? (episodes.length - 1 - idx) : idx;
                return _buildEpisodeTile(theme, ep, realIndex, isTv: isTv);
              },
            ),
            const Divider(height: 36),
          ],
        );
      },
    );
  }

  Widget _buildAggregationPill(ThemeData theme, bool aggEnabled) {
    return TvFocusable(
      onTap: onToggleMultiLineAggregation,
      borderRadius: BorderRadius.circular(8),
      scaleMultiplier: 1.04,
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: aggEnabled
              ? theme.colorScheme.primary.withOpacity(0.12)
              : theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: aggEnabled
                ? theme.colorScheme.primary.withOpacity(0.35)
                : theme.dividerColor.withOpacity(0.3),
            width: 0.9,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              aggEnabled ? Icons.bolt : Icons.layers_outlined,
              size: 13.5,
              color: aggEnabled ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 3),
            Text(
              onToggleMultiLineAggregation != null
                  ? (aggEnabled ? '聚合线路 ($maxLineCount线)' : '单线原始')
                  : '已聚合 $maxLineCount 条线路 (秒播)',
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.bold,
                color: aggEnabled ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderAction(ThemeData theme, IconData icon, String label, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      scaleMultiplier: 1.05,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: theme.colorScheme.primary),
            const SizedBox(width: 4),
            Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500, color: theme.colorScheme.primary)),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderRow(BuildContext context, ThemeData theme) {
    final aggEnabled = AppSettings.instance.isAggregationEnabledForRule(ruleTitle);
    final titleText = isNovel
        ? '章节目录 (共 ${episodes.length} 章)'
        : (isComic
            ? '选集话数 (共 ${episodes.length} 话)'
            : (isAudio
                ? '曲目列表 (共 ${episodes.length} 首)'
                : '选集播放 (共 ${episodes.length} 集)'));

    return LayoutBuilder(
      builder: (ctx, constraints) {
        final isNarrow = constraints.maxWidth < 430;
        final headerMainRow = Row(
          children: [
            Icon(
              isNovel
                  ? Icons.menu_book
                  : (isComic ? Icons.auto_stories : (isAudio ? Icons.queue_music : Icons.playlist_play)),
              color: theme.colorScheme.primary,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Row(
                children: [
                  Flexible(
                    child: Text(
                      titleText,
                      style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (!isNarrow && maxLineCount > 1) ...[
                    const SizedBox(width: 8),
                    _buildAggregationPill(theme, aggEnabled),
                  ],
                ],
              ),
            ),
            _buildHeaderAction(theme, isEpisodesReversed ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, isEpisodesReversed ? '倒序' : '正序', onToggleReversed),
            _buildHeaderAction(theme, Icons.download_rounded, '缓存', onOpenBatchDownload),
          ],
        );

        if (!isNarrow || maxLineCount <= 1) return headerMainRow;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            headerMainRow,
            const SizedBox(height: 6),
            _buildAggregationPill(theme, aggEnabled),
          ],
        );
      },
    );
  }

  Widget _buildEpisodeTile(ThemeData theme, Map<String, String> ep, int realIndex, {bool isTv = false}) {
    final epTitle = ep['title'] ?? '${realIndex + 1}';
    final cleanTitle = HikerRichText.getPlainText(epTitle);
    final isPlaying = playingEpisodeIndex == realIndex;
    final isResumed = !isPlaying && playingEpisodeIndex == null && resumeEpisodeIndex == realIndex;
    final isSelected = isPlaying || isResumed;
    final isHighlighted = HikerRichText.isHighlighted(epTitle) || isSelected;
    final isOpening = isOpeningMedia && openingEpisodeIndex == realIndex;
    final activeIdx = playingEpisodeIndex ?? resumeEpisodeIndex;
    final shouldAutoFocus = isTv && (activeIdx != null ? activeIdx == realIndex : realIndex == 0);

    return Semantics(
      label: '播放$cleanTitle',
      button: true,
      child: TvFocusable(
        key: ValueKey('hiker-detail-episode-$realIndex'),
        autoFocus: shouldAutoFocus,
        onTap: isOpeningMedia ? null : () => onSelectEpisode(ep, realIndex),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: (isOpening || isHighlighted)
              ? theme.colorScheme.primary
              : theme.colorScheme.primaryContainer.withOpacity(0.5),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: (isOpening || isHighlighted)
                ? theme.colorScheme.primary
                : theme.colorScheme.primary.withOpacity(0.2),
            width: (isOpening || isSelected) ? 1.5 : 1.0,
          ),
          boxShadow: (isOpening || isSelected)
              ? [BoxShadow(color: theme.colorScheme.primary.withOpacity(0.35), blurRadius: 8)]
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
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      cleanTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white),
                    ),
                  ),
                ],
              )
            : isSelected
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isPlaying ? Icons.equalizer_rounded : Icons.history_rounded,
                        size: 14,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          cleanTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: Colors.white),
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
                      color: isHighlighted ? Colors.white : theme.colorScheme.primary,
                    ),
                  ),
      ),
      ),
    );
  }
}
