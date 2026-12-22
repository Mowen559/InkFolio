part of '../player_page.dart';
/// 播放器加载遮罩、异常卡片与顶部渐变控制栏 UI 视图切片
extension _PlayerOverlaysPart on _PlayerPageState {
  Widget _buildLoadingStage() {
    final cleanTitle = HikerRichText.getPlainText(_displayFullTitle).trim();
    final compact = widget.embeddedMode;
    final coverUrl = widget.detailExtra?['__coverUrl']?.toString();
    final content = Center(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: compact ? 20 : 28, vertical: compact ? 8 : 16),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: compact ? 44 : 58, height: compact ? 44 : 58,
              decoration: BoxDecoration(
                shape: BoxShape.circle, color: Colors.white.withOpacity(0.10),
                border: Border.all(color: Colors.white.withOpacity(0.22), width: 1.5),
                boxShadow: [BoxShadow(color: Colors.white.withOpacity(0.06), blurRadius: 18, spreadRadius: 2)],
              ),
              child: Center(child: SizedBox(width: compact ? 22 : 28, height: compact ? 22 : 28, child: const CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))),
            ),
            SizedBox(height: compact ? 10 : 18),
            Text(cleanTitle.isNotEmpty ? cleanTitle : _effectiveTitle, style: TextStyle(color: Colors.white, fontSize: compact ? 14 : 16, fontWeight: FontWeight.w600, letterSpacing: 0.3), maxLines: 1, overflow: TextOverflow.ellipsis),
            SizedBox(height: compact ? 4 : 8),
            Text(_resolvingSource ? '正在解析线路...' : '正在加载...', style: TextStyle(color: Colors.white.withOpacity(0.72), fontSize: compact ? 11 : 12)),
          ]),
        ),
      ),
    );
    if (!widget.embeddedMode) {
      return Container(color: Colors.black, child: content);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        CinemaBlurredCoverBackdrop(coverUrl: coverUrl, imageOpacity: 0.36, sigma: 20),
        content,
      ],
    );
  }
  Widget _buildPlaybackErrorCard(bool compact) {
    return PlayerStateViews.buildPlaybackErrorCard(
      context: context,
      errorMessage: _playbackError!,
      onRetry: _retryCurrentEpisode,
      hasAlternativeTracks: _m3u8Tracks.length > 1,
      onSwitchTrack: () {
        final currentIdx = _currentTrack != null
            ? _m3u8Tracks.indexWhere((t) => PlayerTrackQualityEnricher.isSameTrackUrl(t, _currentTrack))
            : -1;
        final nextIdx = (currentIdx + 1) % _m3u8Tracks.length;
        final nextTrack = _m3u8Tracks[nextIdx];
        final req = _episodeRequest;
        if (req == null || req.isCompleted) {
          _initPlayerPreservingTracks(nextTrack.url, inheritPosition: _position > Duration.zero ? _position : _pendingResumePosition);
          return;
        }
        unawaited(_openAlternateTrack(nextTrack, req).then((ok) {
          if (!ok && mounted && _isCurrentEpisode(req) && _playbackError == null) {
            _mutateState(() { _resolvingSource = false; _isBuffering = false; _playbackError = '切换线路失败，请重试或更换其他线路'; });
          }
        }));
      },
      hasEpisodes: _episodes != null && _episodes!.length > 1,
      onOpenEpisodeDrawer: () => _mutateState(() => _showEpisodeDrawer = true),
      hasNextEpisode: !_isEffectiveLivePlayback &&
          widget.detailExtra?['__isLiveChannelQueue'] != true &&
          _episodes != null &&
          _currentEpIndex + 1 < _episodes!.length,
      onNextEpisode: () => _switchEpisode(_currentEpIndex + 1),
      isLiveStream: _isEffectiveLivePlayback,
      onBack: _handleTopBackAction,
      compact: compact,
    );
  }
  void _handleTopBackAction() {
    if (widget.embeddedMode) {
      widget.onEmbeddedBack?.call();
    } else if (widget.returnSessionOnPop) {
      unawaited(_popReturningFullscreenSession());
    } else if (_isFullscreen && _hasRenderedFirstFrame && _playbackError == null) {
      _setFullscreen(false);
    } else {
      Navigator.of(context).pop();
    }
  }
  Widget _buildTopBar(bool isSmallScreen, double screenWidth, {bool compact = false}) {
    return Positioned(
      top: 0,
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
                ? const EdgeInsets.fromLTRB(8, 6, 8, 6)
                : EdgeInsets.symmetric(horizontal: isSmallScreen ? 12 : 16, vertical: isSmallScreen ? 8 : 12),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.black87, Colors.transparent],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              ),
            ),
            child: SafeArea(
              top: !widget.embeddedMode,
              bottom: false,
              child: LayoutBuilder(
                builder: (_, topBarBox) {
                  final showBack = !widget.embeddedMode || widget.showEmbeddedBack || _isFullscreen;
                  final showActions = topBarBox.maxWidth >= 220;
                  final showWindowControls = !widget.embeddedMode && showActions;
                  final reservedLeftAndWindow = (showBack ? 72.0 : 0.0) + (showWindowControls ? 140.0 : 0.0);
                  final maxActionsWidth = (topBarBox.maxWidth - reservedLeftAndWindow)
                      .clamp(0.0, topBarBox.maxWidth * 0.65);
                  return Row(
                    children: [
                      if (showBack) ...[
                        ImmersiveBackButton(
                          overMedia: true,
                          focusNode: _topBackFocusNode,
                          onCustomKeyEvent: _handleTopBarKeyEvent,
                          onTap: _handleTopBackAction,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _displaySeriesTitle,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: compact ? 13.5 : (isSmallScreen ? 15 : 16),
                                  fontWeight: FontWeight.bold,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (!compact && _displayEpisodeSubtitle.isNotEmpty)
                                Text(
                                  _displayEpisodeSubtitle,
                                  style: TextStyle(color: Colors.white70, fontSize: isSmallScreen ? 10.5 : 11),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                            ],
                          ),
                        ),
                      ] else
                        const Spacer(),
                      if (showActions && maxActionsWidth > 0) ...[
                        const SizedBox(width: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxActionsWidth),
                          child: ShaderMask(
                            shaderCallback: (bounds) => const LinearGradient(
                              colors: [Colors.transparent, Colors.white, Colors.white],
                              stops: [0.0, 0.06, 1.0],
                            ).createShader(bounds),
                            blendMode: BlendMode.dstIn,
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              reverse: true,
                              child: _buildTopBarActions(isSmallScreen, topBarBox.maxWidth),
                            ),
                          ),
                        ),
                      ],
                      if (showWindowControls) ...[
                        const SizedBox(width: 8),
                        const DesktopWindowControls(lightForeground: true, compact: true),
                      ],
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _syncDecodedVideoDimensionsToTracks() {
    if (_resolvingSource || !_ownsVideo) return;
    final w = _player.state.width ?? 0;
    final h = _player.state.height ?? 0;
    if (w <= 0 || h <= 0) return;
    final synced = PlayerTrackQualityEnricher.applyDecodedDimensionsToTracks(
      tracks: _m3u8Tracks,
      currentTrack: _currentTrack,
      width: w,
      height: h,
    );
    _mutateState(() {
      if (synced.changed) {
        _m3u8Tracks = synced.tracks;
        _currentTrack = synced.currentTrack;
      }
    });
    if (synced.changed && _m3u8Tracks.isNotEmpty) {
      PlayerQualityMemory.instance.rememberEpisodeTracks(
        ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        rawPlayUrl: _effectiveVideoUrl, tracks: _m3u8Tracks, activeTrack: _currentTrack, episodeIndex: _currentEpIndex,
      );
    }
    PlayerQualitySwitchCoordinator.recordDecodedDimensions(
      ruleTitle: widget.ruleTitle, currentTrack: _currentTrack,
      resolvedUrl: _resolvedPlayUrl ?? _currentTrack?.url, width: w, height: h,
    );
  }

  String get _displayQualityBadgeText => M3u8QualityService.resolveDisplayBadgeLabel(
        trackLabel: _currentTrack?.label,
        trackUrl: _currentTrack?.url ?? _resolvedPlayUrl,
        trackResolution: _currentTrack?.resolution,
        trackBandwidth: _currentTrack?.bandwidth ?? 0,
        videoWidth: _player.state.width,
        videoHeight: _player.state.height,
      );

  Widget _buildTopBarActions(bool isSmallScreen, double effectiveWidth) {
    final isCompactTopBar = effectiveWidth < 460 ||
        (widget.embeddedMode && effectiveWidth < DeepBreakpoints.mediumMax);
    final hasQualityOrTracks =
        _m3u8Tracks.isNotEmpty || (_player.state.width ?? 0) > 0 || (_player.state.height ?? 0) > 0;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasQualityOrTracks) ...[
          TvFocusable(
            focusNode: _qualityFocusNode,
            onCustomKeyEvent: _handleTopBarKeyEvent,
            borderRadius: BorderRadius.circular(8),
            onTap: () => _handleTopBarTrackTap(context),
            onLongPress: _cycleQualityTrack,
            child: Container(
              key: _qualityButtonKey,
              constraints: BoxConstraints(
                minHeight: 34,
                maxWidth: isCompactTopBar ? 114 : (isSmallScreen ? 106 : 136),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: isSmallScreen ? 8 : 10,
                vertical: 5,
              ),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      _displayQualityBadgeText,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: isSmallScreen ? 11.5 : 12,
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_m3u8Tracks.length > 1) ...[
                    const SizedBox(width: 2),
                    const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70, size: 15),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
        TvFocusable(
          focusNode: _topPipFocusNode,
          onCustomKeyEvent: _handleTopBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: _enterInAppMiniWindow,
          child: const Padding(
            padding: EdgeInsets.all(6),
            child: Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white, size: 20),
          ),
        ),
        if (!isSmallScreen && !widget.embeddedMode && WindowService.isWindows)
          _buildSlackerMiniEntryAction(),
        if (!isSmallScreen && _systemPipSupported) ...[
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(Icons.picture_in_picture_rounded, color: Colors.white, size: 20),
            tooltip: '系统画中画 (切出桌面)',
            onPressed: _tryEnterSystemPipSafely,
          ),
        ],
        const SizedBox(width: 4),
        KernelSlotBar(slotName: 'player.controlBar', evalContext: const {'mediaType': 'video'}, foregroundColor: Colors.white, compactIconOnly: isCompactTopBar),
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _topCastFocusNode,
          onCustomKeyEvent: _handleTopBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: () => CastControlSheet.show(
            context,
            videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl,
            title: _displayFullTitle,
            handoffPayload: _buildCastHandoffPayload(),
            onCastStarted: _pauseForExternalCast,
          ),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                const Icon(Icons.cast, color: Colors.white, size: 20),
                if (DlnaService.instance.isCasting)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      width: isSmallScreen ? 7 : 8,
                      height: isSmallScreen ? 7 : 8,
                      decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.greenAccent),
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _danmakuFocusNode,
          onCustomKeyEvent: _handleTopBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            _setDanmakuEnabled(!_danmakuEnabled);
            _showOsd(text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭', icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled);
            if (!isSmallScreen) _startHideTimer();
          },
          onLongPress: _showDanmakuSettingsSheet,
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(_danmakuEnabled ? Icons.comment : Icons.comments_disabled_outlined, color: _danmakuEnabled ? Colors.white : Colors.white54, size: 20),
          ),
        ),
        IconButton(
          visualDensity: VisualDensity.compact,
          constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          padding: EdgeInsets.zero,
          tooltip: '弹幕搜索与设置',
          icon: const Icon(Icons.manage_search_rounded, color: Colors.white, size: 20),
          onPressed: _showDanmakuSettingsSheet,
        ),
        if (!isCompactTopBar || effectiveWidth >= 340) ...[
          const SizedBox(width: 4),
          if (!isCompactTopBar) ...[
            TvFocusable(
              focusNode: _fitFocusNode,
              onCustomKeyEvent: _handleTopBarKeyEvent,
              borderRadius: BorderRadius.circular(8),
              onTap: _cycleFitMode,
              child: const Padding(padding: EdgeInsets.all(6), child: Icon(Icons.aspect_ratio, color: Colors.white, size: 20)),
            ),
            const SizedBox(width: 4),
          ],
          IconButton(
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            tooltip: '多音轨与字幕',
            icon: Icon(Icons.subtitles_outlined, color: _avTrackController.selectableSubtitleCount > 0 ? Colors.amberAccent : Colors.white, size: 20),
            onPressed: () => _showAvTracksSheet(context),
          ),
        ],
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _moreSettingsFocusNode,
          onCustomKeyEvent: _handleTopBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: () => _showPlayerMoreSettingsSheet(context),
          child: const Padding(
            padding: EdgeInsets.all(6),
            child: Icon(Icons.more_horiz_rounded, color: Colors.white, size: 20),
          ),
        ),
      ],
    );
  }

  void _handleTopBarTrackTap(BuildContext context) {
    if (_m3u8Tracks.isEmpty) {
      _showOsd(text: '当前画质: $_displayQualityBadgeText', icon: Icons.hd_rounded);
      _startHideTimer();
      return;
    }
    if (_m3u8Tracks.length == 1) {
      _showOsd(
        text: '当前画质: $_displayQualityBadgeText',
        icon: Icons.hd_rounded,
      );
      _startHideTimer();
      return;
    }
    if (DeviceProfile.isTv(context)) { _showTvQualityPicker(); return; }
    _hideControlsTimer?.cancel();
    PlayerTrackPickerSheet.showAnchoredMenu(
      context: context,
      anchorKey: _qualityButtonKey,
      tracks: _m3u8Tracks,
      currentTrack: _currentTrack,
      onSelectTrack: (track) {
        _switchTrack(track);
        _startHideTimer();
      },
    ).whenComplete(() {
      if (mounted) _startHideTimer();
    });
  }

  List<Widget> _buildPlayerOverlayWidgets(
    double screenWidth,
    double screenHeight,
    bool isSmallScreen,
    bool isTv,
  ) {
    if (!widget.embeddedMode && WindowService.isWindows && _slackerBinder.isActive) {
      return [_buildSlackerMiniOverlay()];
    }
    final compact = screenHeight < 340 || (widget.embeddedMode && screenWidth < 520);
    return [
      if (_isInitialized && (_isBuffering || _resolvingSource) && _playbackError == null && _hasRenderedFirstFrame)
        PlayerStateViews.buildBufferingIndicator(label: _resolvingSource ? '正在切换线路...' : '正在缓冲...'),
      if (!widget.embeddedMode && !_inSystemPip)
        Positioned.fill(
          child: TogetherPartyOverlay(overDarkVideo: true, showTopStatusPill: false, controlsVisible: _showControls && !_isLocked),
        ),
      if (_playbackError != null) _buildPlaybackErrorCard(compact),
      if (_osdPrompt != null) PlayerStateViews.buildOsdPrompt(text: _osdPrompt!, icon: _osdIcon, isTv: isTv),
      if (_showControls && !_inSystemPip && (!widget.embeddedMode || _isFullscreen || screenHeight >= 180))
        PlayerStateViews.buildLockControl(
          screenHeight: screenHeight,
          isLocked: _isLocked,
          onToggleLock: () {
            _mutateState(() => _isLocked = !_isLocked);
            _showOsd(
              text: _isLocked ? '屏幕已锁定' : '屏幕已解锁',
              icon: _isLocked ? Icons.lock : Icons.lock_open,
            );
            _startHideTimer();
          },
        ),
      if (_showControls && !_isLocked && !_inSystemPip && !_showEpisodeDrawer)
        _buildTopBar(isSmallScreen, screenWidth, compact: compact),
      if (!widget.embeddedMode && !_inSystemPip && !_showEpisodeDrawer && (!_hasRenderedFirstFrame || _playbackError != null) && (!_showControls || _isLocked))
        Positioned(
          top: 8,
          left: 12,
          child: SafeArea(
            bottom: false,
            child: ImmersiveBackButton(overMedia: true, onTap: _handleTopBackAction),
          ),
        ),
      if (widget.embeddedMode && (widget.showEmbeddedBack || _isFullscreen) && (!_showControls || _isLocked) && !_inSystemPip && !_showEpisodeDrawer)
        Positioned(top: 6, left: 8, child: ImmersiveBackButton(overMedia: true, onTap: _handleTopBackAction)),
      if (_showControls && !_isLocked && _isInitialized && !_inSystemPip && _playbackError == null && !_showEpisodeDrawer)
        _buildBottomBar(isSmallScreen, screenWidth, isTv, compact: compact),
      if (_showEpisodeDrawer && _episodes != null) _buildEpisodeDrawer(screenWidth),
      if (_isInitialized && !_isLocked && !_dismissAutoNext && _episodes != null && _currentEpIndex < _episodes!.length - 1)
        ValueListenableBuilder<int>(
          valueListenable: _clock.autoNextRemainingSeconds,
          builder: (_, remainingSecs, __) => remainingSecs <= 0 ? const SizedBox.shrink() : _buildAutoNextEpisodeOverlay(remainingSecs, compact),
        ),
    ];
  }

  void _handleTogetherComposerFocusChanged(bool focused) {
    if (focused) {
      _hideControlsTimer?.cancel();
      return;
    }
    _startHideTimer();
  }
}
