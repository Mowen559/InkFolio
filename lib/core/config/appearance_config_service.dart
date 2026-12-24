import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../database/app_database.dart';
import '../theme/dcskin_adapter.dart';
import '../theme/deep_skin_palettes.dart';
import '../theme/local_skin_library_service.dart';
import 'appearance_config_types.dart';

export 'appearance_config_types.dart';

/// 原生 4+3 维外观与本地皮肤配置服务（仅本地持久化，严禁云端同步）
class AppearanceConfigService extends ChangeNotifier {
  AppearanceConfigService._();
  static final AppearanceConfigService instance = AppearanceConfigService._();

  static const String storageKey = 'sys_appearance_config_v1';
  static const int defaultAccentColorValue = 0xFF4F46E5;
  static const String defaultSkinId = 'tokyonight';

  AppThemeModePref _themeModePref = AppThemeModePref.auto;
  int _accentColorValue = defaultAccentColorValue;
  bool _followOsAccent = false;
  String _skinId = defaultSkinId;
  bool _liquidGlassEnabled = false;
  String _surfaceMode = 'solid';
  double _surfaceOpacity = 0.78;
  String _density = 'auto';
  String _controlStyle = 'flat';
  double _wallpaperDim = 0.36;
  double _radiusCard = 14.0;
  String _effectType = 'auto';
  DcSkinPalettes? _customPalettes;
  DcSkinFxConfig? _customFxConfig;
  Color? _customBadgeColor;
  String? _customTagline;
  String? _customSkinName;
  AppStatusBarMode _statusBarMode = AppStatusBarMode.auto;
  String _customBackgroundPath = '';
  bool _customBackgroundBlur = false;
  bool _initialized = false;

  @visibleForTesting
  Future<String?> Function(String key)? debugVarReaderOverride;

  @visibleForTesting
  Future<void> Function(String key, String value)? debugVarWriterOverride;

  AppThemeModePref get themeModePref => _themeModePref;
  ThemeMode get themeMode => _themeModePref.themeMode;
  int get accentColorValue => _accentColorValue;
  Color get accentColor => Color(_accentColorValue);
  bool get followOsAccent => _followOsAccent;
  String get skinId => _skinId;
  bool get liquidGlassEnabled => _liquidGlassEnabled;
  String get surfaceMode => _surfaceMode;
  double get surfaceOpacity => _surfaceOpacity;
  String get density => _density;
  String get controlStyle => _controlStyle;
  double get wallpaperDim => _wallpaperDim;
  double get radiusCard => _radiusCard;
  String get effectType => _effectType;
  DcSkinPalettes? get activeCustomPalettes => _customPalettes;
  DcSkinFxConfig? get activeFxConfig => _customFxConfig ?? DeepSkinPalettes.findCurated(_skinId)?.defaultFxConfig;
  Color? get activeBadgeColor => _customBadgeColor ?? DeepSkinPalettes.findCurated(_skinId)?.badgeColor;
  String? get activeTagline => _customTagline ?? DeepSkinPalettes.findCurated(_skinId)?.tagline;
  DeepSkinToneSet? activeToneFor(Brightness brightness) => _customPalettes?.toneFor(brightness);
  String get effectiveEffectType {
    if (_effectType != 'auto') return _effectType;
    return DeepSkinPalettes.findCurated(_skinId)?.fxType ?? 'none';
  }
  bool get pureTextGuard => _surfaceOpacity < 0.40 || _surfaceMode == 'transparent';
  AppStatusBarMode get statusBarMode => _statusBarMode;
  String get customBackgroundPath => _customBackgroundPath;
  bool get customBackgroundBlur => _customBackgroundBlur;
  bool get hasCustomBackground {
    final p = _customBackgroundPath.trim();
    if (p.isEmpty) return false;
    try {
      return File(p).existsSync();
    } catch (_) {
      return false;
    }
  }

  String get surfaceLabel => _surfaceMode;

  String get accentLabel {
    if (_customSkinName != null && _customSkinName!.isNotEmpty) return _customSkinName!;
    final curated = DeepSkinPalettes.findCurated(_skinId);
    if (curated != null) return curated.label;
    for (final preset in kAppearanceAccentPresets) {
      if (preset.colorValue == _accentColorValue) return preset.label;
    }
    return '自定义';
  }

  String get summaryLabel {
    final parts = <String>[
      _themeModePref.label,
      accentLabel,
      if (hasCustomBackground) '自定义背景',
      if (_liquidGlassEnabled) '液态玻璃',
      if (effectiveEffectType != 'none') '微特效',
      if (_statusBarMode != AppStatusBarMode.auto) _statusBarMode.label,
    ];
    return parts.join(' · ');
  }

  Future<void> init({bool force = false}) async {
    if (_initialized && !force) return;
    _initialized = true;
    await LocalSkinLibraryService.instance.init(force: force);
    try {
      final raw = await _readVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _applyMap(decoded);
          notifyListeners();
        }
      }
    } catch (e) {
      debugPrint('AppearanceConfigService.init error: $e');
    }
  }

  Future<void> setThemeModePref(AppThemeModePref mode) async {
    if (_themeModePref == mode) return;
    _themeModePref = mode;
    await _persistAndNotify();
  }

  Future<void> setAccentColor(int colorValue) async {
    if (_accentColorValue == colorValue && !_followOsAccent) return;
    _followOsAccent = false;
    _accentColorValue = colorValue;
    await _persistAndNotify();
  }

  Future<void> setFollowOsAccent(bool enabled, {Color? resolvedOsAccent}) async {
    var changed = _followOsAccent != enabled;
    _followOsAccent = enabled;
    if (enabled && resolvedOsAccent != null) {
      final safe = DcSkinAdapter.normalizeContrastColor(resolvedOsAccent).value;
      if (_accentColorValue != safe) {
        _accentColorValue = safe;
        changed = true;
      }
    }
    if (changed) await _persistAndNotify();
  }

  /// 宿主系统强调色更新事件回调（仅当已启用跟随系统色时应用）。
  Future<void> applyOsAccentUpdate(Color osAccent) async {
    if (!_followOsAccent) return;
    final safe = DcSkinAdapter.normalizeContrastColor(osAccent).value;
    if (_accentColorValue == safe) return;
    _accentColorValue = safe;
    await _persistAndNotify();
  }

  Future<void> setSkinId(String id) async {
    final preset = DcSkinAdapter.findPreset(id);
    if (!_followOsAccent && _customPalettes == null && _skinId == preset.id && _accentColorValue == preset.primaryColorValue) return;
    _followOsAccent = false;
    _clearCustomPayload();
    _skinId = preset.id;
    _accentColorValue = preset.primaryColorValue;
    await _persistAndNotify();
  }

  void _clearCustomPayload() {
    _customPalettes = null;
    _customFxConfig = null;
    _customBadgeColor = null;
    _customTagline = null;
    _customSkinName = null;
  }

  Future<void> setEffectType(String value) async {
    const allowed = {'auto', 'none', 'snow', 'sakura', 'sunbeam', 'maple', 'ink-wash', 'particles', 'stars'};
    if (!allowed.contains(value) || _effectType == value) return;
    _effectType = value;
    if (value == 'none') _customFxConfig = null;
    await _persistAndNotify();
  }

  /// 一键套用典藏套组推荐参数（四季 + 水墨丹青：色盘 + 材质 + 透明度 + 控件质感 + 氛围微特效）。
  Future<void> applySeasonalSuite(String skinId) async {
    final palette = DeepSkinPalettes.findCurated(skinId);
    final preset = DcSkinAdapter.findPreset(skinId);
    _followOsAccent = false;
    _clearCustomPayload();
    _skinId = preset.id;
    _accentColorValue = preset.primaryColorValue;
    if (palette != null) {
      _surfaceMode = palette.recommendedSurface;
      _liquidGlassEnabled = palette.recommendedSurface != 'solid';
      _surfaceOpacity = palette.recommendedOpacity;
      _controlStyle = palette.recommendedControl;
      _effectType = palette.fxType;
    }
    await _persistAndNotify();
  }

  Future<void> setLiquidGlassEnabled(bool enabled) async {
    final nextSurface = enabled ? (_surfaceMode == 'solid' ? 'glass' : _surfaceMode) : 'solid';
    if (_liquidGlassEnabled == enabled && _surfaceMode == nextSurface) return;
    _liquidGlassEnabled = enabled;
    _surfaceMode = nextSurface;
    if (enabled && _surfaceOpacity >= 0.96) _surfaceOpacity = 0.72;
    await _persistAndNotify();
  }

  Future<void> setSurfaceMode(String mode) async {
    if (mode != 'solid' && mode != 'glass' && mode != 'transparent') return;
    final nextGlass = mode != 'solid';
    final nextOpacity = mode == 'solid'
        ? 1.0
        : (mode == 'transparent' ? _surfaceOpacity.clamp(0.20, 0.39) : _surfaceOpacity.clamp(0.45, 0.95));
    if (_surfaceMode == mode && _liquidGlassEnabled == nextGlass && _surfaceOpacity == nextOpacity) return;
    _surfaceMode = mode;
    _liquidGlassEnabled = nextGlass;
    _surfaceOpacity = nextOpacity;
    await _persistAndNotify();
  }

  Future<void> setSurfaceOpacity(double value) async {
    final clamped = value.clamp(0.20, 1.0).toDouble();
    final nextMode = clamped < 0.40 ? 'transparent' : (clamped < 0.96 ? 'glass' : 'solid');
    _surfaceOpacity = clamped;
    _surfaceMode = nextMode;
    _liquidGlassEnabled = nextMode != 'solid';
    await _persistAndNotify();
  }

  Future<void> setDensity(String value) async {
    if (value != 'auto' && value != 'compact' && value != 'default' && value != 'comfortable') return;
    if (_density == value) return;
    _density = value;
    await _persistAndNotify();
  }

  Future<void> setControlStyle(String value) async {
    if (value != 'flat' && value != 'glass' && value != 'glow') return;
    if (_controlStyle == value) return;
    _controlStyle = value;
    await _persistAndNotify();
  }

  Future<void> setWallpaperDim(double value) async {
    final clamped = value.clamp(0.0, 0.75).toDouble();
    if (_wallpaperDim == clamped) return;
    _wallpaperDim = clamped;
    await _persistAndNotify();
  }

  Future<void> setStatusBarMode(AppStatusBarMode mode) async {
    if (_statusBarMode == mode) return;
    _statusBarMode = mode;
    await _persistAndNotify();
  }

  Future<void> setCustomBackgroundPath(String? path) async {
    final next = (path ?? '').trim();
    if (_customBackgroundPath == next) return;
    _customBackgroundPath = next;
    await _persistAndNotify();
  }

  Future<void> setCustomBackgroundBlur(bool enabled) async {
    if (_customBackgroundBlur == enabled) return;
    _customBackgroundBlur = enabled;
    await _persistAndNotify();
  }

  /// 导入本地 `.dcskin` 2.0 皮肤包并应用（经 WCAG 对比度归一化，绝不联网或云同步）。
  Future<DcSkinPackage?> applyDcSkinJson(String rawJson, {bool saveToLibrary = true}) async {
    final pkg = DcSkinAdapter.importFromJson(rawJson);
    if (pkg == null) return null;
    _followOsAccent = false;
    _accentColorValue = pkg.primaryColor.value;
    _skinId = pkg.skinId ?? _skinId;
    _surfaceMode = pkg.surfaceMode;
    _liquidGlassEnabled = pkg.surfaceMode != 'solid';
    _surfaceOpacity = pkg.surfaceOpacity;
    _density = pkg.density;
    _controlStyle = pkg.controlStyle;
    _wallpaperDim = pkg.wallpaperDim;
    _radiusCard = pkg.radiusCard;
    _customPalettes = pkg.palettes;
    _customFxConfig = pkg.fxConfig;
    _customBadgeColor = pkg.badgeColor;
    _customTagline = pkg.tagline;
    _customSkinName = pkg.name;
    if (pkg.effectType != null && pkg.effectType!.isNotEmpty) {
      _effectType = pkg.effectType!;
    } else if (pkg.fxConfig != null) {
      _effectType = 'auto';
    }
    if (pkg.appearance == 'light') {
      _themeModePref = AppThemeModePref.light;
    } else if (pkg.appearance == 'dark') {
      _themeModePref = AppThemeModePref.dark;
    } else if (pkg.appearance == 'system') {
      _themeModePref = AppThemeModePref.auto;
    }
    if (saveToLibrary) {
      await LocalSkinLibraryService.instance.upsertFromJson(rawJson);
    }
    await _persistAndNotify();
    return pkg;
  }

  /// 导出当前本地 4+3 皮肤配置为完整自包含的 `.dcskin` 2.0 JSON。
  String exportDcSkinJson({String name = '墨海本地皮肤'}) {
    final curated = DeepSkinPalettes.findCurated(_skinId);
    final exportPalettes = _customPalettes ??
        (curated != null
            ? DcSkinPalettes(light: curated.light, dark: curated.dark)
            : DcSkinPalettes(
                light: DeepSkinPalettes.resolve(skinId: _skinId, brightness: Brightness.light, accent: accentColor),
                dark: DeepSkinPalettes.resolve(skinId: _skinId, brightness: Brightness.dark, accent: accentColor),
              ));
    return DcSkinAdapter.exportToJson(
      id: _skinId,
      name: name,
      tagline: activeTagline,
      badgeColor: activeBadgeColor,
      primaryColor: accentColor,
      skinId: _skinId,
      appearance: _themeModePref.key == 'auto' ? 'system' : _themeModePref.key,
      surfaceMode: _surfaceMode,
      surfaceOpacity: _surfaceOpacity,
      density: _density,
      controlStyle: _controlStyle,
      wallpaperDim: _wallpaperDim,
      radiusCard: _radiusCard,
      effectType: effectiveEffectType,
      palettes: exportPalettes,
      fxConfig: activeFxConfig,
    );
  }

  Future<void> resetDefaults() async {
    _themeModePref = AppThemeModePref.auto;
    _accentColorValue = defaultAccentColorValue;
    _followOsAccent = false;
    _skinId = defaultSkinId;
    _liquidGlassEnabled = false;
    _surfaceMode = 'solid';
    _surfaceOpacity = 0.78;
    _density = 'auto';
    _controlStyle = 'flat';
    _wallpaperDim = 0.36;
    _radiusCard = 14.0;
    _effectType = 'auto';
    _clearCustomPayload();
    _statusBarMode = AppStatusBarMode.auto;
    _customBackgroundPath = '';
    _customBackgroundBlur = false;
    await _persistAndNotify();
  }

  Map<String, dynamic> toJsonMap() => {
        'themeMode': _themeModePref.key,
        'accentColor': _accentColorValue,
        'followOsAccent': _followOsAccent,
        'skinId': _skinId,
        'liquidGlass': _liquidGlassEnabled,
        'surfaceMode': _surfaceMode,
        'surfaceOpacity': _surfaceOpacity,
        'density': _density,
        'controlStyle': _controlStyle,
        'wallpaperDim': _wallpaperDim,
        'radiusCard': _radiusCard,
        'effectType': _effectType,
        if (_customPalettes != null) 'customPalettes': _customPalettes!.toJsonMap(),
        if (_customFxConfig != null) 'customFxConfig': _customFxConfig!.toJsonMap(),
        if (_customBadgeColor != null) 'customBadgeColor': dcSkinColorToHex(_customBadgeColor!),
        if (_customTagline != null) 'customTagline': _customTagline,
        if (_customSkinName != null) 'customSkinName': _customSkinName,
        'statusBarMode': _statusBarMode.key,
        'customBackgroundPath': _customBackgroundPath,
        'customBackgroundBlur': _customBackgroundBlur,
      };

  void _applyMap(Map<dynamic, dynamic> raw) {
    _themeModePref = AppThemeModePref.fromKey(raw['themeMode']?.toString());
    final colorRaw = raw['accentColor'];
    if (colorRaw is int && colorRaw != 0) {
      _accentColorValue = colorRaw;
    } else if (colorRaw is String) {
      final parsed = int.tryParse(colorRaw.replaceFirst('#', ''), radix: 16);
      if (parsed != null && parsed != 0) {
        _accentColorValue = parsed <= 0xFFFFFF ? (0xFF000000 | parsed) : parsed;
      }
    }
    _followOsAccent = raw['followOsAccent'] == true;
    final rawSkinId = raw['skinId']?.toString().trim();
    if (rawSkinId != null && rawSkinId.isNotEmpty) _skinId = rawSkinId;
    _liquidGlassEnabled = raw['liquidGlass'] == true;
    final rawSurface = raw['surfaceMode']?.toString();
    _surfaceMode = (rawSurface == 'solid' || rawSurface == 'glass' || rawSurface == 'transparent')
        ? rawSurface!
        : (_liquidGlassEnabled ? 'glass' : 'solid');
    _liquidGlassEnabled = _surfaceMode != 'solid';
    _surfaceOpacity = (double.tryParse('${raw['surfaceOpacity'] ?? ''}') ?? 0.78).clamp(0.20, 1.0);
    final rawDensity = raw['density']?.toString();
    _density = (rawDensity == 'auto' || rawDensity == 'compact' || rawDensity == 'default' || rawDensity == 'comfortable')
        ? rawDensity!
        : 'auto';
    final rawCtrl = raw['controlStyle']?.toString();
    _controlStyle = (rawCtrl == 'flat' || rawCtrl == 'glass' || rawCtrl == 'glow') ? rawCtrl! : 'flat';
    _wallpaperDim = (double.tryParse('${raw['wallpaperDim'] ?? ''}') ?? 0.36).clamp(0.0, 0.75);
    _radiusCard = (double.tryParse('${raw['radiusCard'] ?? ''}') ?? 14.0).clamp(4.0, 26.0);
    final rawEffect = raw['effectType']?.toString().trim();
    const allowedEffects = {'auto', 'none', 'snow', 'sakura', 'sunbeam', 'maple', 'ink-wash', 'particles', 'stars'};
    _effectType = (rawEffect != null && allowedEffects.contains(rawEffect)) ? rawEffect : 'auto';
    _customPalettes = DcSkinPalettes.tryParse(raw['customPalettes']);
    _customFxConfig = DcSkinFxConfig.tryParse(raw['customFxConfig']);
    _customBadgeColor = parseStrictDcSkinHex(raw['customBadgeColor']);
    final rawTag = raw['customTagline']?.toString().trim();
    _customTagline = (rawTag != null && rawTag.isNotEmpty) ? rawTag : null;
    final rawNm = raw['customSkinName']?.toString().trim();
    _customSkinName = (rawNm != null && rawNm.isNotEmpty) ? rawNm : null;
    _statusBarMode = AppStatusBarMode.fromKey(raw['statusBarMode']?.toString());
    _customBackgroundPath = raw['customBackgroundPath']?.toString().trim() ?? '';
    _customBackgroundBlur = raw['customBackgroundBlur'] == true;
  }

  Future<void> _persistAndNotify() async {
    notifyListeners();
    try {
      await _writeVar(storageKey, jsonEncode(toJsonMap()));
    } catch (e) {
      debugPrint('AppearanceConfigService persist error: $e');
    }
  }

  Future<String?> _readVar(String key) {
    final override = debugVarReaderOverride;
    if (override != null) return override(key);
    return AppDatabase.instance.getVar(key);
  }

  Future<void> _writeVar(String key, String value) {
    final override = debugVarWriterOverride;
    if (override != null) return override(key, value);
    return AppDatabase.instance.putVar(key, value);
  }
}
