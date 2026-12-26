import 'dart:convert';
import 'package:flutter/material.dart';
import 'dcskin_models.dart';

export 'dcskin_models.dart';

/// 跨端对齐的预设色盘定义（与 Web `theme-types.ts` 一一对应，含五套典藏与 16 套经典色盘）。
@immutable
class DeepSkinPreset {
  final String id;
  final String label;
  final int primaryColorValue;
  final bool isSeasonal;

  const DeepSkinPreset(
    this.id,
    this.label,
    this.primaryColorValue, {
    this.isSeasonal = false,
  });

  Color get color => Color(primaryColorValue);
}

const List<DeepSkinPreset> kDeepSkinPresets = [
  DeepSkinPreset('spring-breeze', '春日和煦', 0xFF2F7D64, isSeasonal: true),
  DeepSkinPreset('summer-heat', '夏日炎炎', 0xFF0A7EA4, isSeasonal: true),
  DeepSkinPreset('autumn-gale', '秋风飒飒', 0xFFB8512A, isSeasonal: true),
  DeepSkinPreset('winter-snow', '冬日风雪', 0xFF3B6FA0, isSeasonal: true),
  DeepSkinPreset('neutral', '极简中性', 0xFF52525B),
  DeepSkinPreset('blue', '晴空蓝', 0xFF2563EB),
  DeepSkinPreset('violet', '极光紫', 0xFF7C3AED),
  DeepSkinPreset('green', '苍翠绿', 0xFF16A34A),
  DeepSkinPreset('rose', '玫瑰红', 0xFFE11D48),
  DeepSkinPreset('cyberpunk', '霓虹赛博', 0xFFF43F5E),
  DeepSkinPreset('sakura', '初樱粉', 0xFFEC4899),
  DeepSkinPreset('emerald', '翡翠绿', 0xFF10B981),
  DeepSkinPreset('sunset', '落日琥珀', 0xFFF59E0B),
  DeepSkinPreset('nordic', '北欧冰川', 0xFF0284C7),
  DeepSkinPreset('catppuccin', '摩卡紫', 0xFF8B5CF6),
  DeepSkinPreset('dracula', '暗夜绯紫', 0xFFA855F7),
  DeepSkinPreset('nord', '极地青蓝', 0xFF06B6D4),
  DeepSkinPreset('tokyonight', '东京夜蓝', 0xFF4F46E5),
  DeepSkinPreset('synthwave', '合成波粉', 0xFFD946EF),
  DeepSkinPreset('starry', '星空深蓝', 0xFF3B82F6),
  DeepSkinPreset('ink-wash', '水墨丹青', 0xFF3F6A85, isSeasonal: true),
];

/// `.dcskin` 2.0 本地皮肤包解析、WCAG 对比度归一化与导出适配器。
class DcSkinAdapter {
  DcSkinAdapter._();

  static const Set<String> _allowedSurfaces = {'solid', 'glass', 'transparent'};
  static const Set<String> _allowedDensities = {'auto', 'compact', 'default', 'comfortable'};
  static const Set<String> _allowedControls = {'flat', 'glass', 'glow'};

  /// 根据 `skinId` 查找 17 套色盘主色，找不到返回默认色。
  static DeepSkinPreset findPreset(String? skinId) {
    for (final p in kDeepSkinPresets) {
      if (p.id == skinId) return p;
    }
    return kDeepSkinPresets.firstWhere((e) => e.id == 'tokyonight');
  }

  /// 解析本地 `.dcskin` JSON 字符串，非法结构或超界值返回 `null`。
  static DcSkinPackage? importFromJson(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);

      final rawName = '${map['name'] ?? '自定义皮肤'}'.trim();
      final name = rawName.isEmpty ? '自定义皮肤' : rawName;

      final parsedPrimary = parseStrictDcSkinHex('${map['primary'] ?? ''}');
      if (parsedPrimary == null) return null;
      final safePrimary = normalizeContrastColor(parsedPrimary);
      final badgeColor = parseStrictDcSkinHex(map['badgeColor']);
      final palettes = DcSkinPalettes.tryParse(map['palettes'], fallbackPrimary: safePrimary);
      final fxConfig = DcSkinFxConfig.tryParse(map['fxConfig']);
      final rawId = map['id']?.toString().trim();
      final rawTagline = map['tagline']?.toString().trim();

      final rawRadius = double.tryParse('${map['radius'] ?? ''}');
      final radiusCard = rawRadius != null
          ? (rawRadius <= 3.0 ? rawRadius * 16.0 : rawRadius).clamp(4.0, 26.0)
          : 14.0;

      final rawOpacity = double.tryParse('${map['surfaceOpacity'] ?? ''}');
      final surfaceOpacity = (rawOpacity ?? 0.68).clamp(0.20, 1.0);

      final rawDim = double.tryParse('${map['wallpaperDim'] ?? ''}');
      final wallpaperDim = (rawDim ?? 0.36).clamp(0.0, 0.75);

      final rawSurface = '${map['surface'] ?? ''}'.trim();
      final surfaceMode = _allowedSurfaces.contains(rawSurface)
          ? rawSurface
          : (surfaceOpacity < 0.40 ? 'transparent' : (surfaceOpacity < 0.96 ? 'glass' : 'solid'));

      final rawBtn = '${map['buttonVariant'] ?? map['controlStyle'] ?? ''}'.trim();
      final controlStyle = _allowedControls.contains(rawBtn)
          ? rawBtn
          : (rawBtn == 'border-beam' || rawBtn == 'neumorphic' ? 'glow' : 'flat');

      final rawDensity = '${map['density'] ?? ''}'.trim();
      final density = _allowedDensities.contains(rawDensity) ? rawDensity : 'auto';

      final skinId = map['skin']?.toString().trim();
      final appearance = map['appearance']?.toString().trim();
      final effectType = map['effectType']?.toString().trim();

      return DcSkinPackage(
        id: (rawId != null && rawId.isNotEmpty) ? rawId : null,
        name: name,
        tagline: (rawTagline != null && rawTagline.isNotEmpty) ? rawTagline : null,
        schemaVersion: '${map['schemaVersion'] ?? '2.0.0'}',
        primaryColor: safePrimary,
        badgeColor: badgeColor,
        radiusCard: radiusCard,
        surfaceOpacity: surfaceOpacity,
        wallpaperDim: wallpaperDim,
        surfaceMode: surfaceMode,
        controlStyle: controlStyle,
        density: density,
        skinId: (skinId != null && skinId.isNotEmpty) ? skinId : null,
        appearance: (appearance == 'light' || appearance == 'dark' || appearance == 'system')
            ? appearance
            : null,
        effectType: (effectType != null && effectType.isNotEmpty) ? effectType : null,
        palettes: palettes,
        fxConfig: fxConfig,
      );
    } catch (_) {
      return null;
    }
  }

  /// 导出当前本地 4+3 配置为跨端 `.dcskin` 2.0 JSON 字符串。
  static String exportToJson({
    required String name,
    required Color primaryColor,
    required String skinId,
    required String appearance,
    required String surfaceMode,
    required double surfaceOpacity,
    required String density,
    required String controlStyle,
    required double wallpaperDim,
    double radiusCard = 14.0,
    String? effectType,
    String? id,
    String? tagline,
    Color? badgeColor,
    DcSkinPalettes? palettes,
    DcSkinFxConfig? fxConfig,
  }) {
    final safePrimary = normalizeContrastColor(primaryColor);
    final hex = dcSkinColorToHex(safePrimary);
    final payload = <String, dynamic>{
      'schemaVersion': '2.0.0',
      if (id != null && id.trim().isNotEmpty) 'id': id.trim(),
      'name': name.trim().isEmpty ? '墨海本地皮肤' : name.trim(),
      if (tagline != null && tagline.trim().isNotEmpty) 'tagline': tagline.trim(),
      'appearance': appearance,
      'skin': skinId,
      'primary': hex,
      if (badgeColor != null) 'badgeColor': dcSkinColorToHex(badgeColor),
      'primaryForeground': safePrimary.computeLuminance() > 0.55 ? '#09090B' : '#FFFFFF',
      'radius': double.parse((radiusCard / 16.0).toStringAsFixed(2)),
      'surface': surfaceMode,
      'surfaceOpacity': double.parse(surfaceOpacity.clamp(0.20, 1.0).toStringAsFixed(2)),
      'surfaceBlur': surfaceMode == 'glass' ? 24 : 0,
      'density': density,
      'buttonVariant': controlStyle,
      'wallpaperDim': double.parse(wallpaperDim.clamp(0.0, 0.75).toStringAsFixed(2)),
      if (effectType != null && effectType.isNotEmpty) 'effectType': effectType,
      if (palettes != null) 'palettes': palettes.toJsonMap(),
      if (fxConfig != null) 'fxConfig': fxConfig.toJsonMap(),
      'wallpaper': '',
      'exportedAt': DateTime.now().millisecondsSinceEpoch,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// WCAG 相对亮度安全钳制：确保主色既不过暗（在黑底隐身）也不过亮（在白底刺眼隐身）。
  static Color normalizeContrastColor(Color color) {
    final hsl = HSLColor.fromColor(color);
    final safeLightness = hsl.lightness.clamp(0.28, 0.68);
    final safeSat = hsl.saturation.clamp(0.18, 0.92);
    return hsl.withLightness(safeLightness).withSaturation(safeSat).toColor();
  }
}
