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
    if (_isFullscreen == fullscreen) return;
    if (mounted) {
      _mutateState(() => _isFullscreen = fullscreen);
    } else {
      _isFullscreen = fullscreen;
    }
    DeviceProfile.playerFullscreenNotifier.value = fullscreen;

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      await SystemChrome.setEnabledSystemUIMode(
        fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
      );
      await SystemChrome.setPreferredOrientations(
        fullscreen
            ? [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight]
            : [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight, DeviceOrientation.portraitUp],
      );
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

  Future<void> _enterInAppMiniWindow() async {
    if (_isFullscreen) await _setFullscreen(false, showOsd: false);
    _handedOffToPip = true;
    VideoPipManager.instance.enterInAppPip(
      VideoPipSession(
        player: _player,
        controller: _controller,
        videoUrl: widget.videoUrl,
        title: widget.title,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        m3u8Tracks: _m3u8Tracks,
        currentTrack: _currentTrack,
        currentHeaders: _currentHeaders,
        playbackRate: _playbackRate,
        danmakuList: _danmakuList,
        danmakuEnabled: _danmakuEnabled,
        resolvedPlayUrl: _resolvedPlayUrl,
      ),
    );
    if (mounted) Navigator.of(context).pop();
  }

  void _openEpisodeDrawer() {
    final total = widget.episodes?.length ?? 0;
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
      final map = <String, String>{};
      for (final t in existingTasks) {
        if (t['series_title'] == widget.title) {
          final ep = t['episode_title'] as String?;
          final status = t['status'] as String?;
          if (ep != null && status != null) map[ep] = status;
        }
      }
      _mutateState(() => _downloadStatusMap = map);
    } catch (e) {
      debugPrint('[PlayerPage] 读取下载任务列表失败: $e');
    }
  }

  void _enterBatchDownloadMode() {
    final total = widget.episodes?.length ?? 0;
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
    final total = widget.episodes?.length ?? 0;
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
    if (widget.episodes != null && widget.episodes!.length > 1) {
      _enterBatchDownloadMode();
    } else {
      _downloadEpisodeAtIndex(_currentEpIndex);
    }
  }

  Future<bool> _downloadEpisodeAtIndex(int epIndex, {bool showToast = true}) async {
    final epTitle = (widget.episodes != null && epIndex < widget.episodes!.length)
        ? (widget.episodes![epIndex]['title'] ?? '第${epIndex + 1}集')
        : '正片';
    final targetUrl = (epIndex == _currentEpIndex)
        ? (_resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl)
        : (widget.episodes != null && epIndex < widget.episodes!.length
            ? (widget.episodes![epIndex]['url'] ?? widget.videoUrl)
            : widget.videoUrl);

    final taskId = '${widget.ruleTitle ?? "default"}_${widget.title}_$epTitle'
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');

    try {
      await DownloadService.instance.enqueueTask(
        id: taskId,
        ruleTitle: widget.ruleTitle ?? '默认规则',
        seriesTitle: widget.title,
        episodeTitle: epTitle,
        videoUrl: targetUrl,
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

  void _showDanmakuSettingsSheet() {
    PlayerSettingsSheets.showDanmakuSettings(
      context: context,
      danmakuEnabled: _danmakuEnabled,
      fontSize: _danmakuFontSize,
      opacity: _danmakuOpacity,
      onEnabledChanged: (val) => _mutateState(() => _danmakuEnabled = val),
      onFontSizeChanged: (val) => _mutateState(() => _danmakuFontSize = val),
      onOpacityChanged: (val) => _mutateState(() => _danmakuOpacity = val),
    );
  }

  void _showPlayerMoreSettingsSheet(BuildContext context) {
    PlayerSettingsSheets.showPlayerMoreSettings(
      context: context,
      m3u8Tracks: _m3u8Tracks,
      currentTrack: _currentTrack,
      playbackRate: _playbackRate,
      fitMode: _fitMode,
      systemPipSupported: _systemPipSupported,
      onOpenDownload: () => _handleDownloadAction(context),
      onSelectTrack: _switchTrack,
      onSelectPlaybackRate: (rate) {
        _mutateState(() => _playbackRate = rate);
        unawaited(_applyPlaybackRate(rate));
        _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
      },
      onSelectFitMode: (fit) => _mutateState(() => _fitMode = fit),
      onOpenDanmakuSettings: _showDanmakuSettingsSheet,
      onEnterInAppPip: _enterInAppMiniWindow,
      onEnterSystemPip: () => VideoPipManager.instance.enterSystemPip(),
    );
  }

  Widget _buildEpisodeDrawer(double screenWidth) {
    return PlayerEpisodeDrawer(
      screenWidth: screenWidth,
      episodes: widget.episodes!,
      currentEpIndex: _currentEpIndex,
      episodePageSize: _PlayerPageState._episodePageSize,
      episodeRangeIndex: _episodeRangeIndex,
      isEpisodesReversed: _isEpisodesReversed,
      isBatchDownloadMode: _isBatchDownloadMode,
      selectedDownloadIndices: _selectedDownloadIndices,
      downloadStatusMap: _downloadStatusMap,
      isEnqueueingBatch: _isEnqueueingBatch,
      currentBackupIndex: _currentBackupIndex,
      onSelectEpisode: _switchEpisode,
      onRangeIndexChanged: (rIdx) => _mutateState(() => _episodeRangeIndex = rIdx),
      onToggleReversed: () {
        final total = widget.episodes?.length ?? 0;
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
      onSwitchBackupLine: (lIdx, lineName, lineUrl) {
        _mutateState(() => _currentBackupIndex = lIdx);
        _showOsd(text: '已切换线路: $lineName', icon: Icons.shuffle);
        _initPlayer(lineUrl, inheritPosition: _position);
      },
      onClose: () => _mutateState(() {
        _showEpisodeDrawer = false;
        _isBatchDownloadMode = false;
      }),
    );
  }

  Widget _buildAutoNextEpisodeOverlay() {
    final nextIdx = _currentEpIndex + 1;
    final nextEp = widget.episodes![nextIdx];
    final nextTitle = _cleanEpTitle(nextEp, nextIdx);
    final remainingSecs = (_duration - _position).inSeconds;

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
    );
  }
}
