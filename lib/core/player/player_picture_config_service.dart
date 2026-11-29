import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../database/app_database.dart';

/// 播放器画面均衡器参数（对齐 libmpv 属性 `brightness` / `contrast` / `saturation` / `hue` / `gamma`）
class PictureEqConfig {
  final int brightness;
  final int contrast;
  final int saturation;
  final int hue;
  final int gamma;

  const PictureEqConfig({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.hue = 0,
    this.gamma = 0,
  });

  static int _clamp(int v) => v.clamp(-100, 100);

  PictureEqConfig copyWith({
    int? brightness,
    int? contrast,
    int? saturation,
    int? hue,
    int? gamma,
  }) {
    return PictureEqConfig(
      brightness: _clamp(brightness ?? this.brightness),
      contrast: _clamp(contrast ?? this.contrast),
      saturation: _clamp(saturation ?? this.saturation),
      hue: _clamp(hue ?? this.hue),
      gamma: _clamp(gamma ?? this.gamma),
    );
  }

  bool get isDefault =>
      brightness == 0 && contrast == 0 && saturation == 0 && hue == 0 && gamma == 0;

  Map<String, int> toJson() => {
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'hue': hue,
        'gamma': gamma,
      };

  factory PictureEqConfig.fromJson(Map<String, dynamic> json) {
    int parseInt(String key) => _clamp(int.tryParse('${json[key] ?? 0}') ?? 0);
    return PictureEqConfig(
      brightness: parseInt('brightness'),
      contrast: parseInt('contrast'),
      saturation: parseInt('saturation'),
      hue: parseInt('hue'),
      gamma: parseInt('gamma'),
    );
  }

  Map<String, String> toMpvProperties() => {
        'brightness': '$brightness',
        'contrast': '$contrast',
        'saturation': '$saturation',
        'hue': '$hue',
        'gamma': '$gamma',
      };
}

/// 播放器画面增强配置持久化与 MPV 注入服务
class PlayerPictureConfigService {
  PlayerPictureConfigService._();

  static const String storageKey = 'player_picture_eq_v1';

  static Future<PictureEqConfig> loadConfig() async {
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw == null || raw.trim().isEmpty) return const PictureEqConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return PictureEqConfig.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return const PictureEqConfig();
  }

  static Future<PictureEqConfig> saveConfig(PictureEqConfig config) async {
    final normalized = config.copyWith();
    await AppDatabase.instance.putVar(storageKey, jsonEncode(normalized.toJson()));
    return normalized;
  }

  static Future<PictureEqConfig> resetConfig() async {
    const def = PictureEqConfig();
    await AppDatabase.instance.putVar(storageKey, jsonEncode(def.toJson()));
    return def;
  }

  /// 将画面均衡参数安全写入 [Player] 或可测试平台桩对象 (`setProperty(k, v)`)
  static Future<void> applyToPlayer(dynamic player, PictureEqConfig config) async {
    if (player == null) return;
    final dynamic target = player is Player ? (player.platform as dynamic) : player;
    final props = config.toMpvProperties();
    for (final entry in props.entries) {
      try {
        await target.setProperty(entry.key, entry.value);
      } catch (e) {
        debugPrint('[PlayerPicture] 设置 ${entry.key}=${entry.value} 失败: $e');
      }
    }
  }

  static Future<void> applyStoredToPlayer(dynamic player) async {
    final cfg = await loadConfig();
    if (cfg.isDefault) return;
    await applyToPlayer(player, cfg);
  }
}
