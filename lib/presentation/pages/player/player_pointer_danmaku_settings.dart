import 'package:flutter/material.dart';
import '../../../core/config/danmaku_preferences.dart';

Future<void> showPointerDanmakuSettings({
  required BuildContext context,
  required bool danmakuEnabled,
  required double fontSize,
  required double opacity,
  double displayArea = 1.0,
  String? danmakuSourceLabel,
  int danmakuCount = 0,
  required ValueChanged<bool> onEnabledChanged,
  required ValueChanged<double> onFontSizeChanged,
  required ValueChanged<double> onOpacityChanged,
  ValueChanged<double>? onDisplayAreaChanged,
  VoidCallback? onOpenDanmakuMatcher,
  bool Function()? canApply,
}) {
  const areaOptions = <(double, String)>[
    (0.25, '1/4 屏'),
    (0.50, '半屏'),
    (0.75, '3/4 屏'),
    (1.00, '全屏'),
  ];
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      bool currentEnabled = danmakuEnabled;
      double currentFontSize = fontSize.clamp(11.0, 24.0).toDouble();
      double currentOpacity = opacity.clamp(0.2, 1.0).toDouble();
      double currentArea = displayArea.clamp(0.25, 1.0).toDouble();
      double currentSpeed = DanmakuPreferences.instance.danmakuSpeed;
      DanmakuColorMode currentColorMode = DanmakuPreferences.instance.colorMode;

      return StatefulBuilder(
        builder: (context, setSheetState) {
          final theme = Theme.of(context);
          final size = MediaQuery.sizeOf(context);
          final isCompact = size.height < 500 || size.width < 400;
          return Align(
            alignment: Alignment.bottomCenter,
            heightFactor: 1.0,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 520,
                maxHeight: size.height * 0.85,
              ),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      isCompact ? 16 : 20,
                      isCompact ? 12 : 16,
                      isCompact ? 16 : 20,
                      isCompact ? 16 : 24,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            margin:
                                EdgeInsets.only(bottom: isCompact ? 10 : 14),
                            decoration: BoxDecoration(
                              color: Colors.grey.withAlpha(76),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              '弹幕偏好设置',
                              style: TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            Switch(
                              value: currentEnabled,
                              onChanged: (val) {
                                currentEnabled = val;
                                onEnabledChanged(val);
                                setSheetState(() {});
                              },
                            ),
                          ],
                        ),
                        Divider(height: isCompact ? 12 : 18),
                        Row(
                          children: [
                            const Text('字号大小', style: TextStyle(fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: currentFontSize,
                                min: 11.0,
                                max: 24.0,
                                divisions: 13,
                                label: '${currentFontSize.toInt()}px',
                                onChanged: currentEnabled
                                    ? (val) {
                                        currentFontSize = val;
                                        onFontSizeChanged(val);
                                        setSheetState(() {});
                                      }
                                    : null,
                              ),
                            ),
                            SizedBox(
                              width: 40,
                              child: Text('${currentFontSize.toInt()}px',
                                  textAlign: TextAlign.end,
                                  style: const TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Text('不透明度', style: TextStyle(fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: currentOpacity,
                                min: 0.2,
                                max: 1.0,
                                divisions: 8,
                                label: '${(currentOpacity * 100).toInt()}%',
                                onChanged: currentEnabled
                                    ? (val) {
                                        currentOpacity = val;
                                        onOpacityChanged(val);
                                        setSheetState(() {});
                                      }
                                    : null,
                              ),
                            ),
                            SizedBox(
                              width: 40,
                              child: Text('${(currentOpacity * 100).toInt()}%',
                                  textAlign: TextAlign.end,
                                  style: const TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Text('弹幕速度', style: TextStyle(fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: currentSpeed,
                                min: DanmakuPreferences.minSpeed,
                                max: DanmakuPreferences.maxSpeed,
                                divisions: 10,
                                label: '${currentSpeed.toStringAsFixed(1)}x',
                                onChanged: currentEnabled
                                    ? (val) {
                                        currentSpeed = double.parse(val.toStringAsFixed(1));
                                        DanmakuPreferences.instance.setDanmakuSpeed(currentSpeed);
                                        setSheetState(() {});
                                      }
                                    : null,
                              ),
                            ),
                            SizedBox(
                              width: 40,
                              child: Text('${currentSpeed.toStringAsFixed(1)}x',
                                  textAlign: TextAlign.end,
                                  style: const TextStyle(fontSize: 12)),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const Text('色彩风格', style: TextStyle(fontSize: 13)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  for (final mode in DanmakuColorMode.values)
                                    ChoiceChip(
                                      label: Text(mode.label,
                                          style: const TextStyle(fontSize: 12)),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      selected: currentColorMode == mode,
                                      onSelected: currentEnabled
                                          ? (_) {
                                              currentColorMode = mode;
                                              DanmakuPreferences.instance.setColorMode(mode);
                                              setSheetState(() {});
                                            }
                                          : null,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const Text('显示区域', style: TextStyle(fontSize: 13)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  for (final (preset, label) in areaOptions)
                                    ChoiceChip(
                                      label: Text(label,
                                          style: const TextStyle(fontSize: 12)),
                                      visualDensity: VisualDensity.compact,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      selected:
                                          (currentArea - preset).abs() < 0.05,
                                      onSelected: currentEnabled
                                          ? (_) {
                                              currentArea = preset;
                                              onDisplayAreaChanged
                                                  ?.call(preset);
                                              setSheetState(() {});
                                            }
                                          : null,
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (onOpenDanmakuMatcher != null) ...[
                          Divider(height: isCompact ? 14 : 18),
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: const Icon(Icons.manage_search_rounded,
                                size: 22),
                            title: const Text('搜索 / 切换弹幕源或导入本地 XML',
                                style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600)),
                            subtitle: Text(
                              danmakuCount > 0
                                  ? '当前已装载: ${danmakuSourceLabel ?? '弹幕库'} ($danmakuCount 条)'
                                  : '支持已注入弹幕小程序选源、自动识别与本地 XML',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded,
                                size: 20),
                            onTap: () {
                              Navigator.pop(ctx);
                              onOpenDanmakuMatcher();
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      );
    },
  );
}
