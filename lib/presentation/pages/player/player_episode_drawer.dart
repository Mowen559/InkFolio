import 'dart:convert';
import 'package:flutter/material.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';
import '../downloads_page.dart';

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
                if (onSwitchBackupLine != null) _buildBackupLineBar(),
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
                    itemBuilder: (ctx, localIdx) {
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
                if (isBatchDownloadMode) _buildBatchBottomBar(context, total),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBackupLineBar() {
    if (currentEpIndex < 0 || currentEpIndex >= episodes.length) return const SizedBox.shrink();
    final curEp = episodes[currentEpIndex];
    if (curEp is! Map) return const SizedBox.shrink();
    final rawBackups = curEp['backupSources']?.toString();
    if (rawBackups == null || rawBackups.isEmpty) return const SizedBox.shrink();

    List<Map<String, String>> lines = [];
    try {
      final list = jsonDecode(rawBackups);
      if (list is List) {
        lines = [
          {'name': '默认线路', 'url': (curEp['primaryUrl'] ?? curEp['url'] ?? '').toString()},
          for (final b in list)
            if (b is Map)
              {'name': (b['name'] ?? b['title'] ?? '备用线路').toString(), 'url': (b['url'] ?? '').toString()},
        ];
      }
    } catch (_) {}
    if (lines.length <= 1) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          itemCount: lines.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (ctx, lIdx) {
            final line = lines[lIdx];
            final isSelected = (currentBackupIndex == 0 && lIdx == 0) || (currentBackupIndex == lIdx);
            final lineName = line['name'] ?? '线路 ${lIdx + 1}';
            final lineUrl = line['url'] ?? '';
            return ChoiceChip(
              avatar: Icon(Icons.bolt, size: 14, color: isSelected ? Colors.amberAccent : Colors.white54),
              label: Text(lineName, style: const TextStyle(fontSize: 12)),
              selected: isSelected,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              labelPadding: const EdgeInsets.symmetric(horizontal: 6),
              onSelected: (_) {
                if (lineUrl.isNotEmpty) {
                  onSwitchBackupLine?.call(lIdx, lineName, lineUrl);
                }
              },
            );
          },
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
          IconButton(
            icon: const Icon(Icons.close, color: Colors.white70),
            onPressed: onClose,
          ),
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
                  Builder(builder: (ctx) {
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

    return TvFocusable(
      onTap: () => onToggleDownloadItem(realIdx),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(context).colorScheme.primary.withOpacity(0.2)
              : (isDownloaded
                  ? Colors.green.withOpacity(0.12)
                  : (isDownloading ? Colors.orange.withOpacity(0.12) : Colors.white12)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? Theme.of(context).colorScheme.primary
                : (isDownloaded
                    ? Colors.green.withOpacity(0.4)
                    : (isDownloading ? Colors.orange.withOpacity(0.4) : Colors.transparent)),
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
                color: isSelected ? Theme.of(context).colorScheme.primary : Colors.transparent,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isSelected ? Theme.of(context).colorScheme.primary : (isDownloaded ? Colors.green : Colors.white38),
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
                  color: isSelected
                      ? Colors.white
                      : (isDownloaded ? Colors.green : (isDownloading ? Colors.orange : Colors.white70)),
                  fontWeight: isSelected || isPlaying ? FontWeight.bold : FontWeight.normal,
                  fontSize: 11.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isDownloaded || isDownloading)
              Text(
                isDownloaded ? '已存' : '缓存中',
                style: TextStyle(fontSize: 9, color: isDownloaded ? Colors.green : Colors.orange),
              )
            else if (isPlaying)
              Text(
                '正播',
                style: TextStyle(fontSize: 9, color: Theme.of(context).colorScheme.primary),
              ),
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

  Widget _buildBatchBottomBar(BuildContext context, int total) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '已选 ${selectedDownloadIndices.length} / $total 集',
              style: TextStyle(
                color: Theme.of(context).colorScheme.primary,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white70,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
            icon: const Icon(Icons.folder_open_rounded, size: 15),
            label: const Text('下载列表', style: TextStyle(fontSize: 11)),
            onPressed: () {
              Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadsPage()));
            },
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: (selectedDownloadIndices.isEmpty || isEnqueueingBatch) ? null : onStartBatchDownload,
            icon: isEnqueueingBatch
                ? const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.download_rounded, size: 15),
            label: Text(
              isEnqueueingBatch ? '加入中...' : '开始下载 (${selectedDownloadIndices.length})',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
