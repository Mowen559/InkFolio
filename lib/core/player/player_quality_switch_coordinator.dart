import 'dart:async';
import 'package:media_kit/media_kit.dart';
import 'dash_mpd_resolver.dart';
import 'hiker_web_proxy_service.dart';
import 'line_health_memory.dart';
import 'm3u8_quality_service.dart';
import 'multi_line_racing_engine.dart';
import 'player_recovery_coordinator.dart';
import 'player_stall_watchdog.dart';
import 'video_fast_loader_service.dart';

/// 分层无感画质切换协调器：
/// - Tier A（同源多视频轨 / Master 变体）：直接原生 `setVideoTrack`，0ms 黑屏、音频不断流；
/// - Tier B（跨源异构线路 Play-While-Switch）：原流不断播后台解析、探针验活并预热首片进接力缓存，就绪后再无缝接管。
class PlayerQualitySwitchCoordinator {
  PlayerQualitySwitchCoordinator._();

  static int? inferTargetHeight(M3u8Track track) {
    final res = (track.resolution ?? '').trim().toLowerCase();
    final resMatch = RegExp(r'(\d+)\s*[xX×]\s*(\d+)').firstMatch(res);
    if (resMatch != null) {
      return int.tryParse(resMatch.group(2) ?? '');
    }
    final q = M3u8QualityService.inferQualityFromHint(
      label: track.label,
      url: track.url,
      bandwidth: track.bandwidth,
      resolution: track.resolution,
    );
    return switch (q?.toUpperCase()) {
      '4K' || '2160P' => 2160,
      '2K' || '1440P' => 1440,
      '1080P' => 1080,
      '720P' => 720,
      '540P' => 540,
      '480P' => 480,
      '360P' => 360,
      _ => null,
    };
  }

  /// 在已有原生多视频轨中匹配对应画质的清晰度轨道（忽略 auto/no 与封面伪轨）
  static VideoTrack? findMatchingNativeVideoTrack(
    List<VideoTrack> videoTracks,
    M3u8Track target,
  ) {
    final realTracks = videoTracks
        .where((t) =>
            t.id != 'auto' &&
            t.id != 'no' &&
            !(t.title ?? '').toLowerCase().contains('album') &&
            (t.w == null || t.h == null || (t.w! > 0 && t.h! > 0)))
        .toList();
    if (realTracks.length < 2) return null;

    final targetHeight = inferTargetHeight(target);
    if (targetHeight != null) {
      VideoTrack? exact;
      int bestDiff = 1 << 30;
      for (final vt in realTracks) {
        final h = vt.h ?? 0;
        if (h <= 0) continue;
        final diff = (h - targetHeight).abs();
        if (diff <= 48 && diff < bestDiff) {
          bestDiff = diff;
          exact = vt;
        }
      }
      if (exact != null) return exact;
    }

    if (target.bandwidth > 0) {
      VideoTrack? byBitrate;
      int bestDiff = 1 << 30;
      for (final vt in realTracks) {
        final br = vt.bitrate ?? 0;
        if (br <= 0) continue;
        final diff = (br - target.bandwidth).abs();
        if (diff < (target.bandwidth * 0.25) && diff < bestDiff) {
          bestDiff = diff;
          byBitrate = vt;
        }
      }
      if (byBitrate != null) return byBitrate;
    }
    return null;
  }

  /// 尝试走同源 Master / 多视频轨原生 0ms 无缝切轨（不调用 `pause` / `open`）
  static Future<bool> tryNativeTrackSwitch({
    required Player player,
    required M3u8Track target,
    required M3u8Track? currentTrack,
  }) async {
    if (PlayerTrackQualityEnricher.isSameTrackUrl(target, currentTrack)) return false;
    final matched = findMatchingNativeVideoTrack(player.state.tracks.video, target);
    if (matched == null || player.state.track.video.id == matched.id) return false;
    try {
      await player.setVideoTrack(matched);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Tier B 跨源异构线路：原画不断播的情况下，在后台完成解析、验活与 M3U8 首片接力预热
  static Future<({
    List<M3u8Track> mergedTracks,
    M3u8Track chosen,
    String preparedUrl,
    Map<String, String> preparedHeaders,
    String? audioUrl,
    bool isLive,
  })?> prepareCrossSourceInBackground({
    required M3u8Track track,
    required Completer<void> prepareRequest,
    required List<M3u8Track> existingTracks,
    required Set<String> failedTrackUrls,
    required String? ruleTitle,
    required bool currentPlaybackIsLive,
    required Future<List<M3u8Track>> Function(M3u8Track track, Completer<void> request) resolveTrack,
    bool skipProbe = false,
  }) async {
    final resolvedList = await resolveTrack(track, prepareRequest);
    if (prepareRequest.isCompleted || resolvedList.isEmpty) return null;

    final firstResolved = resolvedList.first;
    final enrichedHeaders = PlayerRecoveryCoordinator.enrichPlaybackHeaders(
      firstResolved.url,
      firstResolved.headers,
      ruleTitle: ruleTitle,
    );
    final bypassProbe = skipProbe ||
        (firstResolved.audioUrl?.isNotEmpty ?? false) ||
        VideoFastLoaderService.hasSensitiveAuthToken(firstResolved.url) ||
        PlayerRecoveryCoordinator.needsCloudProxyForUrl(firstResolved.url) ||
        HikerWebProxyService.instance.matchUrl(firstResolved.url) != null;
    final probeOk = bypassProbe ||
        await MultiLineRacingEngine.instance.probePlayableStream(firstResolved.url, enrichedHeaders);
    if (prepareRequest.isCompleted || !probeOk) return null;

    final merged = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(
      preservedTracks: existingTracks,
      switchedFrom: track,
      resolvedBatch: resolvedList,
      failedTrackUrls: failedTrackUrls,
    );
    final chosen = merged.currentTrack ?? resolvedList.first;

    final mpd = await DashMpdResolver.unwrapForPlayback(
      chosen.url,
      existingAudioUrl: chosen.audioUrl,
      headers: chosen.headers,
    );
    if (prepareRequest.isCompleted || mpd.blocked) return null;

    final prepared = await PlayerRecoveryCoordinator.prepareMediaTarget(
      mpd.videoUrl,
      headers: chosen.headers,
      ruleTitle: ruleTitle,
    );
    if (prepareRequest.isCompleted) return null;

    final isLive = currentPlaybackIsLive || PlayerStallWatchdog.isLikelyLiveUrl(chosen.url);
    final isCloud = PlayerRecoveryCoordinator.needsCloudProxyForUrl(mpd.videoUrl);
    if (!isLive && !isCloud && M3u8QualityService.instance.isM3u8(mpd.videoUrl)) {
      await VideoFastLoaderService.instance
          .prewarmM3u8Segments(
            mpd.videoUrl,
            headers: chosen.headers.isNotEmpty ? chosen.headers : null,
            cancelled: prepareRequest.future,
          )
          .timeout(const Duration(milliseconds: 900), onTimeout: () {});
    }
    if (prepareRequest.isCompleted) return null;

    return (
      mergedTracks: merged.tracks,
      chosen: chosen,
      preparedUrl: prepared.url,
      preparedHeaders: prepared.headers,
      audioUrl: mpd.audioUrl,
      isLive: isLive,
    );
  }

  /// 将真实解码宽高回写到 LineHealthMemory
  static void recordDecodedDimensions({
    required String? ruleTitle,
    required M3u8Track? currentTrack,
    required String? resolvedUrl,
    required int width,
    required int height,
  }) {
    if (width <= 0 || height <= 0) return;
    LineHealthMemory.instance.recordMeasuredResolution(
      ruleTitle: ruleTitle,
      lineLabel: currentTrack?.label ?? '',
      url: resolvedUrl ?? currentTrack?.url,
      width: width,
      height: height,
    );
  }
}
