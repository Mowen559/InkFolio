import 'package:flutter/material.dart';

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
