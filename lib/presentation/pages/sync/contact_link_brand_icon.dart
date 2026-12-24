import 'package:flutter/material.dart';
import '../../../core/config/community_support_links.dart';

/// 联系渠道品牌图标（QQ / GitHub / TG 零外依赖矢量绘制，兼容离线与 TV/桌面端）
class ContactLinkBrandIcon extends StatelessWidget {
  final CommunityLinkItem item;
  final double size;
  final Color? colorOverride;

  const ContactLinkBrandIcon({
    super.key,
    required this.item,
    this.size = 20,
    this.colorOverride,
  });

  static Color accentColorFor(CommunityLinkItem item) {
    final key = (item.iconType.isNotEmpty ? item.iconType : item.id).toLowerCase();
    return switch (key) {
      'qq_channel' || 'qq' => const Color(0xFF12B7F5),
      'desktop_releases' || 'seacloud_repo' || 'github' => const Color(0xFF24292F),
      'telegram' || 'tg' => const Color(0xFF229ED9),
      'bilibili' => Colors.pinkAccent,
      _ => Colors.teal,
    };
  }

  /// 深色主题下保证 GitHub 等深色图标具备充足对比度
  static Color effectiveColorFor(CommunityLinkItem item, bool isDark) {
    final accent = accentColorFor(item);
    final key = (item.iconType.isNotEmpty ? item.iconType : item.id).toLowerCase();
    if (isDark && (key == 'desktop_releases' || key == 'seacloud_repo' || key == 'github')) {
      return const Color(0xFFE6EDF3);
    }
    return accent;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final color = colorOverride ?? effectiveColorFor(item, isDark);
    final key = (item.iconType.isNotEmpty ? item.iconType : item.id).toLowerCase();

    return switch (key) {
      'qq_channel' || 'qq' => CustomPaint(
          size: Size.square(size),
          painter: _QqIconPainter(color),
        ),
      'desktop_releases' || 'seacloud_repo' || 'github' => CustomPaint(
          size: Size.square(size),
          painter: _GitHubIconPainter(color),
        ),
      'telegram' || 'tg' => Icon(Icons.send_rounded, size: size, color: color),
      'bilibili' => Icon(Icons.ondemand_video_rounded, size: size, color: color),
      _ => Icon(Icons.public_rounded, size: size, color: color),
    };
  }
}

class _QqIconPainter extends CustomPainter {
  final Color color;
  const _QqIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // 企鹅头部与身体轮廓
    canvas.drawOval(Rect.fromLTWH(w * 0.24, h * 0.08, w * 0.52, h * 0.44), fill);
    canvas.drawOval(Rect.fromLTWH(w * 0.19, h * 0.34, w * 0.62, h * 0.50), fill);
    // 左右翅膀
    canvas.drawOval(Rect.fromLTWH(w * 0.08, h * 0.42, w * 0.20, h * 0.34), fill);
    canvas.drawOval(Rect.fromLTWH(w * 0.72, h * 0.42, w * 0.20, h * 0.34), fill);
    // 双脚
    canvas.drawOval(Rect.fromLTWH(w * 0.24, h * 0.78, w * 0.22, h * 0.14), fill);
    canvas.drawOval(Rect.fromLTWH(w * 0.54, h * 0.78, w * 0.22, h * 0.14), fill);

    // 眼白与瞳孔
    final eyeWhite = Paint()..color = Colors.white..isAntiAlias = true;
    final pupil = Paint()..color = const Color(0xFF1F2328)..isAntiAlias = true;
    canvas.drawOval(Rect.fromLTWH(w * 0.34, h * 0.20, w * 0.12, h * 0.16), eyeWhite);
    canvas.drawOval(Rect.fromLTWH(w * 0.54, h * 0.20, w * 0.12, h * 0.16), eyeWhite);
    canvas.drawCircle(Offset(w * 0.41, h * 0.28), w * 0.038, pupil);
    canvas.drawCircle(Offset(w * 0.59, h * 0.28), w * 0.038, pupil);

    // 嘴部与围巾高光
    final beak = Paint()..color = const Color(0xFFFFB000)..isAntiAlias = true;
    canvas.drawOval(Rect.fromLTWH(w * 0.40, h * 0.35, w * 0.20, h * 0.10), beak);
    final scarf = Paint()..color = const Color(0xFFE53935)..isAntiAlias = true;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * 0.25, h * 0.44, w * 0.50, h * 0.09),
        Radius.circular(w * 0.045),
      ),
      scarf,
    );
    // 肚皮留白
    canvas.drawOval(Rect.fromLTWH(w * 0.31, h * 0.53, w * 0.38, h * 0.27), eyeWhite);
  }

  @override
  bool shouldRepaint(covariant _QqIconPainter oldDelegate) => oldDelegate.color != color;
}

class _GitHubIconPainter extends CustomPainter {
  final Color color;
  const _GitHubIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    final path = Path()
      ..moveTo(12 * s, 2 * s)
      ..cubicTo(6.48 * s, 2 * s, 2 * s, 6.58 * s, 2 * s, 12.22 * s)
      ..cubicTo(2 * s, 16.73 * s, 4.87 * s, 20.56 * s, 8.84 * s, 21.91 * s)
      ..cubicTo(9.34 * s, 22.0 * s, 9.52 * s, 21.69 * s, 9.52 * s, 21.42 * s)
      ..cubicTo(9.52 * s, 21.18 * s, 9.51 * s, 20.54 * s, 9.51 * s, 19.69 * s)
      ..cubicTo(6.73 * s, 20.31 * s, 6.14 * s, 18.32 * s, 6.14 * s, 18.32 * s)
      ..cubicTo(5.68 * s, 17.13 * s, 5.03 * s, 16.82 * s, 5.03 * s, 16.82 * s)
      ..cubicTo(4.12 * s, 16.19 * s, 5.1 * s, 16.2 * s, 5.1 * s, 16.2 * s)
      ..cubicTo(6.1 * s, 16.27 * s, 6.63 * s, 17.25 * s, 6.63 * s, 17.25 * s)
      ..cubicTo(7.52 * s, 18.8 * s, 8.97 * s, 18.35 * s, 9.54 * s, 18.09 * s)
      ..cubicTo(9.63 * s, 17.43 * s, 9.89 * s, 16.98 * s, 10.17 * s, 16.73 * s)
      ..cubicTo(7.95 * s, 16.47 * s, 5.62 * s, 15.6 * s, 5.62 * s, 11.7 * s)
      ..cubicTo(5.62 * s, 10.59 * s, 6.01 * s, 9.68 * s, 6.65 * s, 8.97 * s)
      ..cubicTo(6.55 * s, 8.71 * s, 6.2 * s, 7.67 * s, 6.75 * s, 6.27 * s)
      ..cubicTo(6.75 * s, 6.27 * s, 7.59 * s, 6.0 * s, 9.5 * s, 7.31 * s)
      ..cubicTo(10.3 * s, 7.08 * s, 11.15 * s, 6.97 * s, 12.0 * s, 6.97 * s)
      ..cubicTo(12.85 * s, 6.97 * s, 13.7 * s, 7.08 * s, 14.5 * s, 7.31 * s)
      ..cubicTo(16.41 * s, 6.0 * s, 17.25 * s, 6.27 * s, 17.25 * s, 6.27 * s)
      ..cubicTo(17.8 * s, 7.67 * s, 17.45 * s, 8.71 * s, 17.35 * s, 8.97 * s)
      ..cubicTo(17.99 * s, 9.68 * s, 18.38 * s, 10.59 * s, 18.38 * s, 11.7 * s)
      ..cubicTo(18.38 * s, 15.61 * s, 16.04 * s, 16.47 * s, 13.82 * s, 16.72 * s)
      ..cubicTo(14.18 * s, 17.04 * s, 14.5 * s, 17.65 * s, 14.5 * s, 18.6 * s)
      ..cubicTo(14.5 * s, 19.96 * s, 14.49 * s, 21.05 * s, 14.49 * s, 21.42 * s)
      ..cubicTo(14.49 * s, 21.69 * s, 14.67 * s, 22.01 * s, 15.17 * s, 21.91 * s)
      ..cubicTo(19.14 * s, 20.56 * s, 22.0 * s, 16.73 * s, 22.0 * s, 12.22 * s)
      ..cubicTo(22.0 * s, 6.58 * s, 17.52 * s, 2.0 * s, 12.0 * s, 2.0 * s)
      ..close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _GitHubIconPainter oldDelegate) => oldDelegate.color != color;
}
