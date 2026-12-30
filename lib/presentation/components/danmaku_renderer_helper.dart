import 'dart:collection';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../core/config/danmaku_preferences.dart';
import '../../core/kernel/font_asset_registry.dart';
import '../../core/player/danmaku_service.dart';

/// 双层描边弹幕绘制器对（优先绘制异步预渲染的 `ui.Image` 贴图，就绪前回退双层 `TextPainter`）
class DanmakuPainterPair {
  final TextPainter stroke;
  final TextPainter fill;
  ui.Image? bitmap;
  double bitmapScale = 1.0;
  bool _rasterizing = false;
  bool _disposed = false;
  double get width => fill.width;
  double get height => fill.height;

  DanmakuPainterPair({required this.stroke, required this.fill});

  bool get hasBitmap => bitmap != null && !_disposed;

  void scheduleRasterize(double dpr) {
    if (_disposed || _rasterizing || bitmap != null) return;
    final w = fill.width;
    final h = fill.height;
    if (w <= 0 || h <= 0 || !w.isFinite || !h.isFinite) return;
    final scale = (dpr.isFinite ? dpr : 1.0).clamp(1.0, 2.5).toDouble();
    final pxW = (w * scale).ceil() + 4;
    final pxH = (h * scale).ceil() + 4;
    if (pxW <= 0 || pxH <= 0 || pxW > 2048 || pxH > 256) return;
    _rasterizing = true;
    try {
      final recorder = ui.PictureRecorder();
      final recCanvas = Canvas(recorder);
      recCanvas.scale(scale);
      const pad = Offset(1.0, 1.0);
      stroke.paint(recCanvas, pad);
      fill.paint(recCanvas, pad);
      final picture = recorder.endRecording();
      picture.toImage(pxW, pxH).then((img) {
        picture.dispose();
        if (_disposed) { img.dispose(); return; }
        bitmap = img;
        bitmapScale = scale;
      }).catchError((_) {
        picture.dispose();
      }).whenComplete(() => _rasterizing = false);
    } catch (_) {
      _rasterizing = false;
    }
  }

  void paint(Canvas canvas, Offset offset) {
    if (_disposed) return;
    final img = bitmap;
    if (img != null) {
      final src = Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble());
      final dst = Rect.fromLTWH(offset.dx - 1.0, offset.dy - 1.0, img.width / bitmapScale, img.height / bitmapScale);
      canvas.drawImageRect(img, src, dst, _bitmapPaint);
      return;
    }
    stroke.paint(canvas, offset);
    fill.paint(canvas, offset);
  }

  static final Paint _bitmapPaint = Paint()..filterQuality = FilterQuality.low;

  void dispose() {
    _disposed = true;
    bitmap?.dispose();
    bitmap = null;
    stroke.dispose();
    fill.dispose();
  }
}

/// 弹幕色彩护眼映射与 LRU 位图精灵 / 双层 TextPainter 缓存（确定性释放原生 Image/Paragraph）
class DanmakuPainterCache {
  static const int _maxEntries = 320;
  final LinkedHashMap<String, DanmakuPainterPair> _cache = LinkedHashMap();
  int _lastPrewarmMs = -1000;

  int get length => _cache.length;

  /// 在绘制窗口前限频预热未来 1.5s 待入场弹幕（避免 `paint()` 阶段突发 `layout()`）
  void prewarmWindow({
    required List<DanmakuItem> sortedItems,
    required double curSec,
    required int nowMs,
    required double fontSize,
    required DanmakuColorMode colorMode,
    required double opacity,
    required double dpr,
    double lookaheadSec = 1.5,
    int maxBatch = 16,
  }) {
    if (sortedItems.isEmpty || (nowMs - _lastPrewarmMs) < 300) return;
    _lastPrewarmMs = nowMs;
    int low = 0, high = sortedItems.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (sortedItems[mid].time < curSec) { low = mid + 1; } else { high = mid; }
    }
    final endSec = curSec + lookaheadSec;
    int warmed = 0;
    for (int i = low; i < sortedItems.length && warmed < maxBatch; i++) {
      final it = sortedItems[i];
      if (it.time > endSec) break;
      final pair = obtain(item: it, fontSize: fontSize, colorMode: colorMode, opacity: opacity, dpr: dpr);
      pair.scheduleRasterize(dpr);
      warmed++;
    }
  }

  void clear() {
    for (final pair in _cache.values) {
      pair.dispose();
    }
    _cache.clear();
  }

  /// 快速估算文本宽度（零 `TextPainter.layout()`，用于数千条弹幕的毫秒级轨道预分配）
  static double estimateTextWidth(String text, double fontSize) {
    var width = 8.0;
    for (var i = 0; i < text.length; i++) {
      final code = text.codeUnitAt(i);
      width += code > 127 ? fontSize * 1.02 : fontSize * 0.56;
    }
    return width;
  }

  /// 根据色彩风格将高饱和荧光色柔化或统一为纯白，避免大屏暗场刺眼
  static Color resolveEffectiveColor(Color raw, DanmakuColorMode mode) {
    if (mode == DanmakuColorMode.white) return const Color(0xFFF5F7FA);
    if (mode == DanmakuColorMode.original) return raw;

    final hsv = HSVColor.fromColor(raw);
    if (hsv.saturation < 0.12 && hsv.value > 0.72) {
      return const Color(0xFFF8FAFC);
    }
    return HSVColor.fromAHSV(
      hsv.alpha,
      hsv.hue,
      hsv.saturation.clamp(0.0, 0.56).toDouble(),
      hsv.value.clamp(0.80, 0.94).toDouble(),
    ).toColor();
  }

  static String buildCacheKey({
    required Color effectiveColor,
    required double fontSize,
    required int opacityBucket,
    required double strokeWidthScale,
    required bool textGradient,
    required String fontFamily,
    required String text,
  }) {
    final strokeBucket = (DanmakuPreferences.clampStrokeScale(strokeWidthScale) * 10).round();
    final gradFlag = textGradient ? 1 : 0;
    // ignore: deprecated_member_use
    return '${effectiveColor.value}_${fontSize.toStringAsFixed(1)}_${opacityBucket}_${strokeBucket}_${gradFlag}_${fontFamily}_$text';
  }

  /// 计算弹幕水平坐标（mode 4/5 居中静止，mode 6 逆向自左向右，其余自右向左）
  static double computeDrawX({
    required int rawMode,
    required double canvasWidth,
    required double textWidth,
    required double progress,
  }) {
    if (rawMode == 4 || rawMode == 5) {
      return ((canvasWidth - textWidth) / 2.0).clamp(0.0, canvasWidth);
    }
    final totalTravel = canvasWidth + textWidth;
    return rawMode == 6 ? -textWidth + progress * totalTravel : canvasWidth - progress * totalTravel;
  }

  DanmakuPainterPair obtain({
    required DanmakuItem item,
    required double fontSize,
    required DanmakuColorMode colorMode,
    double opacity = 1.0,
    double dpr = 1.0,
    double? strokeWidthScale,
    bool? textGradient,
    String? fontFamily,
  }) {
    final prefs = DanmakuPreferences.instance;
    final effStrokeScale = DanmakuPreferences.clampStrokeScale(strokeWidthScale ?? prefs.strokeWidthScale);
    final effGradient = textGradient ?? prefs.textGradient;
    final effFont = (fontFamily ?? prefs.fontFamily).trim();
    if (effFont.isNotEmpty && !FontAssetRegistry.instance.isLoaded(effFont)) {
      FontAssetRegistry.instance.ensureFontLoaded(effFont);
    }

    final safeOpacity = (opacity.isFinite ? opacity : 1.0).clamp(0.0, 1.0);
    final opacityBucket = (safeOpacity * 20).round();
    final effectiveColor = resolveEffectiveColor(item.color, colorMode);
    final key = buildCacheKey(
      effectiveColor: effectiveColor,
      fontSize: fontSize,
      opacityBucket: opacityBucket,
      strokeWidthScale: effStrokeScale,
      textGradient: effGradient,
      fontFamily: effFont,
      text: item.text,
    );
    final existing = _cache.remove(key);
    if (existing != null) {
      _cache[key] = existing;
      return existing;
    }

    final baseStroke = (fontSize * 0.14).clamp(1.6, 2.6).toDouble();
    final strokeWidth = baseStroke * effStrokeScale;
    final strokeAlpha = effStrokeScale <= 0.01 ? 0 : (225 * safeOpacity).round().clamp(0, 255);
    final fillColor = effectiveColor.withOpacity(
      (effectiveColor.opacity * safeOpacity).clamp(0.0, 1.0),
    );
    final effectiveFontFamily = effFont.isNotEmpty ? effFont : null;
    final strokePainter = TextPainter(
      text: TextSpan(
        text: item.text,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          fontFamily: effectiveFontFamily,
          foreground: Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeWidth
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.black.withAlpha(strokeAlpha),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final TextStyle fillStyle = effGradient
        ? TextStyle(
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            fontFamily: effectiveFontFamily,
            foreground: Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.lerp(fillColor, Colors.white, 0.28) ?? fillColor,
                  fillColor,
                ],
              ).createShader(Rect.fromLTWH(0, 0, strokePainter.width.clamp(1.0, 4096.0), fontSize * 1.35)),
          )
        : TextStyle(
            color: fillColor,
            fontSize: fontSize,
            fontWeight: FontWeight.w600,
            fontFamily: effectiveFontFamily,
          );

    final fillPainter = TextPainter(
      text: TextSpan(text: item.text, style: fillStyle),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();

    final pair = DanmakuPainterPair(stroke: strokePainter, fill: fillPainter);
    pair.scheduleRasterize(dpr);
    if (_cache.length >= _maxEntries) {
      final evicted = _cache.remove(_cache.keys.first);
      evicted?.dispose();
    }
    _cache[key] = pair;
    return pair;
  }
}

/// 确定性防重叠弹幕轨道调度器（支持滚动防碰撞 + 顶部/底部静止弹幕，避免跳轨与叠字）
class DanmakuTrackScheduler {
  static const double staticDurationSec = 4.0;
  static const double minHorizontalGap = 28.0;

  String _cacheKey = '';
  List<int?> _assignments = const [];

  void invalidate() {
    _cacheKey = '';
    _assignments = const [];
  }

  /// 对已按时间升序排列的弹幕列表预计算每条弹幕的稳定轨道索引；超载冲突返回 null
  List<int?> resolveAssignments({
    required List<DanmakuItem> sortedItems,
    required double screenWidth,
    required double windowSec,
    required int trackCount,
    required double fontSize,
    required DanmakuColorMode colorMode,
    required DanmakuPainterCache painterCache,
  }) {
    if (sortedItems.isEmpty || trackCount <= 0 || screenWidth <= 0) {
      return const [];
    }
    final widthBucket = (screenWidth / 24.0).round();
    final windowBucket = (windowSec * 20.0).round();
    final key = '${identityHashCode(sortedItems)}_${sortedItems.length}_${widthBucket}_${windowBucket}_${trackCount}_${fontSize.round()}';
    if (_cacheKey == key && _assignments.length == sortedItems.length) {
      return _assignments;
    }

    final result = computeAssignments(
      sortedItems: sortedItems,
      screenWidth: screenWidth,
      windowSec: windowSec,
      trackCount: trackCount,
      widthOf: (item) => DanmakuPainterCache.estimateTextWidth(item.text, fontSize),
    );
    _cacheKey = key;
    _assignments = result;
    return result;
  }

  /// 纯函数轨道调度计算（便于单元测试直接校验无重叠契约）
  static List<int?> computeAssignments({
    required List<DanmakuItem> sortedItems,
    required double screenWidth,
    required double windowSec,
    required int trackCount,
    required double Function(DanmakuItem item) widthOf,
  }) {
    if (sortedItems.isEmpty || trackCount <= 0 || screenWidth <= 0 || windowSec <= 0) {
      return List<int?>.filled(sortedItems.length, null);
    }

    final lastScrollTime = List<double>.filled(trackCount, -1e9);
    final lastScrollWidth = List<double>.filled(trackCount, 0.0);
    final topStaticExpire = List<double>.filled(trackCount, -1e9);
    final bottomStaticExpire = List<double>.filled(trackCount, -1e9);
    final assignments = List<int?>.filled(sortedItems.length, null);

    final maxStaticTracks = trackCount <= 8 ? (trackCount < 2 ? trackCount : 2) : (trackCount < 4 ? trackCount : 4);
    final staticTrackLimit = maxStaticTracks;

    for (var i = 0; i < sortedItems.length; i++) {
      final item = sortedItems[i];
      final mode = DanmakuItem.normalizeMode(item.mode);
      if (mode == 5) {
        for (var t = 0; t < staticTrackLimit; t++) {
          if (topStaticExpire[t] <= item.time) {
            topStaticExpire[t] = item.time + staticDurationSec;
            assignments[i] = t;
            break;
          }
        }
        continue;
      }
      if (mode == 4) {
        final minBottomTrack = (trackCount - staticTrackLimit).clamp(0, trackCount - 1);
        for (var t = trackCount - 1; t >= minBottomTrack; t--) {
          if (bottomStaticExpire[t] <= item.time) {
            bottomStaticExpire[t] = item.time + staticDurationSec;
            assignments[i] = t;
            break;
          }
        }
        continue;
      }

      final currW = widthOf(item);
      for (var t = 0; t < trackCount; t++) {
        final prevT = lastScrollTime[t];
        if (prevT < -1e8) {
          lastScrollTime[t] = item.time;
          lastScrollWidth[t] = currW;
          assignments[i] = t;
          break;
        }
        final dt = item.time - prevT;
        if (dt >= windowSec) {
          lastScrollTime[t] = item.time;
          lastScrollWidth[t] = currW;
          assignments[i] = t;
          break;
        }
        final prevW = lastScrollWidth[t];
        final prevSpeed = (screenWidth + prevW) / windowSec;
        if (dt * prevSpeed < prevW + minHorizontalGap) continue;

        final currElapsedAtPrevExit = windowSec - dt;
        final currXAtPrevExit =
            screenWidth - currElapsedAtPrevExit * (screenWidth + currW) / windowSec;
        // 前一条弹幕离开左边缘（elapsed=windowSec）时其尾部位于 x=0，故新弹幕左边缘需 >= minHorizontalGap
        if (currXAtPrevExit >= minHorizontalGap) {
          lastScrollTime[t] = item.time;
          lastScrollWidth[t] = currW;
          assignments[i] = t;
          break;
        }
      }
    }
    return assignments;
  }
}
