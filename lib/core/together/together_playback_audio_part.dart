part of 'together_playback_coordinator.dart';

extension _TogetherPlaybackAudioPart on TogetherPlaybackCoordinator {
  void _attachAudioListener() =>
      AudioService.instance.addListener(() => _onAudioServiceChanged());

  void _syncAudioSnapshot(AudioService? audioService,
      {required bool requestRoomSync}) {
    final audio = audioService ?? AudioService.instance;
    final track = audio.currentTrack;
    if (track == null) return;
    _room.updateActiveRuleMedia(TogetherActiveRuleMedia(
      title: track.title,
      artist: track.artist,
      coverUrl: track.coverUrl,
      playUrl: track.url,
      mediaKind: 'AUDIO',
      headers: const {},
      ruleTitle: track.ruleTitle,
      seriesTitle: track.album,
      positionMs: audio.position.inMilliseconds,
      durationMs: audio.duration.inMilliseconds,
      isPlaying: audio.isPlaying,
    ));
    if (requestRoomSync && _room.isHost && _needsActiveMediaSwitch('AUDIO')) {
      _requestActiveMediaSwitch();
    }
  }

  void _onAudioServiceChanged() {
    final audio = AudioService.instance;
    _syncAudioSnapshot(audio, requestRoomSync: false);
    final posMs = audio.position.inMilliseconds;
    final playing = audio.isPlaying;
    if (!_room.isHost || _isSyncingRemote) {
      _lastAudioPlaying = playing;
      _lastAudioPosMs = posMs;
      return;
    }
    final url = audio.currentTrack?.url ?? '';
    final canShare = url.isNotEmpty &&
        (!isLocalRelayUrl(url) ||
            (_room.activeRuleMedia?.ruleLocator?.isValid ?? false));
    if (canShare && playing && _needsActiveMediaSwitch('AUDIO')) {
      _requestActiveMediaSwitch();
    } else if (!_isCurrentAudioMedia) {
      _lastAudioPlaying = playing;
      _lastAudioPosMs = posMs;
      return;
    } else if (playing != _lastAudioPlaying) {
      _lastAudioPlaying = playing;
      unawaited(_room.hostPlayback(
        action: playing ? 'PLAY' : 'PAUSE',
        positionMs: posMs,
        playing: playing,
      ));
    } else if ((posMs - _lastAudioPosMs).abs() >= 2500) {
      _seekHoldUntilMs = DateTime.now().millisecondsSinceEpoch +
          TogetherPlaybackCoordinator.seekHoldWindowMs;
      unawaited(_room.hostPlayback(
          action: 'SEEK', positionMs: posMs, playing: playing));
    }
    _lastAudioPosMs = posMs;
  }

  bool _needsActiveMediaSwitch(String mediaKind) {
    final active = _room.activeRuleMedia;
    if (active == null || active.mediaKind.toUpperCase() != mediaKind)
      return false;
    final current = _room.currentMedia;
    if (current == null || current.mediaKind.toUpperCase() != mediaKind)
      return true;
    final activeUrl = active.playUrl.trim();
    final currentUrl = current.playUrl?.trim() ?? '';
    if (activeUrl.isNotEmpty && currentUrl.isNotEmpty)
      return activeUrl != currentUrl;
    return current.title != active.title ||
        current.episodeIndex != active.episodeIndex;
  }

  void _requestActiveMediaSwitch() {
    if (_mediaSyncInFlight) return;
    _mediaSyncInFlight = true;
    unawaited(_room.syncActiveMediaToRoom().then<void>(
          (_) => _mediaSyncInFlight = false,
          onError: (_) => _mediaSyncInFlight = false,
        ));
  }
}
