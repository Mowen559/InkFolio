import 'package:flutter/material.dart';

import '../../../core/player/danmaku_service.dart';
import '../../../core/player/player_interaction_math.dart';
import '../../../core/player/player_skip_intro_outro.dart';
import '../../../core/player/video_thumbnail_catalog.dart';
import '../../components/danmaku_heatmap.dart';
import '../../components/player/player_seek_thumbnail_preview.dart';
import 'player_skip_settings_section.dart';

/// 播放器进度条、弹幕热力图、片头尾打点与悬停/拖动缩略图预览组件
class PlayerSeekProgressBar extends StatelessWidget {
  final Duration displayPos;
  final Duration duration;
  final Duration bufferPosition;
  final bool isSmallScreen;
  final bool isFocused;
  final bool isScrubbing;
  final bool hasHover;
  final double sliderVal;
  final double maxSecs;
  final List<DanmakuItem> danmakuList;
  final SeriesSkipRule? skipRule;
  final VideoThumbnailCatalog? seekThumbnailCatalog;
  final double? videoAspectRatio;
  final Duration? previewPosition;
  final double? previewFraction;
  final String Function(Duration) formatDuration;
  final void Function(double fraction, Duration position)? onHover;
  final VoidCallback? onHoverExit;
  final ValueChanged<double>? onChangeStart;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  const PlayerSeekProgressBar({
    super.key,
    required this.displayPos,
    required this.duration,
    required this.bufferPosition,
    required this.isSmallScreen,
    this.isFocused = false,
    this.isScrubbing = false,
    this.hasHover = false,
    required this.sliderVal,
    required this.maxSecs,
    required this.danmakuList,
    this.skipRule,
    this.seekThumbnailCatalog,
    this.videoAspectRatio,
    this.previewPosition,
    this.previewFraction,
    required this.formatDuration,
    this.onHover,
    this.onHoverExit,
    this.onChangeStart,
    this.onChanged,
    this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    final inset = PlayerInteractionMath.effectiveSliderInset(
      expanded: isFocused || isScrubbing,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Row(
        children: [
          Text(
            formatDuration(displayPos),
            style: TextStyle(
              color: Colors.white70,
              fontSize: isSmallScreen ? 11.5 : 13,
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final trackWidth = constraints.maxWidth;
                final previewPos = previewPosition;
                final previewFrac = previewFraction;
                return MouseRegion(
                  cursor: SystemMouseCursors.click,
                  onHover: (event) {
                    if (duration <= Duration.zero || trackWidth <= 0) return;
                    final frac = PlayerInteractionMath.normalizedSliderFraction(
                      dx: event.localPosition.dx,
                      trackWidth: trackWidth,
                      horizontalInset: inset,
                    );
                    final hoverPos = PlayerInteractionMath.durationFromProgressOffset(
                      dx: event.localPosition.dx,
                      trackWidth: trackWidth,
                      totalDuration: duration,
                      horizontalInset: inset,
                    );
                    onHover?.call(frac, hoverPos);
                  },
                  onExit: (_) => onHoverExit?.call(),
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      if (previewPos != null &&
                          previewFrac != null &&
                          seekThumbnailCatalog != null)
                        Positioned(
                          bottom: 36,
                          left: 0,
                          right: 0,
                          child: IgnorePointer(
                            child: AnimatedBuilder(
                              animation: seekThumbnailCatalog!,
                              builder: (context, _) {
                                final cue =
                                    seekThumbnailCatalog!.cueAt(previewPos);
                                final hasImg = cue?.localPath != null &&
                                    cue!.localPath!.isNotEmpty;
                                final previewWidth =
                                    PlayerSeekThumbnailPreview.boxWidthFor(
                                  smallScreen: isSmallScreen,
                                  hasImage: hasImg,
                                  region: cue?.region,
                                  aspectRatio: videoAspectRatio,
                                );
                                final left =
                                    PlayerInteractionMath.sliderPreviewLeft(
                                  fraction: previewFrac,
                                  trackWidth: trackWidth,
                                  previewWidth: previewWidth,
                                  horizontalInset: inset,
                                );
                                return Align(
                                  alignment: Alignment.bottomLeft,
                                  child: Padding(
                                    padding: EdgeInsets.only(left: left),
                                    child: PlayerSeekThumbnailPreview(
                                      catalog: seekThumbnailCatalog!,
                                      position: previewPos,
                                      timeLabel: formatDuration(previewPos),
                                      smallScreen: isSmallScreen,
                                      aspectRatio: videoAspectRatio,
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                        ),
                      if (danmakuList.isNotEmpty && duration.inSeconds > 0)
                        Padding(
                          padding: EdgeInsets.symmetric(horizontal: inset),
                          child: DanmakuHeatmap(
                            danmakuList: danmakuList,
                            duration: duration,
                            height: isSmallScreen ? 18 : 22,
                            waveColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withOpacity(0.45),
                          ),
                        ),
                      SizedBox(
                        height: 40,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: (isFocused || isScrubbing || hasHover)
                                ? 4.5
                                : 3.0,
                            thumbShape: RoundSliderThumbShape(
                              enabledThumbRadius: (isFocused || isScrubbing)
                                  ? (isSmallScreen ? 7.5 : 8.5)
                                  : (isSmallScreen ? 5.0 : 6.0),
                              elevation: isFocused ? 3.0 : 0.0,
                              pressedElevation: isFocused ? 5.0 : 2.0,
                            ),
                            overlayShape: RoundSliderOverlayShape(
                              overlayRadius: inset,
                            ),
                            activeTrackColor:
                                Theme.of(context).colorScheme.primary,
                            secondaryActiveTrackColor: Colors.white54,
                            inactiveTrackColor: Colors.white24,
                            thumbColor: Colors.white,
                            overlayColor: Theme.of(context)
                                .colorScheme
                                .primary
                                .withOpacity(0.28),
                          ),
                          child: Slider(
                            value: sliderVal,
                            secondaryTrackValue: duration.inSeconds > 0
                                ? bufferPosition.inSeconds
                                    .clamp(0, duration.inSeconds)
                                    .toDouble()
                                : 0.0,
                            max: maxSecs,
                            onChangeStart: onChangeStart,
                            onChanged: onChanged,
                            onChangeEnd: onChangeEnd,
                          ),
                        ),
                      ),
                      if (skipRule != null)
                        PlayerSkipProgressMarkers(
                          duration: duration,
                          rule: skipRule,
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          Text(
            formatDuration(duration),
            style: TextStyle(
              color: isFocused ? Colors.white : Colors.white70,
              fontWeight: isFocused ? FontWeight.bold : FontWeight.normal,
              fontSize: isSmallScreen ? 11.5 : 13,
            ),
          ),
        ],
      ),
    );
  }
}
