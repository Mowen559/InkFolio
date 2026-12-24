import 'package:flutter/material.dart';
import '../../../core/history/history_display_formatter.dart';
import '../../../core/history/history_replay_service.dart';
import '../../../domain/models/rule.dart';
import '../../components/compact_filter_dropdown.dart';
import '../../components/tv_focusable_card.dart';
import 'media_cover_thumbnail.dart';

/// 播放足迹列表页签（支持按小程序分组筛选与断点续播）
class HistoryListTabView extends StatelessWidget {
  final List<Map<String, dynamic>> history;
  final List<String> historyRules;
  final Map<String, int> historyRuleCounts;
  final List<Map<String, dynamic>> displayList;
  final String selectedHistoryRule;
  final Map<String, HikerRule> rulesByTitle;
  final bool hasMore;
  final bool isLoadingMore;
  final VoidCallback onLoadMore;
  final ValueChanged<String> onSelectHistoryRule;
  final ValueChanged<Map<String, dynamic>> onOpenHistoryItem;
  final ValueChanged<Map<String, dynamic>>? onRemoveHistoryItem;

  const HistoryListTabView({
    super.key,
    required this.history,
    required this.historyRules,
    required this.historyRuleCounts,
    required this.displayList,
    required this.selectedHistoryRule,
    required this.rulesByTitle,
    required this.hasMore,
    required this.isLoadingMore,
    required this.onLoadMore,
    required this.onSelectHistoryRule,
    required this.onOpenHistoryItem,
    this.onRemoveHistoryItem,
  });

  static String formatTime(int seconds) {
    final h = seconds ~/ 3600;
    final m = ((seconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    if (h > 0) return '$h:$m:$s';
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color:
                      Theme.of(context).colorScheme.primary.withOpacity(0.08),
                ),
                child: Icon(
                  Icons.history_toggle_off_rounded,
                  size: 38,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
              const SizedBox(height: 16),
              const Text('暂无播放足迹',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(
                '播放任意视频或听书节目后，系统将自动在此记录断点续播进度',
                textAlign: TextAlign.center,
                style:
                    TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        if (historyRules.length > 2)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border(
                bottom: BorderSide(
                    color: Theme.of(context).dividerColor.withOpacity(0.08)),
              ),
            ),
            child: CompactFilterDropdown<String>(
              buttonKey: const ValueKey('history_rule_dropdown'),
              selectedValue: selectedHistoryRule,
              options: [
                for (final r in historyRules)
                  (
                    value: r,
                    label: r,
                    count: (r == '全部')
                        ? history.length
                        : (historyRuleCounts[r] ?? 0),
                    icon:
                        r == '全部' ? Icons.apps_rounded : Icons.widgets_outlined,
                  ),
              ],
              prefix: '来源',
              icon: Icons.widgets_outlined,
              tooltip: '按小程序筛选足迹',
              onSelected: onSelectHistoryRule,
              onReset: selectedHistoryRule != '全部'
                  ? () => onSelectHistoryRule('全部')
                  : null,
            ),
          ),
        Expanded(
          child: displayList.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.filter_list_off_rounded,
                            size: 36, color: Colors.grey.withOpacity(0.5)),
                        const SizedBox(height: 12),
                        Text('「$selectedHistoryRule」暂无播放记录',
                            style: const TextStyle(color: Colors.grey)),
                        if (hasMore) ...[
                          const SizedBox(height: 8),
                          isLoadingMore
                              ? const CircularProgressIndicator()
                              : TextButton(
                                  onPressed: onLoadMore,
                                  child: const Text('继续查找更早记录'),
                                ),
                        ],
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: displayList.length + (hasMore ? 1 : 0),
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    if (idx == displayList.length) {
                      return Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: isLoadingMore
                              ? const SizedBox.square(
                                  dimension: 22,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : TextButton.icon(
                                  onPressed: onLoadMore,
                                  icon: const Icon(Icons.expand_more_rounded),
                                  label: const Text('加载更早记录'),
                                ),
                        ),
                      );
                    }
                    return _buildHistoryCard(context, displayList[idx]);
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildHistoryCard(BuildContext context, Map<String, dynamic> item) {
    final rawRule = item['rule_title']?.toString() ?? '';
    final progress = (item['progress'] as int?) ?? 0;
    final duration = (item['duration'] as int?) ?? 0;
    final percent = duration > 0 ? ((progress / duration) * 100).toInt() : 0;
    final isZeroProgress = progress <= 0 && duration <= 0;
    final mediaKind = HistoryReplayService.resolveMediaKind(
      item,
      matchedRule: rulesByTitle[rawRule],
    );
    final display = HistoryDisplayFormatter.format(item, kind: mediaKind);
    final isAudioKind = mediaKind == HistoryMediaKind.audio ||
        mediaKind == HistoryMediaKind.audiobook;
    final itemIcon = mediaKind == HistoryMediaKind.audiobook
        ? Icons.headphones_rounded
        : (mediaKind == HistoryMediaKind.audio
            ? Icons.music_note_rounded
            : Icons.play_circle_outline_rounded);
    final actionLabel = mediaKind == HistoryMediaKind.audiobook
        ? '继续听书'
        : (mediaKind == HistoryMediaKind.audio ? '继续听歌' : '继续观看');
    final colorScheme = Theme.of(context).colorScheme;

    return TvFocusable(
      onTap: () => onOpenHistoryItem(item),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 310;
          final iconBoxSize = isNarrow ? 40.0 : 48.0;
          final iconSize = isNarrow ? 20.0 : 24.0;
          final coverUrl = MediaCoverThumbnail.resolveCoverUrl(item);
          final avatar = MediaCoverThumbnail(
            coverUrl: coverUrl,
            size: iconBoxSize,
            borderRadius: isAudioKind ? 10 : 8,
            fallbackIcon: itemIcon,
            fallbackIconSize: iconSize,
          );
          final titleRow = Row(
            children: [
              Flexible(
                child: Text(
                  display.title,
                  style: TextStyle(
                      fontSize: isNarrow ? 13.5 : 15,
                      fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (display.episodeBadge.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 1.5),
                    decoration: BoxDecoration(
                      color: colorScheme.primaryContainer.withOpacity(0.75),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      display.episodeBadge,
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.onPrimaryContainer,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ],
          );
          final progressText = Text(
            isZeroProgress
                ? (display.episodeBadge.isNotEmpty
                    ? '${isAudioKind ? '上次听到' : '上次看到'} ${display.episodeBadge}'
                    : (isAudioKind ? '点击播放音频' : '点击开始播放'))
                : '${isAudioKind ? '已收听至' : '已观看至'} ${formatTime(progress)} / ${formatTime(duration)} ($percent%)',
            style: TextStyle(
              fontSize: 11,
              color: isZeroProgress ? Colors.grey : colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
          final altSourceCount = (item['__altSourceCount'] as num?)?.toInt() ?? 0;
          final ruleText = display.ruleLabel.isEmpty
              ? ''
              : (altSourceCount > 0 ? '${display.ruleLabel} · +$altSourceCount源' : display.ruleLabel);
          final metaRow = Row(
            children: [
              Flexible(child: progressText),
              if (ruleText.isNotEmpty) ...[
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    ruleText,
                    style: TextStyle(
                        fontSize: 10.5,
                        color: Theme.of(context).hintColor.withOpacity(0.72)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ],
          );
          final actionButton = FilledButton.tonal(
            style: FilledButton.styleFrom(
              padding: EdgeInsets.symmetric(
                  horizontal: isNarrow ? 10 : 14, vertical: isNarrow ? 4 : 8),
              minimumSize: isNarrow ? const Size(0, 28) : null,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () => onOpenHistoryItem(item),
            child: Text(actionLabel,
                style: TextStyle(fontSize: isNarrow ? 11.5 : 13)),
          );
          final deleteButton = onRemoveHistoryItem == null
              ? null
              : IconButton(
                  key: ValueKey(
                      'history_delete_${item['id'] ?? item['detail_url'] ?? display.title}'),
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: isNarrow ? 17 : 19,
                    color: Theme.of(context).hintColor.withOpacity(0.75),
                  ),
                  tooltip: '删除此条足迹',
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.all(isNarrow ? 4 : 6),
                  constraints: BoxConstraints(
                    minWidth: isNarrow ? 28 : 34,
                    minHeight: isNarrow ? 28 : 34,
                  ),
                  onPressed: () => onRemoveHistoryItem!(item),
                );

          return Card(
            margin: EdgeInsets.zero,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: EdgeInsets.all(isNarrow ? 10 : 12),
              child: isNarrow
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            avatar,
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  titleRow,
                                  if (display.artistSubtitle.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      display.artistSubtitle,
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.color
                                            ?.withOpacity(0.78),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(child: metaRow),
                            const SizedBox(width: 8),
                            actionButton,
                            if (deleteButton != null) deleteButton,
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        avatar,
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              titleRow,
                              if (display.artistSubtitle.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  display.artistSubtitle,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.color
                                        ?.withOpacity(0.78),
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                              const SizedBox(height: 4),
                              metaRow,
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        actionButton,
                        if (deleteButton != null) deleteButton,
                      ],
                    ),
            ),
          );
        },
      ),
    );
  }
}
