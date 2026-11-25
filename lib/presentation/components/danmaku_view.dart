import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/player/danmaku_service.dart';

/// 高性能弹幕渲染视图图层 (二分时间窗索引 + 帧密度上限 + RepaintBoundary 独立图层)
class DanmakuView extends StatefulWidget {
  final List<DanmakuItem> danmakuList;
  final Duration currentPosition;
  final ValueListenable<Duration>? positionListenable;
  final bool enabled;
  final double opacity;
  final double fontSize;
  final int maxVisibleItems;

  const DanmakuView({
    super.key,
    required this.danmakuList,
    this.currentPosition = Duration.zero,
    this.positionListenable,
    this.enabled = true,
    this.opacity = 0.85,
    this.fontSize = 15.0,
    this.maxVisibleItems = 48,
  });

  /// 在已按时间升序排列的弹幕列表中通过二分查找提取当前活跃时间窗，并限制单帧最大条数
  static List<DanmakuItem> selectActiveItems(
    List<DanmakuItem> sortedItems,
    double curSec, {
    double windowSec = 6.0,
    int maxVisible = 48,
  }) {
    if (sortedItems.isEmpty || maxVisible <= 0) return const [];
    final minTime = curSec - windowSec;
    int low = 0;
    int high = sortedItems.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (sortedItems[mid].time < minTime) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }

    final result = <DanmakuItem>[];
    for (int i = low; i < sortedItems.length; i++) {
      final item = sortedItems[i];
      if (item.time > curSec) break;
      if (curSec <= item.time + windowSec) {
        result.add(item);
        if (result.length >= maxVisible) break;
      }
    }
    return result;
  }

  @override
  State<DanmakuView> createState() => _DanmakuViewState();
}

class _DanmakuViewState extends State<DanmakuView> {
  List<DanmakuItem> _sortedCache = const [];
  List<DanmakuItem>? _lastSourceRef;
  int _lastSourceLen = -1;

  @override
  void initState() {
    super.initState();
    _rebuildSortedCacheIfNeeded();
  }

  @override
  void didUpdateWidget(covariant DanmakuView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _rebuildSortedCacheIfNeeded();
  }

  void _rebuildSortedCacheIfNeeded() {
    if (identical(_lastSourceRef, widget.danmakuList) && _lastSourceLen == widget.danmakuList.length) {
      return;
    }
    _lastSourceRef = widget.danmakuList;
    _lastSourceLen = widget.danmakuList.length;
    if (widget.danmakuList.isEmpty) {
      _sortedCache = const [];
      return;
    }
    bool alreadySorted = true;
    for (int i = 1; i < widget.danmakuList.length; i++) {
      if (widget.danmakuList[i].time < widget.danmakuList[i - 1].time) {
        alreadySorted = false;
        break;
      }
    }
    _sortedCache = alreadySorted
        ? widget.danmakuList
        : (List<DanmakuItem>.of(widget.danmakuList)..sort((a, b) => a.time.compareTo(b.time)));
  }

  Widget _buildLayer(BuildContext context, Duration pos) {
    if (!widget.enabled || _sortedCache.isEmpty) return const SizedBox.shrink();

    final curSec = pos.inMilliseconds / 1000.0;
    final activeItems = DanmakuView.selectActiveItems(
      _sortedCache,
      curSec,
      maxVisible: widget.maxVisibleItems,
    );
    if (activeItems.isEmpty) return const SizedBox.shrink();

    final screenWidth = MediaQuery.sizeOf(context).width;
    const trackCount = 8;
    final trackHeight = widget.fontSize + 8.0;

    return RepaintBoundary(
      child: IgnorePointer(
        child: Opacity(
          opacity: widget.opacity.clamp(0.0, 1.0),
          child: Stack(
            children: activeItems.map((item) {
              final progress = (curSec - item.time) / 6.0;
              final x = screenWidth - progress * (screenWidth + item.text.length * widget.fontSize);
              final trackIndex = (item.text.hashCode.abs()) % trackCount;
              final y = 20.0 + trackIndex * trackHeight;

              return Positioned(
                left: x,
                top: y,
                child: Text(
                  item.text,
                  style: TextStyle(
                    color: item.color,
                    fontSize: widget.fontSize,
                    fontWeight: FontWeight.bold,
                    shadows: const [
                      Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(1, 1)),
                      Shadow(color: Colors.black54, blurRadius: 2, offset: Offset(-1, -1)),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _sortedCache.isEmpty) return const SizedBox.shrink();
    final listenable = widget.positionListenable;
    if (listenable == null) {
      return _buildLayer(context, widget.currentPosition);
    }
    return ValueListenableBuilder<Duration>(
      valueListenable: listenable,
      builder: (ctx, pos, _) => _buildLayer(ctx, pos),
    );
  }
}
