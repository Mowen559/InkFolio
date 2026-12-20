part of '../player_page.dart';

/// 播放器「一起看」同步桥接与成员播控只读拦截切片
extension _PlayerTogetherBridgePart on _PlayerPageState {
  void _initTogetherBridge() {
    if (widget.embeddedMode) return;
    _togetherSlotToken = TogetherPlaybackCoordinator.instance.registerVideoStage(
      isPlaying: () => mounted && (_isPlaying || _player.state.playing),
      currentPositionMs: () => _position.inMilliseconds,
      seek: (pos) async {
        if (!mounted) return;
        _mutateState(() => _position = pos);
        await _player.seek(pos);
      },
      play: () async {
        if (!mounted || !_ownsVideo) return;
        await _player.play();
      },
      pause: () async {
        if (!mounted) return;
        await _player.pause();
      },
      setRate: (rate) async {
        if (!mounted || (rate - _playbackRate).abs() < 0.02) return;
        _playbackRate = rate;
        await _applyPlaybackRate(rate);
      },
      replaceInPlace: (media, initialPos) async {
        final url = media.playUrl?.trim() ?? '';
        if (!mounted || url.isEmpty) return;
        _mutateState(() {
          _episodesOverride = null;
          _titleOverride = media.title;
          _sourceUrlOverride = url;
          _videoUrlOverride = url;
          _currentHeaders = Map<String, String>.from(media.headers);
          _currentBackupIndex = 0;
        });
        _resetEpisodeRecoveryState();
        _initPlayer(url, inheritPosition: initialPos);
      },
    );
    _publishActiveVideoToTogether();
  }

  void _disposeTogetherBridge() {
    TogetherPlaybackCoordinator.instance.unregisterVideoStage(_togetherSlotToken);
    _togetherSlotToken = null;
  }

  bool _blockIfTogetherMemberLocked([String message = '当前为成员跟随模式，仅房主可操控播放']) {
    if (!TogetherPlaybackCoordinator.instance.isMemberControlLocked) return false;
    _showOsd(text: message, icon: Icons.lock_outline_rounded);
    return true;
  }

  void _pauseForExternalCast() {
    if (!mounted || isPlayerDisposed(_player)) return;
    unawaited(_player.pause().catchError((_) {}));
    _pipRestoreGuard.disarm(clearSuppression: true);
    _pipRestoreVerifyTimer?.cancel();
    _mutateState(() => _isPlaying = false);
    _syncAutoPipPolicy();
    TogetherPlaybackCoordinator.instance.onHostLocalVideoEvent(
      action: 'PAUSE',
      positionMs: _position.inMilliseconds,
      playing: false,
    );
  }

  void _togglePlayPauseGuarded({bool keepControlsAwake = false}) {
    if (_blockIfTogetherMemberLocked()) return;
    final nextPlaying = !_isPlaying;
    if (nextPlaying) _claimVideoForUserPlayback();
    _player.playOrPause();
    TogetherPlaybackCoordinator.instance.onHostLocalVideoEvent(
      action: nextPlaying ? 'PLAY' : 'PAUSE',
      positionMs: _position.inMilliseconds,
      playing: nextPlaying,
    );
    _showOsd(text: _isPlaying ? '暂停' : '播放', icon: _isPlaying ? Icons.pause : Icons.play_arrow);
    if (keepControlsAwake) {
      _startHideTimer(const Duration(seconds: 8));
    } else if (!_isPlaying) {
      _hideControlsTimer?.cancel();
    } else {
      _startHideTimer();
    }
  }

  void _publishActiveVideoToTogether() {
    if (widget.embeddedMode || !mounted) return;
    final shareableUrl = TogetherPlaybackCoordinator.pickShareableMediaUrl([
      _resolvedPlayUrl,
      _currentTrack?.url,
      _effectiveSourceUrl,
      _effectiveVideoUrl,
    ]);
    if (shareableUrl.isEmpty) return;
    TogetherPlaybackCoordinator.instance.updateActiveVideoSnapshot(
      title: _displayFullTitle.isNotEmpty ? _displayFullTitle : _effectiveTitle,
      artist: _displaySeriesTitle,
      playUrl: shareableUrl,
      coverUrl: widget.detailExtra?['__coverUrl']?.toString(),
      episodeTitle: _displayEpisodeSubtitle,
      episodeIndex: _currentEpIndex,
      headers: _currentHeaders,
      ruleId: widget.detailExtra?['__dslAppId']?.toString(),
      ruleTitle: widget.ruleTitle,
      seriesTitle: _displaySeriesTitle,
      danmakuQuery: _displayFullTitle,
      positionMs: _position.inMilliseconds,
      durationMs: _duration.inMilliseconds,
      isPlaying: _isPlaying,
    );
  }

  Future<bool> _tryTogetherRuleLocatorFallback(String errText) async {
    final ok = await TogetherPlaybackCoordinator.instance.handleMemberPlaybackError(errText);
    if (ok && mounted) {
      final msg = TogetherPlaybackCoordinator.instance.lastRoomNotice;
      if (msg != null && msg.isNotEmpty) {
        _showOsd(text: msg, icon: Icons.auto_fix_high_rounded);
      }
    }
    return ok;
  }
}
