import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'player_download_manager.dart';
import 'player_track_controller.dart';

/// 播放器底层媒体流事件订阅与异常自愈协调器
///
/// 专职负责绑定与清理 media_kit 7 条底层流事件 (position/duration/buffer/buffering/completed/error/playing)，
/// 实施断点防冲刷守卫、静默存历史以及 300ms 退避防抖的故障自愈与备线切换。
class PlayerStreamCoordinator {
  final Player player;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _listenersAttached = false;

  final bool Function() isMountedProvider;
  final bool Function() isResumePendingProvider;
  final Duration? Function() pendingResumePositionProvider;
  final Duration Function() positionProvider;
  final Duration Function() durationProvider;
  final bool Function() isPlayingProvider;
  final bool Function() showControlsProvider;
  final bool Function() resolvingSourceProvider;
  final bool Function() recoveringPlaybackProvider;
  final void Function(bool) setRecoveringPlayback;
  final bool Function() dismissAutoNextProvider;
  final bool Function() hasRetriedLazyResolveProvider;
  final Completer<void>? Function() episodeRequestProvider;
  final bool Function(Completer<void> request) isCurrentEpisode;
  final String? Function() resolvedPlayUrlProvider;

  final void Function(Duration pos) onPositionUpdated;
  final void Function(Duration dur) onDurationUpdated;
  final void Function(Duration buf) onBufferUpdated;
  final void Function(bool buffering) onBufferingUpdated;
  final void Function(bool playing) onPlayingUpdated;
  final void Function() onResumeCompleted;
  final void Function() onCheckAndApplyResume;
  final void Function() onRecordHistoryQuietly;
  final void Function() onHandleAutoPlayNext;
  final Future<bool> Function() onTrySelfHealLazyUrl;
  final Future<bool> Function() onTryFailoverToBackup;
  final void Function(String formattedError) onFatalPlaybackError;
  final void Function(String text, IconData? icon) showOsd;
  final VoidCallback startHideTimer;
  final VoidCallback cancelHideTimer;

  PlayerStreamCoordinator({
    required this.player,
    required this.isMountedProvider,
    required this.isResumePendingProvider,
    required this.pendingResumePositionProvider,
    required this.positionProvider,
    required this.durationProvider,
    required this.isPlayingProvider,
    required this.showControlsProvider,
    required this.resolvingSourceProvider,
    required this.recoveringPlaybackProvider,
    required this.setRecoveringPlayback,
    required this.dismissAutoNextProvider,
    required this.hasRetriedLazyResolveProvider,
    required this.episodeRequestProvider,
    required this.isCurrentEpisode,
    required this.resolvedPlayUrlProvider,
    required this.onPositionUpdated,
    required this.onDurationUpdated,
    required this.onBufferUpdated,
    required this.onBufferingUpdated,
    required this.onPlayingUpdated,
    required this.onResumeCompleted,
    required this.onCheckAndApplyResume,
    required this.onRecordHistoryQuietly,
    required this.onHandleAutoPlayNext,
    required this.onTrySelfHealLazyUrl,
    required this.onTryFailoverToBackup,
    required this.onFatalPlaybackError,
    required this.showOsd,
    required this.startHideTimer,
    required this.cancelHideTimer,
  });

  void attach() {
    if (_listenersAttached) return;
    _listenersAttached = true;

    _attachPositionStream();
    _attachDurationAndBufferStreams();
    _attachCompletedAndPlayingStreams();
    _attachErrorStream();
  }

  void dispose() {
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _listenersAttached = false;
  }

  void _attachPositionStream() {
    int lastSavedSec = 0;
    _subscriptions.add(
      player.stream.position.listen((pos) {
        if (!isMountedProvider()) return;
        final isResumePending = isResumePendingProvider();
        final pendingPos = pendingResumePositionProvider();
        if (isResumePending && pendingPos != null) {
          final targetSec = pendingPos.inSeconds;
          if (pos.inSeconds < targetSec - 3) {
            onCheckAndApplyResume();
            return;
          } else {
            onResumeCompleted();
            showOsd(
              '已自动恢复到上次播放位置 ${PlayerDownloadManager.formatDuration(pendingPos)}',
              Icons.history_rounded,
            );
          }
        }
        onPositionUpdated(pos);
        onCheckAndApplyResume();
        if (!isResumePendingProvider() &&
            (pos.inSeconds - lastSavedSec).abs() >= 5 &&
            durationProvider().inSeconds > 0) {
          lastSavedSec = pos.inSeconds;
          onRecordHistoryQuietly();
        }
      }),
    );
  }

  void _attachDurationAndBufferStreams() {
    _subscriptions.add(
      player.stream.duration.listen((dur) {
        if (!isMountedProvider()) return;
        onDurationUpdated(dur);
        onCheckAndApplyResume();
      }),
    );
    _subscriptions.add(
      player.stream.buffer.listen((buf) {
        if (isMountedProvider()) onBufferUpdated(buf);
      }),
    );
    _subscriptions.add(
      player.stream.buffering.listen((buffering) {
        if (isMountedProvider()) onBufferingUpdated(buffering);
      }),
    );
  }

  void _attachCompletedAndPlayingStreams() {
    _subscriptions.add(
      player.stream.completed.listen((completed) {
        if (completed &&
            isMountedProvider() &&
            !resolvingSourceProvider() &&
            !dismissAutoNextProvider()) {
          onHandleAutoPlayNext();
        }
      }),
    );
    _subscriptions.add(
      player.stream.playing.listen((playing) {
        if (!isMountedProvider()) return;
        onPlayingUpdated(playing);
        if (!playing) {
          cancelHideTimer();
        } else if (showControlsProvider()) {
          startHideTimer();
        }
      }),
    );
  }

  void _attachErrorStream() {
    _subscriptions.add(
      player.stream.error.listen((err) async {
        final request = episodeRequestProvider();
        if (resolvingSourceProvider() || recoveringPlaybackProvider() || request == null) {
          return;
        }
        if (isPlayingProvider() &&
            durationProvider() > Duration.zero &&
            positionProvider().inSeconds > 0) {
          debugPrint('[PlayerStreamCoordinator] 过滤非致命播放流警告，当前正在正常播放: $err');
          return;
        }
        setRecoveringPlayback(true);
        try {
          debugPrint('[PlayerStreamCoordinator] 播放流异常: $err');
          await Future.delayed(const Duration(milliseconds: 300));
          if (!isCurrentEpisode(request)) return;

          if (!hasRetriedLazyResolveProvider()) {
            final healed = await onTrySelfHealLazyUrl();
            if (healed) return;
          }

          final failed = !(await onTryFailoverToBackup());
          if (failed && isCurrentEpisode(request)) {
            final formatted = PlayerTrackController.formatPlaybackError(
              err.toString(),
              resolvedPlayUrlProvider(),
            );
            onFatalPlaybackError(formatted);
          }
        } finally {
          if (isCurrentEpisode(request)) setRecoveringPlayback(false);
        }
      }),
    );
  }
}
