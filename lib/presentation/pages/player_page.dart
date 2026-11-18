import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/danmaku_service.dart';
import '../../core/player/m3u8_quality_service.dart';
import '../../core/player/player_config.dart';
import '../../core/player/video_pip_manager.dart';
import '../components/hiker_rich_text.dart';
import 'player/player_download_manager.dart';
import 'player/player_episode_drawer.dart';
import 'player/player_gesture_detector.dart';
import 'player/player_keyboard_controller.dart';
import 'player/player_resume_controller.dart';
import 'player/player_settings_sheets.dart';
import 'player/player_source_resolver.dart';
import 'player/player_state_views.dart';
import 'player/player_stream_coordinator.dart';
import 'player/player_track_controller.dart';
import 'player/player_viewport_overlay.dart';
import 'player/player_window_controller.dart';

/// 移动端与电视端全功能流媒体大舞台 (遵循规范 6.3 码率置顶与弹幕双擎网关)
///
/// 业务逻辑已解耦至 [PlayerSourceResolver]、[PlayerStreamCoordinator]、[PlayerWindowController]、
/// [PlayerTrackController]、[PlayerResumeController]、[PlayerDownloadManager] 与 [PlayerKeyboardController]。
class PlayerPage extends StatefulWidget {
  final String videoUrl;
  final String title;
  final String? ruleTitle;
  final String? detailUrl;
  final List<Map<String, String>>? episodes;
  final int initialEpisodeIndex;
  final Duration? initialPosition;
  final VideoPipSession? restoredSession;

  const PlayerPage({
    super.key,
    required this.videoUrl,
    required this.title,
    this.ruleTitle,
    this.detailUrl,
    this.episodes,
    this.initialEpisodeIndex = 0,
    this.initialPosition,
    this.restoredSession,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPage> {
  late final Player _player;
  late final VideoController _controller;
  late final PlayerSourceResolver _sourceResolver;
  late final PlayerStreamCoordinator _streamCoordinator;
  late final PlayerEpisodeStateController _episodeController;
  bool _isInitialized = false;
  bool _hasFirstFrame = false;

  // 断点续播与进度同步守护锁 (规范 6.3)
  Duration? _pendingResumePosition;
  bool _isResumePending = false;
  bool _hasAppliedResume = false;
  bool _isSeekingResume = false;

  // 控制栏、锁屏与 OSD 浮层状态
  bool _showControls = true;
  bool _isLocked = false;
  Timer? _hideControlsTimer;
  String? _osdPrompt;
  IconData? _osdIcon;
  Timer? _osdTimer;
  DateTime _lastToggleTime = DateTime.fromMillisecondsSinceEpoch(0);

  // 播放状态与音画参数
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = true;
  double _playbackRate = 1.0;
  BoxFit _fitMode = BoxFit.contain;
  double _brightness = 0.5;
  double _volume = 80.0;
  double _volumeBeforeMute = 80.0;
  bool _isMuted = false;

  // 剧集索引与自动连播开关
  late int _currentEpIndex;
  int _currentBackupIndex = 0;
  bool _dismissAutoNext = false;

  // M3U8 清晰度与源状态
  List<M3u8Track> _m3u8Tracks = [];
  M3u8Track? _currentTrack;
  Map<String, String> _currentHeaders = {};
  final Set<String> _failedTrackUrls = {};
  bool _isBuffering = false;
  Duration _bufferPosition = Duration.zero;
  String? _playbackError;
  String? _resolvedPlayUrl;
  Completer<void>? _episodeRequest;
  bool _resolvingSource = false;
  bool _recoveringPlayback = false;
  bool _hasRetriedLazyResolve = false;

  // 弹弹play 弹幕双擎 (规范 6.3)
  List<DanmakuItem> _danmakuList = [];
  bool _danmakuEnabled = true;
  double _danmakuOpacity = 0.85;
  double _danmakuFontSize = 15.0;

  // 窗口、键盘与画中画
  final FocusNode _keyboardFocusNode = FocusNode();
  bool _isFullscreen = false;
  bool _handedOffToPip = false;
  bool _inSystemPip = false;
  bool _systemPipSupported = false;

  @override
  void initState() {
    super.initState();
    _currentEpIndex = widget.initialEpisodeIndex;
    _inSystemPip = VideoPipManager.instance.isInSystemPip.value;

    PlayerWindowController.initWindowPreferences(
      onSystemPipChanged: _onSystemPipChanged,
      onPipSupportDetected: (supported) {
        if (mounted) setState(() => _systemPipSupported = supported);
      },
      onInitialBrightnessRead: (val) {
        if (mounted) setState(() => _brightness = val);
      },
    );

    final restored = widget.restoredSession;
    if (restored != null) {
      _player = restored.player;
      _controller = restored.controller;
      _currentEpIndex = restored.currentEpIndex;
      _m3u8Tracks = List<M3u8Track>.from(restored.m3u8Tracks);
      _currentTrack = restored.currentTrack;
      _currentHeaders = Map<String, String>.from(restored.currentHeaders);
      _playbackRate = restored.playbackRate;
      _danmakuList = List<DanmakuItem>.from(restored.danmakuList);
      _danmakuEnabled = restored.danmakuEnabled;
      _resolvedPlayUrl = restored.resolvedPlayUrl;
      _position = _player.state.position;
      _duration = _player.state.duration;
      _isPlaying = _player.state.playing;
      _isInitialized = true;
      _hasFirstFrame = true;
      _episodeRequest = Completer<void>();
    } else {
      VideoPipManager.instance.closePip();
      _player = Player(
        configuration: buildDeepCloudPlayerConfiguration(
          title: widget.title.isNotEmpty ? widget.title : 'DeepCloud Player',
        ),
      );
      unawaited(configurePlayerDirectAndUa(_player));
      _controller = VideoController(_player);
    }

    _initControllers();

    if (restored != null) {
      _streamCoordinator.attach();
      _startHideTimer();
    } else {
      _sourceResolver.initPlayer(widget.videoUrl);
      _loadDanmaku();
    }
  }

  void _initControllers() {
    _episodeController = PlayerEpisodeStateController(
      seriesTitle: widget.title,
      ruleTitle: widget.ruleTitle,
      episodes: widget.episodes,
      defaultVideoUrl: widget.videoUrl,
      currentEpIndexProvider: () => _currentEpIndex,
      resolvedPlayUrlProvider: () => _resolvedPlayUrl ?? _currentTrack?.url,
      setState: (fn) {
        if (mounted) setState(fn);
      },
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      cancelHideTimer: () => _hideControlsTimer?.cancel(),
    );

    _streamCoordinator = PlayerStreamCoordinator(
      player: _player,
      isMountedProvider: () => mounted,
      isResumePendingProvider: () => _isResumePending,
      pendingResumePositionProvider: () => _pendingResumePosition,
      positionProvider: () => _position,
      durationProvider: () => _duration,
      isPlayingProvider: () => _isPlaying,
      showControlsProvider: () => _showControls,
      resolvingSourceProvider: () => _resolvingSource,
      recoveringPlaybackProvider: () => _recoveringPlayback,
      setRecoveringPlayback: (v) => _recoveringPlayback = v,
      dismissAutoNextProvider: () => _dismissAutoNext,
      hasRetriedLazyResolveProvider: () => _hasRetriedLazyResolve,
      episodeRequestProvider: () => _episodeRequest,
      isCurrentEpisode: _isCurrentEpisode,
      resolvedPlayUrlProvider: () => _resolvedPlayUrl,
      onPositionUpdated: (pos) => setState(() {
        _position = pos;
        if (!_hasFirstFrame && pos > Duration.zero) _hasFirstFrame = true;
      }),
      onDurationUpdated: (dur) => setState(() => _duration = dur),
      onBufferUpdated: (buf) => setState(() => _bufferPosition = buf),
      onBufferingUpdated: (buf) => setState(() {
        _isBuffering = buf;
        if (!_hasFirstFrame && !buf && _isPlaying && _duration > Duration.zero) {
          _hasFirstFrame = true;
        }
      }),
      onPlayingUpdated: (playing) => setState(() {
        _isPlaying = playing;
        if (playing) {
          _playbackError = null;
          if (!_hasFirstFrame && !_isBuffering && _duration > Duration.zero) {
            _hasFirstFrame = true;
          }
        }
      }),
      onResumeCompleted: () {
        _isResumePending = false;
        _hasAppliedResume = true;
        _isSeekingResume = false;
      },
      onCheckAndApplyResume: _checkAndApplyResumeIfReady,
      onRecordHistoryQuietly: _recordHistoryQuietly,
      onHandleAutoPlayNext: _handleAutoPlayNext,
      onTrySelfHealLazyUrl: _trySelfHealWithFreshLazyUrl,
      onTryFailoverToBackup: _tryFailoverToBackup,
      onFatalPlaybackError: (err) => setState(() {
        _isBuffering = false;
        _isInitialized = true;
        _playbackError = err;
      }),
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      startHideTimer: _startHideTimer,
      cancelHideTimer: () => _hideControlsTimer?.cancel(),
    );

    _sourceResolver = PlayerSourceResolver(
      player: _player,
      ruleTitle: widget.ruleTitle,
      detailUrl: widget.detailUrl,
      episodes: widget.episodes,
      initialEpisodeIndex: widget.initialEpisodeIndex,
      initialPosition: widget.initialPosition,
      currentEpIndexProvider: () => _currentEpIndex,
      positionProvider: () => _position,
      durationProvider: () => _duration,
      playbackRateProvider: () => _playbackRate,
      isMountedProvider: () => mounted,
      isCurrentEpisode: _isCurrentEpisode,
      episodeRequestProvider: () => _episodeRequest,
      setEpisodeRequest: (req) => _episodeRequest = req,
      m3u8TracksProvider: () => _m3u8Tracks,
      setM3u8Tracks: (tracks) => _m3u8Tracks = tracks,
      setCurrentTrack: (track) => _currentTrack = track,
      currentHeadersProvider: () => _currentHeaders,
      setCurrentHeaders: (headers) => _currentHeaders = headers,
      failedTrackUrls: _failedTrackUrls,
      setResolvedPlayUrl: (url) => _resolvedPlayUrl = url,
      setResolvingSource: (v) => _resolvingSource = v,
      setRecoveringPlayback: (v) => _recoveringPlayback = v,
      updateResumeState: (pendingPos, isPending, hasApplied, isSeeking) {
        _pendingResumePosition = pendingPos;
        _isResumePending = isPending;
        _hasAppliedResume = hasApplied;
        _isSeekingResume = isSeeking;
      },
      setState: (fn) {
        if (mounted) setState(fn);
      },
      updatePlayerUiState: ({required isBuffering, isInitialized, playbackError, bufferPos}) {
        if (!mounted) return;
        final wasInitialized = _isInitialized;
        setState(() {
          _isBuffering = isBuffering;
          if (isInitialized != null) {
            _isInitialized = isInitialized;
            if (!isInitialized) _hasFirstFrame = false;
          }
          _playbackError = playbackError;
          if (bufferPos != null) _bufferPosition = bufferPos;
        });
        if (isInitialized == true && !wasInitialized) {
          _watchFirstFrameRendered();
        }
      },
      onAttachListeners: _streamCoordinator.attach,
      onCheckAndApplyResume: _checkAndApplyResumeIfReady,
      onStartHideTimer: _startHideTimer,
    );
  }

  void _watchFirstFrameRendered() {
    final activeReq = _episodeRequest;
    _controller.waitUntilFirstFrameRendered.then((_) {
      if (!mounted || _hasFirstFrame) return;
      if (activeReq != null && !identical(_episodeRequest, activeReq)) return;
      setState(() {
        _hasFirstFrame = true;
        _isBuffering = false;
      });
    }).catchError((_) {});
  }

  void _onSystemPipChanged() {
    if (mounted) setState(() => _inSystemPip = VideoPipManager.instance.isInSystemPip.value);
  }

  bool _isCurrentEpisode(Completer<void> request) =>
      mounted && identical(_episodeRequest, request) && !request.isCompleted;

  void _checkAndApplyResumeIfReady() {
    PlayerResumeController.checkAndApplyResumeIfReady(
      isResumePending: _isResumePending,
      hasAppliedResume: _hasAppliedResume,
      isSeekingResume: _isSeekingResume,
      pendingResumePosition: _pendingResumePosition,
      position: _position,
      duration: _duration,
      player: _player,
      isMounted: mounted,
      updateState: (pending, applied, seeking) {
        if (mounted) {
          setState(() {
            _isResumePending = pending;
            _hasAppliedResume = applied;
            _isSeekingResume = seeking;
          });
        }
      },
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
    );
  }

  Future<void> _loadDanmaku() async {
    final episodeIndex = _currentEpIndex;
    final epTitle = widget.episodes != null && _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;

    final danmakus = await DanmakuService.instance.fetchDanmaku(
      seriesTitle: widget.title,
      episodeTitle: epTitle,
    );

    if (mounted && episodeIndex == _currentEpIndex && danmakus.isNotEmpty) {
      setState(() => _danmakuList = danmakus);
      _showOsd(text: '已装载 ${danmakus.length} 条弹幕', icon: Icons.comment);
    }
  }

  void _switchTrack(M3u8Track track) async {
    final request = _episodeRequest;
    if (request == null || _currentTrack?.url == track.url) return;
    _showOsd(text: '切换至: ${track.label}', icon: Icons.high_quality);
    if (!await _sourceResolver.openAlternateTrack(track, request) && _isCurrentEpisode(request)) {
      _showOsd(text: '当前线路未能解析出播放地址', icon: Icons.warning_amber);
    }
  }

  void _startHideTimer([Duration duration = const Duration(seconds: 5)]) {
    _hideControlsTimer?.cancel();
    if (!_isPlaying || _episodeController.showEpisodeDrawer) return;
    _hideControlsTimer = Timer(duration, () {
      if (mounted && _isPlaying && !_episodeController.showEpisodeDrawer) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    final now = DateTime.now();
    if (now.difference(_lastToggleTime).inMilliseconds < 250) return;
    _lastToggleTime = now;

    if (_episodeController.showEpisodeDrawer) {
      _episodeController.closeDrawer();
      _startHideTimer();
      return;
    }
    setState(() => _showControls = !_showControls);
    if (!_isLocked) {
      if (_showControls) {
        _startHideTimer();
      } else {
        _hideControlsTimer?.cancel();
      }
    }
  }

  void _showOsd({required String text, IconData? icon}) {
    setState(() {
      _osdPrompt = text;
      _osdIcon = icon;
    });
    _osdTimer?.cancel();
    _osdTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        setState(() {
          _osdPrompt = null;
          _osdIcon = null;
        });
      }
    });
  }

  void _handleAutoPlayNext() => PlayerResumeController.handleAutoPlayNext(
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        onSwitchEpisode: _switchEpisode,
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      );

  void _recordHistoryQuietly() => PlayerResumeController.recordHistoryQuietly(
        isResumePending: _isResumePending,
        pendingResumePosition: _pendingResumePosition,
        position: _position,
        duration: _duration,
        detailUrl: widget.detailUrl,
        seriesTitle: widget.title,
        ruleTitle: widget.ruleTitle,
        currentVideoUrl: _currentTrack?.url ?? widget.videoUrl,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
      );

  void _showDanmakuSettingsSheet() => PlayerSettingsSheets.showDanmakuSettings(
        context: context,
        danmakuEnabled: _danmakuEnabled,
        fontSize: _danmakuFontSize,
        opacity: _danmakuOpacity,
        onEnabledChanged: (val) => setState(() => _danmakuEnabled = val),
        onFontSizeChanged: (val) => setState(() => _danmakuFontSize = val),
        onOpacityChanged: (val) => setState(() => _danmakuOpacity = val),
      );

  void _showPlayerMoreSettingsSheet(BuildContext context) => PlayerSettingsSheets.showPlayerMoreSettings(
        context: context,
        m3u8Tracks: _m3u8Tracks,
        currentTrack: _currentTrack,
        playbackRate: _playbackRate,
        fitMode: _fitMode,
        systemPipSupported: _systemPipSupported,
        onOpenDownload: _episodeController.handleDownloadAction,
        onSelectTrack: _switchTrack,
        onSelectPlaybackRate: (rate) {
          setState(() => _playbackRate = rate);
          _player.setRate(rate);
          _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
        },
        onSelectFitMode: (fit) => setState(() => _fitMode = fit),
        onOpenDanmakuSettings: _showDanmakuSettingsSheet,
        onEnterInAppPip: _enterInAppMiniWindow,
        onEnterSystemPip: () => VideoPipManager.instance.enterSystemPip(),
      );

  Future<bool> _trySelfHealWithFreshLazyUrl() => PlayerTrackController.trySelfHealWithFreshLazyUrl(
        hasRetriedLazyResolve: _hasRetriedLazyResolve,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        defaultVideoUrl: widget.videoUrl,
        currentTrack: _currentTrack,
        m3u8Tracks: _m3u8Tracks,
        episodeRequest: _episodeRequest,
        position: _position,
        pendingResumePosition: _pendingResumePosition,
        isMounted: mounted,
        initPlayer: (url, {inheritPosition}) => _sourceResolver.initPlayer(url, inheritPosition: inheritPosition),
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
        isCurrentEpisode: _isCurrentEpisode,
      );

  Future<bool> _tryFailoverToBackup() => PlayerTrackController.tryFailoverToBackup(
        episodeRequest: _episodeRequest,
        currentTrack: _currentTrack,
        m3u8Tracks: _m3u8Tracks,
        failedTrackUrls: _failedTrackUrls,
        episodes: widget.episodes,
        currentEpIndex: _currentEpIndex,
        currentBackupIndex: _currentBackupIndex,
        resolvedPlayUrl: _resolvedPlayUrl,
        position: _position,
        pendingResumePosition: _pendingResumePosition,
        isCurrentEpisode: _isCurrentEpisode,
        openAlternateTrack: _sourceResolver.openAlternateTrack,
        initPlayer: (url, {inheritPosition}) => _sourceResolver.initPlayer(url, inheritPosition: inheritPosition),
        onBackupIndexChanged: (idx) => _currentBackupIndex = idx,
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      );

  void _toggleMute() {
    if (_isMuted || _volume <= 0) {
      final restored = _volumeBeforeMute > 0 ? _volumeBeforeMute : 80.0;
      setState(() {
        _isMuted = false;
        _volume = restored;
      });
      _player.setVolume(restored);
      _showOsd(text: '取消静音 (${restored.toInt()}%)', icon: Icons.volume_up);
    } else {
      _volumeBeforeMute = _volume;
      setState(() {
        _isMuted = true;
        _volume = 0.0;
      });
      _player.setVolume(0.0);
      _showOsd(text: '已静音', icon: Icons.volume_off);
    }
    _startHideTimer();
  }

  void _retryCurrentEpisode() async {
    _hasRetriedLazyResolve = false;
    _currentBackupIndex = 0;
    _failedTrackUrls.clear();
    setState(() {
      _playbackError = null;
      _isBuffering = true;
    });

    if (await _trySelfHealWithFreshLazyUrl()) return;

    final target = (widget.episodes != null && _currentEpIndex < widget.episodes!.length)
        ? (widget.episodes![_currentEpIndex]['url'] ?? widget.videoUrl)
        : widget.videoUrl;
    final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
    _sourceResolver.initPlayer(target, inheritPosition: currentPos);
  }

  void _switchEpisode(int index) {
    _currentBackupIndex = 0;
    _hasRetriedLazyResolve = false;
    if (widget.episodes == null || index < 0 || index >= widget.episodes!.length) return;
    final ep = widget.episodes![index];
    final newUrl = ep['url'] ?? '';
    if (newUrl.isEmpty) return;

    setState(() {
      _currentEpIndex = index;
      _episodeController.showEpisodeDrawer = false;
      _dismissAutoNext = false;
      _playbackError = null;
      _hasFirstFrame = false;
      _position = Duration.zero;
      _duration = Duration.zero;
      _bufferPosition = Duration.zero;
      _danmakuList = [];
      _pendingResumePosition = null;
      _isResumePending = false;
      _hasAppliedResume = false;
    });

    _showOsd(text: '正在切换: ${ep['title'] ?? '第${index + 1}集'}');
    _sourceResolver.initPlayer(newUrl);
    _loadDanmaku();
  }

  String _cleanEpTitle(Map<String, String> ep, int index) {
    final raw = (ep['title'] ?? '').trim();
    final clean = raw.isNotEmpty ? HikerRichText.getPlainText(raw).trim() : '';
    return clean.isNotEmpty ? clean : '第${index + 1}集';
  }

  Future<void> _setFullscreen(bool fullscreen, {bool showOsd = true}) async {
    if (_isFullscreen == fullscreen) return;
    if (mounted) {
      setState(() => _isFullscreen = fullscreen);
    } else {
      _isFullscreen = fullscreen;
    }
    await PlayerWindowController.applyFullscreen(fullscreen);
    if (showOsd && mounted) {
      _showOsd(
        text: fullscreen ? '已进入全屏 (Esc/F 退出)' : '已退出全屏',
        icon: fullscreen ? Icons.fullscreen : Icons.fullscreen_exit,
      );
      _startHideTimer();
    }
  }

  Future<void> _enterInAppMiniWindow() => PlayerWindowController.enterInAppMiniWindow(
        context: context,
        isFullscreen: _isFullscreen,
        setFullscreen: _setFullscreen,
        markHandedOffToPip: () => _handedOffToPip = true,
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
      );

  @override
  void dispose() {
    _episodeRequest?.complete();
    _hideControlsTimer?.cancel();
    _osdTimer?.cancel();
    _streamCoordinator.dispose();
    _keyboardFocusNode.dispose();

    PlayerWindowController.saveFinalPlaybackState(
      isResumePending: _isResumePending,
      pendingResumePosition: _pendingResumePosition,
      position: _position,
      duration: _duration,
      detailUrl: widget.detailUrl,
      ruleTitle: widget.ruleTitle,
      seriesTitle: widget.title,
      currentVideoUrl: _currentTrack?.url ?? widget.videoUrl,
      episodes: widget.episodes,
      currentEpIndex: _currentEpIndex,
    );
    PlayerWindowController.restoreWindowOnDispose(
      onSystemPipChanged: _onSystemPipChanged,
      isFullscreen: _isFullscreen,
    );

    if (!_handedOffToPip) _player.dispose();
    super.dispose();
  }

  /// 加载阶段视口（禁用默认红条控件，完全由自定义控栏接管: controls: NoVideoControls）
  Widget _buildLoadingStage() {
    final epTitle = widget.episodes != null &&
            _currentEpIndex >= 0 &&
            _currentEpIndex < widget.episodes!.length
        ? widget.episodes![_currentEpIndex]['title'] ?? widget.title
        : widget.title;
    return PlayerStateViews.buildLoadingStage(
      context: context,
      title: epTitle,
      isResolvingSource: _resolvingSource,
      isBufferingFirstFrame: _isInitialized && !_hasFirstFrame,
    );
  }

  bool _handleBackAction() {
    if (_episodeController.showEpisodeDrawer) {
      _episodeController.closeDrawer();
      _startHideTimer();
      return false;
    }
    if (_showControls) {
      setState(() => _showControls = false);
      _hideControlsTimer?.cancel();
      return false;
    }
    if (_isFullscreen) {
      _setFullscreen(false);
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isTv = DeviceProfile.isTv(context);

    return PopScope(
      canPop: !_episodeController.showEpisodeDrawer && !_showControls && !_isFullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_handleBackAction() && mounted) Navigator.maybePop(context);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: KeyboardListener(
          focusNode: _keyboardFocusNode,
          autofocus: true,
          onKeyEvent: _onKeyEvent,
          child: PlayerGestureDetector(
            isLocked: _isLocked,
            screenWidth: screenWidth,
            screenHeight: screenHeight,
            position: _position,
            duration: _duration,
            currentBrightness: _brightness,
            currentVolume: _volume,
            currentPlaybackRate: _playbackRate,
            onTap: _toggleControls,
            onHoverWake: () {
              if (_episodeController.showEpisodeDrawer) return;
              if (!_showControls) setState(() => _showControls = true);
              _startHideTimer();
            },
            onBrightnessChanged: (newBrightness) {
              setState(() => _brightness = newBrightness);
              PlayerWindowController.applyBrightness(newBrightness);
              _showOsd(text: '亮度 ${(newBrightness * 100).toInt()}%', icon: Icons.brightness_6);
            },
            onVolumeChanged: (newVol) {
              _volume = newVol;
              _player.setVolume(newVol);
              _showOsd(
                text: '音量 ${newVol.toInt()}%',
                icon: newVol == 0 ? Icons.volume_off : Icons.volume_up,
              );
            },
            onSeekTargetChanged: (target) {
              final secondsDelta = (target - _position).inSeconds;
              final sign = secondsDelta >= 0 ? '+' : '';
              _showOsd(
                text: '[$sign$secondsDelta秒] ${PlayerDownloadManager.formatDuration(target)} / ${PlayerDownloadManager.formatDuration(_duration)}',
                icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
              );
            },
            onSeekCommitted: (target) => _seekAndUnlockResume(target),
            onSeekBackward10s: () {
              final target = _position - const Duration(seconds: 10);
              _seekAndUnlockResume(target < Duration.zero ? Duration.zero : target);
              _showOsd(text: '快退 10 秒', icon: Icons.replay_10);
            },
            onSeekForward10s: () {
              final target = _position + const Duration(seconds: 10);
              _seekAndUnlockResume(target > _duration ? _duration : target);
              _showOsd(text: '快进 10 秒', icon: Icons.forward_10);
            },
            onTogglePlayPause: () {
              _player.playOrPause();
              _showOsd(text: _isPlaying ? '暂停' : '播放', icon: _isPlaying ? Icons.pause : Icons.play_arrow);
              _startHideTimer();
            },
            onLongPressFastForward: (active) {
              if (active) {
                _player.setRate(2.0);
                _showOsd(text: '2.0X 倍速播放中', icon: Icons.speed);
              } else {
                _player.setRate(_playbackRate);
                _showOsd(text: '恢复播放 (${_playbackRate}X)', icon: Icons.play_arrow);
                _startHideTimer();
              }
            },
            child: _buildViewportOverlay(screenWidth, screenHeight, isTv),
          ),
        ),
      ),
    );
  }

  void _seekAndUnlockResume(Duration target) {
    _isResumePending = false;
    _hasAppliedResume = true;
    _player.seek(target);
    _startHideTimer();
  }

  void _onKeyEvent(KeyEvent event) => PlayerKeyboardController.handleKeyEvent(
        event: event,
        showControls: _showControls,
        isPlaying: _isPlaying,
        position: _position,
        duration: _duration,
        currentVolume: _volume,
        danmakuEnabled: _danmakuEnabled,
        isFullscreen: _isFullscreen,
        currentEpIndex: _currentEpIndex,
        totalEpisodes: widget.episodes?.length ?? 0,
        onWakeControls: () => setState(() => _showControls = true),
        onPlayOrPause: _player.playOrPause,
        onPlay: _player.play,
        onPause: _player.pause,
        onOpenEpisodeDrawer: _episodeController.openDrawer,
        onSeek: _seekAndUnlockResume,
        onSwitchEpisode: _switchEpisode,
        onVolumeChanged: (newVol) {
          setState(() => _volume = newVol);
          _player.setVolume(newVol);
        },
        onToggleMute: _toggleMute,
        onToggleDanmaku: () {
          setState(() => _danmakuEnabled = !_danmakuEnabled);
          _showOsd(
            text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
            icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
          );
        },
        onToggleFullscreen: _setFullscreen,
        onBackAction: _handleBackAction,
        onTriggerBack: () => Navigator.maybePop(context),
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
        startHideTimer: _startHideTimer,
        cancelHideTimer: () => _hideControlsTimer?.cancel(),
      );

  Widget _buildViewportOverlay(double screenWidth, double screenHeight, bool isTv) {
    return PlayerViewportOverlay(
      isInitialized: _isInitialized,
      hasFirstFrame: _hasFirstFrame,
      controller: _controller,
      fitMode: _fitMode,
      loadingStage: _buildLoadingStage(),
      danmakuList: _danmakuList,
      position: _position,
      danmakuEnabled: _danmakuEnabled,
      danmakuOpacity: _danmakuOpacity,
      danmakuFontSize: _danmakuFontSize,
      brightness: _brightness,
      isBuffering: _isBuffering,
      playbackError: _playbackError,
      onRetryPlayback: _retryCurrentEpisode,
      hasAlternativeTracks: _m3u8Tracks.length > 1,
      onSwitchAlternativeTrack: () {
        final currentIdx = _currentTrack != null ? _m3u8Tracks.indexOf(_currentTrack!) : -1;
        final nextIdx = (currentIdx + 1) % _m3u8Tracks.length;
        if (_episodeRequest != null) {
          _sourceResolver.openAlternateTrack(_m3u8Tracks[nextIdx], _episodeRequest!);
        }
      },
      hasEpisodes: widget.episodes != null && widget.episodes!.length > 1,
      onOpenEpisodeDrawer: _episodeController.openDrawer,
      hasNextEpisode: widget.episodes != null && _currentEpIndex + 1 < widget.episodes!.length,
      onNextEpisode: () => _switchEpisode(_currentEpIndex + 1),
      onBack: () => Navigator.maybePop(context),
      osdPrompt: _osdPrompt,
      osdIcon: _osdIcon,
      isTv: isTv,
      showControls: _showControls,
      inSystemPip: _inSystemPip,
      isLocked: _isLocked,
      screenHeight: screenHeight,
      onToggleLock: () {
        setState(() => _isLocked = !_isLocked);
        _showOsd(text: _isLocked ? '屏幕已锁定' : '屏幕已解锁', icon: _isLocked ? Icons.lock : Icons.lock_open);
        _startHideTimer();
      },
      title: widget.title,
      subtitle: widget.episodes != null && _currentEpIndex < widget.episodes!.length
          ? _cleanEpTitle(widget.episodes![_currentEpIndex], _currentEpIndex)
          : null,
      resolvedPlayUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl,
      isSmallScreen: screenWidth < 600,
      systemPipSupported: _systemPipSupported,
      m3u8Tracks: _m3u8Tracks,
      currentTrack: _currentTrack,
      playbackRate: _playbackRate,
      onToggleDanmaku: () {
        setState(() => _danmakuEnabled = !_danmakuEnabled);
        _showOsd(
          text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
          icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
        );
      },
      onOpenDanmakuSettings: _showDanmakuSettingsSheet,
      onOpenMoreSettings: () => _showPlayerMoreSettingsSheet(context),
      onSelectTrack: _switchTrack,
      onSelectFitMode: (fit) => setState(() => _fitMode = fit),
      onSelectPlaybackRate: (rate) {
        setState(() => _playbackRate = rate);
        _player.setRate(rate);
        _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
      },
      onEnterInAppPip: _enterInAppMiniWindow,
      onEnterSystemPip: () => VideoPipManager.instance.enterSystemPip(),
      onPausePlayer: () => _player.pause(),
      duration: _duration,
      bufferPosition: _bufferPosition,
      isPlaying: _isPlaying,
      isFullscreen: _isFullscreen,
      screenWidth: screenWidth,
      episodes: widget.episodes,
      currentEpIndex: _currentEpIndex,
      onTogglePlayPause: () {
        _player.playOrPause();
        _startHideTimer();
      },
      onSeek: _seekAndUnlockResume,
      onSeekForward: () => _seekAndUnlockResume(_position + const Duration(seconds: 10)),
      onSeekBackward: () => _seekAndUnlockResume(_position - const Duration(seconds: 10)),
      onPreviousEpisode: _currentEpIndex > 0 ? () => _switchEpisode(_currentEpIndex - 1) : null,
      onToggleFullscreen: () => _setFullscreen(!_isFullscreen),
      onInteractionStart: () => _hideControlsTimer?.cancel(),
      onInteractionEnd: _startHideTimer,
      episodeDrawer: (_episodeController.showEpisodeDrawer && widget.episodes != null)
          ? _buildEpisodeDrawer(screenWidth)
          : null,
      autoNextOverlay: (_isInitialized &&
              !_isLocked &&
              !_dismissAutoNext &&
              _duration.inSeconds > 30 &&
              (_duration - _position).inSeconds <= 15 &&
              (_duration - _position).inSeconds > 0 &&
              widget.episodes != null &&
              _currentEpIndex < widget.episodes!.length - 1)
          ? _buildAutoNextEpisodeOverlay()
          : null,
    );
  }

  Widget _buildEpisodeDrawer(double screenWidth) => PlayerEpisodeDrawer(
        screenWidth: screenWidth,
        episodes: widget.episodes!,
        currentEpIndex: _currentEpIndex,
        episodePageSize: PlayerEpisodeStateController.episodePageSize,
        episodeRangeIndex: _episodeController.episodeRangeIndex,
        isEpisodesReversed: _episodeController.isEpisodesReversed,
        isBatchDownloadMode: _episodeController.isBatchDownloadMode,
        selectedDownloadIndices: _episodeController.selectedDownloadIndices,
        downloadStatusMap: _episodeController.downloadStatusMap,
        isEnqueueingBatch: _episodeController.isEnqueueingBatch,
        onSelectEpisode: _switchEpisode,
        onRangeIndexChanged: (idx) => setState(() => _episodeController.episodeRangeIndex = idx),
        onToggleReversed: _episodeController.toggleReversed,
        onEnterBatchDownloadMode: _episodeController.enterBatchDownloadMode,
        onExitBatchDownloadMode: () => setState(() => _episodeController.isBatchDownloadMode = false),
        onToggleSelectAll: _episodeController.toggleSelectAll,
        onToggleDownloadItem: _episodeController.toggleItem,
        onStartBatchDownload: _episodeController.startBatchDownload,
        onClose: _episodeController.closeDrawer,
      );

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
      onDismiss: () => setState(() => _dismissAutoNext = true),
    );
  }
}
