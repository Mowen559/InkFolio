import 'dart:convert';
import 'package:flutter/material.dart';
import '../../components/tv_focusable_card.dart';
import '../downloads_page.dart';

/// 播放器剧集抽屉内的多线路切换条（全 TV 遥控器 D-Pad 兼容 + 横向滚动与展开全部）
class PlayerEpisodeBackupBar extends StatefulWidget {
  final List<dynamic> episodes;
  final int currentEpIndex;
  final int currentBackupIndex;
  final void Function(int lineIndex, String lineName, String lineUrl)
      onSwitchBackupLine;

  const PlayerEpisodeBackupBar({
    super.key,
    required this.episodes,
    required this.currentEpIndex,
    required this.currentBackupIndex,
    required this.onSwitchBackupLine,
  });

  @override
  State<PlayerEpisodeBackupBar> createState() => _PlayerEpisodeBackupBarState();
}

class _PlayerEpisodeBackupBarState extends State<PlayerEpisodeBackupBar> {
  bool _expanded = false;

  Widget _buildLinePill(ThemeData theme, int lIdx, Map<String, String> line) {
    final isSelected = (widget.currentBackupIndex == 0 && lIdx == 0) ||
        (widget.currentBackupIndex == lIdx);
    final lineName = line['name'] ?? '线路 ${lIdx + 1}';
    final lineUrl = line['url'] ?? '';
    final primary = theme.colorScheme.primary;
    return TvFocusable(
      key: ValueKey('drawer-backup-line-$lIdx'),
      borderRadius: BorderRadius.circular(18),
      scaleMultiplier: 1.04,
      onTap: () {
        if (lineUrl.isNotEmpty)
          widget.onSwitchBackupLine(lIdx, lineName, lineUrl);
      },
      child: Container(
        constraints: const BoxConstraints(minHeight: 36, maxWidth: 168),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected
              ? primary.withOpacity(0.24)
              : Colors.white.withOpacity(0.1),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected ? primary : Colors.white24,
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_rounded,
                size: 14,
                color: isSelected ? Colors.amberAccent : Colors.white60),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                lineName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? Colors.white : Colors.white70,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.currentEpIndex < 0 ||
        widget.currentEpIndex >= widget.episodes.length) {
      return const SizedBox.shrink();
    }
    final curEp = widget.episodes[widget.currentEpIndex];
    if (curEp is! Map) return const SizedBox.shrink();
    final rawBackups = curEp['backupSources']?.toString();
    if (rawBackups == null || rawBackups.isEmpty)
      return const SizedBox.shrink();

    List<Map<String, String>> lines = [];
    try {
      final list = jsonDecode(rawBackups);
      if (list is List) {
        lines = [
          {
            'name': '默认线路',
            'url': (curEp['primaryUrl'] ?? curEp['url'] ?? '').toString()
          },
          for (final b in list)
            if (b is Map)
              {
                'name': (b['name'] ?? b['title'] ?? '备用线路').toString(),
                'url': (b['url'] ?? '').toString()
              },
        ];
      }
    } catch (_) {}
    if (lines.length <= 1) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                '切换线路 (${lines.length}条)',
                style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (lines.length > 3)
                TvFocusable(
                  borderRadius: BorderRadius.circular(10),
                  scaleMultiplier: 1.04,
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _expanded ? '收起' : '展开全部',
                          style: TextStyle(
                              color: theme.colorScheme.primary,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600),
                        ),
                        Icon(
                          _expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          size: 15,
                          color: theme.colorScheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          if (_expanded)
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 156),
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (int i = 0; i < lines.length; i++)
                      _buildLinePill(theme, i, lines[i])
                  ],
                ),
              ),
            )
          else
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: lines.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, lIdx) =>
                    Center(child: _buildLinePill(theme, lIdx, lines[lIdx])),
              ),
            ),
        ],
      ),
    );
  }
}

/// 播放器剧集抽屉内的批量离线下载底部操作栏（支持 TV 遥控器焦点的单层按钮）
class PlayerEpisodeBatchBottomBar extends StatelessWidget {
  final int selectedCount;
  final int total;
  final bool isEnqueueingBatch;
  final VoidCallback onStartBatchDownload;

  const PlayerEpisodeBatchBottomBar({
    super.key,
    required this.selectedCount,
    required this.total,
    required this.isEnqueueingBatch,
    required this.onStartBatchDownload,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final canDownload = selectedCount > 0 && !isEnqueueingBatch;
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
              '已选 $selectedCount / $total 集',
              style: TextStyle(
                  color: primary, fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
          TvFocusable(
            borderRadius: BorderRadius.circular(8),
            scaleMultiplier: 1.04,
            onTap: () => Navigator.push(context,
                MaterialPageRoute(builder: (_) => const DownloadsPage())),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.folder_open_rounded,
                      size: 15, color: Colors.white70),
                  SizedBox(width: 4),
                  Text('下载列表',
                      style: TextStyle(fontSize: 11, color: Colors.white70)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 6),
          TvFocusable(
            borderRadius: BorderRadius.circular(8),
            scaleMultiplier: 1.04,
            onTap: canDownload ? onStartBatchDownload : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: canDownload ? primary : Colors.white12,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  isEnqueueingBatch
                      ? const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : Icon(Icons.download_rounded,
                          size: 15,
                          color: canDownload ? Colors.white : Colors.white38),
                  const SizedBox(width: 4),
                  Text(
                    isEnqueueingBatch ? '加入中...' : '开始下载 ($selectedCount)',
                    style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: canDownload ? Colors.white : Colors.white38),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 播放器剧集抽屉内的离线提示与标准/批量分集卡片组件（单层 TvFocusable，零双重焦点）
class PlayerEpisodeDrawerWidgets {
  PlayerEpisodeDrawerWidgets._();

  static Widget buildBatchNotice() {
    return Container(
      margin: const EdgeInsets.only(top: 8),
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
              style: TextStyle(
                  color: Colors.greenAccent, fontSize: 10.5, height: 1.25),
            ),
          ),
        ],
      ),
    );
  }

  static Widget buildBatchItem(
    BuildContext context, {
    required int realIdx,
    required String title,
    required String rawTitle,
    required bool isPlaying,
    required bool isSelected,
    required String? downloadStatus,
    required bool autoFocus,
    FocusNode? focusNode,
    required VoidCallback onTap,
  }) {
    final isDownloaded = downloadStatus == 'completed';
    final isDownloading =
        downloadStatus == 'downloading' || downloadStatus == 'pending';
    final primary = Theme.of(context).colorScheme.primary;
    return TvFocusable(
      key: ValueKey('drawer-batch-ep-$realIdx'),
      focusNode: focusNode,
      autoFocus: autoFocus,
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? primary.withOpacity(0.2)
              : (isDownloaded
                  ? Colors.green.withOpacity(0.12)
                  : (isDownloading
                      ? Colors.orange.withOpacity(0.12)
                      : Colors.white12)),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected
                ? primary
                : (isDownloaded
                    ? Colors.green.withOpacity(0.4)
                    : (isDownloading
                        ? Colors.orange.withOpacity(0.4)
                        : Colors.transparent)),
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
                    color: isSelected
                        ? primary
                        : (isDownloaded ? Colors.green : Colors.white38),
                    width: 1.2),
              ),
              child: isSelected
                  ? const Icon(Icons.check, size: 11, color: Colors.white)
                  : (isDownloaded
                      ? const Icon(Icons.done_all,
                          size: 10, color: Colors.green)
                      : null),
            ),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: isSelected
                      ? Colors.white
                      : (isDownloaded
                          ? Colors.green
                          : (isDownloading ? Colors.orange : Colors.white70)),
                  fontWeight: isSelected || isPlaying
                      ? FontWeight.bold
                      : FontWeight.normal,
                  fontSize: 11.5,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isDownloaded || isDownloading)
              Text(isDownloaded ? '已存' : '缓存中',
                  style: TextStyle(
                      fontSize: 9,
                      color: isDownloaded ? Colors.green : Colors.orange))
            else if (isPlaying)
              Text('正播', style: TextStyle(fontSize: 9, color: primary)),
          ],
        ),
      ),
    );
  }

  static Widget buildStandardItem(
    BuildContext context, {
    required int realIdx,
    required String title,
    required bool isPlaying,
    required bool autoFocus,
    FocusNode? focusNode,
    required VoidCallback onTap,
  }) {
    return TvFocusable(
      key: ValueKey('drawer-ep-$realIdx'),
      focusNode: focusNode,
      autoFocus: autoFocus,
      borderRadius: BorderRadius.circular(8),
      scaleMultiplier: 1.04,
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: isPlaying
              ? Theme.of(context).colorScheme.primary
              : Colors.white12,
          borderRadius: BorderRadius.circular(8),
          border:
              isPlaying ? Border.all(color: Colors.white54, width: 1) : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isPlaying) ...[
              const Icon(Icons.equalizer_rounded,
                  color: Colors.white, size: 13),
              const SizedBox(width: 3)
            ],
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                    color: isPlaying ? Colors.white : Colors.white70,
                    fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
                    fontSize: 12),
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
