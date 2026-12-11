import 'dart:ui' show Rect;
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/player_tv_sync_helper.dart';
import 'package:deepcloud_mobile/core/player/player_video_health_helper.dart';

void main() {
  group('PlayerVideoHealthHelper 有声无画面检测与自愈策略', () {
    test('无视频宽高时不因进度到达 1s 误判首帧已出画，待软解自愈后 5s 再兜底放行', () {
      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: const Duration(minutes: 20),
          width: null,
          height: null,
          position: const Duration(seconds: 2),
          hasTriedSwDecode: false,
        ),
        isFalse,
      );

      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: const Duration(minutes: 20),
          width: 1920,
          height: 1080,
          position: const Duration(milliseconds: 200),
          hasTriedSwDecode: false,
        ),
        isTrue,
      );

      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: const Duration(minutes: 20),
          width: 0,
          height: 0,
          position: const Duration(seconds: 5),
          hasTriedSwDecode: true,
        ),
        isTrue,
      );
    });

    test('识别并跳过内封 albumart 封面伪视频轨或无画面坏轨，选中可解码主视频轨', () {
      const albumArt = VideoTrack('1', 'Cover', null, albumart: true, codec: 'mjpeg');
      const brokenDv = VideoTrack('2', 'DV', null, codec: 'dvhe');
      const mainHevc = VideoTrack('3', 'Main', null, codec: 'hevc', w: 1920, h: 1080);

      final tracks = Tracks(video: [VideoTrack.auto(), VideoTrack.no(), albumArt, brokenDv, mainHevc]);

      final pickedFromCover = PlayerVideoHealthHelper.findPlayableNonAlbumArtVideoTrack(
        tracks,
        albumArt,
        width: 500,
        height: 500,
      );
      expect(pickedFromCover?.id, equals('2'));

      final pickedFromBroken = PlayerVideoHealthHelper.findPlayableNonAlbumArtVideoTrack(
        tracks,
        brokenDv,
        width: 0,
        height: 0,
      );
      expect(pickedFromBroken?.id, equals('3'));
    });

    test('音频持续推进 2s+ 但视频分辨率为 0 或桌面纹理未脱出 1x1 时触发无画面自愈', () {
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 10),
          position: const Duration(seconds: 2),
          width: 0,
          height: 0,
        ),
        isTrue,
      );

      // 桌面端纹理停留 1x1 也触发
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 10),
          position: const Duration(seconds: 3),
          width: 1920,
          height: 1080,
          isDesktopNativeTexture: true,
          controllerRect: const Rect.fromLTWH(0, 0, 1, 1),
        ),
        isTrue,
      );

      // 已出画后绝不因过渡 Resize 误触发有声无画面自愈；桌面 4s 阈值内宽限慢热首帧
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          hasRenderedFirstFrame: true,
          minNoDimensionThreshold: const Duration(seconds: 4),
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 10),
          position: const Duration(seconds: 5),
          width: 1920,
          height: 1080,
          isDesktopNativeTexture: true,
          controllerRect: const Rect.fromLTWH(0, 0, 1, 1),
        ),
        isFalse,
      );
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          minNoDimensionThreshold: const Duration(seconds: 4),
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 10),
          position: const Duration(seconds: 3),
          width: 0,
          height: 0,
        ),
        isFalse,
      );
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          minNoDimensionThreshold: const Duration(seconds: 4),
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 10),
          position: const Duration(seconds: 4),
          width: 0,
          height: 0,
        ),
        isTrue,
      );

      // 正常出画不误触发
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 10),
          position: const Duration(seconds: 4),
          width: 1920,
          height: 1080,
          isDesktopNativeTexture: true,
          controllerRect: const Rect.fromLTWH(0, 0, 1920, 1080),
        ),
        isFalse,
      );
    });

    test('PlayerTvSyncHelper 正确保留 auto-copy 并放宽非 TV 端探测窗口', () {
      expect(PlayerTvSyncHelper.resolveEffectiveHwdec(isTv: false, preferredMode: 'auto-copy'), equals('auto-copy'));
      expect(PlayerTvSyncHelper.resolveEffectiveHwdec(isTv: true, preferredMode: 'auto-copy'), equals('auto-copy'));
      final nonTv = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: false);
      expect(nonTv['demuxer-lavf-probesize'], equals('1048576'));
      expect(nonTv['demuxer-lavf-analyzeduration'], equals('1.2'));
    });

    test('断点续播位于 06:14 且首帧未到时不误判有声无画面，仅按真实推进耗时触发一次且不乱切单轨 auto', () {
      const onlyTrack = VideoTrack('1', 'Main', null, codec: 'h264');
      final singleTrackList = Tracks(video: [VideoTrack.auto(), VideoTrack.no(), onlyTrack]);
      expect(
        PlayerVideoHealthHelper.findPlayableNonAlbumArtVideoTrack(
          singleTrackList,
          VideoTrack.auto(),
          width: 0,
          height: 0,
        ),
        isNull,
      );

      final tracker = EpisodeRecoveryTracker();
      final t0 = DateTime(2026, 12, 11, 20, 0, 0);
      // 续播直接跳至 06:14，首拍锚定为 0s 绝不触发
      final firstElapsed = tracker.recordNoVideoFrameSample(
        isEligible: true,
        position: const Duration(minutes: 6, seconds: 14),
        now: t0,
      );
      expect(firstElapsed, Duration.zero);
      expect(
        PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
          isResolving: false,
          isRecovering: false,
          hasPlaybackError: false,
          hasTriedSwDecode: false,
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 21, seconds: 37),
          position: const Duration(minutes: 6, seconds: 14),
          noVideoPlaybackElapsed: firstElapsed,
          minNoDimensionThreshold: const Duration(seconds: 4),
          width: 0,
          height: 0,
        ),
        isFalse,
      );

      // 真实推进逐拍累加达到 4s 才允许触发；切兼容软解重载瞬间不应因续播 position 06:14 >= 5s 假出帧消遮罩
      for (var sec = 1; sec <= 3; sec++) {
        final stepElapsed = tracker.recordNoVideoFrameSample(
          isEligible: true,
          position: Duration(minutes: 6, seconds: 14 + sec),
          now: t0.add(Duration(seconds: sec)),
        );
        expect(stepElapsed, Duration(seconds: sec));
      }
      final elapsed4s = tracker.recordNoVideoFrameSample(
        isEligible: true,
        position: const Duration(minutes: 6, seconds: 18),
        now: t0.add(const Duration(seconds: 4)),
      );
      expect(elapsed4s, const Duration(seconds: 4));

      tracker.markSwDecodeStarted(t0.add(const Duration(seconds: 4)));
      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: const Duration(minutes: 21, seconds: 37),
          width: 0,
          height: 0,
          position: const Duration(minutes: 6, seconds: 18),
          noVideoPlaybackElapsed: tracker.swDecodeNoFrameElapsed(t0.add(const Duration(seconds: 5))),
          hasTriedSwDecode: true,
        ),
        isFalse,
      );
    });
  });
}
