import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../core/player/danmaku_service.dart';

/// 高性能 VSync 丝滑弹幕渲染视图图层
///
/// 1. 基于 `Ticker` + 本地高精度时钟外推，消除 `positionListenable` 离散回调导致的 4~10Hz 跳帧抖动；
/// 2. 使用 `CustomPaint` + LRU `TextPainter` 缓存实现亚像素级平滑平移，零 Widget 树逐帧重建；
/// 3. 按屏幕宽度自适应滚动周期（7.0s~9.5s），避免宽屏下弹幕过快晃眼。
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

  /// 根据画布宽度计算舒适的弹幕飞过屏幕周期（宽屏更从容，避免高速晃眼）
  static double resolveWindowSeconds(double screenWidth) {
    if (screenWidth <= 0) return 7.5;
    return (screenWidth / 210.0).clamp(7.0, 9.5);
  }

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

class _DanmakuViewState extends State<DanmakuView>
    with SingleTickerProviderStateMixin {
  List<DanmakuItem> _sortedCache = const [];
  List<DanmakuItem>? _lastSourceRef;
  int _lastSourceLen = -1;

  late final Ticker _ticker;
  final Stopwatch _clock = Stopwatch()..start();
  final _PaintClockNotifier _paintNotifier = _PaintClockNotifier();
  final LinkedHashMap<String, TextPainter> _painterCache = LinkedHashMap();

  double _anchorSec = 0.0;
  int _anchorClockMs = 0;
  bool _isAdvancing = false;
  double _smoothSec = 0.0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _rebuildSortedCacheIfNeeded();
    _syncPositionSource(null);
    _syncTickerState();
  }

  @override
  void didUpdateWidget(covariant DanmakuView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fontSize != widget.fontSize) {
      _painterCache.clear();
    }
    _rebuildSortedCacheIfNeeded();
    _syncPositionSource(oldWidget);
    if (widget.positionListenable == null &&
        oldWidget.currentPosition != widget.currentPosition) {
      _anchorSec = widget.currentPosition.inMilliseconds / 1000.0;
      _smoothSec = _anchorSec;
      _paintNotifier.tick();
    }
    _syncTickerState();
  }

  @override
  void dispose() {
    widget.positionListenable?.removeListener(_onPositionChanged);
    _ticker.dispose();
    _paintNotifier.dispose();
    _painterCache.clear();
    super.dispose();
  }

  void _syncPositionSource(DanmakuView? oldWidget) {
    if (oldWidget?.positionListenable != widget.positionListenable) {
      oldWidget?.positionListenable?.removeListener(_onPositionChanged);
      widget.positionListenable?.addListener(_onPositionChanged);
      final initial =
          widget.positionListenable?.value ?? widget.currentPosition;
      _anchorSec = initial.inMilliseconds / 1000.0;
      _anchorClockMs = _clock.elapsedMilliseconds;
      _smoothSec = _anchorSec;
      _isAdvancing = false;
    } else if (widget.positionListenable == null) {
      _anchorSec = widget.currentPosition.inMilliseconds / 1000.0;
      _smoothSec = _anchorSec;
      _isAdvancing = false;
    }
  }

  void _onPositionChanged() {
    final pos = widget.positionListenable?.value ?? widget.currentPosition;
    final nextSec = pos.inMilliseconds / 1000.0;
    final nowMs = _clock.elapsedMilliseconds;
    final delta = nextSec - _anchorSec;
    _isAdvancing = delta > 0.005 && delta < 0.8;
    _anchorSec = nextSec;
    _anchorClockMs = nowMs;
    if ((_smoothSec - nextSec).abs() > 0.35 || !_isAdvancing) {
      _smoothSec = nextSec;
    }
    _paintNotifier.tick();
  }

  void _onTick(Duration _) {
    if (!widget.enabled || _sortedCache.isEmpty) return;
    if (!_isAdvancing) return;
    final elapsedMs = _clock.elapsedMilliseconds - _anchorClockMs;
    if (elapsedMs > 380) {
      _isAdvancing = false;
      return;
    }
    final nextSmooth = _anchorSec + elapsedMs / 1000.0;
    if ((nextSmooth - _smoothSec).abs() > 0.0005) {
      _smoothSec = nextSmooth;
      _paintNotifier.tick();
    }
  }

  void _syncTickerState() {
    final shouldRun = widget.enabled &&
        _sortedCache.isNotEmpty &&
        widget.positionListenable != null;
    if (shouldRun && !_ticker.isActive) {
      _ticker.start();
    } else if (!shouldRun && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _rebuildSortedCacheIfNeeded() {
    if (identical(_lastSourceRef, widget.danmakuList) &&
        _lastSourceLen == widget.danmakuList.length) {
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
        : (List<DanmakuItem>.of(widget.danmakuList)
          ..sort((a, b) => a.time.compareTo(b.time)));
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || _sortedCache.isEmpty) return const SizedBox.shrink();

    return RepaintBoundary(
      child: IgnorePointer(
        child: Opacity(
          opacity: widget.opacity.clamp(0.0, 1.0),
          child: CustomPaint(
            size: Size.infinite,
            painter: _DanmakuCanvasPainter(
              repaint: _paintNotifier,
              getCurSec: () => _smoothSec,
              sortedItems: _sortedCache,
              fontSize: widget.fontSize,
              maxVisibleItems: widget.maxVisibleItems,
              painterCache: _painterCache,
            ),
          ),
        ),
      ),
    );
  }
}

class _PaintClockNotifier extends ChangeNotifier {
  void tick() => notifyListeners();
}

class _DanmakuCanvasPainter extends CustomPainter {
  final double Function() getCurSec;
  final List<DanmakuItem> sortedItems;
  final double fontSize;
  final int maxVisibleItems;
  final LinkedHashMap<String, TextPainter> painterCache;

  static const int _maxPainterCache = 160;
  static const int _trackCount = 8;

  _DanmakuCanvasPainter({
    required Listenable repaint,
    required this.getCurSec,
    required this.sortedItems,
    required this.fontSize,
    required this.maxVisibleItems,
    required this.painterCache,
  }) : super(repaint: repaint);

  TextPainter _obtainPainter(DanmakuItem item) {
    // ignore: deprecated_member_use
    final key = '${item.color.value}_${fontSize}_${item.text}';
    final existing = painterCache.remove(key);
    if (existing != null) {
      painterCache[key] = existing;
      return existing;
    }
    final tp = TextPainter(
      text: TextSpan(
        text: item.text,
        style: TextStyle(
          color: item.color,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          shadows: const [
            Shadow(color: Colors.black87, blurRadius: 3, offset: Offset(1, 1)),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    if (painterCache.length >= _maxPainterCache) {
      painterCache.remove(painterCache.keys.first);
    }
    painterCache[key] = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || sortedItems.isEmpty) return;
    final curSec = getCurSec();
    final windowSec = DanmakuView.resolveWindowSeconds(size.width);
    final activeItems = DanmakuView.selectActiveItems(
      sortedItems,
      curSec,
      windowSec: windowSec,
      maxVisible: maxVisibleItems,
    );
    if (activeItems.isEmpty) return;

    final trackHeight = fontSize + 10.0;
    for (final item in activeItems) {
      final tp = _obtainPainter(item);
      final progress = (curSec - item.time) / windowSec;
      final totalTravel = size.width + tp.width;
      final x = size.width - progress * totalTravel;
      if (x > size.width || x + tp.width < 0) continue;
      final trackIndex = (item.text.hashCode.abs()) % _trackCount;
      final y = 18.0 + trackIndex * trackHeight;
      if (y + tp.height > size.height) continue;
      tp.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuCanvasPainter oldDelegate) =>
      oldDelegate.sortedItems != sortedItems ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.maxVisibleItems != maxVisibleItems;
}
