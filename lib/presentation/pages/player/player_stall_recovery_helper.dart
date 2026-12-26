import 'dart:async';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/player_recovery_coordinator.dart';
import '../../../core/player/player_stall_watchdog.dart';
import '../../../core/player/player_video_health_helper.dart';
import '../../../core/player/streaming/backup_line_probe_helper.dart';
import 'package:media_kit/media_kit.dart';

export '../../../core/player/streaming/backup_line_probe_helper.dart' show BackupLineProbeFn;

/// 卡顿看门狗自愈与备用源故障转移编排（从 PlayerTrackController 拆出以保持单文件精简）
class PlayerStallRecoveryHelper {
  PlayerStallRecoveryHelper._();

  static Future<String?> pickFastestHealthyBackup(
    List<({String url, String label})> candidates, {
    String? ruleTitle,
    BackupLineProbeFn? probe,
  }) =>
      BackupLineProbeHelper.pickFastestHealthyBackup(
        candidates,
        ruleTitle: ruleTitle,
        probe: probe,
      );

  /// 尝试故障平滑切轨或切换至备用数据源（含代理 URL 归一化去重与并发备线探活）
  static Future<bool> tryFailoverToBackup({
    required Completer<void>? episodeRequest,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required int currentBackupIndex,
    required String? resolvedPlayUrl,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<bool> Function(M3u8Track track, Completer<void> request) openAlternateTrack,
    required Future<bool> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
    String? ruleTitle,
    BackupLineProbeFn? probeBackup,
  }) =>
      BackupLineProbeHelper.tryFailoverToBackup(
        episodeRequest: episodeRequest,
        currentTrack: currentTrack,
        m3u8Tracks: m3u8Tracks,
        failedTrackUrls: failedTrackUrls,
        episodes: episodes,
        currentEpIndex: currentEpIndex,
        currentBackupIndex: currentBackupIndex,
        resolvedPlayUrl: resolvedPlayUrl,
        position: position,
        pendingResumePosition: pendingResumePosition,
        isCurrentEpisode: isCurrentEpisode,
        openAlternateTrack: openAlternateTrack,
        initPlayer: initPlayer,
        onBackupIndexChanged: onBackupIndexChanged,
        showOsd: showOsd,
        ruleTitle: ruleTitle,
        probeBackup: probeBackup,
      );

  /// 卡顿看门狗自愈裁决：Android `thrashFailover` 先试单次软解，再降码率与切备用源，无备线时退避
  static Future<bool> tryStallRecovery({
    required PlayerStallWatchdog watchdog,
    required StallRecoveryAction action,
    required Completer<void>? episodeRequest,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required int currentBackupIndex,
    required String? resolvedPlayUrl,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<bool> Function(M3u8Track track, Completer<void> request) openAlternateTrack,
    required Future<bool> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
    bool hasRenderedFirstFrame = false,
    EpisodeRecoveryTracker? recoveryTracker,
    Future<bool> Function()? trySoftwareDecodeReopen,
    /// 内置内核彻底自愈失败时的外部播放器兜底（返回 true 表示已交由外部播放器接管）
    Future<bool> Function()? fallbackToExternalPlayer,
    bool? isAndroidOverride,
  }) async {
    final request = episodeRequest;
    if (action == StallRecoveryAction.none || request == null || !isCurrentEpisode(request)) return false;
    watchdog.markRecoveryTriggered();
    debugPrint('[PlayerStallWatchdog] 检测到弱网缓冲卡顿 ($action)，触发静默切线自愈');

    final isAndroid = isAndroidOverride ?? (!kIsWeb && Platform.isAndroid);
    if (isAndroid &&
        action == StallRecoveryAction.thrashFailover &&
        hasRenderedFirstFrame &&
        recoveryTracker != null &&
        !recoveryTracker.hasTriedSwDecode &&
        trySoftwareDecodeReopen != null) {
      recoveryTracker.markSwDecodeStarted();
      if (await trySoftwareDecodeReopen()) {
        return true;
      }
      if (!isCurrentEpisode(request)) return false;
    }

    if (currentTrack != null) {
      final lowerTrack = PlayerStallWatchdog.pickLowerBitrateTrack(
        tracks: m3u8Tracks,
        currentTrack: currentTrack,
        failedUrls: failedTrackUrls,
      );
      if (lowerTrack != null && await openAlternateTrack(lowerTrack, request)) {
        return true;
      }
      if (!isCurrentEpisode(request)) return false;
    }

    final failedOver = await tryFailoverToBackup(
      episodeRequest: episodeRequest,
      currentTrack: currentTrack,
      m3u8Tracks: m3u8Tracks,
      failedTrackUrls: failedTrackUrls,
      episodes: episodes,
      currentEpIndex: currentEpIndex,
      currentBackupIndex: currentBackupIndex,
      resolvedPlayUrl: resolvedPlayUrl,
      position: position,
      pendingResumePosition: pendingResumePosition,
      isCurrentEpisode: isCurrentEpisode,
      openAlternateTrack: openAlternateTrack,
      initPlayer: initPlayer,
      onBackupIndexChanged: onBackupIndexChanged,
      showOsd: showOsd,
    );
    if (!failedOver && isCurrentEpisode(request)) {
      // 内置内核降码率、软解、换备用线全部失败 → 交给外部播放器，避免用户看到硬错误
      if (fallbackToExternalPlayer != null) {
        showOsd('内置播放器无法解码，尝试外部播放器', null);
        final handedOff = await fallbackToExternalPlayer();
        if (handedOff) return true;
      }
      if (hasRenderedFirstFrame) {
        watchdog.markRecoveryExhausted();
      }
    }
    return failedOver;
  }

  /// 在 Android `thrashFailover` 首次降级软解时重开当前流，保持可信检查点与加载态重置
  static Future<bool> reopenWithSoftwareDecode({
    required Player player,
    required Completer<void> request,
    required String? targetUrl,
    required Map<String, String> headers,
    required Duration? resumePosition,
    required bool isLivePlayback,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required void Function() resetLoadState,
    required Future<bool> Function(String url, Map<String, String> headers, Duration? startOffset, Completer<void> req, {String? audioUrl}) openMedia,
    String? audioUrl,
  }) async {
    if (targetUrl == null || targetUrl.isEmpty || !isCurrentEpisode(request)) return false;
    await PlayerVideoHealthHelper.applyHighCompatSoftwareDecode(player);
    if (!isCurrentEpisode(request)) return false;
    resetLoadState();
    final startAt = isLivePlayback ? null : (resumePosition != null && resumePosition > Duration.zero ? resumePosition : null);
    return openMedia(targetUrl, headers, startAt, request, audioUrl: audioUrl);
  }
}
