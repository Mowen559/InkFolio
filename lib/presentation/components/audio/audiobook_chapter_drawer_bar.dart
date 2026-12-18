import 'package:flutter/material.dart';
import '../../../core/player/models/music_track.dart';

/// 千章级有声书章节区间切片栏（每 100 章一段，降低超长列表定位成本）
class AudiobookChapterRangeBar extends StatelessWidget {
  static const int pageSize = 100;

  final int totalCount;
  final int selectedRangeIndex; // -1 表示全部
  final ValueChanged<int> onSelectRange;

  const AudiobookChapterRangeBar({
    super.key,
    required this.totalCount,
    required this.selectedRangeIndex,
    required this.onSelectRange,
  });

  static int bucketCount(int total) => total <= pageSize ? 0 : (total + pageSize - 1) ~/ pageSize;

  /// 计算指定切片在展示列表中的 `[start, end)` 区间
  static ({int start, int end}) sliceBounds(int total, int rangeIndex) {
    if (rangeIndex < 0 || total <= pageSize) return (start: 0, end: total);
    final start = (rangeIndex * pageSize).clamp(0, total);
    final end = (start + pageSize).clamp(start, total);
    return (start: start, end: end);
  }

  /// 对给定展示列表返回当前选中百章区间切片，兼容正/倒序展示
  static List<AudioTrack> sliceList(List<AudioTrack> displayList, int rangeIndex) {
    final bounds = sliceBounds(displayList.length, rangeIndex);
    if (bounds.start == 0 && bounds.end == displayList.length) return displayList;
    return displayList.sublist(bounds.start, bounds.end);
  }

  @override
  Widget build(BuildContext context) {
    final count = bucketCount(totalCount);
    if (count <= 1) return const SizedBox.shrink();
    final theme = Theme.of(context);

    return SizedBox(
      key: const Key('audiobook_chapter_range_bar'),
      height: 40,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        scrollDirection: Axis.horizontal,
        itemCount: count + 1,
        separatorBuilder: (_, __) => const SizedBox(width: 6),
        itemBuilder: (_, idx) {
          final bucketIdx = idx - 1;
          final selected = selectedRangeIndex == bucketIdx;
          final label = bucketIdx < 0
              ? '全部 ($totalCount)'
              : '${bucketIdx * pageSize + 1}-${((bucketIdx + 1) * pageSize).clamp(1, totalCount)}';
          return ChoiceChip(
            label: Text(label, style: TextStyle(fontSize: 11.5, color: selected ? theme.colorScheme.onPrimaryContainer : null)),
            selected: selected,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => onSelectRange(bucketIdx),
          );
        },
      ),
    );
  }
}
