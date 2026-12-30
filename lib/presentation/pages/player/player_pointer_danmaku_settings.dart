import 'package:flutter/material.dart';
import '../../../core/config/danmaku_preferences.dart';
import '../../../core/kernel/font_asset_registry.dart';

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
  FontAssetRegistry.instance.ensurePersistedFontsScanned();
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
      final prefs = DanmakuPreferences.instance;
      bool showScroll = prefs.showScroll;
      bool showTop = prefs.showTop;
      bool showBottom = prefs.showBottom;
      bool showReverse = prefs.showReverse;
      double strokeScale = prefs.strokeWidthScale;
      bool textGradient = prefs.textGradient;
      String selectedFont = prefs.fontFamily;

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
                        const SizedBox(height: 8),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            const Text('显示类型', style: TextStyle(fontSize: 13)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                children: [
                                  FilterChip(
                                    label: const Text('滚动', style: TextStyle(fontSize: 12)),
                                    visualDensity: VisualDensity.compact,
                                    selected: showScroll,
                                    onSelected: currentEnabled ? (v) { showScroll = v; prefs.setShowScroll(v); setSheetState(() {}); } : null,
                                  ),
                                  FilterChip(
                                    label: const Text('顶部', style: TextStyle(fontSize: 12)),
                                    visualDensity: VisualDensity.compact,
                                    selected: showTop,
                                    onSelected: currentEnabled ? (v) { showTop = v; prefs.setShowTop(v); setSheetState(() {}); } : null,
                                  ),
                                  FilterChip(
                                    label: const Text('底部', style: TextStyle(fontSize: 12)),
                                    visualDensity: VisualDensity.compact,
                                    selected: showBottom,
                                    onSelected: currentEnabled ? (v) { showBottom = v; prefs.setShowBottom(v); setSheetState(() {}); } : null,
                                  ),
                                  FilterChip(
                                    label: const Text('逆向', style: TextStyle(fontSize: 12)),
                                    visualDensity: VisualDensity.compact,
                                    selected: showReverse,
                                    onSelected: currentEnabled ? (v) { showReverse = v; prefs.setShowReverse(v); setSheetState(() {}); } : null,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Text('描边粗细', style: TextStyle(fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: strokeScale,
                                min: DanmakuPreferences.minStrokeScale,
                                max: DanmakuPreferences.maxStrokeScale,
                                divisions: 8,
                                label: '${(strokeScale * 100).round()}%',
                                onChanged: currentEnabled
                                    ? (v) {
                                        strokeScale = v;
                                        prefs.setStrokeWidthScale(v);
                                        setSheetState(() {});
                                      }
                                    : null,
                              ),
                            ),
                            SizedBox(width: 44, child: Text('${(strokeScale * 100).round()}%', textAlign: TextAlign.right, style: const TextStyle(fontSize: 12))),
                          ],
                        ),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('文字柔光渐变', style: TextStyle(fontSize: 13)),
                          value: textGradient,
                          onChanged: currentEnabled ? (v) { textGradient = v; prefs.setTextGradient(v); setSheetState(() {}); } : null,
                        ),
                        Row(
                          children: [
                            const Text('弹幕字体', style: TextStyle(fontSize: 13)),
                            const SizedBox(width: 12),
                            Expanded(
                              child: DropdownButton<String>(
                                isExpanded: true,
                                value: FontAssetRegistry.instance.registeredFonts.any((f) => f.familyName == selectedFont) ? selectedFont : '',
                                items: [
                                  const DropdownMenuItem(value: '', child: Text('系统默认字体', style: TextStyle(fontSize: 12.5))),
                                  for (final f in FontAssetRegistry.instance.registeredFonts)
                                    DropdownMenuItem(value: f.familyName, child: Text(f.displayName, style: const TextStyle(fontSize: 12.5))),
                                ],
                                onChanged: currentEnabled
                                    ? (v) {
                                        selectedFont = v ?? '';
                                        prefs.setFontFamily(selectedFont);
                                        if (selectedFont.isNotEmpty) FontAssetRegistry.instance.ensureFontLoaded(selectedFont);
                                        setSheetState(() {});
                                      }
                                    : null,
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
