part of '../player_page.dart';

/// 播放器加载遮罩、异常卡片与顶部渐变控制栏 UI 视图切片
extension _PlayerOverlaysPart on _PlayerPageState {
  Widget _buildLoadingStage() {
    final epTitle = widget.episodes != null && _currentEpIndex >= 0 && _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;
    final cleanTitle = HikerRichText.getPlainText(epTitle).trim();
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withOpacity(0.08),
              border: Border.all(color: Colors.white.withOpacity(0.18), width: 1.5),
              boxShadow: [BoxShadow(color: Colors.white.withOpacity(0.06), blurRadius: 18, spreadRadius: 2)],
            ),
            child: const Center(
              child: SizedBox(
                width: 28,
                height: 28,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Text(
            cleanTitle.isNotEmpty ? cleanTitle : widget.title,
            style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600, letterSpacing: 0.3),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Text(
            _resolvingSource ? '正在解析媒体直链与防盗链凭据...' : '正在建立流媒体直连播放通道...',
            style: TextStyle(color: Colors.white.withOpacity(0.65), fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaybackErrorCard() {
    return PlayerStateViews.buildPlaybackErrorCard(
      context: context,
      errorMessage: _playbackError!,
      onRetry: _retryCurrentEpisode,
      hasAlternativeTracks: _m3u8Tracks.length > 1,
      onSwitchTrack: () {
        final currentIdx = _currentTrack != null ? _m3u8Tracks.indexOf(_currentTrack!) : -1;
        final nextIdx = (currentIdx + 1) % _m3u8Tracks.length;
        if (_episodeRequest != null) {
          _openAlternateTrack(_m3u8Tracks[nextIdx], _episodeRequest!);
        }
      },
      hasEpisodes: widget.episodes != null && widget.episodes!.length > 1,
      onOpenEpisodeDrawer: () => _mutateState(() => _showEpisodeDrawer = true),
      hasNextEpisode: widget.episodes != null && _currentEpIndex + 1 < widget.episodes!.length,
      onNextEpisode: () => _switchEpisode(_currentEpIndex + 1),
      onBack: () => Navigator.maybePop(context),
    );
  }

  Widget _buildTopBar(bool isSmallScreen) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _hideControlsTimer?.cancel(),
        onPointerUp: (_) => _startHideTimer(),
        onPointerCancel: (_) => _startHideTimer(),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: isSmallScreen ? 12 : 16, vertical: isSmallScreen ? 8 : 12),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.black87, Colors.transparent],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: SafeArea(
            child: Row(
              children: [
                TvFocusable(
                  focusNode: _topBackFocusNode,
                  onCustomKeyEvent: _handleTopBarKeyEvent,
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => Navigator.of(context).pop(),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.arrow_back, color: Colors.white, size: 22),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        widget.title,
                        style: TextStyle(color: Colors.white, fontSize: isSmallScreen ? 15 : 16, fontWeight: FontWeight.bold),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
                        Text(
                          _cleanEpTitle(widget.episodes![_currentEpIndex], _currentEpIndex),
                          style: TextStyle(color: Colors.white70, fontSize: isSmallScreen ? 10.5 : 11),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                _buildTopBarActions(isSmallScreen),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBarActions(bool isSmallScreen) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_m3u8Tracks.isNotEmpty) ...[
          TvFocusable(
            focusNode: _qualityFocusNode,
            onCustomKeyEvent: _handleTopBarKeyEvent,
            borderRadius: BorderRadius.circular(8),
            onTap: () => _handleTopBarTrackTap(context),
            onLongPress: _cycleQualityTrack,
            child: Container(
              constraints: BoxConstraints(maxWidth: isSmallScreen ? 84 : 120),
              padding: EdgeInsets.symmetric(
                horizontal: isSmallScreen ? 7 : 9,
                vertical: isSmallScreen ? 4 : 5,
              ),
              decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                _currentTrack?.label ?? '默认线路',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isSmallScreen ? 11 : 12,
                  fontWeight: FontWeight.bold,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
        if (!isSmallScreen && _systemPipSupported) ...[
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(Icons.picture_in_picture_rounded, color: Colors.white, size: 20),
            tooltip: '系统画中画 (切出桌面)',
            onPressed: () => VideoPipManager.instance.enterSystemPip(),
          ),
        ],
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _topCastFocusNode,
          onCustomKeyEvent: _handleTopBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: () => CastControlSheet.show(
            context,
            videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl,
            title: widget.title,
            onCastStarted: () => _player.pause(),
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
            _mutateState(() => _danmakuEnabled = !_danmakuEnabled);
            _showOsd(
              text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
              icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
            );
            if (!isSmallScreen) _startHideTimer();
          },
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Icon(
              _danmakuEnabled ? Icons.comment : Icons.comments_disabled_outlined,
              color: _danmakuEnabled ? Colors.white : Colors.white54,
              size: 20,
            ),
          ),
        ),
        const SizedBox(width: 4),
        TvFocusable(
          focusNode: _fitFocusNode,
          onCustomKeyEvent: _handleTopBarKeyEvent,
          borderRadius: BorderRadius.circular(8),
          onTap: _cycleFitMode,
          child: const Padding(
            padding: EdgeInsets.all(6),
            child: Icon(Icons.aspect_ratio, color: Colors.white, size: 20),
          ),
        ),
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
    if (_m3u8Tracks.isEmpty) return;
    if (_m3u8Tracks.length == 1) {
      _showOsd(
        text: '当前线路: ${_currentTrack?.label ?? _m3u8Tracks.first.label}',
        icon: Icons.hd_rounded,
      );
      _startHideTimer();
      return;
    }
    _hideControlsTimer?.cancel();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return Container(
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('切换线路 / 清晰度', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                const SizedBox(height: 10),
                ..._m3u8Tracks.map((track) {
                  final isCurrent = track.url == _currentTrack?.url;
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      isCurrent ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                      color: isCurrent ? theme.colorScheme.primary : null,
                      size: 20,
                    ),
                    title: Text(
                      track.label,
                      style: TextStyle(
                        fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                        color: isCurrent ? theme.colorScheme.primary : null,
                      ),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      _switchTrack(track);
                      _startHideTimer();
                    },
                  );
                }),
              ],
            ),
          ),
        );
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
    return [
      if (_isInitialized && _isBuffering && _playbackError == null && _hasRenderedFirstFrame)
        PlayerStateViews.buildBufferingIndicator(),
      if (_playbackError != null) _buildPlaybackErrorCard(),
      if (_osdPrompt != null) PlayerStateViews.buildOsdPrompt(text: _osdPrompt!, icon: _osdIcon, isTv: isTv),
      if (_showControls && !_inSystemPip)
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
      if (_showControls && !_isLocked && !_inSystemPip) _buildTopBar(isSmallScreen),
      if (_showControls && !_isLocked && _isInitialized && !_inSystemPip)
        _buildBottomBar(isSmallScreen, screenWidth, isTv),
      if (_showEpisodeDrawer && widget.episodes != null) _buildEpisodeDrawer(screenWidth),
      if (_isInitialized &&
          !_isLocked &&
          !_dismissAutoNext &&
          _duration.inSeconds > 30 &&
          (_duration - _position).inSeconds <= 15 &&
          (_duration - _position).inSeconds > 0 &&
          widget.episodes != null &&
          _currentEpIndex < widget.episodes!.length - 1)
        _buildAutoNextEpisodeOverlay(),
    ];
  }
}
