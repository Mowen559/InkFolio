import 'package:flutter/material.dart';
import '../../core/player/danmaku_service.dart';

/// 高性能弹幕渲染视图图层 (60fps 轨道式丝滑滚动 + 阴影防反色)
class DanmakuView extends StatelessWidget {
  final List<DanmakuItem> danmakuList;
  final Duration currentPosition;
  final bool enabled;
  final double opacity;
  final double fontSize;

  const DanmakuView({
    super.key,
    required this.danmakuList,
    required this.currentPosition,
    this.enabled = true,
    this.opacity = 0.85,
    this.fontSize = 15.0,
  });

  @override
  Widget build(BuildContext context) {
    if (!enabled || danmakuList.isEmpty) return const SizedBox.shrink();

    final curSec = currentPosition.inMilliseconds / 1000.0;
    final screenWidth = MediaQuery.of(context).size.width;

    // 筛选当前 6 秒时间窗口内活跃的弹幕
    final activeItems = danmakuList.where((d) {
      return curSec >= d.time && curSec <= (d.time + 6.0);
    }).toList();

    if (activeItems.isEmpty) return const SizedBox.shrink();

    const trackCount = 8;
    final trackHeight = fontSize + 8.0;

    return IgnorePointer(
      child: Opacity(
        opacity: opacity.clamp(0.0, 1.0),
        child: Stack(
          children: activeItems.map((item) {
            // 计算屏幕 X 轴坐标 (从右至左匀速 6 秒)
            final progress = (curSec - item.time) / 6.0;
            final x = screenWidth - progress * (screenWidth + item.text.length * fontSize);

            // 分配轨道
            final trackIndex = (item.text.hashCode.abs()) % trackCount;
            final y = 20.0 + trackIndex * trackHeight;

            return Positioned(
              left: x,
              top: y,
              child: Text(
                item.text,
                style: TextStyle(
                  color: item.color,
                  fontSize: fontSize,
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
    );
  }
}
