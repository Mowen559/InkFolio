import 'package:flutter/material.dart';

/// 阅读器护眼主题枚举
enum ReaderThemeMode {
  parchment,
  green,
  white,
  dark,
}

/// 沉浸式阅读器主题色彩与样式配置
class ReaderThemeConfig {
  final String name;
  final Color background;
  final Color textColor;
  final Color barColor;
  final Color cardColor;

  const ReaderThemeConfig({
    required this.name,
    required this.background,
    required this.textColor,
    required this.barColor,
    required this.cardColor,
  });

  static const ReaderThemeConfig parchment = ReaderThemeConfig(
    name: '羊皮纸',
    background: Color(0xFFF4ECD8),
    textColor: Color(0xFF3E2F1C),
    barColor: Color(0xFFE8DFC8),
    cardColor: Color(0xFFE2D6BC),
  );

  static const ReaderThemeConfig green = ReaderThemeConfig(
    name: '竹叶青',
    background: Color(0xFFCCE8CF),
    textColor: Color(0xFF1E3B22),
    barColor: Color(0xFFBCE0BF),
    cardColor: Color(0xFFAED4B2),
  );

  static const ReaderThemeConfig white = ReaderThemeConfig(
    name: '水墨白',
    background: Color(0xFFFAF9F6),
    textColor: Color(0xFF262626),
    barColor: Color(0xFFEEEEEE),
    cardColor: Color(0xFFE2E2E2),
  );

  static const ReaderThemeConfig dark = ReaderThemeConfig(
    name: '暗夜黑',
    background: Color(0xFF18181A),
    textColor: Color(0xFFD0D0D5),
    barColor: Color(0xFF242426),
    cardColor: Color(0xFF2A2A2E),
  );

  static ReaderThemeConfig fromMode(ReaderThemeMode mode) {
    switch (mode) {
      case ReaderThemeMode.green:
        return green;
      case ReaderThemeMode.white:
        return white;
      case ReaderThemeMode.dark:
        return dark;
      case ReaderThemeMode.parchment:
      default:
        return parchment;
    }
  }
}
