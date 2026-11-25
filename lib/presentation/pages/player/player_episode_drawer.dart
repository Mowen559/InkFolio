import 'package:flutter/material.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';
import 'player_episode_drawer_widgets.dart';

/// 播放器剧集选集抽屉与批量离线缓存组件 (PlayerEpisodeDrawer)
class PlayerEpisodeDrawer extends StatelessWidget {
  final double screenWidth;
  final List<dynamic> episodes;
  final int currentEpIndex;
  final int episodePageSize;
  final int episodeRangeIndex;
  final bool isEpisodesReversed;
  final bool isBatchDownloadMode;
  final Set<int> selectedDownloadIndices;
  final Map<String, String> downloadStatusMap;
  final bool isEnqueueingBatch;
  final int currentBackupIndex;
  final ValueChanged<int> onSelectEpisode;
  final ValueChanged<int> onRangeIndexChanged;
  final VoidCallback onToggleReversed;
  final VoidCallback onEnterBatchDownloadMode;
  final VoidCallback onExitBatchDownloadMode;
  final VoidCallback onToggleSelectAll;
  final ValueChanged<int> onToggleDownloadItem;
  final VoidCallback onStartBatchDownload;
  final void Function(int lineIndex, String lineName, String lineUrl)? onSwitchBackupLine;
  final VoidCallback onClose;

  const PlayerEpisodeDrawer({
    super.key,
    required this.screenWidth,
    required this.episodes,
    required this.currentEpIndex,
    required this.episodePageSize,
    required this.episodeRangeIndex,
    required this.isEpisodesReversed,
    required this.isBatchDownloadMode,
    required this.selectedDownloadIndices,
    required this.downloadStatusMap,
    required this.isEnqueueingBatch,
    this.currentBackupIndex = 0,
    required this.onSelectEpisode,
    required this.onRangeIndexChanged,
    required this.onToggleReversed,
    required this.onEnterBatchDownloadMode,
    required this.onExitBatchDownloadMode,
    required this.onToggleSelectAll,
    required this.onToggleDownloadItem,
    required this.onStartBatchDownload,
    this.onSwitchBackupLine,
    required this.onClose,
  });

  static String cleanEpTitle(dynamic ep, int index) {
    if (ep is Map) {
      final raw = ep['title']?.toString() ?? '第${index + 1}集';
      final clean = HikerRichText.getPlainText(raw).trim();
      return clean.isNotEmpty ? clean : '第${index + 1}集';
    }
    return HikerRichText.getPlainText(ep.toString()).trim();
  }

  static int rangeIndexForEpisode(int index, int total, bool reversed, int pageSize) {
    if (total <= pageSize || pageSize <= 0) return 0;
    final realIndex = reversed ? (total - 1 - index) : index;
    return (realIndex ~/ pageSize).clamp(0, (total - 1) ~/ pageSize);
  }

  @override
  Widget build(BuildContext context) {
    final total = episodes.length;
    final rangeCount = total <= episodePageSize ? 1 : ((total - 1) ~/ episodePageSize) + 1;
    final safeRange = episodeRangeIndex.clamp(0, rangeCount - 1);
    final startOffset = safeRange * episodePageSize;
    final endOffset = (startOffset + episodePageSize).clamp(0, total);
    final activeRange = rangeIndexForEpisode(currentEpIndex, total, isEpisodesReversed, episodePageSize);

    return Positioned(
      top: 0,
      bottom: 0,
      right: 0,
      width: screenWidth > 600 ? 380 : (screenWidth < 400 ? screenWidth * 0.9 : screenWidth * 0.82),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Container(
          color: Colors.black.withOpacity(0.94),
          padding: const EdgeInsets.all(16),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildHeader(context, total, safeRange, activeRange, rangeCount),
                if (isBatchDownloadMode) _buildBatchNotice(),
                if (onSwitchBackupLine != null)
                  PlayerEpisodeBackupBar(
                    episodes: episodes,
                    currentEpIndex: currentEpIndex,
                    currentBackupIndex: currentBackupIndex,
                    onSwitchBackupLine: onSwitchBackupLine!,
                  ),
                if (rangeCount > 1) _buildRangeTabs(total, rangeCount, safeRange),
                const Divider(color: Colors.white24),
                Expanded(
                  child: GridView.builder(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: screenWidth < 450 ? 2 : 3,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: screenWidth < 450 ? 2.5 : 2.1,
                    ),
                    itemCount: endOffset - startOffset,
                    itemBuilder: (_, localIdx) {
                      final displayIdx = startOffset + localIdx;
                      final realIdx = isEpisodesReversed ? (total - 1 - displayIdx) : displayIdx;
                      final ep = episodes[realIdx];
                      final title = cleanEpTitle(ep, realIdx);
                      final rawTitle = (ep is Map ? ep['title']?.toString() : null) ?? title;
                      final isPlaying = realIdx == currentEpIndex;

                      return isBatchDownloadMode
                          ? _buildBatchItem(context, realIdx, title, rawTitle, isPlaying)
                          : _buildStandardItem(context, realIdx, title, isPlaying);
                    },
                  ),
                ),
                if (isBatchDownloadMode)
                  PlayerEpisodeBatchBottomBar(
                    selectedCount: selectedDownloadIndices.length,
                    total: total,
                    isEnqueueingBatch: isEnqueueingBatch,
                    onStartBatchDownload: onStartBatchDownload,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, int total, int safeRange, int activeRange, int rangeCount) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                isBatchDownloadMode ? '选择离线下载集数' : '剧集选集 (共 $total 集)',
                style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 2),
              Text(
                isBatchDownloadMode
                    ? '已选 ${selectedDownloadIndices.length} / $total 集 · 离线脱机永不过期'
                    : '正在播放: ${cleanEpTitle(episodes[currentEpIndex], currentEpIndex)}',
                style: TextStyle(
                  color: isBatchDownloadMode ? Colors.amberAccent : Theme.of(context).colorScheme.primary,
                  fontSize: 11.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (!isBatchDownloadMode) ...[
          if (rangeCount > 1 && safeRange != activeRange)
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(context).colorScheme.primary,
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              onPressed: () => onRangeIndexChanged(activeRange),
              child: const Text('定位当前', style: TextStyle(fontSize: 12)),
            ),
          IconButton(
            icon: Icon(
              isEpisodesReversed ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
              color: Colors.white70,
              size: 19,
            ),
            tooltip: isEpisodesReversed ? '切换为正序' : '切换为倒序',
            onPressed: onToggleReversed,
          ),
          IconButton(
            icon: const Icon(Icons.download_for_offline_rounded, color: Colors.white, size: 21),
            tooltip: '批量选择离线下载',
            onPressed: onEnterBatchDownloadMode,
          ),
          IconButton(icon: const Icon(Icons.close, color: Colors.white70), onPressed: onClose),
        ] else ...[
          TextButton(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            onPressed: onToggleSelectAll,
            child: Text(
              selectedDownloadIndices.length == total ? '取消全选' : '全选',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white70),
            tooltip: '退出多选',
            onPressed: onExitBatchDownloadMode,
          ),
        ],
      ],
    );
  }

  Widget _buildBatchNotice() {
    return Column(
      children: [
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.green.withOpacity(0.12),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.green.withOpacity(0.3)),
          ),
          child: const Row(
            children: [
              Icon(Icons.auto_awesome, color: Colors.greenAccent, size: 14),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                  '离线脱机保存：下载后永久保存在本地，脱机无网随时观看，永不过期！',
                  style: TextStyle(color: Colors.greenAccent, fontSize: 10.5, height: 1.25),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildRangeTabs(int total, int rangeCount, int safeRange) {
    return Column(
      children: [
        const SizedBox(height: 6),
        SizedBox(
          height: 34,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int rIdx = 0; rIdx < rangeCount; rIdx++) ...[
                  if (rIdx > 0) const SizedBox(width: 6),
                  Builder(builder: (_) {
                    final s = rIdx * episodePageSize;
                    final e = (s + episodePageSize).clamp(0, total);
                    final label = isEpisodesReversed ? '${total - s}-${total - e + 1}' : '${s + 1}-$e';
                    return TvFocusable(
                      onTap: () => onRangeIndexChanged(rIdx),
                      borderRadius: BorderRadius.circular(16),
                      scaleMultiplier: 1.05,
                      child: ChoiceChip(
                        label: Text(label, style: const TextStyle(fontSize: 11)),
                        selected: rIdx == safeRange,
                        visualDensity: VisualDensity.compact,
                        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                        onSelected: (_) => onRangeIndexChanged(rIdx),
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBatchItem(BuildContext context, int realIdx, String title, String rawTitle, bool isPlaying) {
    final isSelected = selectedDownloadIndices.contains(realIdx);
    final status = downloadStatusMap[rawTitle] ?? downloadStatusMap[title];
    final isDownloaded = status == 'completed';
    final isDownloading = status == 'downloading' || status == 'pending';
    final primary = Theme.of(context).colorScheme.primary;

    return TvFocusable(
      onTap: () => onToggleDownloadItem(realIdx),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? primary.withOpacity(0.2)
              : (isDownloaded ? Colors.green.withOpacity(0.12) : (isDownloading ? Colors.orange.withOpacity(0.12) : Colors.white12)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? primary
                : (isDownloaded ? Colors.green.withOpacity(0.4) : (isDownloading ? Colors.orange.withOpacity(0.4) : Colors.transparent)),
            width: 1.2,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 16,
              height: 16,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: isSelected ? primary : Colors.transparent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? primary : (isDownloaded ? Colors.green : Colors.white38),
                  width: 1.2,
                ),
              ),
              child: isSelected
                  ? const Icon(Icons.check, size: 11, color: Colors.white)
                  : (isDownloaded ? const Icon(Icons.done_all, size: 10, color: Colors.green) : null),
            ),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: isSelected ? Colors.white : (isDownloaded ? Colors.green : (isDownloading ? Colors.orange : Colors.white70)),
                  fontWeight: isSelected || isPlaying ? FontWeight.bold : FontWeight.normal,
                  fontSize: 11.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isDownloaded || isDownloading)
              Text(isDownloaded ? '已存' : '缓存中', style: TextStyle(fontSize: 9, color: isDownloaded ? Colors.green : Colors.orange))
            else if (isPlaying)
              Text('正播', style: TextStyle(fontSize: 9, color: primary)),
          ],
        ),
      ),
    );
  }

  Widget _buildStandardItem(BuildContext context, int realIdx, String title, bool isPlaying) {
    return TvFocusable(
      onTap: () => onSelectEpisode(realIdx),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: isPlaying ? Theme.of(context).colorScheme.primary : Colors.white12,
          borderRadius: BorderRadius.circular(8),
          border: isPlaying ? Border.all(color: Colors.white54, width: 1) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isPlaying) ...[
              const Icon(Icons.equalizer_rounded, color: Colors.white, size: 13),
              const SizedBox(width: 3),
            ],
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  color: isPlaying ? Colors.white : Colors.white70,
                  fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
                  fontSize: 12,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
