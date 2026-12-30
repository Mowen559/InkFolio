part of '../player_page.dart';

final Expando<int> _playerSlotBridgeTokens = Expando<int>('playerSlotBridgeToken');

/// 播放器「一起看」同步桥接与成员播控只读拦截切片
extension _PlayerTogetherBridgePart on _PlayerPageState {
  void _initTogetherBridge() {
    if (widget.embeddedMode) return;
    registerTogetherPlayerOverlayAdapter();
    _playerSlotBridgeTokens[this] = PlayerSlotBridge.instance.attachHandler(
      _handlePlayerSlotCommand,
      frameCapturer: ({String format = 'image/jpeg'}) async {
        if (!mounted || isPlayerDisposed(_player)) return null;
        return _player.screenshot(format: format);
      },
      capabilitiesProvider: _readPlayerSlotCapabilities,
      configApplier: _applyPlayerSlotConfig,
    );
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _publishActiveVideoToTogether();
    });
  }

  void _disposeTogetherBridge() {
    PlayerSlotBridge.instance.detachHandler(_playerSlotBridgeTokens[this]);
    _playerSlotBridgeTokens[this] = null;
    TogetherPlaybackCoordinator.instance.unregisterVideoStage(_togetherSlotToken);
    _togetherSlotToken = null;
  }

  Future<bool> _handlePlayerSlotCommand(String command, Map<String, dynamic> payload) async {
    if (!mounted || isPlayerDisposed(_player)) return false;
    switch (command) {
      case 'play':
        if (_blockIfTogetherMemberLocked()) return false;
        _claimVideoForUserPlayback();
        await _player.play();
        return true;
      case 'pause':
        if (_blockIfTogetherMemberLocked()) return false;
        await _player.pause();
        return true;
      case 'seek':
        if (_blockIfTogetherMemberLocked()) return false;
        final posMs = int.tryParse('${payload['positionMs'] ?? ''}');
        if (posMs == null || posMs < 0) return false;
        final prevMs = _position.inMilliseconds;
        if ((posMs - prevMs).abs() > 1000) {
          PlayerSlotBridge.instance.recordSeekFrom(prevMs);
        }
        final pos = Duration(milliseconds: posMs);
        _mutateState(() => _position = pos);
        await _player.seek(pos);
        return true;
      case 'seekBack':
        if (_blockIfTogetherMemberLocked()) return false;
        final targetMs = PlayerSlotBridge.instance.lastSeekFromMs;
        if (targetMs == null || targetMs < 0) return false;
        final currentMs = _position.inMilliseconds;
        PlayerSlotBridge.instance.recordSeekFrom(currentMs);
        final pos = Duration(milliseconds: targetMs);
        _mutateState(() => _position = pos);
        await _player.seek(pos);
        return true;
      case 'setSpeed':
        if (_blockIfTogetherMemberLocked()) return false;
        final rate = double.tryParse('${payload['rate'] ?? payload['speed'] ?? ''}');
        if (rate == null || rate <= 0 || rate > 4.0) return false;
        _playbackRate = rate;
        await _applyPlaybackRate(rate);
        return true;
      case 'sendDanmaku':
        final text = '${payload['text'] ?? payload['message'] ?? ''}'.trim();
        return sendTogetherChatFromSlot(text);
      default:
        return false;
    }
  }

  Map<String, dynamic> _readPlayerSlotCapabilities() {
    final tracks = _player.state.tracks;
    return {
      'kind': 'video',
      'hwdecMode': AppSettings.instance.tvHwdecMode,
      'volume': _player.state.volume,
      'playbackRate': _playbackRate,
      'audioTracks': [
        for (final t in tracks.audio)
          {'id': t.id, 'title': t.title ?? '', 'language': t.language ?? ''},
      ],
      'subtitleTracks': [
        for (final t in tracks.subtitle)
          {'id': t.id, 'title': t.title ?? '', 'language': t.language ?? ''},
      ],
    };
  }

  Future<({bool ok, String message, Map<String, dynamic> applied, List<String> rejected})>
      _applyPlayerSlotConfig(Map<String, dynamic> patch) async {
    if (!mounted || isPlayerDisposed(_player)) {
      return (ok: false, message: '播放器已关闭', applied: const <String, dynamic>{}, rejected: patch.keys.toList());
    }
    final applied = <String, dynamic>{};
    final rejected = <String>[];
    for (final entry in patch.entries) {
      final k = entry.key;
      final v = entry.value;
      switch (k) {
        case 'hwdec':
          final mode = '$v';
          await applyAudioDelayAndHwdec(_player, hwdecMode: mode);
          await AppSettings.instance.setTvHwdecMode(mode);
          applied[k] = mode;
        case 'audioDelayMs':
          await applyAudioDelayAndHwdec(_player, audioDelaySeconds: (v as int) / 1000.0);
          applied[k] = v;
        case 'subtitleDelayMs':
          try {
            final platform = _player.platform as dynamic;
            await platform.setProperty('sub-delay', ((v as int) / 1000.0).toStringAsFixed(2));
            applied[k] = v;
          } catch (_) {
            rejected.add(k);
          }
        case 'volume':
          final nextVol = (v as num).toDouble();
          _mutateState(() {
            _volume = nextVol;
            _isMuted = nextVol <= 0;
            if (nextVol > 0) _volumeBeforeMute = nextVol;
          });
          await _player.setVolume(nextVol);
          applied[k] = nextVol;
        case 'muted':
          final nextMuted = v == true;
          if (nextMuted) {
            if (_volume > 0) _volumeBeforeMute = _volume;
            _mutateState(() {
              _isMuted = true;
              _volume = 0.0;
            });
            await _player.setVolume(0.0);
          } else {
            final restored = _volumeBeforeMute > 0 ? _volumeBeforeMute : 80.0;
            _mutateState(() {
              _isMuted = false;
              _volume = restored;
            });
            await _player.setVolume(restored);
          }
          applied[k] = nextMuted;
        case 'playbackRate':
          if (_blockIfTogetherMemberLocked()) {
            rejected.add(k);
          } else {
            final rate = (v as num).toDouble();
            _playbackRate = rate;
            await _applyPlaybackRate(rate);
            applied[k] = rate;
          }
        case 'audioTrack':
          final target = _player.state.tracks.audio.where((t) => t.id == '$v').firstOrNull;
          if (target == null) {
            rejected.add(k);
          } else {
            await _player.setAudioTrack(target);
            applied[k] = target.id;
          }
        case 'subtitleTrack':
          final target = _player.state.tracks.subtitle.where((t) => t.id == '$v').firstOrNull;
          if (target == null) {
            rejected.add(k);
          } else {
            await _player.setSubtitleTrack(target);
            applied[k] = target.id;
          }
        default:
          rejected.add(k);
      }
    }
    return (
      ok: applied.isNotEmpty,
      message: applied.isNotEmpty ? 'ok' : '没有可应用的配置项',
      applied: applied,
      rejected: rejected,
    );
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
    final extra = widget.detailExtra ?? const <String, dynamic>{};
    final externalIds = <String, String>{};
    for (final k in const ['tmdbId', 'doubanId', 'imdbId', 'bangumiId']) {
      final v = '${extra[k] ?? extra['__$k'] ?? ''}'.trim();
      if (v.isNotEmpty) externalIds[k] = v;
    }
    PlayerSlotBridge.instance.publishSnapshot(PlayerSlotContextSnapshot(
      mediaType: 'video',
      title: _displayFullTitle.isNotEmpty ? _displayFullTitle : _effectiveTitle,
      seriesTitle: _displaySeriesTitle,
      episodeTitle: _displayEpisodeSubtitle,
      year: '${extra['year'] ?? extra['__year'] ?? ''}'.trim(),
      coverUrl: '${extra['__coverUrl'] ?? extra['coverUrl'] ?? ''}'.trim(),
      detailUrl: '${extra['__detailUrl'] ?? extra['detailUrl'] ?? ''}'.trim(),
      externalIds: externalIds,
      positionMs: _position.inMilliseconds,
      durationMs: _duration.inMilliseconds,
      paused: !_isPlaying,
      playbackRate: _playbackRate,
      fullscreen: _isFullscreen,
      ruleTitle: widget.ruleTitle ?? '',
    ));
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
