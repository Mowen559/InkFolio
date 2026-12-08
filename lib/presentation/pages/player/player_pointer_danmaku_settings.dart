import 'package:flutter/material.dart';

Future<void> showPointerDanmakuSettings({
  required BuildContext context,
  required bool danmakuEnabled,
  required double fontSize,
  required double opacity,
  String? danmakuSourceLabel,
  int danmakuCount = 0,
  required ValueChanged<bool> onEnabledChanged,
  required ValueChanged<double> onFontSizeChanged,
  required ValueChanged<double> onOpacityChanged,
  VoidCallback? onOpenDanmakuMatcher,
  bool Function()? canApply,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      bool currentEnabled = danmakuEnabled;
      double currentFontSize = fontSize;
      double currentOpacity = opacity;

      return StatefulBuilder(
        builder: (context, setSheetState) {
          final theme = Theme.of(context);
          return Container(
            decoration: BoxDecoration(
              color: theme.cardColor,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
            child: SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: Colors.grey.withOpacity(0.3),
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
                  const Divider(height: 20),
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
                      Text('${currentFontSize.toInt()}px',
                          style: const TextStyle(fontSize: 12)),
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
                      Text('${(currentOpacity * 100).toInt()}%',
                          style: const TextStyle(fontSize: 12)),
                    ],
                  ),
                  if (onOpenDanmakuMatcher != null) ...[
                    const Divider(height: 18),
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading:
                          const Icon(Icons.manage_search_rounded, size: 22),
                      title: const Text('搜索 / 切换弹幕源或导入本地 XML',
                          style: TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        danmakuCount > 0
                            ? '当前已装载: ${danmakuSourceLabel ?? '弹幕库'} ($danmakuCount 条)'
                            : '支持弹弹play、B站公开弹幕/BV号与本地 XML',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      trailing:
                          const Icon(Icons.chevron_right_rounded, size: 20),
                      onTap: () {
                        Navigator.pop(ctx);
                        onOpenDanmakuMatcher();
                      },
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      );
    },
  );
}
