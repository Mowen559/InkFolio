import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 摸鱼小窗持久化尺寸与位置模型（纯 16:9 约束）
class SlackerMiniBounds {
  final int width;
  final int height;
  final int? x;
  final int? y;
  final bool isLogical;

  const SlackerMiniBounds({
    required this.width,
    required this.height,
    this.x,
    this.y,
    this.isLogical = true,
  });

  factory SlackerMiniBounds.defaults() => const SlackerMiniBounds(
        width: SlackerMiniWindowPrefs.defaultWidth,
        height: SlackerMiniWindowPrefs.defaultHeight,
        isLogical: true,
      );

  Map<String, dynamic> toJson() => {
        'width': width,
        'height': height,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
        'isLogical': isLogical,
      };

  factory SlackerMiniBounds.fromJson(Map<String, dynamic> json) {
    final rawW = (json['width'] as num?)?.round() ??
        SlackerMiniWindowPrefs.defaultWidth;
    final rawH = (json['height'] as num?)?.round();
    final x = (json['x'] as num?)?.round();
    final y = (json['y'] as num?)?.round();
    final isLogical = json['isLogical'] is bool
        ? json['isLogical'] as bool
        : (x == null && y == null);
    return SlackerMiniWindowPrefs.normalizeBounds(
      width: rawW,
      height: rawH,
      x: x,
      y: y,
      isLogical: isLogical,
    );
  }
}

/// 摸鱼小窗持久化偏好读写（通过 AppDatabase 变量表存储，单测未初始化 DB 时安全降级）
class SlackerMiniWindowPrefs {
  static const String boundsStorageKey = '__slacker_mini_bounds_v1__';
  static const String opacityStorageKey = '__slacker_mini_opacity_v1__';

  static const int defaultWidth = 360;
  static const int defaultHeight = 203;
  static const int minLogicalWidth = 280;
  static const int minLogicalHeight = 158;
  static const double aspectRatio = 16.0 / 9.0;
  static const double minOpacity = 0.25;
  static const double maxOpacity = 1.0;
  static const double defaultOpacity = 0.95;

  const SlackerMiniWindowPrefs();

  static double clampOpacity(double opacity) {
    if (opacity.isNaN || opacity.isInfinite) return defaultOpacity;
    return opacity.clamp(minOpacity, maxOpacity).toDouble();
  }

  static int snapHeightForWidth(int width) {
    final safeW = width.clamp(minLogicalWidth, 3840);
    return (safeW / aspectRatio).round().clamp(minLogicalHeight, 2160);
  }

  static SlackerMiniBounds normalizeBounds({
    required int width,
    int? height,
    int? x,
    int? y,
    bool isLogical = true,
  }) {
    final safeW = width.clamp(minLogicalWidth, 3840);
    final snappedH = snapHeightForWidth(safeW);
    return SlackerMiniBounds(
      width: safeW,
      height: snappedH,
      x: x,
      y: y,
      isLogical: isLogical,
    );
  }

  Future<SlackerMiniBounds> loadBounds() async {
    if (!AppDatabase.isInitialized) {
      return SlackerMiniBounds.defaults();
    }
    try {
      final raw = await AppDatabase.instance.getVar(boundsStorageKey);
      if (raw == null || raw.trim().isEmpty) {
        return SlackerMiniBounds.defaults();
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SlackerMiniBounds.fromJson(decoded);
      }
      if (decoded is Map) {
        return SlackerMiniBounds.fromJson(
          decoded.map((k, v) => MapEntry(k.toString(), v)),
        );
      }
    } catch (e) {
      debugPrint('[SlackerMiniPrefs] 读取窗口记忆失败: $e');
    }
    return SlackerMiniBounds.defaults();
  }

  Future<void> saveBounds(SlackerMiniBounds bounds) async {
    if (!AppDatabase.isInitialized) return;
    try {
      await AppDatabase.instance.putVar(
        boundsStorageKey,
        jsonEncode(bounds.toJson()),
      );
    } catch (e) {
      debugPrint('[SlackerMiniPrefs] 保存窗口记忆失败: $e');
    }
  }

  Future<double> loadOpacity() async {
    if (!AppDatabase.isInitialized) return defaultOpacity;
    try {
      final raw = await AppDatabase.instance.getVar(opacityStorageKey);
      if (raw == null || raw.trim().isEmpty) return defaultOpacity;
      final parsed = double.tryParse(raw.trim());
      if (parsed == null) return defaultOpacity;
      return clampOpacity(parsed);
    } catch (e) {
      debugPrint('[SlackerMiniPrefs] 读取透明度失败: $e');
      return defaultOpacity;
    }
  }

  Future<void> saveOpacity(double opacity) async {
    if (!AppDatabase.isInitialized) return;
    try {
      await AppDatabase.instance.putVar(
        opacityStorageKey,
        clampOpacity(opacity).toStringAsFixed(2),
      );
    } catch (e) {
      debugPrint('[SlackerMiniPrefs] 保存透明度失败: $e');
    }
  }
}
