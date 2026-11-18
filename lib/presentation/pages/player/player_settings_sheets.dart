import 'package:flutter/material.dart';
import '../../../core/player/m3u8_quality_service.dart';

/// 播放器设置抽屉与高级浮层组件 (PlayerSettingsSheets)
///
/// 专职负责：
/// 1. 弹幕偏好设置底板 (字号大小、透明度、开关)；
/// 2. 竖屏/窄屏播放与画质更多设置底板 (离线下载入口、清晰度轨道选择、倍速调节、画面裁剪比例、小窗/画中画快捷动作)。
class PlayerSettingsSheets {
  /// 弹幕设置浮层 (字号、透明度、开关)
  static void showDanmakuSettings({
    required BuildContext context,
    required bool danmakuEnabled,
    required double fontSize,
    required double opacity,
    required ValueChanged<bool> onEnabledChanged,
    required ValueChanged<double> onFontSizeChanged,
    required ValueChanged<double> onOpacityChanged,
  }) {
    showModalBottomSheet(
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
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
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
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
                        Text('${currentFontSize.toInt()}px', style: const TextStyle(fontSize: 12)),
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
                        Text('${(currentOpacity * 100).toInt()}%', style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  /// 小屏幕 / 竖屏播放更多设置面板 (画质清晰度、播放倍速、画面比例、快捷开关)
  static void showPlayerMoreSettings({
    required BuildContext context,
    required List<M3u8Track> m3u8Tracks,
    required M3u8Track? currentTrack,
    required double playbackRate,
    required BoxFit fitMode,
    required bool systemPipSupported,
    required VoidCallback onOpenDownload,
    required ValueChanged<M3u8Track> onSelectTrack,
    required ValueChanged<double> onSelectPlaybackRate,
    required ValueChanged<BoxFit> onSelectFitMode,
    required VoidCallback onOpenDanmakuSettings,
    required VoidCallback onEnterInAppPip,
    required VoidCallback onEnterSystemPip,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        double curRate = playbackRate;
        BoxFit curFit = fitMode;

        return StatefulBuilder(
          builder: (context, setSheetState) {
            final theme = Theme.of(context);
            return Container(
              decoration: BoxDecoration(
                color: theme.cardColor,
                borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
              ),
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
              child: SafeArea(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: Colors.grey.withOpacity(0.3),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const Text(
                        '播放与画质设置',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 8),
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.download_for_offline_rounded),
                        title: const Text('离线缓存下载', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                        subtitle: const Text('下载当前影片以便脱机无网播放', style: TextStyle(fontSize: 11)),
                        trailing: const Icon(Icons.chevron_right, size: 20),
                        onTap: () {
                          Navigator.pop(ctx);
                          onOpenDownload();
                        },
                      ),
                      const Divider(),
                      const SizedBox(height: 8),

                      // 1. 画质清晰度选择
                      if (m3u8Tracks.isNotEmpty) ...[
                        Row(
                          children: [
                            const Text('清晰度', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                            const Spacer(),
                            Text(
                              currentTrack?.label ?? '默认',
                              style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: m3u8Tracks.map((t) {
                              final isCur = t.url == currentTrack?.url;
                              return Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(t.label, style: const TextStyle(fontSize: 12)),
                                  selected: isCur,
                                  onSelected: (_) {
                                    Navigator.pop(ctx);
                                    onSelectTrack(t);
                                  },
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Divider(height: 1),
                        const SizedBox(height: 14),
                      ],

                      // 2. 播放倍速
                      Row(
                        children: [
                          const Text('播放倍速', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                          const Spacer(),
                          Text(
                            '${curRate}x',
                            style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0].map((rate) {
                            final isCur = curRate == rate;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text('${rate}x', style: const TextStyle(fontSize: 12)),
                                selected: isCur,
                                onSelected: (_) {
                                  curRate = rate;
                                  onSelectPlaybackRate(rate);
                                  setSheetState(() {});
                                },
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      const SizedBox(height: 14),

                      // 3. 画面比例
                      const Text('画面比例', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('默认比例', style: TextStyle(fontSize: 12))),
                              selected: curFit == BoxFit.contain,
                              onSelected: (_) {
                                curFit = BoxFit.contain;
                                onSelectFitMode(BoxFit.contain);
                                setSheetState(() {});
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('铺满裁剪', style: TextStyle(fontSize: 12))),
                              selected: curFit == BoxFit.cover,
                              onSelected: (_) {
                                curFit = BoxFit.cover;
                                onSelectFitMode(BoxFit.cover);
                                setSheetState(() {});
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ChoiceChip(
                              label: const Center(child: Text('强制拉伸', style: TextStyle(fontSize: 12))),
                              selected: curFit == BoxFit.fill,
                              onSelected: (_) {
                                curFit = BoxFit.fill;
                                onSelectFitMode(BoxFit.fill);
                                setSheetState(() {});
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      const Divider(height: 1),
                      const SizedBox(height: 14),

                      // 4. 高级与快捷操作
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              onOpenDanmakuSettings();
                            },
                            icon: const Icon(Icons.tune_rounded, size: 18),
                            label: const Text('弹幕设置'),
                          ),
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              onEnterInAppPip();
                            },
                            icon: const Icon(Icons.picture_in_picture_alt_rounded, size: 18),
                            label: const Text('应用内小窗'),
                          ),
                          if (systemPipSupported)
                            TextButton.icon(
                              onPressed: () {
                                Navigator.pop(ctx);
                                onEnterSystemPip();
                              },
                              icon: const Icon(Icons.picture_in_picture_rounded, size: 18),
                              label: const Text('系统画中画'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
