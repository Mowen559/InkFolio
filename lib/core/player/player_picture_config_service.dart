import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../database/app_database.dart';
import 'player_shader_asset_service.dart';

/// 播放器画面均衡与超分/去模糊增强参数
class PictureEqConfig {
  static const Set<String> validSuperResModes = {
    'off',
    'anime_restore',
    'anime_deblur',
    'fsrcnnx',
  };

  final int brightness;
  final int contrast;
  final int saturation;
  final int hue;
  final int gamma;
  final String superResMode;
  final int casIntensity;
  final bool deband;

  const PictureEqConfig({
    this.brightness = 0,
    this.contrast = 0,
    this.saturation = 0,
    this.hue = 0,
    this.gamma = 0,
    this.superResMode = 'off',
    this.casIntensity = 0,
    this.deband = false,
  });

  static int _clamp(int v) => v.clamp(-100, 100);
  static String _normalizeMode(String? raw) {
    final m = (raw ?? 'off').trim();
    return validSuperResModes.contains(m) ? m : 'off';
  }

  PictureEqConfig copyWith({
    int? brightness,
    int? contrast,
    int? saturation,
    int? hue,
    int? gamma,
    String? superResMode,
    int? casIntensity,
    bool? deband,
  }) {
    return PictureEqConfig(
      brightness: _clamp(brightness ?? this.brightness),
      contrast: _clamp(contrast ?? this.contrast),
      saturation: _clamp(saturation ?? this.saturation),
      hue: _clamp(hue ?? this.hue),
      gamma: _clamp(gamma ?? this.gamma),
      superResMode: _normalizeMode(superResMode ?? this.superResMode),
      casIntensity: (casIntensity ?? this.casIntensity).clamp(0, 100),
      deband: deband ?? this.deband,
    );
  }

  bool get isDefault =>
      brightness == 0 &&
      contrast == 0 &&
      saturation == 0 &&
      hue == 0 &&
      gamma == 0 &&
      superResMode == 'off' &&
      casIntensity == 0 &&
      !deband;

  Map<String, dynamic> toJson() => {
        'brightness': brightness,
        'contrast': contrast,
        'saturation': saturation,
        'hue': hue,
        'gamma': gamma,
        'superResMode': superResMode,
        'casIntensity': casIntensity,
        'deband': deband,
      };

  factory PictureEqConfig.fromJson(Map<String, dynamic> json) {
    int parseInt(String key, {int min = -100, int max = 100}) =>
        (int.tryParse('${json[key] ?? 0}') ?? 0).clamp(min, max);
    return PictureEqConfig(
      brightness: parseInt('brightness'),
      contrast: parseInt('contrast'),
      saturation: parseInt('saturation'),
      hue: parseInt('hue'),
      gamma: parseInt('gamma'),
      superResMode: _normalizeMode(json['superResMode']?.toString()),
      casIntensity: parseInt('casIntensity', min: 0, max: 100),
      deband: json['deband'] == true,
    );
  }

  Map<String, String> toMpvProperties() => {
        'brightness': '$brightness',
        'contrast': '$contrast',
        'saturation': '$saturation',
        'hue': '$hue',
        'gamma': '$gamma',
        'deband': deband ? 'yes' : 'no',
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

  /// 将画面均衡与超分/去模糊参数安全写入 [Player] 或可测试平台桩对象 (`setProperty(k, v)`)
  static Future<void> applyToPlayer(
    dynamic player,
    PictureEqConfig config, {
    Directory? shaderDirOverride,
    ShaderAssetLoader? assetLoaderOverride,
    bool? isWindowsOverride,
  }) async {
    if (player == null) return;
    final dynamic target = player is Player ? (player.platform as dynamic) : player;
    final props = Map<String, String>.from(config.toMpvProperties());

    final shaderPaths = (config.superResMode != 'off' || config.casIntensity > 0)
        ? await PlayerShaderAssetService.materializeForConfig(
            superResMode: config.superResMode,
            casIntensity: config.casIntensity,
            dirOverride: shaderDirOverride,
            assetLoader: assetLoaderOverride,
          )
        : const <String>[];

    final separator = (isWindowsOverride ?? (!kIsWeb && Platform.isWindows)) ? ';' : ':';
    props['glsl-shaders'] = shaderPaths.join(separator);

    if (config.superResMode != 'off') {
      props['scale'] = 'ewa_lanczossharp';
      props['cscale'] = 'ewa_lanczossharp';
      props['dscale'] = 'mitchell';
    } else {
      props['scale'] = 'bilinear';
      props['cscale'] = 'bilinear';
      props['dscale'] = 'bilinear';
    }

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
