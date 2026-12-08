import 'package:flutter/material.dart';
import 'tv_settings_models.dart';

Future<void> showTvDanmakuSettings(
    {required BuildContext context,
    required bool danmakuEnabled,
    required double fontSize,
    required double opacity,
    required ValueChanged<bool> onEnabledChanged,
    required ValueChanged<double> onFontSizeChanged,
    required ValueChanged<double> onOpacityChanged,
    VoidCallback? onOpenDanmakuMatcher,
    bool Function()? canApply}) {
  var enabled = danmakuEnabled, size = fontSize, alpha = opacity;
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
          id: 'danmaku-source',
          title: '搜索 / 切换弹幕源或导入本地 XML',
          onActivate: onOpenDanmakuMatcher),
    ])
  ]);
}
