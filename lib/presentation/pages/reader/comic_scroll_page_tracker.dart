import 'package:flutter/material.dart';

class ComicPageBounds {
  const ComicPageBounds({
    required this.index,
    required this.top,
    required this.bottom,
  });

  final int index;
  final double top;
  final double bottom;
}

/// 根据当前可视/已挂载图片在视口内的坐标，计算长卷轴模式下应显示的当前页索引。
int? resolveVisibleComicPageIndex(
  List<ComicPageBounds> visibleBounds,
  double probeY, {
  required int totalCount,
  required double pixels,
  required double maxScrollExtent,
}) {
  if (totalCount <= 0) return null;
  if (pixels <= 1.0) return 0;
  if (maxScrollExtent > 0 && pixels >= maxScrollExtent - 2.0) {
    return totalCount - 1;
  }
  if (visibleBounds.isEmpty) return null;

  final sorted = [...visibleBounds]..sort((a, b) => a.index.compareTo(b.index));
  var activeIdx = sorted.first.index;
  for (final item in sorted) {
    if (item.top <= probeY) {
      activeIdx = item.index;
      if (item.bottom >= probeY) {
        return item.index.clamp(0, totalCount - 1);
      }
    } else {
      break;
    }
  }
  return activeIdx.clamp(0, totalCount - 1);
}

/// 追踪长卷轴 ListView 中已挂载漫画页的 RenderBox 位置，避免 O(N) 遍历全量图片。
class ComicScrollPageTracker {
  final GlobalKey viewportKey = GlobalKey();
  final Map<int, GlobalKey> _itemKeys = <int, GlobalKey>{};

  GlobalKey keyFor(int index) {
    return _itemKeys.putIfAbsent(index, () => GlobalKey());
  }

  void clear() {
    _itemKeys.clear();
  }

  int? computeCurrentPage(ScrollMetrics metrics, int totalCount) {
    if (totalCount <= 0) return null;
    final viewportBox = viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.hasSize) return null;

    final viewportOrigin = viewportBox.localToGlobal(Offset.zero);
    final probeY = viewportOrigin.dy + viewportBox.size.height / 3.0;

    final visibleBounds = <ComicPageBounds>[];
    for (final entry in _itemKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.attached || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      visibleBounds.add(
        ComicPageBounds(
          index: entry.key,
          top: top,
          bottom: top + box.size.height,
        ),
      );
    }

    return resolveVisibleComicPageIndex(
      visibleBounds,
      probeY,
      totalCount: totalCount,
      pixels: metrics.pixels,
      maxScrollExtent: metrics.maxScrollExtent,
    );
  }
}

class ComicScrollViewport extends StatefulWidget {
  const ComicScrollViewport({
    super.key,
    required this.tracker,
    required this.controller,
    required this.itemCount,
    required this.currentPageIndex,
    required this.onPageChanged,
    required this.itemBuilder,
  });

  final ComicScrollPageTracker tracker;
  final ScrollController controller;
  final int itemCount;
  final int currentPageIndex;
  final ValueChanged<int> onPageChanged;
  final IndexedWidgetBuilder itemBuilder;

  @override
  State<ComicScrollViewport> createState() => _ComicScrollViewportState();
}

class _ComicScrollViewportState extends State<ComicScrollViewport> {
  bool _syncScheduled = false;

  void _schedulePageSync(ScrollMetrics metrics) {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      final effectiveMetrics =
          widget.controller.hasClients ? widget.controller.position : metrics;
      final nextPage = widget.tracker.computeCurrentPage(
        effectiveMetrics,
        widget.itemCount,
      );
      if (nextPage != null && nextPage != widget.currentPageIndex) {
        widget.onPageChanged(nextPage);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollUpdateNotification || notification is ScrollEndNotification) {
          _schedulePageSync(notification.metrics);
        }
        return false;
      },
      child: ListView.builder(
        key: widget.tracker.viewportKey,
        controller: widget.controller,
        padding: EdgeInsets.zero,
        cacheExtent: 1200,
        itemCount: widget.itemCount,
        itemBuilder: (ctx, idx) => KeyedSubtree(
          key: widget.tracker.keyFor(idx),
          child: widget.itemBuilder(ctx, idx),
        ),
      ),
    );
  }
}

class ComicPageIndicatorPill extends StatelessWidget {
  const ComicPageIndicatorPill({
    super.key,
    required this.currentPageIndex,
    required this.totalCount,
  });

  final int currentPageIndex;
  final int totalCount;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        '${currentPageIndex + 1} / $totalCount',
        style: const TextStyle(fontSize: 11, color: Colors.white70),
      ),
    );
  }
}

class ComicFlipViewport extends StatelessWidget {
  const ComicFlipViewport({
    super.key,
    required this.controller,
    required this.itemCount,
    required this.onPageChanged,
    required this.itemBuilder,
  });

  final PageController controller;
  final int itemCount;
  final ValueChanged<int> onPageChanged;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) {
    return PageView.builder(
      controller: controller,
      itemCount: itemCount,
      onPageChanged: onPageChanged,
      itemBuilder: (ctx, idx) => Center(child: itemBuilder(ctx, idx)),
    );
  }
}
