part of '../player_page.dart';

/// 播放器选集抽屉、批量离线下载、弹幕与更多设置弹窗及窗口全屏/小窗切片
extension _PlayerDrawerAndSheetsPart on _PlayerPageState {
  String _cleanEpTitle(Map<String, String> ep, int index) {
    return PlayerEpisodeDrawer.cleanEpTitle(ep, index);
  }

  int _rangeIndexForEpisode(int epIndex, int totalCount, bool reversed) {
    return PlayerEpisodeDrawer.rangeIndexForEpisode(
      epIndex,
      totalCount,
      reversed,
      _PlayerPageState._episodePageSize,
    );
  }

  String _formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$minutes:$seconds' : '$minutes:$seconds';
  }

  Future<void> _setFullscreen(bool fullscreen, {bool showOsd = true}) async {
    if (widget.embeddedMode && fullscreen) {
      await _expandEmbeddedToFullscreen();
      return;
    }
    if (widget.returnSessionOnPop && !fullscreen) {
      await _popReturningFullscreenSession();
      return;
    }
    if (fullscreen && !widget.embeddedMode && WindowService.isWindows && _slackerBinder.isActive) {
      await CompactWindowController.instance.exitSlackerMini();
    }
    if (_isFullscreen == fullscreen) return;
    if (mounted) {
      _mutateState(() => _isFullscreen = fullscreen);
    } else {
      _isFullscreen = fullscreen;
    }
    DeviceProfile.playerFullscreenNotifier.value = fullscreen;

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      await SystemChrome.setEnabledSystemUIMode(fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      _iosLandscapeFallbackTimer?.cancel();
      if (!fullscreen) _iosNativeRotationBlocked = false;
      final rotated = await PlayerOrientationHelper.applyMobileOrientations(
        fullscreen ? PlayerOrientationHelper.landscapeOnly : PlayerOrientationHelper.mobilePlayerAllowed,
        fullscreen: fullscreen,
      );
      if (fullscreen && Platform.isIOS && !rotated && mounted) {
        _iosLandscapeFallbackTimer = Timer(const Duration(milliseconds: 350), () {
          if (!mounted || !_isFullscreen || widget.embeddedMode) return;
          final sz = MediaQuery.sizeOf(context);
          if (sz.width < sz.height) _mutateState(() => _iosNativeRotationBlocked = true);
        });
      }
    } else if (!kIsWeb && Platform.isWindows) {
      try {
        await _PlayerPageState._windowChannel.invokeMethod('setFullscreen', {'fullscreen': fullscreen});
      } catch (_) {}
    }

    if (showOsd && mounted) {
      _showOsd(
        text: fullscreen ? '已进入全屏 (Esc/F 退出)' : '已退出全屏',
        icon: fullscreen ? Icons.fullscreen : Icons.fullscreen_exit,
      );
      _startHideTimer();
    }
  }

  void _attachSlackerMini() {
    if (widget.embeddedMode || !WindowService.isWindows) return;
    _slackerBinder.attach(
      player: _player,
      getVolume: () => _volume,
      getIsMuted: () => _isMuted,
      syncVolumeState: (vol, muted) => _mutateState(() {
        _volume = vol;
        _isMuted = muted;
      }),
      onToggleSlacker: _toggleSlackerMini,
      onChanged: () => _mutateState(() {}),
    );
  }

  Future<bool> _toggleSlackerMini() async {
    if (!WindowService.isWindows) return false;
    if (!_slackerBinder.isActive && _isFullscreen) {
      await _setFullscreen(false, showOsd: false);
    }
    return CompactWindowController.instance.toggleSlackerMini();
  }

  Widget _buildSlackerMiniEntryAction() {
    return IconButton(
      icon: const Icon(
        Icons.picture_in_picture_alt_rounded,
        color: Colors.white,
        size: 19,
      ),
      tooltip: '摸鱼小窗 (16:9 缩放记忆 · 透明度 · 老板键)',
      onPressed: _toggleSlackerMini,
    );
  }

  Widget _buildSlackerMiniOverlay() {
    final ctrl = CompactWindowController.instance;
    return PlayerSlackerMiniOverlay(
      title: _effectiveTitle,
      isPlaying: _isPlaying,
      isMuted: _isMuted || _volume <= 0,
      isLiveStream: _isEffectiveLivePlayback,
      positionListenable: _clock.position,
      duration: _duration,
      opacity: ctrl.slackerOpacity,
      bossHotKeyLabel: ctrl.bossHotKeyLabel,
      onTogglePlayPause: _togglePlayPauseWithOsd,
      onToggleMute: _toggleMute,
      onOpacityChanged: ctrl.setSlackerOpacity,
      onBossKey: ctrl.toggleBossKey,
      onExitSlackerMini: ctrl.exitSlackerMini,
    );
  }

  Future<void> _enterInAppMiniWindow() async {
    if (!_isInitialized || _resolvingSource || !_hasRenderedFirstFrame || _playbackError != null) {
      _showOsd(text: '视频起播后再使用小窗播放', icon: Icons.picture_in_picture_alt_rounded);
      return;
    }
    if (!widget.embeddedMode && WindowService.isWindows && _slackerBinder.isActive) {
      await CompactWindowController.instance.exitSlackerMini();
    }
    if (!mounted) return;
    final box = context.findRenderObject() as RenderBox?;
    final stageRect = (box != null && box.hasSize)
        ? (box.localToGlobal(Offset.zero) & box.size)
        : (Offset.zero & MediaQuery.sizeOf(context));
    _handedOffToPip = true;
    _mutateState(() {});
    _syncAutoPipPolicy();
    VideoPipManager.instance.enterInAppPip(
      _capturePipSession(),
      morphFromRect: stageRect,
    );
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS) && _isFullscreen) {
      DeviceProfile.playerFullscreenNotifier.value = false;
      _iosLandscapeFallbackTimer?.cancel(); _iosNativeRotationBlocked = false;
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
      unawaited(PlayerOrientationHelper.applyMobileOrientations(DeviceProfile.preferredOrientationsFor(DeviceProfile.getFormFactor(context)), fullscreen: false));
    }
    if (widget.embeddedMode) {
      widget.onEmbeddedClose?.call();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  void _openEpisodeDrawer() {
    final total = _episodes?.length ?? 0;
    _mutateState(() {
      _showEpisodeDrawer = true;
      _isBatchDownloadMode = false;
      _episodeRangeIndex = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
    });
    _hideControlsTimer?.cancel();
    _loadExistingDownloadTasks();
  }

  Future<void> _loadExistingDownloadTasks() async {
    try {
      final existingTasks = await AppDatabase.instance.getAllDownloads();
      if (!mounted) return;
      final map = PlayerDownloadUrlResolver.collectEpisodeStatuses(
        existingTasks,
        normalizedSeriesTitle: _displaySeriesTitle,
        fallbackRawTitle: _effectiveTitle,
      );
      _mutateState(() => _downloadStatusMap = map);
    } catch (e) {
      debugPrint('[PlayerPage] 读取下载任务列表失败: $e');
    }
  }

  void _enterBatchDownloadMode() {
    final total = _episodes?.length ?? 0;
    if (total == 0) return;
    _mutateState(() {
      _showEpisodeDrawer = true;
      _isBatchDownloadMode = true;
      _episodeRangeIndex = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
      _selectedDownloadIndices.clear();
      _selectedDownloadIndices.add(_currentEpIndex);
    });
    _hideControlsTimer?.cancel();
    _loadExistingDownloadTasks();
  }

  void _toggleSelectAllDownloads() {
    final total = _episodes?.length ?? 0;
    if (total == 0) return;
    _mutateState(() {
      if (_selectedDownloadIndices.length == total) {
        _selectedDownloadIndices.clear();
      } else {
        _selectedDownloadIndices
          ..clear()
          ..addAll(List.generate(total, (i) => i));
      }
    });
  }

  void _toggleDownloadItem(int index) {
    _mutateState(() {
      if (_selectedDownloadIndices.contains(index)) {
        _selectedDownloadIndices.remove(index);
      } else {
        _selectedDownloadIndices.add(index);
      }
    });
  }

  void _handleDownloadAction(BuildContext context) {
    if (_episodes != null && _episodes!.length > 1) {
      _enterBatchDownloadMode();
    } else {
      _downloadEpisodeAtIndex(_currentEpIndex);
    }
  }

  Future<bool> _downloadEpisodeAtIndex(int epIndex, {bool showToast = true}) async {
    final epList = _episodes;
    final epTitle =
        (epList != null && epIndex < epList.length) ? (epList[epIndex]['title'] ?? '第${epIndex + 1}集') : '正片';
    final rawTarget = (epIndex == _currentEpIndex)
        ? (_resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl)
        : (epList != null && epIndex < epList.length
            ? (epList[epIndex]['url'] ?? _effectiveVideoUrl)
            : _effectiveVideoUrl);
    final resolvedUrl = await PlayerDownloadUrlResolver.resolveEpisodeDownloadUrl(
      rawUrl: rawTarget,
      episodeTitle: epTitle,
      ruleTitle: widget.ruleTitle,
      detailUrl: widget.detailUrl,
      detailExtra: widget.detailExtra,
      episodes: epList,
      episodeIndex: epIndex,
    );
    if (resolvedUrl == null || resolvedUrl.isEmpty) {
      if (showToast && mounted) _showOsd(text: '未能解析出可下载直链: $epTitle', icon: Icons.error_outline);
      return false;
    }

    final seriesName = _displaySeriesTitle.isNotEmpty ? _displaySeriesTitle : _effectiveTitle;
    final taskId =
        '${widget.ruleTitle ?? "default"}_${seriesName}_$epTitle'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    try {
      await DownloadService.instance.enqueueTask(
        id: taskId,
        ruleTitle: widget.ruleTitle ?? '默认规则',
        seriesTitle: seriesName,
        episodeTitle: epTitle,
        videoUrl: resolvedUrl,
      );
      if (showToast) {
        _showOsd(text: '已加入离线缓存: $epTitle', icon: Icons.download_done_rounded);
      }
      return true;
    } catch (e) {
      if (showToast) {
        _showOsd(text: '添加离线缓存失败: $e', icon: Icons.error_outline);
      }
      return false;
    }
  }

  Future<void> _startBatchDownload() async {
    if (_selectedDownloadIndices.isEmpty) return;
    _mutateState(() => _isEnqueueingBatch = true);

    final sortedIndices = _selectedDownloadIndices.toList()..sort();
    int successCount = 0;
    for (final idx in sortedIndices) {
      if (await _downloadEpisodeAtIndex(idx, showToast: false)) successCount++;
    }

    if (mounted) {
      _mutateState(() {
        _isEnqueueingBatch = false;
        _isBatchDownloadMode = false;
      });
      _showOsd(text: '已添加 $successCount 个视频至后台下载队列', icon: Icons.download_done_rounded);
      _loadExistingDownloadTasks();
    }
  }

  Widget _buildEpisodeDrawer(double screenWidth) {
    return PlayerEpisodeDrawer(
      screenWidth: screenWidth,
      episodes: _episodes!,
      isLiveChannelQueue: widget.detailExtra?['__isLiveChannelQueue'] == true,
      currentEpIndex: _currentEpIndex,
      episodePageSize: _PlayerPageState._episodePageSize,
      episodeRangeIndex: _episodeRangeIndex,
      isEpisodesReversed: _isEpisodesReversed,
      isBatchDownloadMode: widget.detailExtra?['__isLiveChannelQueue'] == true ? false : _isBatchDownloadMode,
      selectedDownloadIndices: _selectedDownloadIndices,
      downloadStatusMap: _downloadStatusMap,
      isEnqueueingBatch: _isEnqueueingBatch,
      currentBackupIndex: _currentBackupIndex,
      onSelectEpisode: (idx) {
        _switchEpisode(idx);
        if (widget.detailExtra?['__isLiveChannelQueue'] != true) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _keyboardFocusNode.canRequestFocus) _keyboardFocusNode.requestFocus();
          });
        }
      },
      onRangeIndexChanged: (rIdx) => _mutateState(() => _episodeRangeIndex = rIdx),
      onToggleReversed: () {
        final total = _episodes?.length ?? 0;
        _mutateState(() {
          _isEpisodesReversed = !_isEpisodesReversed;
          _episodeRangeIndex = _rangeIndexForEpisode(_currentEpIndex, total, _isEpisodesReversed);
        });
      },
      onEnterBatchDownloadMode: _enterBatchDownloadMode,
      onExitBatchDownloadMode: () => _mutateState(() => _isBatchDownloadMode = false),
      onToggleSelectAll: _toggleSelectAllDownloads,
      onToggleDownloadItem: _toggleDownloadItem,
      onStartBatchDownload: _startBatchDownload,
      onSwitchBackupLine: (lIdx, lineName, lineUrl) async {
        _claimVideoForUserPlayback();
        final inheritPos = _prepareSourceSwitch(isNewEpisode: false);
        _mutateState(() {
          _hasRenderedFirstFrame = false;
          _isBuffering = true;
          _resolvingSource = true;
          _playbackError = null;
          _manualQualityLocked = false;
          _stallDowngradedThisEpisode = false;
        });
        _showOsd(text: '正在切换线路: $lineName...', icon: Icons.shuffle);
        if (await _initPlayer(lineUrl, inheritPosition: inheritPos, preserveExistingTracks: true) && mounted) {
          _mutateState(() => _currentBackupIndex = lIdx);
        }
      },
      onClose: _closeEpisodeDrawerAndRestoreFocus,
    );
  }

  Duration? _prepareSourceSwitch({required bool isNewEpisode}) {
    _qualitySwitchEpoch++;
    unawaited(_player.pause().catchError((_) {}));
    return PlayerLockAndSwitchHelper.prepareSourceSwitch(
      isNewEpisode: isNewEpisode,
      currentPosition: _position,
      pendingResumePosition: _pendingResumePosition,
      pipRestoreGuard: _pipRestoreGuard,
      progressGuard: _progressGuard,
      qualityPrepareRequest: _qualityPrepareRequest,
    );
  }

  Widget _buildAutoNextEpisodeOverlay([int? remainingOverride, bool compact = false]) {
    if (widget.detailExtra?['__isLiveChannelQueue'] == true) {
      return const SizedBox.shrink();
    }
    final nextIdx = _currentEpIndex + 1;
    final nextEp = _episodes![nextIdx];
    final nextTitle = _cleanEpTitle(nextEp, nextIdx);
    final remainingSecs = remainingOverride ?? (_duration - _position).inSeconds;

    if (remainingSecs <= 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_dismissAutoNext) _switchEpisode(nextIdx);
      });
    }

    return PlayerStateViews.buildAutoNextEpisodeOverlay(
      context: context,
      nextTitle: nextTitle,
      remainingSecs: remainingSecs,
      showControls: _showControls,
      onPlayNext: () => _switchEpisode(nextIdx),
      onDismiss: () => _mutateState(() => _dismissAutoNext = true),
      compact: compact,
    );
  }

  Future<void> _loadSeriesSkipRule() async {
    final loaded = await PlayerSkipRepository.loadRule(
      seriesTitle: _displaySeriesTitle,
      detailUrl: widget.detailUrl,
      fallbackVideoUrl: widget.videoUrl,
    );
    if (mounted) { _mutateState(() => _skipController.rule = loaded); unawaited(_prepareExternalMedia()); }
  }

  Future<void> _updateSeriesSkipRule(SeriesSkipRule? next) async {
    if (next == null || !next.hasAnyRule) {
      await PlayerSkipRepository.clearRule(
          seriesTitle: _displaySeriesTitle, detailUrl: widget.detailUrl, fallbackVideoUrl: widget.videoUrl);
      if (mounted) {
        _mutateState(() => _skipController.rule = null);
        _showOsd(text: '已清除本剧片头片尾记忆', icon: Icons.clear_all_rounded);
      }
      return;
    }
    final saved =
        await PlayerSkipRepository.saveRule(next, detailUrl: widget.detailUrl, fallbackVideoUrl: widget.videoUrl);
    if (mounted) _mutateState(() => _skipController.rule = saved);
  }

  void _markCurrentAsIntro() {
    final secs = _position.inSeconds;
    if (secs <= 0) return;
    _skipController.markIntroHandledThisEpisode();
    final base = _skipController.rule;
    unawaited(_updateSeriesSkipRule(SeriesSkipRule(
      seriesKey: base?.seriesKey ?? '',
      seriesName: _displaySeriesTitle,
      introSeconds: secs,
      outroSeconds: base?.outroSeconds,
      autoSkipIntro: true,
      autoSkipOutro: base?.autoSkipOutro ?? true,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    )));
    _showOsd(text: '已记忆片头点 ${_formatDuration(_position)}，后续分集自动跳过', icon: Icons.fast_forward_rounded);
    _startHideTimer();
  }

  void _markCurrentAsOutroAndSkip() {
    final remaining = (_duration - _position).inSeconds;
    if (_duration.inSeconds > 15 && remaining >= 3 && remaining < (_duration.inSeconds * 0.5).floor()) {
      _skipController.markOutroHandledThisEpisode();
      final base = _skipController.rule;
      unawaited(_updateSeriesSkipRule(SeriesSkipRule(
        seriesKey: base?.seriesKey ?? '',
        seriesName: _displaySeriesTitle,
        introSeconds: base?.introSeconds,
        outroSeconds: remaining,
        autoSkipIntro: base?.autoSkipIntro ?? true,
        autoSkipOutro: true,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      )));
    }
    if (widget.episodes != null && _currentEpIndex + 1 < widget.episodes!.length) {
      _showOsd(text: '已跳过并记忆片尾，连播下一集', icon: Icons.skip_next_rounded);
      _switchEpisode(_currentEpIndex + 1);
    } else {
      _showOsd(
          text: '已记忆本剧片尾点 (剩余 ${_formatDuration(Duration(seconds: remaining > 0 ? remaining : 0))})',
          icon: Icons.bookmark_added_rounded);
    }
  }

  void _evaluateSkipIntroOutro(Duration pos) {
    if (widget.detailExtra?['__isLiveChannelQueue'] == true) return; _tickExternalMedia(pos);
    final introTarget = _skipController.evaluateAutoSkipIntro(
      position: pos,
      duration: _duration,
      hasResumePosition: _initialResumeTarget != null && _initialResumeTarget!.inSeconds > 3,
      isUserSeeking: _isUserSeeking,
      isResumePending: _isResumePending,
      isResolvingSource: _resolvingSource,
      hasRenderedFirstFrame: _hasRenderedFirstFrame,
    );
    if (introTarget != null) {
      _position = introTarget;
      unawaited(_player.seek(introTarget));
      _showOsd(text: '已自动跳过片头 ${_formatDuration(introTarget)}', icon: Icons.fast_forward_rounded);
      return;
    }
    if (_skipController.evaluateAutoSkipOutro(
      position: pos,
      duration: _duration,
      isUserSeeking: _isUserSeeking,
      isResumePending: _isResumePending,
      isResolvingSource: _resolvingSource,
    )) {
      if (SleepTimerService.instance.consumeStopAfterCurrent()) {
        unawaited(_player.pause());
        _showOsd(text: '睡眠定时生效：本集已到达片尾并自动暂停', icon: Icons.bedtime_rounded);
        return;
      }
      if ((widget.episodes?.length ?? 0) > _currentEpIndex + 1) {
        _showOsd(text: '已自动跳过片尾，连播下一集', icon: Icons.skip_next_rounded);
        _switchEpisode(_currentEpIndex + 1);
      } else {
        _showOsd(text: '已到达记忆片尾点', icon: Icons.done_all_rounded);
      }
    }
  }
}
