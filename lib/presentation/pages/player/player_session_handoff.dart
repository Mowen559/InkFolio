import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../core/player/danmaku_service.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/player_launch_guard.dart';
import '../../../core/player/video_pip_manager.dart';
import '../player_page.dart';

/// 嵌入式停靠播放器与全屏独立 `PlayerPage` 之间的无损会话交接辅助器
class PlayerSessionHandoff {
  PlayerSessionHandoff._();

  /// 将当前实时播放器状态打包为可跨路由无损移交的 `VideoPipSession`
  static VideoPipSession captureSession({
    required Player player,
    required VideoController controller,
    required String videoUrl,
    required String? sourceUrl,
    required String title,
    required String? seriesTitle,
    required String? ruleTitle,
    required String? detailUrl,
    required String? detailInlineRule,
    required Map<String, dynamic>? detailExtra,
    required List<Map<String, String>>? episodes,
    required int currentEpIndex,
    required List<M3u8Track> m3u8Tracks,
    required M3u8Track? currentTrack,
    required Map<String, String> currentHeaders,
    required double playbackRate,
    required List<DanmakuItem> danmakuList,
    required bool danmakuEnabled,
    required double danmakuOpacity,
    required double danmakuFontSize,
    double danmakuDisplayArea = 1.0,
    required String? resolvedPlayUrl,
    required Duration fallbackPosition,
    required Duration bufferPosition,
    required bool isPlaying,
    required BoxFit fitMode,
    required double volume,
    bool isMediaOpened = true,
  }) {
    final livePos = player.state.position;
    final liveBuf = player.state.buffer;
    return VideoPipSession(
      player: player,
      controller: controller,
      videoUrl: videoUrl,
      sourceUrl: sourceUrl,
      title: title,
      seriesTitle: seriesTitle,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      detailInlineRule: detailInlineRule,
      detailExtra: detailExtra,
      episodes: episodes,
      currentEpIndex: currentEpIndex,
      m3u8Tracks: List<M3u8Track>.from(m3u8Tracks),
      currentTrack: currentTrack,
      currentHeaders: Map<String, String>.from(currentHeaders),
      playbackRate: playbackRate,
      danmakuList: List<DanmakuItem>.from(danmakuList),
      danmakuEnabled: danmakuEnabled,
      danmakuOpacity: danmakuOpacity,
      danmakuFontSize: danmakuFontSize,
      danmakuDisplayArea: danmakuDisplayArea,
      resolvedPlayUrl: resolvedPlayUrl,
      lastPosition: livePos > Duration.zero ? livePos : fallbackPosition,
      bufferPosition: liveBuf > Duration.zero ? liveBuf : bufferPosition,
      wasPlaying: player.state.playing || isPlaying,
      fitMode: fitMode,
      volume: volume,
      isMediaOpened: isMediaOpened,
    );
  }

  /// 从顶部停靠模式无缝推入全屏横屏 `PlayerPage`，并在退出全屏时带回实时会话
  static Future<VideoPipSession?> pushFullscreenPlayer(
    BuildContext context,
    VideoPipSession session,
  ) {
    return PlayerLaunchGuard.pushVideoPlayerRoute<VideoPipSession?>(
      context,
      PageRouteBuilder<VideoPipSession?>(
        transitionDuration: const Duration(milliseconds: 180),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, __, ___) => PlayerPage(
          videoUrl: session.videoUrl,
          sourceUrl: session.sourceUrl,
          title: session.title,
          seriesTitle: session.seriesTitle,
          ruleTitle: session.ruleTitle,
          detailUrl: session.detailUrl,
          detailInlineRule: session.detailInlineRule,
          detailExtra: session.detailExtra,
          episodes: session.episodes,
          initialEpisodeIndex: session.currentEpIndex,
          restoredSession: session,
          initialFullscreen: true,
          returnSessionOnPop: true,
        ),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
      rootNavigator: true,
      pauseExistingVideo: false,
    );
  }

  /// 从应用内悬浮小窗坐标平滑形变展开回全屏播放器（零双 Texture 闪屏 + 曲线缩放过渡）
  static Future<void> pushRestoredPlayerRoute(
    NavigatorState navigator,
    VideoPipSession session, {
    Rect? sourceRect,
  }) {
    return PlayerLaunchGuard.pushVideoPlayerRouteWithNavigator<void>(
      navigator,
      PageRouteBuilder<void>(
        opaque: false,
        transitionDuration: const Duration(milliseconds: 240),
        reverseTransitionDuration: const Duration(milliseconds: 180),
        pageBuilder: (_, __, ___) => PlayerPage(
          videoUrl: session.videoUrl,
          sourceUrl: session.sourceUrl,
          title: session.title,
          seriesTitle: session.seriesTitle,
          ruleTitle: session.ruleTitle,
          detailUrl: session.detailUrl,
          detailInlineRule: session.detailInlineRule,
          detailExtra: session.detailExtra,
          episodes: session.episodes,
          initialEpisodeIndex: session.currentEpIndex,
          restoredSession: session,
        ),
        transitionsBuilder: (ctx, animation, _, child) {
          final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
          if (sourceRect == null || sourceRect.isEmpty) {
            return FadeTransition(opacity: curved, child: child);
          }
          final size = MediaQuery.sizeOf(ctx);
          final fullRect = Offset.zero & size;
          return Stack(
            children: [
              AnimatedBuilder(
                animation: curved,
                builder: (_, __) {
                  final alpha = curved.value.clamp(0.0, 1.0);
                  if (alpha >= 1.0) return const SizedBox.shrink();
                  return Positioned.fill(
                    child: ColoredBox(color: Colors.black.withOpacity(alpha)),
                  );
                },
              ),
              AnimatedBuilder(
                animation: curved,
                child: child,
                builder: (_, animatedChild) {
                  final t = curved.value.clamp(0.0, 1.0);
                  if (t >= 1.0) {
                    return Positioned.fill(child: animatedChild!);
                  }
                  final rect = Rect.lerp(sourceRect, fullRect, t) ?? fullRect;
                  final radius = 14.0 * (1.0 - t);
                  return Positioned.fromRect(
                    rect: rect,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(radius),
                      child: FittedBox(
                        fit: BoxFit.contain,
                        child: SizedBox(
                          width: size.width,
                          height: size.height,
                          child: animatedChild,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          );
        },
      ),
      pauseExistingVideo: false,
    );
  }
}
