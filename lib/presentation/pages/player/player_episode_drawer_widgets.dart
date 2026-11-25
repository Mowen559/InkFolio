import 'dart:convert';
import 'package:flutter/material.dart';
import '../downloads_page.dart';

/// 播放器剧集抽屉内的多线路切换条（支持横向滚动与一键展开全量网格，防止移动端线路堆积难点击）
class PlayerEpisodeBackupBar extends StatefulWidget {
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
  State<PlayerEpisodeBackupBar> createState() => _PlayerEpisodeBackupBarState();
}

class _PlayerEpisodeBackupBarState extends State<PlayerEpisodeBackupBar> {
  bool _expanded = false;

  Widget _buildLinePill(ThemeData theme, int lIdx, Map<String, String> line) {
    final isSelected = (widget.currentBackupIndex == 0 && lIdx == 0) || (widget.currentBackupIndex == lIdx);
    final lineName = line['name'] ?? '线路 ${lIdx + 1}';
    final lineUrl = line['url'] ?? '';
    final primary = theme.colorScheme.primary;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('drawer-backup-line-$lIdx'),
        onTap: () {
          if (lineUrl.isNotEmpty) widget.onSwitchBackupLine(lIdx, lineName, lineUrl);
        },
        borderRadius: BorderRadius.circular(18),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 168),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: isSelected ? primary.withOpacity(0.24) : Colors.white.withOpacity(0.1),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: isSelected ? primary : Colors.white24,
              width: isSelected ? 1.4 : 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.bolt_rounded, size: 14, color: isSelected ? Colors.amberAccent : Colors.white60),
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.currentEpIndex < 0 || widget.currentEpIndex >= widget.episodes.length) {
      return const SizedBox.shrink();
    }
    final curEp = widget.episodes[widget.currentEpIndex];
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
                style: const TextStyle(color: Colors.white70, fontSize: 11.5, fontWeight: FontWeight.w600),
              ),
              const Spacer(),
              if (lines.length > 3)
                InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _expanded ? '收起' : '展开全部',
                          style: TextStyle(color: theme.colorScheme.primary, fontSize: 11.5, fontWeight: FontWeight.w600),
                        ),
                        Icon(
                          _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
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
                  children: [for (int i = 0; i < lines.length; i++) _buildLinePill(theme, i, lines[i])],
                ),
              ),
            )
          else
            SizedBox(
              height: 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: lines.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, lIdx) => Center(child: _buildLinePill(theme, lIdx, lines[lIdx])),
              ),
            ),
        ],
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
