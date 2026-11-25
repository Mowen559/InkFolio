part of '../player_page.dart';

/// 播放器底部进度条、弹幕热力图与自适应播放控制栏视图切片
extension _PlayerBottomBarPart on _PlayerPageState {
  Widget _buildBottomBar(bool isSmallScreen, double screenWidth, bool isTv) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _hideControlsTimer?.cancel(),
        onPointerUp: (_) => _startHideTimer(),
        onPointerCancel: (_) => _startHideTimer(),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: isSmallScreen ? 14 : 24, vertical: isSmallScreen ? 8 : 12),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.transparent, Colors.black87],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildProgressSlider(isSmallScreen),
                if (isSmallScreen)
                  _buildSmallBottomControls(screenWidth)
                else
                  _buildLargeBottomControls(isTv),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProgressSlider(bool isSmallScreen) {
    return TvFocusable(
      focusNode: _progressBarFocusNode,
      onCustomKeyEvent: _handleProgressBarKeyEvent,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.0,
      showFocusBorder: false,
      showFocusShadow: false,
      onTap: () {
        _player.playOrPause();
        _startHideTimer();
      },
      builder: (context, isFocused) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            children: [
              Text(
                _formatDuration(_isResumePending && _pendingResumePosition != null ? _pendingResumePosition! : _position),
                style: TextStyle(color: Colors.white70, fontSize: isSmallScreen ? 11.5 : 13),
              ),
              Expanded(
                child: Stack(
                  alignment: Alignment.center,
                  children: [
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
                        trackHeight: isFocused ? 4.0 : 3.0,
                        thumbShape: RoundSliderThumbShape(
                          enabledThumbRadius: isFocused ? (isSmallScreen ? 7.5 : 9.0) : (isSmallScreen ? 4.5 : 5.5),
                          elevation: isFocused ? 3.0 : 0.0,
                          pressedElevation: isFocused ? 5.0 : 2.0,
                        ),
                        overlayShape: RoundSliderOverlayShape(overlayRadius: isFocused ? 16 : 0),
                        activeTrackColor: Theme.of(context).colorScheme.primary,
                        secondaryActiveTrackColor: Colors.white54,
                        inactiveTrackColor: Colors.white24,
                        thumbColor: Colors.white,
                        overlayColor: isFocused
                            ? Theme.of(context).colorScheme.primary.withOpacity(0.35)
                            : Colors.transparent,
                      ),
                      child: Slider(
                        value: (_isResumePending && _pendingResumePosition != null
                                ? _pendingResumePosition!.inSeconds
                                : _position.inSeconds)
                            .clamp(0, _duration.inSeconds > 0 ? _duration.inSeconds : 1)
                            .toDouble(),
                        secondaryTrackValue: _duration.inSeconds > 0
                            ? _bufferPosition.inSeconds.clamp(0, _duration.inSeconds).toDouble()
                            : 0.0,
                        max: _duration.inSeconds > 0 ? _duration.inSeconds.toDouble() : 1.0,
                        onChangeStart: (_) {
                          _isUserSeeking = true;
                          _hideControlsTimer?.cancel();
                        },
                        onChangeEnd: (_) {
                          _startHideTimer();
                          Future.delayed(const Duration(milliseconds: 1200), () {
                            if (mounted) _isUserSeeking = false;
                          });
                        },
                        onChanged: (val) => _userSeek(Duration(seconds: val.toInt())),
                      ),
                    ),
                  ],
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
  }

  Widget _buildSmallBottomControls(double screenWidth) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.episodes != null && widget.episodes!.length > 1)
              IconButton(
                icon: Icon(Icons.skip_previous_rounded, color: _currentEpIndex > 0 ? Colors.white : Colors.white30, size: 26),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(),
                tooltip: '上一集',
                onPressed: _currentEpIndex > 0 ? () => _switchEpisode(_currentEpIndex - 1) : null,
              ),
            if (screenWidth >= 380) ...[
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.replay_10, color: Colors.white, size: 24),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(),
                tooltip: '快退 10 秒',
                onPressed: () {
                  _userSeek(_position - const Duration(seconds: 10));
                  _startHideTimer();
                },
              ),
            ],
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled, color: Colors.white, size: 40),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
              tooltip: _isPlaying ? '暂停' : '播放',
              onPressed: () {
                _player.playOrPause();
                _startHideTimer();
              },
            ),
            if (screenWidth >= 380) ...[
              const SizedBox(width: 8),
              IconButton(
                icon: const Icon(Icons.forward_10, color: Colors.white, size: 24),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(),
                tooltip: '快进 10 秒',
                onPressed: () {
                  _userSeek(_position + const Duration(seconds: 10));
                  _startHideTimer();
                },
              ),
            ],
            if (widget.episodes != null && widget.episodes!.length > 1) ...[
              const SizedBox(width: 8),
              IconButton(
                icon: Icon(
                  Icons.skip_next_rounded,
                  color: _currentEpIndex + 1 < widget.episodes!.length ? Colors.white : Colors.white30,
                  size: 26,
                ),
                padding: const EdgeInsets.all(4),
                constraints: const BoxConstraints(),
                tooltip: '下一集',
                onPressed: _currentEpIndex + 1 < widget.episodes!.length ? () => _switchEpisode(_currentEpIndex + 1) : null,
              ),
            ],
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.episodes != null && widget.episodes!.isNotEmpty)
              if (screenWidth >= 480)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.white24,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.list, size: 16),
                  label: Text('选集 (${widget.episodes!.length})', style: const TextStyle(fontSize: 12)),
                  onPressed: _openEpisodeDrawer,
                )
              else
                IconButton(
                  icon: const Icon(Icons.format_list_bulleted_rounded, color: Colors.white, size: 24),
                  padding: const EdgeInsets.all(4),
                  constraints: const BoxConstraints(),
                  tooltip: '选集 (${widget.episodes!.length})',
                  onPressed: _openEpisodeDrawer,
                ),
            const SizedBox(width: 8),
            IconButton(
              icon: Icon(_isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white, size: 26),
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
    return Row(
      children: [
        const Expanded(child: SizedBox.shrink()),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.episodes != null && widget.episodes!.length > 1)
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
            if (widget.episodes != null && widget.episodes!.length > 1) ...[
              const SizedBox(width: 4),
              TvFocusable(
                focusNode: _nextEpFocusNode,
                onCustomKeyEvent: _handleControlBarKeyEvent,
                borderRadius: BorderRadius.circular(20),
                onTap: _currentEpIndex + 1 < widget.episodes!.length ? () => _switchEpisode(_currentEpIndex + 1) : null,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.skip_next_rounded,
                    color: _currentEpIndex + 1 < widget.episodes!.length ? Colors.white : Colors.white30,
                    size: 28,
                  ),
                ),
              ),
            ],
          ],
        ),
        Expanded(
          child: Align(
            alignment: Alignment.centerRight,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              reverse: true,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.episodes != null && widget.episodes!.isNotEmpty) ...[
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
                            Text('选集 (${widget.episodes!.length})', style: const TextStyle(color: Colors.white, fontSize: 12)),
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
                  if (_m3u8Tracks.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    TvFocusable(
                      focusNode: _qualityFocusNode,
                      onCustomKeyEvent: _handleControlBarKeyEvent,
                      borderRadius: BorderRadius.circular(8),
                      onTap: _cycleQualityTrack,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                        decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(8)),
                        child: Text(_currentTrack?.label ?? '画质', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  TvFocusable(
                    focusNode: _moreSettingsFocusNode,
                    onCustomKeyEvent: _handleControlBarKeyEvent,
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => _showPlayerMoreSettingsSheet(context),
                    child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 22)),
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
