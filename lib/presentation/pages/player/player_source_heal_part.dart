part of '../player_page.dart';

/// 播放器流媒体初始化、轨道解析、弹幕装载、防盗链短效缓存清理自愈与备用源故障转移切片
extension _PlayerSourceHealPart on _PlayerPageState {
  Future<List<M3u8Track>> _resolveTrack(M3u8Track track, Completer<void> request) async {
    try {
      final choices = await resolveHikerVideoSource(
        HikerPlaybackEntry(label: track.label, url: track.url, headers: track.headers),
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        position: _currentEpIndex,
        cancelled: request.future,
      );
      if (!_isCurrentEpisode(request)) return [];
      return choices.map((source) {
        final headers = {...source.headers};
        if (!headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
          headers['User-Agent'] = AppHttpClient.platformDefaultUa;
        }
        return M3u8Track(
          label: source.label,
          url: source.url,
          bandwidth: track.bandwidth,
          resolution: track.resolution,
          isDefault: track.isDefault,
          headers: headers,
        );
      }).toList();
    } catch (error) {
      if (_isCurrentEpisode(request)) {
        debugPrint('[PlayerPage] 线路解析异常: ${error.runtimeType}');
      }
      return [];
    }
  }

  Future<void> _initPlayer(String targetUrl, {Duration? inheritPosition}) async {
    _episodeRequest?.complete();
    final request = _episodeRequest = Completer<void>();
    _resolvingSource = true;
    _recoveringPlayback = false;
    _resolvedPlayUrl = null;
    _isSeekingResume = false;
    if (!mounted) return;
    _mutateState(() {
      _playbackError = null;
      _isBuffering = true;
      _bufferPosition = Duration.zero;
    });
    _attachPlayerListeners();
    if (_player.state.playlist.medias.isNotEmpty) await _player.stop();
    if (!_isCurrentEpisode(request)) return;

    final trimmedTarget = targetUrl.trim();
    if (MagnetStreamingManager.isMagnetOrThunder(trimmedTarget)) {
      _handleMagnetTarget(trimmedTarget, request, inheritPosition);
      return;
    }

    final cleanUrl = await _resolveInitialTrackUrl(trimmedTarget, request);
    if (!_isCurrentEpisode(request)) return;
    if (cleanUrl == null) {
      _resolvingSource = false;
      _mutateState(() {
        _isBuffering = false;
        _isInitialized = true;
        _playbackError = '未能解析出有效播放地址';
      });
      return;
    }

    final analyzedUrl = await _analyzeM3u8IfNeeded(cleanUrl, request);
    if (!_isCurrentEpisode(request)) return;

    final openTarget = _normalizeFileTarget(analyzedUrl);
    _resolvedPlayUrl = openTarget;
    _prewarmM3u8SegmentsIfNeeded(openTarget);

    final savedProgress = await _lookupSavedResumeSeconds(targetUrl, openTarget, inheritPosition);
    if (!_isCurrentEpisode(request)) return;

    _setupResumeGuard(savedProgress);

    await configurePlayerDirectAndUa(
      _player,
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
      playbackRate: _playbackRate,
    );

    if (!_isCurrentEpisode(request)) return;
    _resolvingSource = false;

    final startOffset = (_pendingResumePosition != null && _pendingResumePosition!.inSeconds > 3)
        ? _pendingResumePosition
        : null;
    await _player.open(
      Media(openTarget, httpHeaders: _currentHeaders.isNotEmpty ? _currentHeaders : null, start: startOffset),
    );
    if (!_isCurrentEpisode(request)) return;
    await _applyPlaybackRate();
    if (!_isCurrentEpisode(request)) return;

    if (_duration > Duration.zero) {
      _checkAndApplyResumeIfReady();
    }
    if (mounted) {
      _mutateState(() => _isInitialized = true);
      _startHideTimer();
    }
  }

  void _handleMagnetTarget(String trimmedTarget, Completer<void> request, Duration? inheritPosition) {
    final supportedDrivers = MagnetStreamingManager.instance.getSupportedDrivers();
    if (supportedDrivers.isEmpty) {
      _mutateState(() {
        _resolvingSource = false;
        _isBuffering = false;
        _playbackError = '当前运行环境暂无可用的磁力流媒体解析引擎。';
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isCurrentEpisode(request)) return;
      MagnetEpisodeSheet.show(
        context,
        magnetUrl: trimmedTarget,
        title: widget.title,
        onStreamReady: (streamRes) {
          if (mounted) _initPlayer(streamRes.streamUrl, inheritPosition: inheritPosition);
        },
      );
    });
  }

  Future<String?> _resolveInitialTrackUrl(String trimmedTarget, Completer<void> request) async {
    final entries = hikerVideoChoices(trimmedTarget);

    if (entries.length > 1) {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: trimmedTarget,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
      );
      if (!_isCurrentEpisode(request)) return null;
      if (winner.isMultiLine && winner.playUrl.isNotEmpty) {
        final winnerTrack = M3u8Track(
          label: winner.lineName,
          url: winner.playUrl,
          bandwidth: 0,
          isDefault: true,
          headers: winner.headers,
        );
        _currentTrack = winnerTrack;
        _currentHeaders = winner.headers;
        _m3u8Tracks = [winnerTrack, ...winner.candidateTracks.where((t) => t.url != winnerTrack.url)];
      }
    }

    var tracks = List<M3u8Track>.generate(entries.length, (index) {
      final source = entries[index];
      return M3u8Track(
        label: source.label,
        url: source.rawUrl ?? source.url,
        bandwidth: 0,
        isDefault: index == 0,
        headers: source.headers,
      );
    });
    _failedTrackUrls.clear();
    _currentTrack = null;
    _currentHeaders = {};

    if (tracks.length > 1 && tracks.every((track) => !needsHikerVideoResolution(track.url))) {
      final normalized = <M3u8Track>[];
      for (final track in tracks) {
        normalized.addAll(await _resolveTrack(track, request));
        if (!_isCurrentEpisode(request)) return null;
      }
      tracks = normalized;
      if (tracks.length > 1) {
        final first = await VideoFastLoaderService.instance.raceFastestTrack(tracks);
        if (!_isCurrentEpisode(request)) return null;
        tracks = [first, ...tracks.where((track) => !identical(track, first))];
      }
    }

    _m3u8Tracks = tracks;
    for (final track in List<M3u8Track>.of(tracks)) {
      final resolved = await _resolveTrack(track, request);
      if (!_isCurrentEpisode(request)) return null;
      if (resolved.isEmpty) {
        _failedTrackUrls.add(track.url);
        continue;
      }
      final index = _m3u8Tracks.indexOf(track);
      _m3u8Tracks.replaceRange(index, index + 1, resolved);
      _currentTrack = resolved.first;
      _currentHeaders = resolved.first.headers;
      return resolved.first.url;
    }
    return null;
  }

  Future<String> _analyzeM3u8IfNeeded(String cleanUrl, Completer<void> request) async {
    final isSensitiveAuth = VideoFastLoaderService.hasSensitiveAuthToken(cleanUrl);
    if (!isSensitiveAuth && _m3u8Tracks.length <= 1 && M3u8QualityService.instance.isM3u8(cleanUrl)) {
      final tracks = await M3u8QualityService.instance.fetchAndAnalyze(cleanUrl, headers: _currentHeaders);
      if (!_isCurrentEpisode(request)) return cleanUrl;
      if (tracks.isNotEmpty) {
        _m3u8Tracks = tracks
            .map((t) => M3u8Track(
                  label: t.label,
                  url: t.url,
                  bandwidth: t.bandwidth,
                  resolution: t.resolution,
                  isDefault: t.isDefault,
                  headers: t.headers.isNotEmpty ? t.headers : _currentHeaders,
                ))
            .toList();
        _currentTrack = _m3u8Tracks.firstWhere((t) => t.isDefault, orElse: () => _m3u8Tracks.first);
        return _currentTrack!.url;
      }
    }
    return cleanUrl;
  }

  String _normalizeFileTarget(String cleanUrl) {
    String openTarget = cleanUrl.trim();
    if (openTarget.startsWith('file://')) {
      try {
        final uri = Uri.parse(openTarget);
        if (uri.scheme == 'file' && uri.authority.isEmpty) {
          openTarget = uri.toFilePath(windows: Platform.isWindows);
        } else {
          openTarget = openTarget.replaceFirst(RegExp(r'^file://+'), '');
        }
      } catch (_) {
        openTarget = openTarget.replaceFirst(RegExp(r'^file://+'), '');
      }
    }
    return openTarget;
  }

  void _prewarmM3u8SegmentsIfNeeded(String openTarget) {
    if ((openTarget.startsWith('http://') || openTarget.startsWith('https://')) &&
        (openTarget.contains('.m3u8') || openTarget.contains('/hls/'))) {
      unawaited(
        VideoFastLoaderService.instance.prewarmM3u8Segments(
          openTarget,
          headers: _currentHeaders.isNotEmpty ? _currentHeaders : null,
        ),
      );
    }
  }

  Future<int?> _lookupSavedResumeSeconds(String targetUrl, String openTarget, Duration? inheritPosition) async {
    try {
      if (inheritPosition != null && inheritPosition > Duration.zero) {
        return inheritPosition.inSeconds;
      }
      if (_currentEpIndex == widget.initialEpisodeIndex &&
          widget.initialPosition != null &&
          widget.initialPosition! > Duration.zero) {
        return widget.initialPosition!.inSeconds;
      }
      final currentEpTitle =
          widget.episodes != null && _currentEpIndex < widget.episodes!.length ? widget.episodes![_currentEpIndex]['title'] : null;
      var saved = await AppDatabase.instance.getPlaybackProgress(
        targetUrl,
        detailUrl: widget.detailUrl,
        episodeTitle: currentEpTitle,
      );
      if ((saved == null || saved <= 3) && openTarget != targetUrl) {
        saved = await AppDatabase.instance.getPlaybackProgress(
          openTarget,
          detailUrl: widget.detailUrl,
          episodeTitle: currentEpTitle,
        );
      }
      return saved;
    } catch (e) {
      debugPrint('[PlayerPage] 查询历史播放进度异常: $e');
      return null;
    }
  }

  void _setupResumeGuard(int? savedProgress) {
    _firstShortDurationAt = null;
    _resumePendingStartedAt = null;
    _isSeekingResume = false;
    if (savedProgress != null && savedProgress > 3) {
      _pendingResumePosition = Duration(seconds: savedProgress);
      _initialResumeTarget = _pendingResumePosition;
      _isResumePending = true;
      _hasAppliedResume = false;
    } else {
      _pendingResumePosition = null;
      _initialResumeTarget = null;
      _isResumePending = false;
      _hasAppliedResume = false;
    }
  }

  Future<void> _loadDanmaku() async {
    final episodeIndex = _currentEpIndex;
    final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;

    final matchResult = await DanmakuPluginProvider.instance.loadDanmaku(
      videoUrl: _currentTrack?.url ?? widget.videoUrl,
      seriesTitle: widget.title,
      episodeTitle: epTitle,
    );

    if (mounted && episodeIndex == _currentEpIndex && matchResult != null && matchResult.items.isNotEmpty) {
      _mutateState(() => _danmakuList = matchResult.items);
      _showOsd(text: '${matchResult.sourceLabel}已装载 ${matchResult.items.length} 条弹幕', icon: Icons.comment);
    }
  }

  void _switchTrack(M3u8Track track) async {
    final request = _episodeRequest;
    if (request == null || _currentTrack?.url == track.url) return;
    _showOsd(text: '切换至: ${track.label}', icon: Icons.high_quality);
    if (!await _openAlternateTrack(track, request) && _isCurrentEpisode(request)) {
      _showOsd(text: '当前线路未能解析出播放地址', icon: Icons.warning_amber);
    }
  }

  Future<bool> _openAlternateTrack(M3u8Track track, Completer<void> request) async {
    _resolvingSource = true;
    final tracks = await _resolveTrack(track, request);
    if (!_isCurrentEpisode(request)) return false;
    if (tracks.isEmpty) {
      _resolvingSource = false;
      return false;
    }
    final resolved = tracks.first;
    final curPos = _position;
    final idx = _m3u8Tracks.indexOf(track);
    if (idx >= 0) _m3u8Tracks.replaceRange(idx, idx + 1, tracks);
    _currentHeaders = resolved.headers;
    _resolvedPlayUrl = resolved.url;
    _mutateState(() {
      _currentTrack = resolved;
      if (curPos > Duration.zero) {
        _pendingResumePosition = curPos;
        _isResumePending = true;
        _hasAppliedResume = false;
      }
    });
    await configurePlayerDirectAndUa(
      _player,
      userAgent: _currentHeaders['User-Agent'] ?? _currentHeaders['user-agent'],
      playbackRate: _playbackRate,
    );
    if (!_isCurrentEpisode(request)) return false;
    _resolvingSource = false;
    await _player.open(
      Media(resolved.url, httpHeaders: resolved.headers, start: curPos > Duration.zero ? curPos : null),
    );
    if (!_isCurrentEpisode(request)) return false;
    await _applyPlaybackRate();
    if (!_isCurrentEpisode(request)) return false;
    if (_duration > Duration.zero) _checkAndApplyResumeIfReady();
    return true;
  }

  /// 遭遇播放流受阻时，前置清理短效防盗链缓存并重新求值 lazyRule 刷新凭据
  Future<bool> _trySelfHealWithFreshLazyUrl() async {
    if (_hasRetriedLazyResolve || widget.ruleTitle == null) return false;
    _hasRetriedLazyResolve = true;

    final originalTarget = (widget.episodes != null && _currentEpIndex >= 0 && _currentEpIndex < widget.episodes!.length)
        ? widget.episodes![_currentEpIndex]['url']
        : widget.videoUrl;
    if (originalTarget == null || originalTarget.isEmpty) return false;

    String evalTarget = originalTarget;
    final entries = HikerActionParser.parsePlaybackPayload(originalTarget);
    if (entries.isNotEmpty) {
      final trackIndex = _currentTrack != null ? _m3u8Tracks.indexOf(_currentTrack!) : 0;
      final safeIdx = (trackIndex >= 0 && trackIndex < entries.length) ? trackIndex : 0;
      evalTarget = entries[safeIdx].rawUrl ?? entries[safeIdx].url;
    }

    if (HikerActionParser.parseScriptAction(evalTarget) == null) return false;

    if (mounted) {
      _showOsd(text: '⚡ 检测到播放受阻，正在自动刷新凭证...', icon: Icons.refresh_rounded);
    }

    try {
      final request = _episodeRequest;
      if (request == null) return false;
      // 遵循《AGENTS.md》6.7：自愈刷新前清理本规则关联的短效播放缓存键前缀，强制重新求值
      await AppDatabase.instance.clearVarsByPrefix('${widget.ruleTitle}@bdjm_play_');
      final resolved = await resolveHikerMediaAction(
        evalTarget,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        position: _currentEpIndex,
        cancelled: request.future,
      );
      if (resolved != null && _isCurrentEpisode(request)) {
        _showOsd(text: '⚡ 凭据刷新就绪，正在恢复播放', icon: Icons.flash_on);
        final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
        await _initPlayer(resolved, inheritPosition: currentPos);
        return true;
      }
    } catch (e) {
      debugPrint('[PlayerPage] 凭据自动自愈异常: $e');
    }
    return false;
  }

  Future<bool> _tryFailoverToBackup() async {
    final request = _episodeRequest;
    if (request == null || !_isCurrentEpisode(request)) return false;
    if (_currentTrack != null) _failedTrackUrls.add(_currentTrack!.url);
    for (final track in List<M3u8Track>.of(_m3u8Tracks)) {
      if (!_failedTrackUrls.add(track.url)) continue;
      _showOsd(text: '⚡ 当前画质受阻，已切换至 ${track.label}', icon: Icons.shuffle);
      if (await _openAlternateTrack(track, request)) return true;
      if (!_isCurrentEpisode(request)) return false;
    }

    if (widget.episodes == null || _currentEpIndex < 0 || _currentEpIndex >= widget.episodes!.length) {
      return false;
    }
    final ep = widget.episodes![_currentEpIndex];
    if (ep['backupSources'] != null) {
      try {
        final rawBackups = jsonDecode(ep['backupSources']!) as List;
        final backups = rawBackups.where((b) {
          final u = b['url']?.toString().trim() ?? '';
          return u.isNotEmpty && !_failedTrackUrls.contains(u) && u != _resolvedPlayUrl;
        }).toList();
        if (_currentBackupIndex < backups.length) {
          final nextSource = backups[_currentBackupIndex];
          final nextUrl = nextSource['url']?.toString() ?? '';
          if (nextUrl.isNotEmpty) {
            _currentBackupIndex++;
            final sourceName = nextSource['name'] ?? nextSource['title'] ?? '备用线路';
            _showOsd(text: '⚡ 主源受阻，已自动平滑切换至 $sourceName', icon: Icons.shuffle);
            await Future.delayed(const Duration(milliseconds: 350));
            if (!_isCurrentEpisode(request)) return false;
            final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
            _initPlayer(nextUrl, inheritPosition: currentPos);
            return true;
          }
        }
      } catch (_) {}
    }
    return false;
  }

  String _formatPlaybackError(String rawErr, String? playUrl) {
    final trimmed = rawErr.trim();
    final lower = trimmed.toLowerCase();
    final urlLower = (playUrl ?? '').toLowerCase();
    if (lower.contains('.html') || lower.contains('.htm') || lower.contains('qkwplay') ||
        urlLower.contains('.html') || urlLower.contains('.htm') || urlLower.contains('qkwplay')) {
      return '当前线路该集源站暂无直链数据，建议返回详情页切换至其他线路（推荐【全看秒播源】、【超清源】等）。';
    }
    if (lower.contains('source ip is forbidden') || lower.contains('ip is forbidden')) {
      return '播放源拒绝访问：当前网络出口 IP 受限或受节点风控，请尝试关闭代理/梯子后重试。';
    }
    if (lower.contains('403') || lower.contains('forbidden')) {
      return '播放源拒绝访问 (403)：鉴权已过期或受防盗链限制，请返回刷新详情页或切换其他片源。';
    }
    if (lower.contains('404') || lower.contains('not found')) {
      return '视频资源不存在 (404)，请尝试切换其他线路或片源。';
    }
    if (lower.startsWith('failed to open')) {
      return '源站视频文件不存在或临时直链已失效（加载受阻），建议重试加载或切换其他线路。';
    }
    if (lower.contains('timed out') || lower.contains('timeout') || lower.contains('connection')) {
      return '网络连接超时或被重置，请检查网络或切换其他片源。';
    }
    return trimmed.isNotEmpty ? trimmed : '媒体流加载失败';
  }

  void _retryCurrentEpisode() async {
    _hasRetriedLazyResolve = false;
    _currentBackupIndex = 0;
    _failedTrackUrls.clear();
    _mutateState(() {
      _playbackError = null;
      _isBuffering = true;
      _hasRenderedFirstFrame = false;
    });

    if (await _trySelfHealWithFreshLazyUrl()) return;

    final target = (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
        ? (widget.episodes![_currentEpIndex]['url'] ?? widget.videoUrl)
        : widget.videoUrl;
    final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
    _initPlayer(target, inheritPosition: currentPos);
  }
}
