import 'package:flutter/material.dart';
import 'deep_skin_palettes.dart';

/// 严格校验 `#RRGGBB` / `#AARRGGBB` 十六进制颜色（禁止任何非色值脚本或 CSS 注入）。
Color? parseStrictDcSkinHex(Object? raw) {
  if (raw == null) return null;
  final clean = '$raw'.trim().replaceFirst('#', '');
  if (clean.length == 6 && RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(clean)) {
    return Color(int.parse('FF$clean', radix: 16));
  }
  if (clean.length == 8 && RegExp(r'^[0-9a-fA-F]{8}$').hasMatch(clean)) {
    return Color(int.parse(clean, radix: 16));
  }
  return null;
}

String dcSkinColorToHex(Color color) =>
    '#${(color.value & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// 声明式粒子氛围配置（纯数据，零 JS 执行）。
@immutable
class DcSkinFxConfig {
  static const Set<String> allowedShapes = {
    'dot',
    'snow',
    'petal',
    'leaf',
    'mist',
    'spark',
  };
  static const Set<String> allowedDirections = {'down', 'up', 'drift'};

  final String shape;
  final List<Color> colors;
  final int count;
  final double speed;
  final String direction;
  final bool ambientRays;

  const DcSkinFxConfig({
    this.shape = 'dot',
    this.colors = const [],
    this.count = 24,
    this.speed = 0.6,
    this.direction = 'down',
    this.ambientRays = false,
  });

  static DcSkinFxConfig? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final rawShape = '${raw['shape'] ?? 'dot'}'.trim().toLowerCase();
    final shape = allowedShapes.contains(rawShape) ? rawShape : 'dot';
    final rawDir = '${raw['direction'] ?? 'down'}'.trim().toLowerCase();
    final direction = allowedDirections.contains(rawDir) ? rawDir : 'down';
    final rawCount = int.tryParse('${raw['count'] ?? 24}') ?? 24;
    final rawSpeed = double.tryParse('${raw['speed'] ?? 0.6}') ?? 0.6;
    final colors = <Color>[];
    final rawColors = raw['colors'];
    if (rawColors is List) {
      for (final item in rawColors) {
        final parsed = parseStrictDcSkinHex(item);
        if (parsed != null) colors.add(parsed);
        if (colors.length >= 5) break;
      }
    }
    return DcSkinFxConfig(
      shape: shape,
      colors: colors,
      count: rawCount.clamp(4, 60),
      speed: rawSpeed.clamp(0.1, 2.0),
      direction: direction,
      ambientRays: raw['ambientRays'] == true,
    );
  }

  Map<String, dynamic> toJsonMap() => {
        'shape': shape,
        if (colors.isNotEmpty) 'colors': colors.map(dcSkinColorToHex).toList(),
        'count': count,
        'speed': double.parse(speed.toStringAsFixed(2)),
        'direction': direction,
        if (ambientRays) 'ambientRays': true,
      };
}

/// 完整亮/暗双模语义色阶包。
@immutable
class DcSkinPalettes {
  final DeepSkinToneSet light;
  final DeepSkinToneSet dark;

  const DcSkinPalettes({required this.light, required this.dark});

  DeepSkinToneSet toneFor(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  static DeepSkinToneSet? parseToneSet(Object? raw, {Color? fallbackPrimary}) {
    if (raw is! Map) return null;
    final bg = parseStrictDcSkinHex(raw['bg']);
    final surface = parseStrictDcSkinHex(raw['surface']);
    final primary = parseStrictDcSkinHex(raw['primary']) ?? fallbackPrimary;
    final textPrimary = parseStrictDcSkinHex(raw['textPrimary']);
    if (bg == null || surface == null || primary == null || textPrimary == null) {
      return null;
    }
    final textSecondary = parseStrictDcSkinHex(raw['textSecondary']) ??
        Color.lerp(textPrimary, bg, 0.28)!;
    final textMuted = parseStrictDcSkinHex(raw['textMuted']) ??
        Color.lerp(textPrimary, bg, 0.48)!;
    return DeepSkinToneSet(
      bg: bg,
      surface: surface,
      surfaceElevated: parseStrictDcSkinHex(raw['surfaceElevated']) ?? surface,
      surfaceSubtle: parseStrictDcSkinHex(raw['surfaceSubtle']) ??
          Color.lerp(surface, primary, 0.08)!,
      borderSubtle: parseStrictDcSkinHex(raw['borderSubtle']) ??
          Color.lerp(bg, textPrimary, 0.14)!,
      primary: primary,
      secondary: parseStrictDcSkinHex(raw['secondary']) ??
          Color.lerp(primary, textPrimary, 0.20)!,
      textPrimary: textPrimary,
      textSecondary: textSecondary,
      textMuted: textMuted,
    );
  }

  static DcSkinPalettes? tryParse(Object? raw, {Color? fallbackPrimary}) {
    if (raw is! Map) return null;
    final light = parseToneSet(raw['light'], fallbackPrimary: fallbackPrimary);
    final dark = parseToneSet(raw['dark'], fallbackPrimary: fallbackPrimary);
    if (light == null && dark == null) return null;
    final resolvedLight = light ?? dark!;
    final resolvedDark = dark ?? light!;
    return DcSkinPalettes(light: resolvedLight, dark: resolvedDark);
  }

  static Map<String, dynamic> toneToJson(DeepSkinToneSet tone) => {
        'bg': dcSkinColorToHex(tone.bg),
        'surface': dcSkinColorToHex(tone.surface),
        'surfaceElevated': dcSkinColorToHex(tone.surfaceElevated),
        'surfaceSubtle': dcSkinColorToHex(tone.surfaceSubtle),
        'borderSubtle': dcSkinColorToHex(tone.borderSubtle),
        'primary': dcSkinColorToHex(tone.primary),
        'secondary': dcSkinColorToHex(tone.secondary),
        'textPrimary': dcSkinColorToHex(tone.textPrimary),
        'textSecondary': dcSkinColorToHex(tone.textSecondary),
        'textMuted': dcSkinColorToHex(tone.textMuted),
      };

  Map<String, dynamic> toJsonMap() => {
        'light': toneToJson(light),
        'dark': toneToJson(dark),
      };
}

/// 解析后的 `.dcskin` 2.0 本地皮肤载荷（向后兼容旧版 2.0 并支持双模全色阶与声明式粒子）。
@immutable
class DcSkinPackage {
  final String? id;
  final String name;
  final String? tagline;
  final String schemaVersion;
  final Color primaryColor;
  final Color? badgeColor;
  final double radiusCard;
  final double surfaceOpacity;
  final double wallpaperDim;
  final String surfaceMode;
  final String controlStyle;
  final String density;
  final String? skinId;
  final String? appearance;
  final String? effectType;
  final DcSkinPalettes? palettes;
  final DcSkinFxConfig? fxConfig;

  const DcSkinPackage({
    this.id,
    required this.name,
    this.tagline,
    this.schemaVersion = '2.0.0',
    required this.primaryColor,
    this.badgeColor,
    required this.radiusCard,
    required this.surfaceOpacity,
    required this.wallpaperDim,
    required this.surfaceMode,
    required this.controlStyle,
    required this.density,
    this.skinId,
    this.appearance,
    this.effectType,
    this.palettes,
    this.fxConfig,
  });

  String get stableId {
    if (id != null && id!.trim().isNotEmpty) return id!.trim();
    if (skinId != null && skinId!.trim().isNotEmpty) return 'custom:${skinId!.trim()}';
    return 'custom:${name.hashCode.toRadixString(16)}';
  }
}
