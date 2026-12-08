import 'package:flutter/material.dart';
import '../../../core/player/player_av_track_controller.dart';
import '../../../core/device/device_profile.dart';
import 'player_tv_av_settings.dart';

/// 播放器多音轨切换、内封/外挂字幕选择与字幕字号/时间轴延迟调节底板
class PlayerAvTracksSheet {
  PlayerAvTracksSheet._();

  static Future<void> show({
    required BuildContext context,
    required PlayerAvTrackController controller,
    required void Function(String message, IconData icon) onShowOsd,
    bool Function()? canApply,
  }) {
    if (DeviceProfile.isTv(context)) return showTvAvSettings(context, controller, onShowOsd, canApply: canApply);
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final theme = Theme.of(context);
            final maxH = (MediaQuery.sizeOf(context).height * 0.80).clamp(280.0, 620.0);
            final audioList = controller.audioTracks;
            final subList = controller.subtitleTracks;
            final activeAudio = controller.activeAudioTrack;
            final activeSub = controller.activeSubtitleTrack;

            return ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Container(
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: SafeArea(
                  top: false,
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
                            margin: const EdgeInsets.only(bottom: 12),
                            decoration: BoxDecoration(
                              color: Colors.grey.withAlpha(90),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            const Icon(Icons.subtitles_rounded, size: 20),
                            const SizedBox(width: 8),
                            const Text(
                              '多音轨与字幕设置',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                            ),
                            const Spacer(),
                            TextButton.icon(
                              onPressed: () async {
                                final loadedName = await controller.pickAndLoadLocalSubtitle();
                                if (loadedName != null && ctx.mounted) {
                                  setSheetState(() {});
                                  onShowOsd('已加载外挂字幕: $loadedName', Icons.closed_caption_rounded);
                                }
                              },
                              icon: const Icon(Icons.upload_file_rounded, size: 17),
                              label: const Text('导入本地字幕', style: TextStyle(fontSize: 12.5)),
                            ),
                          ],
                        ),
                        const Divider(height: 16),

                        // 1. 音轨切换
                        Row(
                          children: [
                            Text(
                              '音轨选择 (${audioList.length})',
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            const Spacer(),
                            if (audioList.isEmpty)
                              Text('当前片源仅含默认单音轨', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                          ],
                        ),
                        const SizedBox(height: 8),
                        if (audioList.isNotEmpty)
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: audioList.asMap().entries.map((entry) {
                              final track = entry.value;
                              final label = PlayerAvTrackController.formatAudioLabel(track, entry.key);
                              final isSelected = activeAudio?.id == track.id;
                              return ChoiceChip(
                                label: Text(label, style: const TextStyle(fontSize: 12)),
                                selected: isSelected,
                                onSelected: (_) async {
                                  await controller.selectAudioTrack(track);
                                  setSheetState(() {});
                                  onShowOsd('已切换音轨: $label', Icons.graphic_eq_rounded);
                                },
                              );
                            }).toList(),
                          ),
                        const SizedBox(height: 14),
                        const Divider(height: 1),
                        const SizedBox(height: 14),

                        // 2. 字幕轨道选择
                        Row(
                          children: [
                            Text(
                              '字幕轨道 (${subList.length})',
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                            ),
                            const Spacer(),
                            Text(
                              '支持 .srt / .ass / .vtt',
                              style: TextStyle(fontSize: 11, color: theme.hintColor),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('关闭字幕', style: TextStyle(fontSize: 12)),
                              selected: !controller.subtitlesEnabled || activeSub?.id == 'no',
                              onSelected: (_) async {
                                await controller.disableSubtitles();
                                setSheetState(() {});
                                onShowOsd('字幕已关闭', Icons.subtitles_off_rounded);
                              },
                            ),
                            ...subList.asMap().entries.map((entry) {
                              final track = entry.value;
                              final label = PlayerAvTrackController.formatSubtitleLabel(track, entry.key);
                              final isSelected = controller.subtitlesEnabled &&
                                  (activeSub?.id == track.id ||
                                      (track.uri && activeSub?.title != null && activeSub?.title == track.title));
                              return ChoiceChip(
                                label: ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 220),
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                selected: isSelected,
                                onSelected: (_) async {
                                  await controller.selectSubtitleTrack(track);
                                  setSheetState(() {});
                                  onShowOsd('已切换字幕: $label', Icons.closed_caption_rounded);
                                },
                              );
                            }),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Divider(height: 1),
                        const SizedBox(height: 12),

                        // 3. 字幕字号缩放与延迟同步
                        Row(
                          children: [
                            const Text('字幕字号', style: TextStyle(fontSize: 13)),
                            Expanded(
                              child: Slider(
                                value: controller.fontScale,
                                min: 0.7,
                                max: 1.6,
                                divisions: 9,
                                label: '${(controller.fontScale * 100).round()}%',
                                onChanged: (val) {
                                  controller.setFontScale(val);
                                  setSheetState(() {});
                                },
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: Text(
                                '${(controller.fontScale * 100).round()}%',
                                textAlign: TextAlign.end,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                            const Text('时间轴偏移', style: TextStyle(fontSize: 13)),
                            const Spacer(),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              onPressed: () async {
                                await controller.setSubtitleDelay(controller.delaySeconds - 0.5);
                                setSheetState(() {});
                              },
                              child: const Text('-0.5s', style: TextStyle(fontSize: 12)),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10),
                              child: Text(
                                '${controller.delaySeconds >= 0 ? "+" : ""}${controller.delaySeconds.toStringAsFixed(1)}s',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.bold,
                                  color: controller.delaySeconds == 0 ? null : theme.colorScheme.primary,
                                ),
                              ),
                            ),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(horizontal: 10),
                              ),
                              onPressed: () async {
                                await controller.setSubtitleDelay(controller.delaySeconds + 0.5);
                                setSheetState(() {});
                              },
                              child: const Text('+0.5s', style: TextStyle(fontSize: 12)),
                            ),
                            if (controller.delaySeconds != 0) ...[
                              const SizedBox(width: 6),
                              TextButton(
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                onPressed: () async {
                                  await controller.setSubtitleDelay(0.0);
                                  setSheetState(() {});
                                },
                                child: const Text('重置', style: TextStyle(fontSize: 12)),
                              ),
                            ],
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
