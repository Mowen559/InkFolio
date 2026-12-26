part of '../player_page.dart';

/// Thin PlayerPage bridge for optional TMDB 5s skip countdown & Trakt >=85% auto-enqueue.
extension _PlayerExternalMediaPart on _PlayerPageState {
  Future<void> _prepareExternalMedia() async {
    if (widget.detailExtra?['__isLiveChannelQueue'] == true || _isEffectiveLivePlayback) return;
    final epTitle = (_episodes != null && _currentEpIndex < _episodes!.length)
        ? (_episodes![_currentEpIndex]['title'] ?? '')
        : '';
    await _extMediaController.prepareForEpisode(
      seriesTitle: _displaySeriesTitle,
      episodeTitle: epTitle,
      hasMultipleEpisodes: (_episodes?.length ?? 0) > 1,
      duration: _duration > Duration.zero ? _duration : null,
    );
  }

  void _seekExternalSkipTarget(Duration target) {
    _position = target;
    unawaited(_player.seek(target));
    _showOsd(text: '已跳过至 ${_formatDuration(target)}', icon: Icons.fast_forward_rounded);
  }

  void _tickExternalMedia(Duration pos) {
    if (widget.detailExtra?['__isLiveChannelQueue'] == true || _isEffectiveLivePlayback) return;
    final target = _extMediaController.onProgressTick(
      position: pos,
      duration: _duration,
      manualRule: _skipController.rule,
      hasResumeConflict: _initialResumeTarget != null && _initialResumeTarget!.inSeconds > 3,
      isUserSeeking: _isUserSeeking,
    );
    if (target != null && mounted) _seekExternalSkipTarget(target);
  }

  Widget _buildExternalSkipCountdownOverlay() {
    return Positioned(
      right: 16,
      bottom: 84,
      child: ValueListenableBuilder<OnlineSkipCountdownState?>(
        valueListenable: _extMediaController.countdownState,
        builder: (_, state, __) {
          if (state == null || _inSystemPip || _playbackError != null) {
            return const SizedBox.shrink();
          }
          return PlayerSkipCountdownBanner(
            state: state,
            onSkipNow: () {
              final target = _extMediaController.skipCountdownNow();
              if (target != null) _seekExternalSkipTarget(target);
            },
            onCancel: _extMediaController.cancelCountdown,
          );
        },
      ),
    );
  }
}
