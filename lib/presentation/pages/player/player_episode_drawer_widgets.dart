import 'dart:convert';
import 'package:flutter/material.dart';
import '../downloads_page.dart';

/// 播放器剧集抽屉内的多线路切换条
class PlayerEpisodeBackupBar extends StatelessWidget {
  final List<dynamic> episodes;
  final int currentEpIndex;
  final int currentBackupIndex;
  final void Function(int lineIndex, String lineName, String lineUrl) onSwitchBackupLine;

  const PlayerEpisodeBackupBar({
    super.key,
    required this.episodes,
    required this.currentEpIndex,
    required this.currentBackupIndex,
    required this.onSwitchBackupLine,
  });

  @override
  Widget build(BuildContext context) {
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
            if (b is Map) {'name': (b['name'] ?? b['title'] ?? '备用线路').toString(), 'url': (b['url'] ?? '').toString()},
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
          itemBuilder: (_, lIdx) {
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
                if (lineUrl.isNotEmpty) onSwitchBackupLine(lIdx, lineName, lineUrl);
              },
            );
          },
        ),
      ),
    );
  }
}

/// 播放器剧集抽屉内的批量离线下载底部操作栏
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
              style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 12, fontWeight: FontWeight.bold),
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
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadsPage())),
          ),
          const SizedBox(width: 6),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            ),
            onPressed: (selectedCount == 0 || isEnqueueingBatch) ? null : onStartBatchDownload,
            icon: isEnqueueingBatch
                ? const SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                : const Icon(Icons.download_rounded, size: 15),
            label: Text(
              isEnqueueingBatch ? '加入中...' : '开始下载 ($selectedCount)',
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }
}
