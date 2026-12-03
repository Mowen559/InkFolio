import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 图片与海报画质修复配置（默认关闭以兼顾低端手机与老 TV 续航及内存）
class ImageEnhancementConfig {
  final bool enabled;
  final int sharpness;
  final bool highQualityScaling;

  const ImageEnhancementConfig({
    this.enabled = false,
    this.sharpness = 45,
    this.highQualityScaling = true,
  });

  ImageEnhancementConfig copyWith({
    bool? enabled,
    int? sharpness,
    bool? highQualityScaling,
  }) {
    return ImageEnhancementConfig(
      enabled: enabled ?? this.enabled,
      sharpness: (sharpness ?? this.sharpness).clamp(0, 100),
      highQualityScaling: highQualityScaling ?? this.highQualityScaling,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'sharpness': sharpness,
        'highQualityScaling': highQualityScaling,
      };

  factory ImageEnhancementConfig.fromJson(Map<String, dynamic> json) {
    return ImageEnhancementConfig(
      enabled: json['enabled'] == true,
      sharpness: (int.tryParse('${json['sharpness'] ?? 45}') ?? 45).clamp(0, 100),
      highQualityScaling: json['highQualityScaling'] != false,
    );
  }
}

/// 全局海报/图片画质修复配置持久化与响应式通知服务
class ImageEnhancementService {
  ImageEnhancementService._();

  static const String storageKey = 'image_enhancement_v1';
  static final ValueNotifier<ImageEnhancementConfig> notifier =
      ValueNotifier<ImageEnhancementConfig>(const ImageEnhancementConfig());

  static Future<ImageEnhancementConfig> loadConfig() async {
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final cfg = ImageEnhancementConfig.fromJson(Map<String, dynamic>.from(decoded));
          notifier.value = cfg;
          return cfg;
        }
      }
    } catch (_) {}
    const def = ImageEnhancementConfig();
    notifier.value = def;
    return def;
  }

  static Future<ImageEnhancementConfig> saveConfig(ImageEnhancementConfig config) async {
    final normalized = config.copyWith();
    notifier.value = normalized;
    try {
      await AppDatabase.instance.putVar(storageKey, jsonEncode(normalized.toJson()));
    } catch (_) {}
    return normalized;
  }

  static Future<ImageEnhancementConfig> resetConfig() =>
      saveConfig(const ImageEnhancementConfig());
}
