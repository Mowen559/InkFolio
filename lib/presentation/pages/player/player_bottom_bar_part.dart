part of '../player_page.dart';

/// 播放器底部进度条、弹幕热力图与自适应播放控制栏视图切片
extension _PlayerBottomBarPart on _PlayerPageState {
  Widget _buildBottomBar(bool isSmallScreen, double screenWidth, bool isTv,
      {bool compact = false}) {
    final isLiveQueue = widget.detailExtra?['__isLiveChannelQueue'] == true;
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _startHideTimer,
        onDoubleTap: () {},
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) => _hideControlsTimer?.cancel(),
          onPointerUp: (_) => _startHideTimer(),
          onPointerCancel: (_) => _startHideTimer(),
          child: Container(
            padding: compact
                ? const EdgeInsets.fromLTRB(10, 4, 10, 6)
                : EdgeInsets.symmetric(
                    horizontal: isSmallScreen ? 14 : 24,
                    vertical: isSmallScreen ? 8 : 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.transparent, Colors.black87],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
            child: SafeArea(
              top: false,
              bottom: !widget.embeddedMode || !compact,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!compact && !_isEffectiveLivePlayback && !isLiveQueue)
                    ValueListenableBuilder<Duration>(
                      valueListenable: _clock.position,
                      builder: (_, __, ___) => PlayerSkipQuickBar(
                        position: _effectiveDisplayPosition(),
                        duration: _duration,
                        rule: _skipController.rule,
                        hasNextEpisode: !_isEffectiveLivePlayback &&
                            _episodes != null &&
                            _currentEpIndex + 1 < _episodes!.length,
                        onMarkIntroNow: _markCurrentAsIntro,
                        onSkipOutroAndRemember: _markCurrentAsOutroAndSkip,
                      ),
                    ),
                  _buildProgressSlider(isSmallScreen),
                  if (!widget.embeddedMode)
                    TogetherLiveChatBottomComposer(
                      screenWidth,
                      isSmallScreen,
                      onFocusChanged: _handleTogetherComposerFocusChanged,
                    ),
                  if (isSmallScreen)
                    _buildSmallBottomControls(screenWidth, compact: compact)
                  else
                    _buildLargeBottomControls(isTv),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Duration _effectiveDisplayPosition() =>
      (_isScrubbingSlider ? _scrubPreviewPosition : null) ??
      (_dragMode == 'horizontal' && _isRealDragging ? _seekTarget : null) ??
      (_isResumePending ? _pendingResumePosition : null) ??
      _position;

  Widget _buildProgressSlider(bool isSmallScreen) {
    return TvFocusable(
      focusNode: _progressBarFocusNode,
      onCustomKeyEvent: _handleProgressBarKeyEvent,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.0,
      showFocusBorder: false,
      showFocusShadow: false,
      // 注意：绝不绑定 onTap -> playOrPause，避免 PC 鼠标点击与手机点击进度条跳转时误触暂停
      builder: (context, isFocused) {
        return ListenableBuilder(
          listenable: Listenable.merge(
              [_clock.position, _clock.duration, _clock.buffer]),
          builder: (context, _) {
            final displayPos = _effectiveDisplayPosition();
            final maxSecs =
                _duration.inSeconds > 0 ? _duration.inSeconds.toDouble() : 1.0;
            final sliderVal = displayPos.inSeconds
                .clamp(0, _duration.inSeconds > 0 ? _duration.inSeconds : 1)
                .toDouble();
            final isSeeking = _isScrubbingSlider ||
                (_dragMode == 'horizontal' && _isRealDragging) ||
                (isFocused && _isUserSeeking);
            final previewPosition =
                isSeeking ? displayPos : _hoverProgressPosition;
            final previewFraction = isSeeking && _duration > Duration.zero
                ? (displayPos.inMilliseconds / _duration.inMilliseconds)
                    .clamp(0.0, 1.0)
                    .toDouble()
                : _hoverProgressFraction;
            final vp = _player.state.videoParams;
            final videoAspect =
                (vp.w != null && vp.h != null && vp.w! > 0 && vp.h! > 0)
                    ? vp.w! / vp.h!
                    : null;
            return PlayerSeekProgressBar(
              displayPos: displayPos,
              duration: _duration,
              bufferPosition: _bufferPosition,
              isSmallScreen: isSmallScreen,
              isFocused: isFocused,
              isScrubbing: _isScrubbingSlider,
              hasHover: _hoverProgressPosition != null,
              sliderVal: sliderVal,
              maxSecs: maxSecs,
              danmakuList: _danmakuList,
              skipRule: _skipController.rule,
              seekThumbnailCatalog: _seekThumbnailCatalog,
              videoAspectRatio: videoAspect,
              previewPosition: previewPosition,
              previewFraction: previewFraction,
              formatDuration: _formatDuration,
              onHover: (frac, hoverPos) {
                if (hoverPos.inSeconds == _hoverProgressPosition?.inSeconds &&
                    (frac - (_hoverProgressFraction ?? -1)).abs() < 0.002) { return; }
                _mutateState(() { _hoverProgressFraction = frac; _hoverProgressPosition = hoverPos; });
              },
              onHoverExit: () {
                if (_hoverProgressPosition != null) {
                  _mutateState(() {
                    _hoverProgressFraction = null;
                    _hoverProgressPosition = null;
                  });
                }
              },
              onChangeStart: (val) {
                final target = Duration(seconds: val.round());
                _isUserSeeking = true;
                _hideControlsTimer?.cancel();
                _mutateState(() {
                  _isScrubbingSlider = true;
                  _scrubPreviewPosition = target;
                });
              },
              onChanged: (val) {
                final target = Duration(seconds: val.round());
                _mutateState(() {
                  _isScrubbingSlider = true;
                  _scrubPreviewPosition = target;
                });
                _showOsd(
                  text:
                      '${_formatDuration(target)} / ${_formatDuration(_duration)}',
                  icon: target >= _position
                      ? Icons.fast_forward
                      : Icons.fast_rewind,
                );
              },
              onChangeEnd: (val) {
                final target = Duration(seconds: val.round());
                _mutateState(() {
                  _isScrubbingSlider = false;
                  _scrubPreviewPosition = null;
                  _position = target;
                });
                _userSeek(target);
                _startHideTimer();
              },
            );
          },
        );
      },
    );
  }

  Widget _buildSmallBottomControls(double screenWidth, {bool compact = false}) {
    final playSize = compact ? 32.0 : 40.0;
    final stepSize = compact ? 22.0 : 24.0;
    final epList = _episodes;
    final isLiveQueue = widget.detailExtra?['__isLiveChannelQueue'] == true;
    final previousIndex = isLiveQueue
        ? PlayerLiveChannelQueueHelper.adjacentIndex(
            epList, _currentEpIndex, -1)
        : (_currentEpIndex > 0 ? _currentEpIndex - 1 : -1);
    final nextIndex = isLiveQueue
        ? PlayerLiveChannelQueueHelper.adjacentIndex(epList, _currentEpIndex, 1)
        : (_currentEpIndex + 1 < (epList?.length ?? 0)
            ? _currentEpIndex + 1
            : -1);
    final primaryControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (epList != null && epList.length > 1)
          IconButton(
            icon: Icon(Icons.skip_previous_rounded,
                color: previousIndex >= 0 ? Colors.white : Colors.white30,
                size: compact ? 23 : 26),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: isLiveQueue ? '上一台' : '上一集',
            onPressed:
                previousIndex >= 0 ? () => _switchEpisode(previousIndex) : null,
          ),
        if (screenWidth >= 380) ...[
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(Icons.replay_10, color: Colors.white, size: stepSize),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: '快退 10 秒',
            onPressed: () {
              _userSeek(_position - const Duration(seconds: 10));
              _startHideTimer();
            },
          ),
        ],
        const SizedBox(width: 6),
        IconButton(
          icon: Icon(
              _isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
              color: Colors.white,
              size: playSize),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          tooltip: _isPlaying ? '暂停' : '播放',
          onPressed: () => _togglePlayPauseGuarded(),
        ),
        if (screenWidth >= 380) ...[
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(Icons.forward_10, color: Colors.white, size: stepSize),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: '快进 10 秒',
            onPressed: () {
              _userSeek(_position + const Duration(seconds: 10));
              _startHideTimer();
            },
          ),
        ],
        if (epList != null && epList.length > 1) ...[
          const SizedBox(width: 6),
          IconButton(
            icon: Icon(
              Icons.skip_next_rounded,
              color: nextIndex >= 0 ? Colors.white : Colors.white30,
              size: compact ? 23 : 26,
            ),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: isLiveQueue ? '下一台' : '下一集',
            onPressed: nextIndex >= 0 ? () => _switchEpisode(nextIndex) : null,
          ),
        ],
      ],
    );
    final secondaryActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!isLiveQueue) ...[
          Tooltip(
            message: '倍速 (长按更多设置)',
            child: InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: _cyclePlaybackRate,
              onLongPress: () => _showPlayerMoreSettingsSheet(context),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: compact ? 5 : 7, vertical: 3),
                decoration: BoxDecoration(border: Border.all(color: Colors.white60), borderRadius: BorderRadius.circular(6)),
                child: Text('${_playbackRate}x', style: TextStyle(color: Colors.white, fontSize: compact ? 10.5 : 11.5, fontWeight: FontWeight.bold)),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
        if (epList != null && epList.isNotEmpty)
          if (!widget.embeddedMode && screenWidth >= 480)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white24,
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.list, size: 16),
              label: Text('${isLiveQueue ? '频道' : '选集'} (${epList.length})',
                  style: const TextStyle(fontSize: 12)),
              onPressed: _openEpisodeDrawer,
            )
          else
            IconButton(
              icon: Icon(Icons.format_list_bulleted_rounded,
                  color: Colors.white, size: compact ? 21 : 24),
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              tooltip: '${isLiveQueue ? '频道' : '选集'} (${epList.length})',
              onPressed: _openEpisodeDrawer,
            ),
        const SizedBox(width: 6),
        IconButton(
          icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
              color: Colors.white, size: compact ? 23 : 26),
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(),
          tooltip: _isFullscreen ? '退出全屏' : '全屏播放',
          onPressed: () => _setFullscreen(!_isFullscreen),
        ),
      ],
    );
    return PlayerBottomControlsLayout.buildRowWithSettings(
      primaryControls: primaryControls,
      secondaryActions: secondaryActions,
      gapBetween: 6,
    );
  }

  Widget _buildLargeBottomControls(bool isTv) {
    final isDesktop =
        !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final epList = _episodes;
    final isLiveQueue = widget.detailExtra?['__isLiveChannelQueue'] == true;
    final previousIndex = isLiveQueue
        ? PlayerLiveChannelQueueHelper.adjacentIndex(
            epList, _currentEpIndex, -1)
        : (_currentEpIndex > 0 ? _currentEpIndex - 1 : -1);
    final nextIndex = isLiveQueue
        ? PlayerLiveChannelQueueHelper.adjacentIndex(epList, _currentEpIndex, 1)
        : (_currentEpIndex + 1 < (epList?.length ?? 0)
            ? _currentEpIndex + 1
            : -1);
    final primaryControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (epList != null && epList.length > 1)
          TvFocusable(
            focusNode: _prevEpFocusNode,
            onCustomKeyEvent: _handleControlBarKeyEvent,
            borderRadius: BorderRadius.circular(20),
            onTap:
                previousIndex >= 0 ? () => _switchEpisode(previousIndex) : null,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(Icons.skip_previous_rounded,
                  color: previousIndex >= 0 ? Colors.white : Colors.white30,
                  size: 28),
            ),
          ),
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _rewindFocusNode,
          onCustomKeyEvent: _handleControlBarKeyEvent,
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            _userSeek(_position - const Duration(seconds: 10));
            _startHideTimer();
          },
          child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.replay_10, color: Colors.white, size: 26)),
        ),
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _playPauseFocusNode,
          onCustomKeyEvent: _handleControlBarKeyEvent,
          borderRadius: BorderRadius.circular(24),
          onTap: () => _togglePlayPauseGuarded(),
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(
                _isPlaying
                    ? Icons.pause_circle_filled
                    : Icons.play_circle_filled,
                color: Colors.white,
                size: 42),
          ),
        ),
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _fastForwardFocusNode,
          onCustomKeyEvent: _handleControlBarKeyEvent,
          borderRadius: BorderRadius.circular(20),
          onTap: () {
            _userSeek(_position + const Duration(seconds: 10));
            _startHideTimer();
          },
          child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.forward_10, color: Colors.white, size: 26)),
        ),
        if (epList != null && epList.length > 1) ...[
          const SizedBox(width: 4),
          TvFocusable(
            focusNode: _nextEpFocusNode,
            onCustomKeyEvent: _handleControlBarKeyEvent,
            borderRadius: BorderRadius.circular(20),
            onTap: nextIndex >= 0 ? () => _switchEpisode(nextIndex) : null,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Icon(
                Icons.skip_next_rounded,
                color: nextIndex >= 0 ? Colors.white : Colors.white30,
                size: 28,
              ),
            ),
          ),
        ],
      ],
    );
    final muteBtn = isDesktop
        ? IconButton(
            icon: Icon(
              (_isMuted || _volume <= 0)
                  ? Icons.volume_off_rounded
                  : Icons.volume_up_rounded,
              color: Colors.white,
              size: 22,
            ),
            tooltip: (_isMuted || _volume <= 0) ? '取消静音 (M)' : '静音 (M · 滚轮调音量)',
            onPressed: _toggleMute,
          )
        : null;
    final secondaryActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!widget.embeddedMode && epList != null && epList.isNotEmpty) ...[
          TvFocusable(
            focusNode: _episodesFocusNode,
            onCustomKeyEvent: _handleControlBarKeyEvent,
            borderRadius: BorderRadius.circular(8),
            onTap: _openEpisodeDrawer,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(8)),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.list, size: 16, color: Colors.white),
                  const SizedBox(width: 4),
                  Text('${isLiveQueue ? '频道' : '选集'} (${epList.length})',
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)),
                ],
              ),
            ),
          ),
          const SizedBox(width: 8),
        ],
        TvFocusable(
          focusNode: _speedFocusNode,
          onCustomKeyEvent: _handleControlBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: _cyclePlaybackRate,
          onLongPress: () => _showPlayerMoreSettingsSheet(context),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
                border: Border.all(color: Colors.white70),
                borderRadius: BorderRadius.circular(8)),
            child: Text('${_playbackRate}x',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold)),
          ),
        ),
        if (PlayerBottomControlsLayout.shouldShowLargeFullscreenButton(
          isTv: isTv, embeddedMode: widget.embeddedMode, isDesktop: isDesktop,
        )) ...[
          const SizedBox(width: 8),
          PlayerBottomControlsLayout.buildTvFullscreenButton(
            focusNode: _fullscreenFocusNode,
            onCustomKeyEvent: _handleControlBarKeyEvent,
            isFullscreen: _isFullscreen,
            onToggle: () => _setFullscreen(!_isFullscreen),
          ),
        ],
      ],
    );
    return PlayerBottomControlsLayout.buildRowWithSettings(
      primaryControls: primaryControls,
      secondaryActions: secondaryActions,
      leftAccessory: muteBtn,
    );
  }
}
