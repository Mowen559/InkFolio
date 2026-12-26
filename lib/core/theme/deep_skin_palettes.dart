import 'package:flutter/material.dart';
import 'dcskin_models.dart';

/// 单一明暗模式下的完整语义色阶（避免只换主色导致的廉价观感）。
@immutable
class DeepSkinToneSet {
  final Color bg;
  final Color surface;
  final Color surfaceElevated;
  final Color surfaceSubtle;
  final Color borderSubtle;
  final Color primary;
  final Color secondary;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;

  const DeepSkinToneSet({
    required this.bg,
    required this.surface,
    required this.surfaceElevated,
    required this.surfaceSubtle,
    required this.borderSubtle,
    required this.primary,
    required this.secondary,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
  });
}

/// 跨端对齐的高定主题色盘与官方套组推荐定义。
@immutable
class DeepSkinPalette {
  final String id;
  final String label;
  final String tagline;
  final bool isSeasonal;
  final String fxType;
  final Color? badgeColor;
  final DcSkinFxConfig? defaultFxConfig;
  final String recommendedSurface;
  final double recommendedOpacity;
  final String recommendedControl;
  final DeepSkinToneSet light;
  final DeepSkinToneSet dark;

  const DeepSkinPalette({
    required this.id,
    required this.label,
    required this.tagline,
    this.isSeasonal = false,
    this.fxType = 'none',
    this.badgeColor,
    this.defaultFxConfig,
    this.recommendedSurface = 'solid',
    this.recommendedOpacity = 1.0,
    this.recommendedControl = 'flat',
    required this.light,
    required this.dark,
  });

  DeepSkinToneSet toneFor(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;
}

/// 典藏高定皮肤顺序标识（四季 + 水墨丹青）。
const List<String> kSeasonalSkinIds = [
  'spring-breeze',
  'summer-heat',
  'autumn-gale',
  'winter-snow',
  'ink-wash',
];

/// 四季高定 + 水墨丹青完整双模调色板。
const List<DeepSkinPalette> kCuratedSkinPalettes = [
  DeepSkinPalette(
    id: 'spring-breeze',
    label: '春日和煦',
    tagline: '晴光青苔 · 樱雾浅绯',
    isSeasonal: true,
    fxType: 'sakura',
    recommendedSurface: 'glass',
    recommendedOpacity: 0.80,
    recommendedControl: 'glass',
    light: DeepSkinToneSet(
      bg: Color(0xFFF5F8F4),
      surface: Color(0xFFFCFEFB),
      surfaceElevated: Color(0xFFFFFFFF),
      surfaceSubtle: Color(0xFFEBF1EA),
      borderSubtle: Color(0xFFDCE7DD),
      primary: Color(0xFF2F7D64),
      secondary: Color(0xFFE79AB0),
      textPrimary: Color(0xFF14221D),
      textSecondary: Color(0xFF3E544C),
      textMuted: Color(0xFF6B7F77),
    ),
    dark: DeepSkinToneSet(
      bg: Color(0xFF0C1412),
      surface: Color(0xFF131F1B),
      surfaceElevated: Color(0xFF182822),
      surfaceSubtle: Color(0xFF1B2C26),
      borderSubtle: Color(0xFF233730),
      primary: Color(0xFF5CC4A0),
      secondary: Color(0xFFF0A8BE),
      textPrimary: Color(0xFFEEF5F2),
      textSecondary: Color(0xFFA9BDB5),
      textMuted: Color(0xFF6D847B),
    ),
  ),
  DeepSkinPalette(
    id: 'summer-heat',
    label: '夏日炎炎',
    tagline: '碧海苍穹 · 晴阳琥珀',
    isSeasonal: true,
    fxType: 'sunbeam',
    recommendedSurface: 'glass',
    recommendedOpacity: 0.78,
    recommendedControl: 'glow',
    light: DeepSkinToneSet(
      bg: Color(0xFFF4F9FC),
      surface: Color(0xFFFFFFFF),
      surfaceElevated: Color(0xFFFFFFFF),
      surfaceSubtle: Color(0xFFE7F2F8),
      borderSubtle: Color(0xFFD7E7F1),
      primary: Color(0xFF0A7EA4),
      secondary: Color(0xFFE58D2E),
      textPrimary: Color(0xFF0E2230),
      textSecondary: Color(0xFF355469),
      textMuted: Color(0xFF607E92),
    ),
    dark: DeepSkinToneSet(
      bg: Color(0xFF07121A),
      surface: Color(0xFF0E1E2B),
      surfaceElevated: Color(0xFF142838),
      surfaceSubtle: Color(0xFF162B3C),
      borderSubtle: Color(0xFF1D374B),
      primary: Color(0xFF38BDF8),
      secondary: Color(0xFFF5B041),
      textPrimary: Color(0xFFEDF6FC),
      textSecondary: Color(0xFF9EB9CC),
      textMuted: Color(0xFF648296),
    ),
  ),
  DeepSkinPalette(
    id: 'autumn-gale',
    label: '秋风飒飒',
    tagline: '丹枫陶土 · 银杏鎏金',
    isSeasonal: true,
    fxType: 'maple',
    recommendedSurface: 'glass',
    recommendedOpacity: 0.82,
    recommendedControl: 'glow',
    light: DeepSkinToneSet(
      bg: Color(0xFFFBF7F2),
      surface: Color(0xFFFFFDF9),
      surfaceElevated: Color(0xFFFFFFFF),
      surfaceSubtle: Color(0xFFF3EAE0),
      borderSubtle: Color(0xFFEBDDD0),
      primary: Color(0xFFB8512A),
      secondary: Color(0xFFC9922B),
      textPrimary: Color(0xFF251914),
      textSecondary: Color(0xFF5C4337),
      textMuted: Color(0xFF8A6F62),
    ),
    dark: DeepSkinToneSet(
      bg: Color(0xFF150F0C),
      surface: Color(0xFF201713),
      surfaceElevated: Color(0xFF291D18),
      surfaceSubtle: Color(0xFF2B1F1A),
      borderSubtle: Color(0xFF382720),
      primary: Color(0xFFE87A4D),
      secondary: Color(0xFFE6B34B),
      textPrimary: Color(0xFFF9EFE8),
      textSecondary: Color(0xFFC5ADA0),
      textMuted: Color(0xFF8E7466),
    ),
  ),
  DeepSkinPalette(
    id: 'winter-snow',
    label: '冬日风雪',
    tagline: '霜穹霁蓝 · 碎冰银雾',
    isSeasonal: true,
    fxType: 'snow',
    recommendedSurface: 'glass',
    recommendedOpacity: 0.76,
    recommendedControl: 'glass',
    light: DeepSkinToneSet(
      bg: Color(0xFFF2F6FA),
      surface: Color(0xFFFAFDFE),
      surfaceElevated: Color(0xFFFFFFFF),
      surfaceSubtle: Color(0xFFE6EEF5),
      borderSubtle: Color(0xFFD6E2EE),
      primary: Color(0xFF3B6FA0),
      secondary: Color(0xFF8FB7D6),
      textPrimary: Color(0xFF111E2C),
      textSecondary: Color(0xFF3E5368),
      textMuted: Color(0xFF6D8298),
    ),
    dark: DeepSkinToneSet(
      bg: Color(0xFF091019),
      surface: Color(0xFF111B28),
      surfaceElevated: Color(0xFF172435),
      surfaceSubtle: Color(0xFF192636),
      borderSubtle: Color(0xFF213347),
      primary: Color(0xFF7BB2E0),
      secondary: Color(0xFFB6D4EE),
      textPrimary: Color(0xFFEEF4FA),
      textSecondary: Color(0xFFA5B8CB),
      textMuted: Color(0xFF6B8299),
    ),
  ),
  DeepSkinPalette(
    id: 'ink-wash',
    label: '水墨丹青',
    tagline: '绢本宣纸 · 黛蓝石绿',
    isSeasonal: true,
    fxType: 'ink-wash',
    badgeColor: Color(0xFFB84A39),
    defaultFxConfig: DcSkinFxConfig(
      shape: 'mist',
      colors: [Color(0xFF3F6A85), Color(0xFF4F8C78), Color(0xFF7EA6C4)],
      count: 10,
      speed: 0.25,
      direction: 'up',
    ),
    recommendedSurface: 'glass',
    recommendedOpacity: 0.88,
    recommendedControl: 'flat',
    light: DeepSkinToneSet(
      bg: Color(0xFFF7F4EE),
      surface: Color(0xFFFDFCF9),
      surfaceElevated: Color(0xFFFFFFFF),
      surfaceSubtle: Color(0xFFEEE9DF),
      borderSubtle: Color(0xFFE0D9CC),
      primary: Color(0xFF3F6A85),
      secondary: Color(0xFF4F8C78),
      textPrimary: Color(0xFF1D242B),
      textSecondary: Color(0xFF46525C),
      textMuted: Color(0xFF727D86),
    ),
    dark: DeepSkinToneSet(
      bg: Color(0xFF0E1318),
      surface: Color(0xFF151C24),
      surfaceElevated: Color(0xFF1B242E),
      surfaceSubtle: Color(0xFF1F2A35),
      borderSubtle: Color(0xFF2A3846),
      primary: Color(0xFF63A896),
      secondary: Color(0xFF7EA6C4),
      textPrimary: Color(0xFFECEAE4),
      textSecondary: Color(0xFFA7B2BC),
      textMuted: Color(0xFF6E7B87),
    ),
  ),
];

/// 色盘查找与非高定皮肤的微润染色推导工具。
class DeepSkinPalettes {
  DeepSkinPalettes._();

  static List<DeepSkinPalette> get seasonalPalettes =>
      kCuratedSkinPalettes.where((e) => e.isSeasonal).toList(growable: false);

  static DeepSkinPalette? findCurated(String? skinId) {
    if (skinId == null || skinId.isEmpty) return null;
    for (final p in kCuratedSkinPalettes) {
      if (p.id == skinId) return p;
    }
    return null;
  }

  /// 解析任意皮肤 ID 与强调色为完整的明暗双模语义色阶。
  static DeepSkinToneSet resolve({
    required String? skinId,
    required Brightness brightness,
    required Color accent,
  }) {
    final curated = findCurated(skinId);
    if (curated != null) return curated.toneFor(brightness);

    final isDark = brightness == Brightness.dark;
    final secondary = HSLColor.fromColor(accent)
        .withHue((HSLColor.fromColor(accent).hue + 34) % 360)
        .withSaturation(isDark ? 0.52 : 0.45)
        .withLightness(isDark ? 0.68 : 0.54)
        .toColor();

    if (isDark) {
      return DeepSkinToneSet(
        bg: Color.lerp(const Color(0xFF090B10), accent, 0.045)!,
        surface: Color.lerp(const Color(0xFF11141C), accent, 0.05)!,
        surfaceElevated: Color.lerp(const Color(0xFF171B25), accent, 0.06)!,
        surfaceSubtle: Color.lerp(const Color(0xFF1A1F2B), accent, 0.06)!,
        borderSubtle: Color.lerp(const Color(0xFF262C3B), accent, 0.10)!,
        primary: accent,
        secondary: secondary,
        textPrimary: const Color(0xFFF6F7FB),
        textSecondary: const Color(0xFFA7AEC0),
        textMuted: const Color(0xFF727A8E),
      );
    }
    return DeepSkinToneSet(
      bg: Color.lerp(const Color(0xFFF5F7FA), accent, 0.025)!,
      surface: Color.lerp(const Color(0xFFFFFFFF), accent, 0.008)!,
      surfaceElevated: Colors.white,
      surfaceSubtle: Color.lerp(const Color(0xFFEDF1F7), accent, 0.03)!,
      borderSubtle: Color.lerp(const Color(0xFFE0E5EE), accent, 0.06)!,
      primary: accent,
      secondary: secondary,
      textPrimary: const Color(0xFF10131A),
      textSecondary: const Color(0xFF424A59),
      textMuted: const Color(0xFF6F7889),
    );
  }
}
