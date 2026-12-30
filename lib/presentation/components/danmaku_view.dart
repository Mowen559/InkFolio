import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import '../../core/config/danmaku_preferences.dart';
import '../../core/kernel/font_asset_registry.dart';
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
  final double playbackRate;
  final double topSafeInset;
  final double bottomSafeInset;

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
    this.playbackRate = 1.0,
    this.topSafeInset = 0.0,
    this.bottomSafeInset = 0.0,
  });

  static const List<double> displayAreaPresets = <double>[0.25, 0.5, 0.75, 1.0];

  @visibleForTesting
  static ({int trackCount, double topPad, double maxBottom}) computeTrackLayout({
    required double canvasHeight,
    required double fontSize,
    required double displayArea,
    double topSafeInset = 0.0,
    double bottomSafeInset = 0.0,
  }) {
    if (canvasHeight <= 0 || !canvasHeight.isFinite) {
      return (trackCount: 0, topPad: 0.0, maxBottom: 0.0);
    }
    final normalizedArea = (displayArea.isFinite ? displayArea : 1.0).clamp(0.25, 1.0);
    final baseTopPad = canvasHeight < 220 ? 8.0 : 18.0;
    final topPad = math.max(baseTopPad, topSafeInset.isFinite ? topSafeInset.clamp(0.0, canvasHeight * 0.45) : 0.0);
    final safeBottom = bottomSafeInset.isFinite ? bottomSafeInset.clamp(0.0, canvasHeight * 0.45) : 0.0;
    final available = (canvasHeight - topPad - safeBottom).clamp(0.0, canvasHeight);
    final usableHeight = available * normalizedArea;
    final trackHeight = (fontSize + 10.0).clamp(12.0, 80.0);
    final rawTracks = usableHeight <= 0 ? 0 : (usableHeight / trackHeight).floor();
    return (
      trackCount: rawTracks.clamp(0, 20),
      topPad: topPad,
      maxBottom: topPad + usableHeight,
    );
  }

  /// 按画布宽度与速度倍率计算舒适的弹幕飞过屏幕周期（窄屏适配合理速度，宽屏更从容）
  static double resolveWindowSeconds(
    double screenWidth, {
    double speedMultiplier = 1.0,
  }) {
    final double baseSec;
    if (screenWidth <= 0) {
      baseSec = 8.5;
    } else if (screenWidth < 600) {
      baseSec = (screenWidth / 85.0).clamp(4.5, 6.5).toDouble();
    } else {
      baseSec = (screenWidth / 150.0).clamp(7.5, 14.0).toDouble();
    }
    final speed = (speedMultiplier.isFinite ? speedMultiplier : 1.0)
        .clamp(DanmakuPreferences.minSpeed, DanmakuPreferences.maxSpeed)
        .toDouble();
    return baseSec / speed;
  }

  /// 在已按时间升序排列的弹幕列表中通过二分查找提取当前活跃时间窗，并按入场水位线过滤旧滚动弹幕
  static List<int> selectActiveIndices(
    List<DanmakuItem> sortedItems,
    double curSec, {
    double windowSec = 8.5,
    int maxVisible = 48,
    double? minEntryTimeSec,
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
      if (!DanmakuPreferences.instance.isModeVisible(item.mode)) continue;
      final mode = DanmakuItem.normalizeMode(item.mode);
      if (minEntryTimeSec != null && mode != 4 && mode != 5 && item.time < minEntryTimeSec) {
        continue;
      }
      final itemLife = (mode == 4 || mode == 5)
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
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
  int _lastTickPaintMs = 0;
  bool _isAdvancing = false;
  double _smoothSec = 0.0;
  double? _entryWatermarkSec;
  int? _lastWidthBucket;
  bool _appResumed = true;
  int get _minTickIntervalMs => 14;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick);
    DanmakuPreferences.instance.addListener(_onPrefsChanged);
    FontAssetRegistry.instance.addListener(_onFontChanged);
    _rebuildSortedCacheIfNeeded();
    _syncPositionSource(null);
    if (_anchorSec > 0.05) {
      _entryWatermarkSec = _anchorSec;
    }
    _syncTickerState();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _syncTickerState();
  }

  @override
  void didUpdateWidget(covariant DanmakuView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasEmpty = _sortedCache.isEmpty;
    if (oldWidget.fontSize != widget.fontSize || oldWidget.colorMode != widget.colorMode) {
      _painterCache.clear();
      _scheduler.invalidate();
    }
    _rebuildSortedCacheIfNeeded();
    _syncPositionSource(oldWidget);
    if (widget.positionListenable == null &&
        oldWidget.currentPosition != widget.currentPosition) {
      final nextSec = widget.currentPosition.inMilliseconds / 1000.0;
      if ((nextSec - _anchorSec).abs() > 1.2) {
        _entryWatermarkSec = nextSec;
      }
      _anchorSec = nextSec;
      _smoothSec = _anchorSec;
      _paintNotifier.tick();
    }
    if ((!oldWidget.enabled && widget.enabled) || (wasEmpty && _sortedCache.isNotEmpty)) {
      _entryWatermarkSec = _smoothSec;
    }
    _syncTickerState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DanmakuPreferences.instance.removeListener(_onPrefsChanged);
    FontAssetRegistry.instance.removeListener(_onFontChanged);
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

  void _onFontChanged() {
    if (DanmakuPreferences.instance.fontFamily.trim().isNotEmpty) _onPrefsChanged();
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
    if (delta.abs() > 1.2) {
      _entryWatermarkSec = nextSec;
    }
    final rate = widget.playbackRate.isFinite ? widget.playbackRate.clamp(0.25, 4.0) : 1.0;
    _isAdvancing = delta > 0.005 && delta < (0.8 * rate + 0.4);
    _anchorSec = nextSec;
    _anchorClockMs = nowMs;
    if ((_smoothSec - nextSec).abs() > 0.35 || !_isAdvancing) _smoothSec = nextSec;
    if (widget.enabled && _sortedCache.isNotEmpty) {
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
      _painterCache.prewarmWindow(sortedItems: _sortedCache, curSec: nextSec, nowMs: nowMs, fontSize: widget.fontSize, colorMode: widget.colorMode ?? DanmakuPreferences.instance.colorMode, opacity: widget.opacity, dpr: dpr);
    }
    _syncTickerState();
    _paintNotifier.tick();
  }

  void _onTick(Duration _) {
    if (!widget.enabled || _sortedCache.isEmpty || !_appResumed) {
      _ticker.stop();
      return;
    }
    if (!_isAdvancing) {
      _ticker.stop();
      return;
    }
    final nowMs = _clock.elapsedMilliseconds;
    final elapsedMs = nowMs - _anchorClockMs;
    if (elapsedMs > 380) {
      _isAdvancing = false;
      _ticker.stop();
      return;
    }
    if (nowMs - _lastTickPaintMs < _minTickIntervalMs) return;
    final rate = widget.playbackRate.isFinite ? widget.playbackRate.clamp(0.25, 4.0) : 1.0;
    final nextSmooth = _anchorSec + (elapsedMs / 1000.0) * rate;
    if ((nextSmooth - _smoothSec).abs() > 0.008) {
      _lastTickPaintMs = nowMs;
      _smoothSec = nextSmooth;
      _paintNotifier.tick();
    }
  }

  void _syncTickerState() {
    final shouldRun = _appResumed &&
        _isAdvancing &&
        widget.enabled &&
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
    final sorted = alreadySorted
        ? widget.danmakuList
        : (List<DanmakuItem>.of(widget.danmakuList)..sort((a, b) => a.time.compareTo(b.time)));
    _sortedCache = DanmakuItem.dedupeBurstSpam(sorted);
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
        child: CustomPaint(
          size: Size.infinite,
          painter: _DanmakuCanvasPainter(
            repaint: _paintNotifier,
            getCurSec: () => _smoothSec,
            getEntryWatermark: (width) {
              final bucket = (width / 48.0).round();
              if (_lastWidthBucket != null && _lastWidthBucket != bucket) {
                _entryWatermarkSec = _smoothSec;
              }
              _lastWidthBucket = bucket;
              return _entryWatermarkSec;
            },
            sortedItems: _sortedCache,
            opacity: widget.opacity.clamp(0.0, 1.0),
            fontSize: widget.fontSize,
            maxVisibleItems: widget.maxVisibleItems,
            displayArea: widget.displayArea,
            topSafeInset: widget.topSafeInset,
            bottomSafeInset: widget.bottomSafeInset,
            speedMultiplier: effectiveSpeed,
            colorMode: effectiveColorMode,
            painterCache: _painterCache,
            scheduler: _scheduler,
            dpr: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0,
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
  final double? Function(double width) getEntryWatermark;
  final List<DanmakuItem> sortedItems;
  final double opacity;
  final double fontSize;
  final int maxVisibleItems;
  final double displayArea;
  final double topSafeInset;
  final double bottomSafeInset;
  final double speedMultiplier;
  final DanmakuColorMode colorMode;
  final DanmakuPainterCache painterCache;
  final DanmakuTrackScheduler scheduler;
  final double dpr;

  _DanmakuCanvasPainter({
    required Listenable repaint,
    required this.getCurSec,
    required this.getEntryWatermark,
    required this.sortedItems,
    required this.opacity,
    required this.fontSize,
    required this.maxVisibleItems,
    required this.displayArea,
    required this.topSafeInset,
    required this.bottomSafeInset,
    required this.speedMultiplier,
    required this.colorMode,
    required this.painterCache,
    required this.scheduler,
    this.dpr = 1.0,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || sortedItems.isEmpty) return;
    final layout = DanmakuView.computeTrackLayout(
      canvasHeight: size.height,
      fontSize: fontSize,
      displayArea: displayArea,
      topSafeInset: topSafeInset,
      bottomSafeInset: bottomSafeInset,
    );
    if (layout.trackCount <= 0) return;

    final curSec = getCurSec();
    final minEntryTimeSec = getEntryWatermark(size.width);
    final windowSec = DanmakuView.resolveWindowSeconds(
      size.width,
      speedMultiplier: speedMultiplier,
    );
    final activeIndices = DanmakuView.selectActiveIndices(
      sortedItems,
      curSec,
      windowSec: windowSec,
      maxVisible: maxVisibleItems,
      minEntryTimeSec: minEntryTimeSec,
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
        opacity: opacity,
        dpr: dpr,
      );
      final y = layout.topPad + trackIndex * trackHeight;
      if (y + pair.height > layout.maxBottom || y + pair.height > size.height) {
        continue;
      }

      final progress = (curSec - item.time) / windowSec;
      final x = DanmakuPainterCache.computeDrawX(rawMode: item.mode, canvasWidth: size.width, textWidth: pair.width, progress: progress);
      if (x > size.width || x + pair.width < 0) continue;
      pair.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(covariant _DanmakuCanvasPainter oldDelegate) =>
      oldDelegate.sortedItems != sortedItems ||
      oldDelegate.opacity != opacity ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.maxVisibleItems != maxVisibleItems ||
      oldDelegate.displayArea != displayArea ||
      oldDelegate.topSafeInset != topSafeInset ||
      oldDelegate.bottomSafeInset != bottomSafeInset ||
      oldDelegate.speedMultiplier != speedMultiplier ||
      oldDelegate.colorMode != colorMode;
}
