import 'package:flutter/material.dart';
import '../../core/dsl/dsl_hiker_provider_invoker.dart';
import '../components/hiker_image.dart';

/// 共享 DSL 图标组件：自动识别 `http(s)://`、`hiker://images/` 与 `data:image/` 图片图标，否则渲染标准矢量图标
class DslIconOrImage extends StatelessWidget {
  final String? rawIcon;
  final IconData fallbackIcon;
  final double size;
  final Color? color;
  final BorderRadius? borderRadius;

  const DslIconOrImage({
    super.key,
    required this.rawIcon,
    required this.fallbackIcon,
    this.size = 18,
    this.color,
    this.borderRadius,
  });

  static bool isImageSource(String? raw) => DslHikerProviderInvoker.isImageUrl(raw);

  @override
  Widget build(BuildContext context) {
    final trimmed = (rawIcon ?? '').trim();
    if (!isImageSource(trimmed)) {
      return Icon(fallbackIcon, size: size, color: color);
    }
    final radius = borderRadius ?? BorderRadius.circular(size * 0.28);
    final fallback = Icon(fallbackIcon, size: size, color: color);
    return HikerImage(
      imageUrl: trimmed,
      width: size,
      height: size,
      fit: BoxFit.cover,
      borderRadius: radius,
      placeholder: fallback,
      errorWidget: fallback,
    );
  }
}
