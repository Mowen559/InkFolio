part of '../player_page.dart';

/// 播放器底部进度条、弹幕热力图与自适应播放控制栏视图切片
extension _PlayerBottomBarPart on _PlayerPageState {
  Widget _buildBottomBar(bool isSmallScreen, double screenWidth, bool isTv, {bool compact = false}) {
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
                : EdgeInsets.symmetric(horizontal: isSmallScreen ? 14 : 24, vertical: isSmallScreen ? 8 : 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.transparent, Colors.black87],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
            child: SafeArea(
              top: false,
              bottom: !widget.embeddedMode,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!compact)
                    ValueListenableBuilder<Duration>(
                      valueListenable: _clock.position,
                      builder: (_, __, ___) => PlayerSkipQuickBar(
                        position: _effectiveDisplayPosition(),
                        duration: _duration,
                        rule: _skipController.rule,
                        hasNextEpisode: _episodes != null && _currentEpIndex + 1 < _episodes!.length,
                        onMarkIntroNow: _markCurrentAsIntro,
                        onSkipOutroAndRemember: _markCurrentAsOutroAndSkip,
                      ),
                    ),
                  _buildProgressSlider(isSmallScreen),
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

  Duration _effectiveDisplayPosition() {
    if (_isScrubbingSlider && _scrubPreviewPosition != null) return _scrubPreviewPosition!;
    if (_dragMode == 'horizontal' && _isRealDragging) return _seekTarget;
    if (_isResumePending && _pendingResumePosition != null) return _pendingResumePosition!;
    return _position;
  }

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
          listenable: Listenable.merge([_clock.position, _clock.duration, _clock.buffer]),
          builder: (context, _) {
            final displayPos = _effectiveDisplayPosition();
            final maxSecs = _duration.inSeconds > 0 ? _duration.inSeconds.toDouble() : 1.0;
            final sliderVal = displayPos.inSeconds.clamp(0, _duration.inSeconds > 0 ? _duration.inSeconds : 1).toDouble();
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Row(
                children: [
                  Text(
                    _formatDuration(displayPos),
                    style: TextStyle(color: Colors.white70, fontSize: isSmallScreen ? 11.5 : 13),
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final trackWidth = constraints.maxWidth;
                        return MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onHover: (event) {
                            if (_duration <= Duration.zero || trackWidth <= 0) return;
                            final hoverPos = PlayerInteractionMath.durationFromProgressOffset(
                              dx: event.localPosition.dx,
                              trackWidth: trackWidth,
                              totalDuration: _duration,
                            );
                            _mutateState(() {
                              _hoverProgressFraction = (event.localPosition.dx / trackWidth).clamp(0.0, 1.0);
                              _hoverProgressPosition = hoverPos;
                            });
                          },
                          onExit: (_) {
                            if (_hoverProgressPosition != null) {
                              _mutateState(() {
                                _hoverProgressFraction = null;
                                _hoverProgressPosition = null;
                              });
                            }
                          },
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              if (_hoverProgressPosition != null && _hoverProgressFraction != null && !_isScrubbingSlider)
                                Positioned(
                                  top: -26,
                                  left: (_hoverProgressFraction! * trackWidth - 28).clamp(0.0, (trackWidth - 56).clamp(0.0, double.infinity)),
                                  child: IgnorePointer(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.black87,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(color: Colors.white24),
                                      ),
                                      child: Text(
                                        _formatDuration(_hoverProgressPosition!),
                                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                                      ),
                                    ),
                                  ),
                                ),
                              if (_danmakuList.isNotEmpty && _duration.inSeconds > 0)
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 14),
                                  child: DanmakuHeatmap(
                                    danmakuList: _danmakuList,
                                    duration: _duration,
                                    height: isSmallScreen ? 18 : 22,
                                    waveColor: Theme.of(context).colorScheme.primary.withOpacity(0.45),
                                  ),
                                ),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  trackHeight: (isFocused || _isScrubbingSlider || _hoverProgressPosition != null) ? 4.5 : 3.0,
                                  thumbShape: RoundSliderThumbShape(
                                    enabledThumbRadius: (isFocused || _isScrubbingSlider)
                                        ? (isSmallScreen ? 7.5 : 8.5)
                                        : (isSmallScreen ? 5.0 : 6.0),
                                    elevation: isFocused ? 3.0 : 0.0,
                                    pressedElevation: isFocused ? 5.0 : 2.0,
                                  ),
                                  overlayShape: RoundSliderOverlayShape(overlayRadius: (isFocused || _isScrubbingSlider) ? 16 : 12),
                                  activeTrackColor: Theme.of(context).colorScheme.primary,
                                  secondaryActiveTrackColor: Colors.white54,
                                  inactiveTrackColor: Colors.white24,
                                  thumbColor: Colors.white,
                                  overlayColor: Theme.of(context).colorScheme.primary.withOpacity(0.28),
                                ),
                                child: Slider(
                                  value: sliderVal,
                                  secondaryTrackValue: _duration.inSeconds > 0
                                      ? _bufferPosition.inSeconds.clamp(0, _duration.inSeconds).toDouble()
                                      : 0.0,
                                  max: maxSecs,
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
                                      text: '${_formatDuration(target)} / ${_formatDuration(_duration)}',
                                      icon: target >= _position ? Icons.fast_forward : Icons.fast_rewind,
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
                                ),
                              ),
                              PlayerSkipProgressMarkers(duration: _duration, rule: _skipController.rule),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  Text(
                    _formatDuration(_duration),
                    style: TextStyle(
                      color: isFocused ? Colors.white : Colors.white70,
                      fontWeight: isFocused ? FontWeight.bold : FontWeight.normal,
                      fontSize: isSmallScreen ? 11.5 : 13,
                    ),
                  ),
                ],
              ),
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
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (epList != null && epList.length > 1)
              IconButton(
                icon: Icon(Icons.skip_previous_rounded, color: _currentEpIndex > 0 ? Colors.white : Colors.white30, size: compact ? 23 : 26),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(),
                tooltip: '上一集',
                onPressed: _currentEpIndex > 0 ? () => _switchEpisode(_currentEpIndex - 1) : null,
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
              icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, color: Colors.white, size: playSize),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: _isPlaying ? '暂停' : '播放',
              onPressed: () {
                _player.playOrPause();
                _startHideTimer();
              },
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
                  color: _currentEpIndex + 1 < epList.length ? Colors.white : Colors.white30,
                  size: compact ? 23 : 26,
                ),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(),
                tooltip: '下一集',
                onPressed: _currentEpIndex + 1 < epList.length ? () => _switchEpisode(_currentEpIndex + 1) : null,
              ),
            ],
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!widget.embeddedMode && epList != null && epList.isNotEmpty)
              if (screenWidth >= 480)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.white24,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.list, size: 16),
                  label: Text('选集 (${epList.length})', style: const TextStyle(fontSize: 12)),
                  onPressed: _openEpisodeDrawer,
                )
              else
                IconButton(
                  icon: const Icon(Icons.format_list_bulleted_rounded, color: Colors.white, size: 24),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  tooltip: '选集 (${epList.length})',
                  onPressed: _openEpisodeDrawer,
                ),
            const SizedBox(width: 6),
            IconButton(
              icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white, size: compact ? 23 : 26),
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              tooltip: _isFullscreen ? '退出全屏' : '全屏播放',
              onPressed: () => _setFullscreen(!_isFullscreen),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLargeBottomControls(bool isTv) {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final epList = _episodes;
    return Row(
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (epList != null && epList.length > 1)
              TvFocusable(
                focusNode: _prevEpFocusNode,
                onCustomKeyEvent: _handleControlBarKeyEvent,
                borderRadius: BorderRadius.circular(20),
                onTap: _currentEpIndex > 0 ? () => _switchEpisode(_currentEpIndex - 1) : null,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(Icons.skip_previous_rounded, color: _currentEpIndex > 0 ? Colors.white : Colors.white30, size: 28),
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
              child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.replay_10, color: Colors.white, size: 26)),
            ),
            const SizedBox(width: 4),
            TvFocusable(
              focusNode: _playPauseFocusNode,
              onCustomKeyEvent: _handleControlBarKeyEvent,
              borderRadius: BorderRadius.circular(24),
              onTap: () {
                _player.playOrPause();
                _startHideTimer();
              },
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, color: Colors.white, size: 42),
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
              child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.forward_10, color: Colors.white, size: 26)),
            ),
            if (epList != null && epList.length > 1) ...[
              const SizedBox(width: 4),
              TvFocusable(
                focusNode: _nextEpFocusNode,
                onCustomKeyEvent: _handleControlBarKeyEvent,
                borderRadius: BorderRadius.circular(20),
                onTap: _currentEpIndex + 1 < epList.length ? () => _switchEpisode(_currentEpIndex + 1) : null,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.skip_next_rounded,
                    color: _currentEpIndex + 1 < epList.length ? Colors.white : Colors.white30,
                    size: 28,
                  ),
                ),
              ),
            ],
            if (isDesktop) ...[
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(
                  (_isMuted || _volume <= 0) ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: Colors.white,
                  size: 22,
                ),
                tooltip: (_isMuted || _volume <= 0) ? '取消静音 (M)' : '静音 (M · 滚轮调音量)',
                onPressed: _toggleMute,
              ),
            ],
          ],
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (epList != null && epList.isNotEmpty) ...[
                    TvFocusable(
                      focusNode: _episodesFocusNode,
                      onCustomKeyEvent: _handleControlBarKeyEvent,
                      borderRadius: BorderRadius.circular(8),
                      onTap: _openEpisodeDrawer,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(8)),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.list, size: 16, color: Colors.white),
                            const SizedBox(width: 4),
                            Text('选集 (${epList.length})', style: const TextStyle(color: Colors.white, fontSize: 12)),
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
                      decoration: BoxDecoration(border: Border.all(color: Colors.white70), borderRadius: BorderRadius.circular(8)),
                      child: Text('${_playbackRate}x', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  ),
                  if (!isTv) ...[
                    const SizedBox(width: 8),
                    IconButton(
                      icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white, size: 24),
                      tooltip: _isFullscreen ? '退出全屏 (F / Esc)' : '全屏播放 (F / F11)',
                      onPressed: () => _setFullscreen(!_isFullscreen),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
