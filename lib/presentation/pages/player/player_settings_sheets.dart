import 'package:flutter/material.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/player_skip_intro_outro.dart';
import 'player_bottom_controls_layout.dart';
import 'player_skip_settings_section.dart';

/// 播放器设置抽屉与高级浮层组件 (PlayerSettingsSheets)
///
/// 专职负责：
/// 1. 弹幕偏好设置底板 (字号大小、透明度、开关)；
/// 2. 竖屏/窄屏播放与画质更多设置底板 (离线下载入口、清晰度轨道选择、倍速调节、画面裁剪比例、小窗/画中画快捷动作)。
class PlayerSettingsSheets {
  /// 弹幕设置浮层 (字号、透明度、开关、匹配源与手动搜索入口)
  static void showDanmakuSettings({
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
                    if (onOpenDanmakuMatcher != null) ...[
                      const Divider(height: 18),
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.manage_search_rounded, size: 22),
                        title: const Text('搜索 / 切换弹幕源或导入本地 XML', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          danmakuCount > 0
                              ? '当前已装载: ${danmakuSourceLabel ?? '弹幕库'} ($danmakuCount 条)'
                              : '支持弹弹play、B站公开弹幕/BV号与本地 XML',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                        trailing: const Icon(Icons.chevron_right_rounded, size: 20),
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

  /// 小屏幕 / 竖屏播放更多设置面板 (画质清晰度、播放倍速、画面比例、快捷开关)
  static void showPlayerMoreSettings({
    required BuildContext context,
    required List<M3u8Track> m3u8Tracks,
    required M3u8Track? currentTrack,
    required double playbackRate,
    required BoxFit fitMode,
    required bool systemPipSupported,
    bool? danmakuEnabled,
    int audioTrackCount = 0,
    int subtitleTrackCount = 0,
    String? sleepTimerStatusLabel,
    VoidCallback? onOpenAvTracks,
    VoidCallback? onOpenPictureEq,
    VoidCallback? onOpenSleepTimer,
    VoidCallback? onToggleDanmaku,
    required VoidCallback onOpenDownload,
    required ValueChanged<M3u8Track> onSelectTrack,
    required ValueChanged<double> onSelectPlaybackRate,
    required ValueChanged<BoxFit> onSelectFitMode,
    required VoidCallback onOpenDanmakuSettings,
    required VoidCallback onEnterInAppPip,
    required VoidCallback onEnterSystemPip,
    String? seriesName,
    SeriesSkipRule? skipRule,
    Duration currentPosition = Duration.zero,
    Duration totalDuration = Duration.zero,
    ValueChanged<SeriesSkipRule?>? onSkipRuleChanged,
  }) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        double curRate = playbackRate;
        BoxFit curFit = fitMode;
        bool curDanmaku = danmakuEnabled ?? true;

        return StatefulBuilder(
          builder: (context, setSheetState) {
            final theme = Theme.of(context);
            final maxSheetHeight = (MediaQuery.sizeOf(context).height * 0.82).clamp(280.0, 660.0);
            return ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxSheetHeight),
              child: Container(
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
                      if (onOpenAvTracks != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.subtitles_rounded),
                          title: const Text('多音轨与外挂字幕', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                          subtitle: Text(
                            '音轨 $audioTrackCount 条 · 字幕 $subtitleTrackCount 条 · 支持导入 .srt/.ass/.vtt',
                            style: const TextStyle(fontSize: 11),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 20),
                          onTap: () {
                            Navigator.pop(ctx);
                            onOpenAvTracks();
                          },
                        ),
                      if (onOpenPictureEq != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.tune_rounded),
                          title: const Text('画面均衡调节', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                          subtitle: const Text('实时调整亮度、对比度、饱和度、色调与伽马', style: TextStyle(fontSize: 11)),
                          trailing: const Icon(Icons.chevron_right, size: 20),
                          onTap: () {
                            Navigator.pop(ctx);
                            onOpenPictureEq();
                          },
                        ),
                      if (onOpenSleepTimer != null)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(
                            Icons.bedtime_rounded,
                            color: sleepTimerStatusLabel != null ? Theme.of(ctx).colorScheme.primary : null,
                          ),
                          title: const Text('睡眠定时关闭', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                          subtitle: Text(
                            sleepTimerStatusLabel != null
                                ? '已开启：$sleepTimerStatusLabel'
                                : '支持倒计时自动暂停、+10分钟顺延与播完本集停',
                            style: TextStyle(
                              fontSize: 11,
                              color: sleepTimerStatusLabel != null ? Theme.of(ctx).colorScheme.primary : null,
                            ),
                          ),
                          trailing: const Icon(Icons.chevron_right, size: 20),
                          onTap: () {
                            Navigator.pop(ctx);
                            onOpenSleepTimer();
                          },
                        ),
                      const PlayerBottomControlsPositionSwitch(),
                      const Divider(),
                      const SizedBox(height: 8),

                      // 1. 线路 / 画质清晰度选择（多行弹性 Wrap + 限高滚动，杜绝移动端堆积裁切）
                      if (m3u8Tracks.isNotEmpty) ...[
                        Row(
                          children: [
                            Text(
                              '线路 / 清晰度 (共 ${m3u8Tracks.length} 条)',
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            const Spacer(),
                            Flexible(
                              child: Text(
                                currentTrack?.label ?? '默认',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 12, color: theme.colorScheme.primary),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 196),
                          child: SingleChildScrollView(
                            physics: const BouncingScrollPhysics(),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: m3u8Tracks.map((t) {
                                final isCur = t.url == currentTrack?.url;
                                return ChoiceChip(
                                  label: ConstrainedBox(
                                    constraints: const BoxConstraints(maxWidth: 210),
                                    child: Text(
                                      t.label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontSize: 12.5),
                                    ),
                                  ),
                                  selected: isCur,
                                  onSelected: (_) {
                                    Navigator.pop(ctx);
                                    onSelectTrack(t);
                                  },
                                );
                              }).toList(),
                            ),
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

                      // 4. 片头片尾记忆调节
                      if (onSkipRuleChanged != null) ...[
                        PlayerSkipSettingsSection(
                          seriesName: seriesName ?? '当前影片',
                          initialRule: skipRule,
                          currentPosition: currentPosition,
                          totalDuration: totalDuration,
                          onRuleChanged: onSkipRuleChanged,
                        ),
                        const SizedBox(height: 14),
                        const Divider(height: 1),
                        const SizedBox(height: 14),
                      ],

                      // 5. 高级与快捷操作
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        alignment: WrapAlignment.spaceEvenly,
                        children: [
                          if (onToggleDanmaku != null)
                            TextButton.icon(
                              onPressed: () {
                                curDanmaku = !curDanmaku;
                                onToggleDanmaku();
                                setSheetState(() {});
                              },
                              icon: Icon(
                                curDanmaku ? Icons.comment : Icons.comments_disabled_outlined,
                                size: 18,
                              ),
                              label: Text(curDanmaku ? '关闭弹幕' : '开启弹幕'),
                            ),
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
              ),
            );
          },
        );
      },
    );
  }
}
