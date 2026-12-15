import 'package:flutter/material.dart';
import '../../../core/config/danmaku_preferences.dart';
import 'tv_settings_models.dart';

Future<void> showTvDanmakuSettings(
    {required BuildContext context,
    required bool danmakuEnabled,
    required double fontSize,
    required double opacity,
    double displayArea = 1.0,
    required ValueChanged<bool> onEnabledChanged,
    required ValueChanged<double> onFontSizeChanged,
    required ValueChanged<double> onOpacityChanged,
    ValueChanged<double>? onDisplayAreaChanged,
    VoidCallback? onOpenDanmakuMatcher,
    bool Function()? canApply}) {
  const areaPresets = <double>[0.25, 0.5, 0.75, 1.0];
  String areaLabel(double v) {
    if (v <= 0.3) return '1/4 屏';
    if (v <= 0.55) return '半屏';
    if (v <= 0.85) return '3/4 屏';
    return '全屏';
  }

  var enabled = danmakuEnabled, size = fontSize, alpha = opacity;
  var speed = DanmakuPreferences.instance.danmakuSpeed;
  var colorModeIndex = DanmakuColorMode.values.indexOf(DanmakuPreferences.instance.colorMode);
  if (colorModeIndex < 0) colorModeIndex = 0;
  var areaIndex = 3;
  var bestDiff = 999.0;
  for (var i = 0; i < areaPresets.length; i++) {
    final diff = (areaPresets[i] - displayArea).abs();
    if (diff < bestDiff) {
      bestDiff = diff;
      areaIndex = i;
    }
  }
  return showTvSettings(context, title: '弹幕偏好', canApply: canApply, groups: [
    TvSettingGroup('弹幕', [
      TvSettingEntry(
          id: 'danmaku-enabled',
          title: '显示弹幕',
          value: () => enabled ? '开启' : '关闭',
          onActivate: () {
            enabled = !enabled;
            onEnabledChanged(enabled);
          }),
      TvSettingEntry(
          id: 'danmaku-size',
          title: '字号',
          value: () => '${size.round()}px',
          hint: '左右调节，每次 1px',
          isEnabled: () => enabled,
          onStep: (step) {
            size = (size + step).clamp(11, 24).toDouble();
            onFontSizeChanged(size);
          }),
      TvSettingEntry(
          id: 'danmaku-opacity',
          title: '不透明度',
          value: () => '${(alpha * 100).round()}%',
          hint: '左右调节，每次 10%',
          isEnabled: () => enabled,
          onStep: (step) {
            alpha = (alpha + step * .1).clamp(.2, 1).toDouble();
            onOpacityChanged(alpha);
          }),
      TvSettingEntry(
          id: 'danmaku-area',
          title: '显示区域',
          value: () => areaLabel(areaPresets[areaIndex]),
          hint: '左右切换显示高度范围',
          isEnabled: () => enabled,
          onStep: (step) {
            areaIndex = (areaIndex + step).clamp(0, areaPresets.length - 1);
            onDisplayAreaChanged?.call(areaPresets[areaIndex]);
          }),
      TvSettingEntry(
          id: 'danmaku-speed',
          title: '弹幕速度',
          value: () => '${speed.toStringAsFixed(1)}x',
          hint: '左右调节，每次 0.1x（0.5x 极慢 ~ 1.5x 较快）',
          isEnabled: () => enabled,
          onStep: (step) {
            speed = double.parse((speed + step * 0.1)
                .clamp(DanmakuPreferences.minSpeed, DanmakuPreferences.maxSpeed)
                .toStringAsFixed(1));
            DanmakuPreferences.instance.setDanmakuSpeed(speed);
          }),
      TvSettingEntry(
          id: 'danmaku-color-mode',
          title: '色彩风格',
          value: () => DanmakuColorMode.values[colorModeIndex].label,
          hint: '左右切换护眼柔彩 / 原生色彩 / 纯净纯白',
          isEnabled: () => enabled,
          onStep: (step) {
            colorModeIndex =
                (colorModeIndex + step).clamp(0, DanmakuColorMode.values.length - 1);
            DanmakuPreferences.instance.setColorMode(DanmakuColorMode.values[colorModeIndex]);
          }),
      TvSettingEntry(
          id: 'danmaku-source',
          title: '搜索 / 切换弹幕源或导入本地 XML',
          onActivate: onOpenDanmakuMatcher),
    ])
  ]);
}
