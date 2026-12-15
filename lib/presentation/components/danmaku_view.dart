import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../core/config/danmaku_preferences.dart';
import '../../core/player/danmaku_service.dart';
import 'danmaku_renderer_helper.dart';

/// 高性能 VSync 丝滑弹幕渲染视图图层（双层描边、防重叠轨道、大屏自适应速度与柔彩护眼）
class DanmakuView extends StatefulWidget {
  final List<DanmakuItem> danmakuList;
  final Duration currentPosition;
  final ValueListenable<Duration>? positionListenable;
  final bool enabled;
  final double opacity;
  final double fontSize;
  final int maxVisibleItems;
  final double displayArea;
  final double? speedMultiplier;
  final DanmakuColorMode? colorMode;

  const DanmakuView({
    super.key,
    required this.danmakuList,
    this.currentPosition = Duration.zero,
    this.positionListenable,
    this.enabled = true,
    this.opacity = 0.85,
    this.fontSize = 15.0,
    this.maxVisibleItems = 48,
    this.displayArea = 1.0,
    this.speedMultiplier,
    this.colorMode,
  });

  static const List<double> displayAreaPresets = <double>[0.25, 0.5, 0.75, 1.0];

  @visibleForTesting
  static ({int trackCount, double topPad, double maxBottom}) computeTrackLayout({
    required double canvasHeight,
    required double fontSize,
    required double displayArea,
  }) {
    if (canvasHeight <= 0 || !canvasHeight.isFinite) {
      return (trackCount: 0, topPad: 0.0, maxBottom: 0.0);
    }
    final normalizedArea = (displayArea.isFinite ? displayArea : 1.0).clamp(0.25, 1.0);
    final topPad = canvasHeight < 220 ? 8.0 : 18.0;
    final available = (canvasHeight - topPad).clamp(0.0, canvasHeight);
    final usableHeight = available * normalizedArea;
    final trackHeight = (fontSize + 10.0).clamp(12.0, 80.0);
    final rawTracks = usableHeight <= 0 ? 0 : (usableHeight / trackHeight).floor();
    return (
      trackCount: rawTracks.clamp(0, 20),
      topPad: topPad,
      maxBottom: topPad + usableHeight,
    );
  }

  /// 按画布宽度与速度倍率计算舒适的弹幕飞过屏幕周期（宽屏更从容，避免高速晃眼）
  static double resolveWindowSeconds(
    double screenWidth, {
    double speedMultiplier = 1.0,
  }) {
    final baseSec = screenWidth <= 0
        ? 8.5
        : (screenWidth / 150.0).clamp(7.5, 14.0).toDouble();
    final speed = (speedMultiplier.isFinite ? speedMultiplier : 1.0)
        .clamp(DanmakuPreferences.minSpeed, DanmakuPreferences.maxSpeed)
        .toDouble();
    return baseSec / speed;
  }

  /// 在已按时间升序排列的弹幕列表中通过二分查找提取当前活跃时间窗，并保留原索引用于稳定轨道查询
  static List<int> selectActiveIndices(
    List<DanmakuItem> sortedItems,
    double curSec, {
    double windowSec = 8.5,
    int maxVisible = 48,
  }) {
    if (sortedItems.isEmpty || maxVisible <= 0) return const [];
    final lookbackSec = math.max(windowSec, DanmakuTrackScheduler.staticDurationSec);
    final minTime = curSec - lookbackSec;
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

    final result = <int>[];
    for (int i = low; i < sortedItems.length; i++) {
      final item = sortedItems[i];
      if (item.time > curSec) break;
      final itemLife = (item.mode == 4 || item.mode == 5)
          ? DanmakuTrackScheduler.staticDurationSec
          : windowSec;
      if (curSec <= item.time + itemLife) {
        result.add(i);
        if (result.length >= maxVisible) break;
      }
    }
    return result;
  }

  static List<DanmakuItem> selectActiveItems(
    List<DanmakuItem> sortedItems,
    double curSec, {
    double windowSec = 6.0,
    int maxVisible = 48,
  }) {
    final indices = selectActiveIndices(
      sortedItems,
      curSec,
      windowSec: windowSec,
      maxVisible: maxVisible,
    );
    return [for (final idx in indices) sortedItems[idx]];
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
  final DanmakuPainterCache _painterCache = DanmakuPainterCache();
  final DanmakuTrackScheduler _scheduler = DanmakuTrackScheduler();

  double _anchorSec = 0.0;
  int _anchorClockMs = 0;
  bool _isAdvancing = false;
  double _smoothSec = 0.0;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    DanmakuPreferences.instance.addListener(_onPrefsChanged);
    _rebuildSortedCacheIfNeeded();
    _syncPositionSource(null);
    _syncTickerState();
  }

  @override
  void didUpdateWidget(covariant DanmakuView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fontSize != widget.fontSize || oldWidget.colorMode != widget.colorMode) {
      _painterCache.clear();
      _scheduler.invalidate();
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
    DanmakuPreferences.instance.removeListener(_onPrefsChanged);
    widget.positionListenable?.removeListener(_onPositionChanged);
    _ticker.dispose();
    _paintNotifier.dispose();
    _painterCache.clear();
    _scheduler.invalidate();
    super.dispose();
  }

  void _onPrefsChanged() {
    _painterCache.clear();
    _scheduler.invalidate();
    _paintNotifier.tick();
    if (mounted) setState(() {});
  }

  void _syncPositionSource(DanmakuView? oldWidget) {
    if (oldWidget?.positionListenable != widget.positionListenable) {
      oldWidget?.positionListenable?.removeListener(_onPositionChanged);
      widget.positionListenable?.addListener(_onPositionChanged);
      final initial = widget.positionListenable?.value ?? widget.currentPosition;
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
    if (!widget.enabled || _sortedCache.isEmpty || !_isAdvancing) return;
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
    final shouldRun =
        widget.enabled && _sortedCache.isNotEmpty && widget.positionListenable != null;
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
    _scheduler.invalidate();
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
    final effectiveSpeed =
        widget.speedMultiplier ?? DanmakuPreferences.instance.danmakuSpeed;
    final effectiveColorMode =
        widget.colorMode ?? DanmakuPreferences.instance.colorMode;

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
              displayArea: widget.displayArea,
              speedMultiplier: effectiveSpeed,
              colorMode: effectiveColorMode,
              painterCache: _painterCache,
              scheduler: _scheduler,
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
  final double displayArea;
  final double speedMultiplier;
  final DanmakuColorMode colorMode;
  final DanmakuPainterCache painterCache;
  final DanmakuTrackScheduler scheduler;

  _DanmakuCanvasPainter({
    required Listenable repaint,
    required this.getCurSec,
    required this.sortedItems,
    required this.fontSize,
    required this.maxVisibleItems,
    required this.displayArea,
    required this.speedMultiplier,
    required this.colorMode,
    required this.painterCache,
    required this.scheduler,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || sortedItems.isEmpty) return;
    final layout = DanmakuView.computeTrackLayout(
      canvasHeight: size.height,
      fontSize: fontSize,
      displayArea: displayArea,
    );
    if (layout.trackCount <= 0) return;

    final curSec = getCurSec();
    final windowSec = DanmakuView.resolveWindowSeconds(
      size.width,
      speedMultiplier: speedMultiplier,
    );
    final activeIndices = DanmakuView.selectActiveIndices(
      sortedItems,
      curSec,
      windowSec: windowSec,
      maxVisible: maxVisibleItems,
    );
    if (activeIndices.isEmpty) return;

    final assignments = scheduler.resolveAssignments(
      sortedItems: sortedItems,
      screenWidth: size.width,
      windowSec: windowSec,
      trackCount: layout.trackCount,
      fontSize: fontSize,
      colorMode: colorMode,
      painterCache: painterCache,
    );

    final trackHeight = fontSize + 10.0;
    for (final idx in activeIndices) {
      final trackIndex = idx < assignments.length ? assignments[idx] : null;
      if (trackIndex == null) continue;
      final item = sortedItems[idx];
      final pair = painterCache.obtain(
        item: item,
        fontSize: fontSize,
        colorMode: colorMode,
      );
      final y = layout.topPad + trackIndex * trackHeight;
      if (y + pair.height > layout.maxBottom || y + pair.height > size.height) {
        continue;
      }

      if (item.mode == 4 || item.mode == 5) {
        final x = ((size.width - pair.width) / 2.0).clamp(0.0, size.width);
        pair.paint(canvas, Offset(x, y));
      } else {
        final progress = (curSec - item.time) / windowSec;
        final totalTravel = size.width + pair.width;
        final x = size.width - progress * totalTravel;
        if (x > size.width || x + pair.width < 0) continue;
        pair.paint(canvas, Offset(x, y));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuCanvasPainter oldDelegate) =>
      oldDelegate.sortedItems != sortedItems ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.maxVisibleItems != maxVisibleItems ||
      oldDelegate.displayArea != displayArea ||
      oldDelegate.speedMultiplier != speedMultiplier ||
      oldDelegate.colorMode != colorMode;
}
