import 'dart:ui' show Rect;
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import 'player_config.dart';

/// 视频有声无画面（仅音频推进、视频帧尺寸缺失或硬解黑屏）检测与自愈协调器
class PlayerVideoHealthHelper {
  PlayerVideoHealthHelper._();

  /// 判断当前是否真正具备视频像素尺寸
  static bool hasValidVideoDimensions({int? width, int? height}) =>
      (width ?? 0) > 0 && (height ?? 0) > 0;

  /// 判断当前是否满足「首帧已就绪」：
  /// 只有当视频宽高 > 0 且非缓冲态时才判定出画（直播流即使 duration == 0，只要已出非零宽高且非缓冲即可放行）；
  /// 若始终无视频尺寸（如硬件解码黑屏或纯音频流），须等兼容软解/扩大探测窗口自愈尝试后（且进度 >= 5s）再兜底释放遮罩。
  static bool shouldMarkFirstFrameRendered({
    required bool isInitialized,
    required bool isResolvingSource,
    required bool hasPlaybackError,
    required bool isBuffering,
    required Duration duration,
    required int? width,
    required int? height,
    Duration? position,
    Duration? noVideoPlaybackElapsed,
    bool hasTriedSwDecode = false,
    bool isLiveStream = false,
  }) {
    if (hasPlaybackError) return true;
    if (!isInitialized || isResolvingSource || isBuffering) return false;

    final hasLiveOrProgress =
        isLiveStream || (position ?? Duration.zero) > Duration.zero;
    if (hasValidVideoDimensions(width: width, height: height) &&
        (duration > Duration.zero || hasLiveOrProgress)) {
      return true;
    }
    if (duration <= Duration.zero && !isLiveStream) return false;

    final elapsedSinceSw = noVideoPlaybackElapsed ?? position ?? Duration.zero;
    if (hasTriedSwDecode && elapsedSinceSw.inSeconds >= 5) {
      return true;
    }
    return false;
  }

  /// 从多视频轨（如 MKV/MP4 内封封面图 albumart + 主视频轨）中挑选可解码的非封面真实视频轨
  static VideoTrack? findPlayableNonAlbumArtVideoTrack(
    Tracks tracks,
    VideoTrack active, {
    int? width,
    int? height,
  }) {
    final realTracks = tracks.video
        .where((t) =>
            t.id != 'auto' &&
            t.id != 'no' &&
            t.albumart != true &&
            t.image != true)
        .toList();
    if (realTracks.isEmpty) return null;

    if (active.albumart == true ||
        active.image == true ||
        active.id == 'no') {
      return realTracks.first;
    }

    if (!hasValidVideoDimensions(width: width, height: height)) {
      if (realTracks.length <= 1 &&
          (active.id == 'auto' || active.id == realTracks.first.id)) {
        return null;
      }
      for (final t in realTracks) {
        if (t.id != active.id) return t;
      }
    }
    return null;
  }

  /// 检测是否处于「有声音在播放，但视频未出画」的无报错异常状态（优先以真实连续无画面播放推进时长为准）
  static bool shouldTriggerAudioOnlyVideoRecovery({
    required bool isResolving,
    required bool isRecovering,
    required bool hasPlaybackError,
    required bool hasTriedSwDecode,
    required bool isPlaying,
    required bool isBuffering,
    required Duration duration,
    required Duration position,
    required int? width,
    required int? height,
    bool hasRenderedFirstFrame = false,
    bool isSeeking = false,
    Duration? noVideoPlaybackElapsed,
    Duration minNoDimensionThreshold = const Duration(seconds: 2),
    bool isDesktopNativeTexture = false,
    Rect? controllerRect,
  }) {
    if (isResolving ||
        isRecovering ||
        hasPlaybackError ||
        hasTriedSwDecode ||
        hasRenderedFirstFrame ||
        !isPlaying ||
        isBuffering ||
        isSeeking ||
        duration <= Duration.zero) {
      return false;
    }
    final observedElapsed = noVideoPlaybackElapsed ?? position;
    if (observedElapsed < minNoDimensionThreshold) return false;

    if (!hasValidVideoDimensions(width: width, height: height)) {
      return true;
    }
    final rectThreshold = minNoDimensionThreshold > const Duration(seconds: 3)
        ? minNoDimensionThreshold
        : const Duration(seconds: 3);
    if (isDesktopNativeTexture &&
        observedElapsed >= rectThreshold &&
        controllerRect != null &&
        (controllerRect.width <= 1.0 || controllerRect.height <= 1.0)) {
      return true;
    }
    return false;
  }

  /// 为「有声音无画面」流开启兼容软解与扩大探测窗口（针对延迟首帧 I 帧、10bit HEVC/AV1/杜比视界与驱动零拷贝黑屏）
  static Future<void> applyHighCompatSoftwareDecode(Player player) async {
    await setPlayerHardwareDecodeEnabled(player, enabled: false);
    try {
      final dynamic platform = player.platform;
      await platform.setProperty('vid', 'auto');
      await platform.setProperty('demuxer-lavf-probesize', '4194304');
      await platform.setProperty('demuxer-lavf-analyzeduration', '2.5');
      await platform.setProperty('vd-lavc-dr', 'no');
    } catch (e) {
      debugPrint('[PlayerVideoHealthHelper] 应用兼容软解与扩大探测参数失败: $e');
    }
  }

  /// 执行无报错有声无画面自愈：先纠正封面伪视频轨，再切兼容软解并按当前进度重载流
  static Future<bool> tryRecoverSilentAudioOnlyVideo({
    required Player player,
    required bool Function() markSwAttempted,
    required Set<String> triedTrackIds,
    required Future<bool> Function() reopenMedia,
    required void Function(String text) showOsd,
  }) async {
    final candidate = findPlayableNonAlbumArtVideoTrack(
      player.state.tracks,
      player.state.track.video,
      width: player.state.width,
      height: player.state.height,
    );
    if (candidate != null && triedTrackIds.add(candidate.id)) {
      try {
        await player.setVideoTrack(candidate);
        showOsd('已自动切换主视频轨道以恢复画面');
        return true;
      } catch (_) {}
    }

    if (!markSwAttempted()) return false;
    showOsd('检测到仅有声音无画面，正切换兼容软解模式...');
    await applyHighCompatSoftwareDecode(player);
    return await reopenMedia();
  }
}
