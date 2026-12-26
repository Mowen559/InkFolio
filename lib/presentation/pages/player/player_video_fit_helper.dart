import 'package:flutter/material.dart';

/// 播放器画面比例模式元数据（单一事实源）
class PlayerFitModeOption {
  final BoxFit fit;
  final String label;
  final String osdText;

  const PlayerFitModeOption({
    required this.fit,
    required this.label,
    required this.osdText,
  });
}

/// 播放器画面自适应与双指自由缩放纯函数助手
///
/// 对标 MX Player / VLC / mpvKt / Kazumi：
/// - `BoxFit.contain`（自适应）：等比缩放，保证宽或高至少有一边充满屏幕且零裁切零畸变；
/// - `BoxFit.cover`（铺满裁剪）：等比填满视口，裁剪溢出边缘；
/// - `BoxFit.fitWidth`（宽度充满）与 `BoxFit.fitHeight`（高度充满）：单轴精确贴合；
/// - `BoxFit.fill`（强制拉伸）：忽略比例强行铺满。
class PlayerVideoFitHelper {
  PlayerVideoFitHelper._();

  static const double minScale = 1.0;
  static const double maxScale = 3.0;
  static const double rubberMinScale = 0.85;
  static const double rubberMaxScale = 3.2;
  static const double snapThreshold = 0.05;
  static const double zoomedThreshold = 1.01;

  static const List<PlayerFitModeOption> options = [
    PlayerFitModeOption(
      fit: BoxFit.contain,
      label: '自适应',
      osdText: '自适应（单边充满，无裁切）',
    ),
    PlayerFitModeOption(
      fit: BoxFit.cover,
      label: '铺满裁剪',
      osdText: '铺满裁剪消除黑边',
    ),
    PlayerFitModeOption(
      fit: BoxFit.fitWidth,
      label: '宽度充满',
      osdText: '宽度充满',
    ),
    PlayerFitModeOption(
      fit: BoxFit.fitHeight,
      label: '高度充满',
      osdText: '高度充满',
    ),
    PlayerFitModeOption(
      fit: BoxFit.fill,
      label: '强制拉伸',
      osdText: '强制拉伸',
    ),
  ];

  static PlayerFitModeOption optionOf(BoxFit fit) {
    for (final opt in options) {
      if (opt.fit == fit) return opt;
    }
    return options.first;
  }

  static String labelOf(BoxFit fit) => optionOf(fit).label;

  static String osdLabelOf(BoxFit fit) => optionOf(fit).osdText;

  static BoxFit nextMode(BoxFit current) {
    final idx = options.indexWhere((o) => o.fit == current);
    if (idx == -1 || idx >= options.length - 1) return options.first.fit;
    return options[idx + 1].fit;
  }

  static bool isZoomed(double scale) => scale > zoomedThreshold;

  static double clampInteractiveScale(double scale) {
    if (!scale.isFinite) return minScale;
    return scale.clamp(rubberMinScale, rubberMaxScale).toDouble();
  }

  /// 松手吸附：在 `[0.85, 1.05]` 内磁吸复位为 `1.0x`，否则限幅在 `[1.0, 3.0]`
  static double settleScale(double scale) {
    if (!scale.isFinite || scale <= minScale + snapThreshold) return minScale;
    return scale.clamp(minScale, maxScale).toDouble();
  }

  /// 将平移偏移钳制在 `(scale - 1) * dim / 2` 内，防止画面边缘脱离视口露出黑底
  static Offset clampPanOffset(Offset offset, double scale, Size viewport) {
    if (scale <= minScale || viewport.width <= 0 || viewport.height <= 0) {
      return Offset.zero;
    }
    final maxX = ((scale - 1.0) * viewport.width) / 2.0;
    final maxY = ((scale - 1.0) * viewport.height) / 2.0;
    final dx = offset.dx.isFinite ? offset.dx.clamp(-maxX, maxX).toDouble() : 0.0;
    final dy = offset.dy.isFinite ? offset.dy.clamp(-maxY, maxY).toDouble() : 0.0;
    return Offset(dx, dy);
  }

  /// 以双指中心为锚点计算缩放与双指平移后的偏移量
  static Offset computeFocalPan({
    required Offset startPan,
    required Offset startFocal,
    required Offset currentFocal,
    required double startScale,
    required double nextScale,
    required Size viewport,
  }) {
    if (startScale <= 0 || nextScale <= minScale) return Offset.zero;
    final center = Offset(viewport.width / 2.0, viewport.height / 2.0);
    final fc0 = startFocal - center;
    final fc = currentFocal - center;
    final ratio = nextScale / startScale;
    final raw = fc - (fc0 - startPan) * ratio;
    return clampPanOffset(raw, nextScale, viewport);
  }

  /// 构造中心锚点的 `scale` + `pan` 变换矩阵（无 deprecated API 依赖）
  static Matrix4 buildTransformMatrix(double scale, Offset pan) {
    if ((scale - 1.0).abs() < 0.0001 && pan == Offset.zero) {
      return Matrix4.identity();
    }
    return Matrix4.diagonal3Values(scale, scale, 1.0)
      ..setTranslationRaw(pan.dx, pan.dy, 0.0);
  }

  static String formatZoomOsd(double scale) {
    final settled = scale <= minScale + 0.01 ? minScale : scale;
    if (settled <= minScale) return '自适应 1.0x';
    return '缩放 ${settled.toStringAsFixed(1)}x';
  }
}

/// 播放器双指缩放与平移会话控制器（集中持有状态，避免污染主页面字段）
class PlayerPinchZoomController {
  final Set<int> activePointers = <int>{};
  double scale = PlayerVideoFitHelper.minScale;
  Offset pan = Offset.zero;

  double _pinchStartScale = PlayerVideoFitHelper.minScale;
  Offset _pinchStartPan = Offset.zero;
  Offset _pinchStartFocal = Offset.zero;
  double _pinchInitialRawScale = 1.0;

  bool get isZoomed => PlayerVideoFitHelper.isZoomed(scale);

  bool get hasMultiTouch => activePointers.length >= 2;

  void beginPinch(Offset focalPoint, double rawScale) {
    _pinchStartScale = scale;
    _pinchStartPan = pan;
    _pinchStartFocal = focalPoint;
    _pinchInitialRawScale = rawScale > 0.001 ? rawScale : 1.0;
  }

  void updatePinch({
    required Offset currentFocal,
    required double rawScale,
    required Size viewport,
  }) {
    final ratio = rawScale / (_pinchInitialRawScale > 0.001 ? _pinchInitialRawScale : 1.0);
    final nextScale = PlayerVideoFitHelper.clampInteractiveScale(_pinchStartScale * ratio);
    scale = nextScale;
    pan = PlayerVideoFitHelper.computeFocalPan(
      startPan: _pinchStartPan,
      startFocal: _pinchStartFocal,
      currentFocal: currentFocal,
      startScale: _pinchStartScale,
      nextScale: nextScale,
      viewport: viewport,
    );
  }

  double endPinch(Size viewport) {
    final settled = PlayerVideoFitHelper.settleScale(scale);
    scale = settled;
    pan = settled <= PlayerVideoFitHelper.minScale
        ? Offset.zero
        : PlayerVideoFitHelper.clampPanOffset(pan, settled, viewport);
    _pinchInitialRawScale = 1.0;
    return settled;
  }

  void panBy(Offset delta, Size viewport) {
    if (!isZoomed) return;
    pan = PlayerVideoFitHelper.clampPanOffset(pan + delta, scale, viewport);
  }

  void clampPan(Size viewport) {
    pan = PlayerVideoFitHelper.clampPanOffset(pan, scale, viewport);
  }

  bool reset() {
    final changed = (scale - PlayerVideoFitHelper.minScale).abs() > 0.001 || pan != Offset.zero;
    scale = PlayerVideoFitHelper.minScale;
    pan = Offset.zero;
    _pinchInitialRawScale = 1.0;
    return changed;
  }
}

/// 缩放态下显示的轻量浮动复位胶囊
class PlayerZoomResetPill extends StatelessWidget {
  final double scale;
  final VoidCallback onReset;

  const PlayerZoomResetPill({
    super.key,
    required this.scale,
    required this.onReset,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withOpacity(0.62),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        key: const ValueKey('player-zoom-reset-pill'),
        borderRadius: BorderRadius.circular(20),
        onTap: onReset,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white24),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.zoom_in_rounded, color: Colors.white, size: 15),
              const SizedBox(width: 5),
              Text(
                '缩放 ${scale.toStringAsFixed(1)}x · 重置',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
