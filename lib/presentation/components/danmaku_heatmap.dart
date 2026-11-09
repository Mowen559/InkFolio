import 'dart:math';
import 'package:flutter/material.dart';
import '../../core/player/danmaku_service.dart';

/// 工业级高能弹幕热度起伏波形组件 (DanmakuHeatmap)
/// 统计弹幕时间分布分桶，生成贝塞尔平滑高能起伏曲线，名场面高潮一目了然
class DanmakuHeatmap extends StatelessWidget {
  final List<DanmakuItem> danmakuList;
  final Duration duration;
  final double height;
  final Color? waveColor;

  const DanmakuHeatmap({
    super.key,
    required this.danmakuList,
    required this.duration,
    this.height = 24.0,
    this.waveColor,
  });

  @override
  Widget build(BuildContext context) {
    if (danmakuList.isEmpty || duration.inSeconds <= 0) {
      return SizedBox(height: height);
    }

    final totalSeconds = duration.inSeconds;
    // 将总时长离散化为 80 个时间分桶
    const bucketCount = 80;
    final List<int> buckets = List.filled(bucketCount, 0);

    for (final d in danmakuList) {
      if (d.time >= 0 && d.time <= totalSeconds) {
        final bucketIndex =
            ((d.time / totalSeconds) * bucketCount).floor().clamp(0, bucketCount - 1);
        buckets[bucketIndex]++;
      }
    }

    final maxDensity = buckets.fold<int>(0, (prev, val) => max(prev, val));
    if (maxDensity <= 0) {
      return SizedBox(height: height);
    }

    // 归一化分桶值 (0.0 ~ 1.0)
    final normalized = buckets.map((count) => count / maxDensity).toList();

    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _HeatmapWavePainter(
          samples: normalized,
          color: waveColor ?? Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

class _HeatmapWavePainter extends CustomPainter {
  final List<double> samples;
  final Color color;

  _HeatmapWavePainter({
    required this.samples,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty) return;

    final width = size.width;
    final height = size.height;
    final step = width / (samples.length - 1);

    final linePath = Path();
    final fillPath = Path();

    linePath.moveTo(0, height - (samples[0] * height * 0.85));
    fillPath.moveTo(0, height);
    fillPath.lineTo(0, height - (samples[0] * height * 0.85));

    // 使用三次贝塞尔曲线进行平滑拟合
    for (int i = 0; i < samples.length - 1; i++) {
      final x0 = i * step;
      final y0 = height - (samples[i] * height * 0.85);
      final x1 = (i + 1) * step;
      final y1 = height - (samples[i + 1] * height * 0.85);

      final cX = (x0 + x1) / 2;
      linePath.cubicTo(cX, y0, cX, y1, x1, y1);
      fillPath.cubicTo(cX, y0, cX, y1, x1, y1);
    }

    fillPath.lineTo(width, height);
    fillPath.close();

    // 绘制底部柔和渐变填充
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          color.withOpacity(0.38),
          color.withOpacity(0.04),
        ],
      ).createShader(Rect.fromLTWH(0, 0, width, height))
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // 绘制顶部高光平滑曲线
    final linePaint = Paint()
      ..color = color.withOpacity(0.7)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(linePath, linePaint);
  }

  @override
  bool shouldRepaint(covariant _HeatmapWavePainter oldDelegate) {
    return oldDelegate.samples != samples || oldDelegate.color != color;
  }
}
