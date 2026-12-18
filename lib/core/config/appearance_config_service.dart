import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../database/app_database.dart';

/// 全局背景模式
enum AppThemeModePref {
  auto('auto', '跟随系统', ThemeMode.system),
  light('light', '日间', ThemeMode.light),
  dark('dark', '黑夜', ThemeMode.dark);

  final String key;
  final String label;
  final ThemeMode themeMode;
  const AppThemeModePref(this.key, this.label, this.themeMode);

  static AppThemeModePref fromKey(String? raw) {
    for (final v in values) {
      if (v.key == raw) return v;
    }
    return AppThemeModePref.auto;
  }
}

/// 系统状态栏模式
enum AppStatusBarMode {
  auto('auto', '自动适配'),
  lightIcons('lightIcons', '浅色图标'),
  darkIcons('darkIcons', '深色图标'),
  hidden('hidden', '沉浸隐藏');

  final String key;
  final String label;
  const AppStatusBarMode(this.key, this.label);

  static AppStatusBarMode fromKey(String? raw) {
    for (final v in values) {
      if (v.key == raw) return v;
    }
    return AppStatusBarMode.auto;
  }
}

/// 预设主题强调色
class AppearanceAccentPreset {
  final String id;
  final String label;
  final int colorValue;

  const AppearanceAccentPreset(this.id, this.label, this.colorValue);

  Color get color => Color(colorValue);
}

const List<AppearanceAccentPreset> kAppearanceAccentPresets = [
  AppearanceAccentPreset('indigo', '极光靛', 0xFF4F46E5),
  AppearanceAccentPreset('rose', '玫瑰红', 0xFFE11D48),
  AppearanceAccentPreset('cyan', '青碧蓝', 0xFF06B6D4),
  AppearanceAccentPreset('emerald', '翡翠绿', 0xFF10B981),
  AppearanceAccentPreset('amber', '琥珀金', 0xFFF59E0B),
  AppearanceAccentPreset('violet', '紫罗兰', 0xFF8B5CF6),
];

/// 原生四维外观配置服务（背景模式 / 强调色 / 液态玻璃 / 状态栏）
class AppearanceConfigService extends ChangeNotifier {
  AppearanceConfigService._();
  static final AppearanceConfigService instance = AppearanceConfigService._();

  static const String storageKey = 'sys_appearance_config_v1';
  static const int defaultAccentColorValue = 0xFF4F46E5;

  AppThemeModePref _themeModePref = AppThemeModePref.auto;
  int _accentColorValue = defaultAccentColorValue;
  bool _liquidGlassEnabled = false;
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
  bool get liquidGlassEnabled => _liquidGlassEnabled;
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

  String get surfaceLabel => _themeModePref.key;

  String get accentLabel {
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
      if (_statusBarMode != AppStatusBarMode.auto) _statusBarMode.label,
    ];
    return parts.join(' · ');
  }

  Future<void> init({bool force = false}) async {
    if (_initialized && !force) return;
    _initialized = true;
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
    if (_accentColorValue == colorValue) return;
    _accentColorValue = colorValue;
    await _persistAndNotify();
  }

  Future<void> setLiquidGlassEnabled(bool enabled) async {
    if (_liquidGlassEnabled == enabled) return;
    _liquidGlassEnabled = enabled;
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

  Future<void> resetDefaults() async {
    _themeModePref = AppThemeModePref.auto;
    _accentColorValue = defaultAccentColorValue;
    _liquidGlassEnabled = false;
    _statusBarMode = AppStatusBarMode.auto;
    _customBackgroundPath = '';
    _customBackgroundBlur = false;
    await _persistAndNotify();
  }

  Map<String, dynamic> toJsonMap() => {
        'themeMode': _themeModePref.key,
        'accentColor': _accentColorValue,
        'liquidGlass': _liquidGlassEnabled,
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
    _liquidGlassEnabled = raw['liquidGlass'] == true;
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
