import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/danmaku_service.dart';
import '../../components/danmaku_view.dart';
import 'player_state_views.dart';
import 'player_top_bar.dart';
import 'player_bottom_bar.dart';

/// 播放器视口复合覆盖层组件 (PlayerViewportOverlay)
///
/// 专职负责将核心视频渲染视口、弹幕悬浮轨道、亮度遮罩、状态气泡、
/// 锁屏键、顶底控制栏、侧边选集抽屉与无缝连播卡片装配为统一的 Stack 视图。
class PlayerViewportOverlay extends StatelessWidget {
  final bool isInitialized;
  final bool hasFirstFrame;
  final VideoController controller;
  final BoxFit fitMode;
  final Widget loadingStage;

  // 弹幕配置
  final List<DanmakuItem> danmakuList;
  final Duration position;
  final bool danmakuEnabled;
  final double danmakuOpacity;
  final double danmakuFontSize;
  final double danmakuDisplayArea;

  // 状态指示与手势参数
  final double brightness;
  final bool isBuffering;
  final String? playbackError;
  final VoidCallback onRetryPlayback;
  final bool hasAlternativeTracks;
  final VoidCallback onSwitchAlternativeTrack;
  final bool hasEpisodes;
  final VoidCallback onOpenEpisodeDrawer;
  final bool hasNextEpisode;
  final VoidCallback onNextEpisode;
  final VoidCallback onBack;

  final String? osdPrompt;
  final IconData? osdIcon;
  final bool isTv;

  final bool showControls;
  final bool inSystemPip;
  final bool isLocked;
  final double screenHeight;
  final VoidCallback onToggleLock;

  // 顶栏与底栏参数
  final String title;
  final String? subtitle;
  final String resolvedPlayUrl;
  final bool isSmallScreen;
  final bool systemPipSupported;
  final List<M3u8Track> m3u8Tracks;
  final M3u8Track? currentTrack;
  final double playbackRate;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onOpenDanmakuSettings;
  final VoidCallback onOpenMoreSettings;
  final void Function(M3u8Track track) onSelectTrack;
  final void Function(BoxFit fit) onSelectFitMode;
  final void Function(double rate) onSelectPlaybackRate;
  final VoidCallback onEnterInAppPip;
  final VoidCallback onEnterSystemPip;
  final VoidCallback onPausePlayer;

  final Duration duration;
  final Duration bufferPosition;
  final bool isPlaying;
  final bool isFullscreen;
  final double screenWidth;
  final List<dynamic>? episodes;
  final int currentEpIndex;
  final VoidCallback onTogglePlayPause;
  final void Function(Duration target) onSeek;
  final VoidCallback onSeekForward;
  final VoidCallback onSeekBackward;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;

  // 抽屉与连播组件
  final Widget? episodeDrawer;
  final Widget? autoNextOverlay;

  const PlayerViewportOverlay({
    super.key,
    required this.isInitialized,
    this.hasFirstFrame = true,
    required this.controller,
    required this.fitMode,
    required this.loadingStage,
    required this.danmakuList,
    required this.position,
    required this.danmakuEnabled,
    required this.danmakuOpacity,
    required this.danmakuFontSize,
    this.danmakuDisplayArea = 1.0,
    required this.brightness,
    required this.isBuffering,
    required this.playbackError,
    required this.onRetryPlayback,
    required this.hasAlternativeTracks,
    required this.onSwitchAlternativeTrack,
    required this.hasEpisodes,
    required this.onOpenEpisodeDrawer,
    required this.hasNextEpisode,
    required this.onNextEpisode,
    required this.onBack,
    required this.osdPrompt,
    required this.osdIcon,
    required this.isTv,
    required this.showControls,
    required this.inSystemPip,
    required this.isLocked,
    required this.screenHeight,
    required this.onToggleLock,
    required this.title,
    required this.subtitle,
    required this.resolvedPlayUrl,
    required this.isSmallScreen,
    required this.systemPipSupported,
    required this.m3u8Tracks,
    required this.currentTrack,
    required this.playbackRate,
    required this.onToggleDanmaku,
    required this.onOpenDanmakuSettings,
    required this.onOpenMoreSettings,
    required this.onSelectTrack,
    required this.onSelectFitMode,
    required this.onSelectPlaybackRate,
    required this.onEnterInAppPip,
    required this.onEnterSystemPip,
    required this.onPausePlayer,
    required this.duration,
    required this.bufferPosition,
    required this.isPlaying,
    required this.isFullscreen,
    required this.screenWidth,
    required this.episodes,
    required this.currentEpIndex,
    required this.onTogglePlayPause,
    required this.onSeek,
    required this.onSeekForward,
    required this.onSeekBackward,
    required this.onPreviousEpisode,
    required this.onToggleFullscreen,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    this.episodeDrawer,
    this.autoNextOverlay,
  });

  @override
  Widget build(BuildContext context) {
    final showPrePlayLoading = (!isInitialized || !hasFirstFrame) && playbackError == null;
    return Stack(
      fit: StackFit.expand,
      children: [
        // 1. 核心视频渲染图层 (提前挂载以驱动首帧解码，禁用 media_kit 默认红条控件)
        Center(
          child: isInitialized
              ? Video(
                  controller: controller,
                  fit: fitMode,
                  controls: NoVideoControls,
                )
              : const SizedBox.expand(child: ColoredBox(color: Colors.black)),
        ),

        // 1.5 首帧画面渲染前持续展示加载动效，首帧就绪后 250ms 丝滑淡出（彻底消灭起播前黑屏）
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !showPrePlayLoading,
            child: AnimatedOpacity(
              opacity: showPrePlayLoading ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOut,
              child: showPrePlayLoading ? loadingStage : const SizedBox.shrink(),
            ),
          ),
        ),

        // 2. 弹幕悬浮轨道图层 (60fps 轨道式渲染)
        DanmakuView(
          danmakuList: danmakuList,
          currentPosition: position,
          enabled: danmakuEnabled && danmakuList.isNotEmpty && isInitialized && hasFirstFrame && playbackError == null,
          opacity: danmakuOpacity,
          fontSize: danmakuFontSize,
          displayArea: danmakuDisplayArea,
        ),

        // 3. 屏幕亮度遮罩
        IgnorePointer(
          child: Container(
            color: (!kIsWeb && Platform.isAndroid)
                ? Colors.transparent
                : Colors.black.withOpacity((1.0 - brightness) * 0.75),
          ),
        ),

        // 3.5 播放途中弱网缓冲提示指示器（与首帧加载动画互斥，避免叠层）
        if (isInitialized && hasFirstFrame && isBuffering && playbackError == null)
          PlayerStateViews.buildBufferingIndicator(),

        // 3.6 播放异常兜底与一键重试卡片
        if (playbackError != null)
          PlayerStateViews.buildPlaybackErrorCard(
            context: context,
            errorMessage: playbackError!,
            onRetry: onRetryPlayback,
            hasAlternativeTracks: hasAlternativeTracks,
            onSwitchTrack: onSwitchAlternativeTrack,
            hasEpisodes: hasEpisodes,
            onOpenEpisodeDrawer: onOpenEpisodeDrawer,
            hasNextEpisode: hasNextEpisode,
            onNextEpisode: onNextEpisode,
            onBack: onBack,
          ),

        // 4. 屏幕中心动态提示气泡
        if (osdPrompt != null)
          PlayerStateViews.buildOsdPrompt(
            text: osdPrompt!,
            icon: osdIcon,
            isTv: isTv,
          ),

        // 5. 屏幕锁定控制按钮
        if (showControls && !inSystemPip)
          PlayerStateViews.buildLockControl(
            screenHeight: screenHeight,
            isLocked: isLocked,
            onToggleLock: onToggleLock,
          ),

        // 6. 顶部渐变标题栏与工具条
        if (showControls && !isLocked && !inSystemPip)
          PlayerTopBar(
            title: title,
            subtitle: subtitle,
            resolvedPlayUrl: resolvedPlayUrl,
            isSmallScreen: isSmallScreen,
            danmakuEnabled: danmakuEnabled,
            systemPipSupported: systemPipSupported,
            m3u8Tracks: m3u8Tracks,
            currentTrack: currentTrack,
            playbackRate: playbackRate,
            onBack: onBack,
            onToggleDanmaku: onToggleDanmaku,
            onOpenDanmakuSettings: onOpenDanmakuSettings,
            onOpenMoreSettings: onOpenMoreSettings,
            onSelectTrack: onSelectTrack,
            onSelectFitMode: onSelectFitMode,
            onSelectPlaybackRate: onSelectPlaybackRate,
            onEnterInAppPip: onEnterInAppPip,
            onEnterSystemPip: onEnterSystemPip,
            onPausePlayer: onPausePlayer,
            onInteractionStart: onInteractionStart,
            onInteractionEnd: onInteractionEnd,
          ),

        // 7. 底部控制栏与选集
        if (showControls && !isLocked && isInitialized && !inSystemPip)
          PlayerBottomBar(
            position: position,
            duration: duration,
            bufferPosition: bufferPosition,
            isPlaying: isPlaying,
            isFullscreen: isFullscreen,
            isSmallScreen: isSmallScreen,
            screenWidth: screenWidth,
            danmakuList: danmakuList,
            episodes: episodes,
            currentEpIndex: currentEpIndex,
            onTogglePlayPause: onTogglePlayPause,
            onSeek: onSeek,
            onSeekForward: onSeekForward,
            onSeekBackward: onSeekBackward,
            onPreviousEpisode: onPreviousEpisode,
            onNextEpisode: hasNextEpisode ? onNextEpisode : null,
            onOpenEpisodeDrawer: onOpenEpisodeDrawer,
            onToggleFullscreen: onToggleFullscreen,
            onInteractionStart: onInteractionStart,
            onInteractionEnd: onInteractionEnd,
          ),

        // 8. 剧集选集滑出面板
        if (episodeDrawer != null) episodeDrawer!,

        // 9. 下一集无缝连播倒计时浮层
        if (autoNextOverlay != null) autoNextOverlay!,
      ],
    );
  }
}
