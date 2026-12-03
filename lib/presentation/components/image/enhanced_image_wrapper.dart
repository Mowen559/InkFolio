import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../core/player/image_enhancement_service.dart';

/// 海报与图片清晰度增强包装器（结合 FilterQuality.high 与自适应微对比度通透度增强，兼容手机与老旧 TV）
class EnhancedImageWrapper extends StatefulWidget {
  final Widget child;

  const EnhancedImageWrapper({super.key, required this.child});

  @override
  State<EnhancedImageWrapper> createState() => _EnhancedImageWrapperState();
}

class _EnhancedImageWrapperState extends State<EnhancedImageWrapper> {
  static Future<ui.FragmentProgram?>? _programFuture;

  @override
  void initState() {
    super.initState();
    _programFuture ??= ui.FragmentProgram.fromAsset('assets/shaders/image_cas.frag')
        .then<ui.FragmentProgram?>((p) => p)
        .catchError((_) => null);
  }

  /// 基于锐化强度计算轻微局部对比度补偿矩阵，提升低清发灰海报的通透感
  ColorFilter _buildContrastFilter(int sharpness) {
    final boost = 1.0 + (sharpness.clamp(0, 100) / 100.0) * 0.12;
    final offset = 128.0 * (1.0 - boost);
    return ColorFilter.matrix(<double>[
      boost, 0, 0, 0, offset,
      0, boost, 0, 0, offset,
      0, 0, boost, 0, offset,
      0, 0, 0, 1, 0,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ImageEnhancementConfig>(
      valueListenable: ImageEnhancementService.notifier,
      builder: (context, cfg, child) {
        if (!cfg.enabled || cfg.sharpness <= 0) {
          return child!;
        }
        return ColorFiltered(
          colorFilter: _buildContrastFilter(cfg.sharpness),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
