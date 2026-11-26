import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/agent/agent_fuzzy_matcher.dart';
import '../../core/agent/agent_media_bridge.dart';
import '../../core/agent/native_agent_bridge.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/download/download_service.dart';
import '../../core/history/history_display_formatter.dart';
import '../../core/history/history_episode_snapshot.dart';
import '../../core/network/http_client.dart';
import '../../core/player/danmaku_plugin_provider.dart';
import '../../core/player/danmaku_service.dart';
import '../../core/player/dlna_service.dart';
import '../../core/player/episode_preloader_service.dart';
import '../../core/player/hiker_media_action.dart';
import '../../core/player/m3u8_quality_service.dart';
import '../../core/player/magnet/magnet_manager.dart';
import '../../core/player/multi_line_racing_engine.dart';
import '../../core/player/pip_restore_guard.dart';
import '../../core/player/player_av_track_controller.dart';
import '../../core/player/player_config.dart';
import '../../core/player/player_interaction_math.dart';
import '../../core/player/player_playback_clock.dart';
import '../../core/player/player_skip_intro_outro.dart';
import '../../core/player/sleep_timer_service.dart';
import '../../core/player/video_fast_loader_service.dart';
import '../../core/player/video_pip_manager.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/sync/lan_sync_service.dart';
import '../components/audio/sleep_timer_dialog.dart';
import '../components/cast_control_sheet.dart';
import '../components/danmaku_heatmap.dart';
import '../components/danmaku_view.dart';
import '../components/hiker_rich_text.dart';
import '../components/magnet_episode_sheet.dart';
import '../components/tv_focusable_card.dart';
import 'player/danmaku_match_sheet.dart';
import 'player/player_av_tracks_sheet.dart';
import 'player/player_episode_drawer.dart';
import 'player/player_settings_sheets.dart';
import 'player/player_skip_settings_section.dart';
import 'player/player_state_views.dart';
import 'player/player_track_controller.dart';
import 'player/player_track_picker_sheet.dart';

part 'player/player_bottom_bar_part.dart';
part 'player/player_controls_part.dart';
part 'player/player_drawer_and_sheets_part.dart';
part 'player/player_gestures_part.dart';
part 'player/player_overlays_part.dart';
part 'player/player_playback_part.dart';
part 'player/player_source_heal_part.dart';

/// 移动端与电视端全功能流媒体大舞台 (遵循规范 6.3 码率置顶与弹幕双擎网关)
class PlayerPage extends StatefulWidget {
  final String videoUrl;
  final String? sourceUrl;
  final String title;
  final String? seriesTitle;
  final String? ruleTitle;
  final String? detailUrl;
  final String? detailInlineRule;
  final Map<String, dynamic>? detailExtra;
  final List<Map<String, String>>? episodes;
  final int initialEpisodeIndex;
  final Duration? initialPosition;
  final VideoPipSession? restoredSession;

  const PlayerPage({
    super.key,
    required this.videoUrl,
    this.sourceUrl,
    required this.title,
    this.seriesTitle,
    this.ruleTitle,
    this.detailUrl,
    this.detailInlineRule,
    this.detailExtra,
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
  bool _isInitialized = false;
  bool _hasRenderedFirstFrame = false;

  // 断点续播与进度同步守护锁 (规范 6.3)
  Duration? _pendingResumePosition;
  Duration? _initialResumeTarget;
  bool _isResumePending = false;
  bool _hasAppliedResume = false;
  bool _isSeekingResume = false;
  bool _isUserSeeking = false;
  DateTime? _firstShortDurationAt;
  DateTime? _resumePendingStartedAt;
  DateTime? _resumeSeekSentAt;
  int _resumeRetryCount = 0;
  final PipRestoreGuard _pipRestoreGuard = PipRestoreGuard();
  Timer? _pipRestoreVerifyTimer;

  bool _showControls = true;
  bool _isLocked = false;
  Timer? _hideControlsTimer;
  DateTime _lastToggleTime = DateTime.fromMillisecondsSinceEpoch(0);

  String? _osdPrompt;
  IconData? _osdIcon;
  Timer? _osdTimer;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  final PlayerPlaybackClock _clock = PlayerPlaybackClock();
  final PlayerSkipEpisodeController _skipController = PlayerSkipEpisodeController();
  final PlayerAvTrackController _avTrackController = PlayerAvTrackController();
  List<HikerSubtitleItem> _pendingRuleSubtitles = const [];
  bool _isPlaying = true;
  double _playbackRate = 1.0;
  BoxFit _fitMode = BoxFit.contain;

  double _brightness = 0.5;
  double _volume = 80.0;
  double _volumeBeforeMute = 80.0;
  bool _isMuted = false;

  String _dragMode = 'none';
  double _dragStartY = 0;
  double _dragStartX = 0;
  double _verticalAccumulatedDelta = 0.0;
  double _horizontalAccumulatedDelta = 0.0;
  bool _isRealDragging = false;
  TapDownDetails? _doubleTapDetails;
  Duration _seekTarget = Duration.zero;
  bool _isLongPressing2x = false;
  bool _isScrubbingSlider = false;
  Duration? _scrubPreviewPosition;
  double? _hoverProgressFraction;
  Duration? _hoverProgressPosition;

  late int _currentEpIndex;
  int _currentBackupIndex = 0;
  bool _showEpisodeDrawer = false;
  bool _isEpisodesReversed = false;
  int _episodeRangeIndex = 0;
  static const int _episodePageSize = 50;
  bool _dismissAutoNext = false;

  bool _isBatchDownloadMode = false;
  final Set<int> _selectedDownloadIndices = {};
  Map<String, String> _downloadStatusMap = {};
  bool _isEnqueueingBatch = false;

  List<M3u8Track> _m3u8Tracks = [];
  M3u8Track? _currentTrack;
  Map<String, String> _currentHeaders = {};
  final Set<String> _failedTrackUrls = {};
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _listenersAttached = false;
  bool _isBuffering = false;
  Duration _bufferPosition = Duration.zero;
  String? _playbackError;
  String? _resolvedPlayUrl;
  Completer<void>? _episodeRequest;
  bool _resolvingSource = false;
  bool _recoveringPlayback = false;
  bool _hasRetriedLazyResolve = false;

  List<DanmakuItem> _danmakuList = [];
  String? _danmakuSourceLabel;
  bool _danmakuEnabled = true;
  double _danmakuOpacity = 0.85;
  double _danmakuFontSize = 15.0;

  final FocusNode _keyboardFocusNode = FocusNode();
  bool _focusOnControls = false;
  final FocusNode _progressBarFocusNode = FocusNode(), _playPauseFocusNode = FocusNode();
  final FocusNode _episodesFocusNode = FocusNode(), _speedFocusNode = FocusNode();
  final FocusNode _qualityFocusNode = FocusNode(), _fitFocusNode = FocusNode();
  final FocusNode _danmakuFocusNode = FocusNode(), _moreSettingsFocusNode = FocusNode();
  final FocusNode _prevEpFocusNode = FocusNode(), _nextEpFocusNode = FocusNode();
  final FocusNode _rewindFocusNode = FocusNode(), _fastForwardFocusNode = FocusNode();
  final FocusNode _topBackFocusNode = FocusNode(debugLabel: 'topBack');
  final FocusNode _topPipFocusNode = FocusNode(debugLabel: 'topPip');
  final FocusNode _topCastFocusNode = FocusNode(debugLabel: 'topCast');

  static const MethodChannel _windowChannel = MethodChannel('deepcloud/window');
  bool _isFullscreen = false, _handedOffToPip = false, _inSystemPip = false, _systemPipSupported = false;
  bool _lastMobileLandscapeImmersive = false;

  void _mutateState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  Future<void> _applyPlaybackRate([double? rate]) =>
      applyPlaybackRateWithAvSync(_player, rate ?? _playbackRate);

  void _clearResumeGuard({bool userInitiated = false}) {
    _isResumePending = false;
    _hasAppliedResume = true;
    _isSeekingResume = false;
    _pendingResumePosition = null;
    _resumeRetryCount = 0;
    _resumeSeekSentAt = null;
    if (userInitiated) _initialResumeTarget = null;
    _firstShortDurationAt = null;
    _resumePendingStartedAt = null;
    _checkFirstFrameRendered();
  }

  void _userSeek(Duration target) {
    _pipRestoreGuard.disarm();
    _clearResumeGuard(userInitiated: true);
    _isUserSeeking = true;
    _position = target;
    _clock.updatePosition(target, totalDuration: _duration, danmakuActive: _danmakuEnabled && _danmakuList.isNotEmpty, controlsVisible: _showControls, canAutoNext: false, force: true);
    _player.seek(target);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) _isUserSeeking = false;
    });
  }

  void _checkFirstFrameRendered([Duration? currentEnginePos]) {
    if (_hasRenderedFirstFrame || !mounted) return;
    if (_playbackError != null) { setState(() => _hasRenderedFirstFrame = true); return; }
    final pos = currentEnginePos ?? _position;
    final w = _player.state.width ?? 0;
    if ((w > 0 && !_isBuffering && _duration > Duration.zero) || pos.inSeconds > 0) {
      setState(() => _hasRenderedFirstFrame = true);
      _checkAndApplyResumeIfReady(pos);
    }
  }

  @override
  void initState() {
    super.initState();
    _currentEpIndex = widget.initialEpisodeIndex;

    SystemChrome.setPreferredOrientations(const [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight, DeviceOrientation.portraitUp]);
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent));
    }

    VideoPipManager.instance.ensureChannelInitialized();
    VideoPipManager.instance.isInSystemPip.addListener(_onSystemPipChanged);
    _inSystemPip = VideoPipManager.instance.isInSystemPip.value;
    VideoPipManager.instance.setAutoPipOnLeave(true);
    VideoPipManager.instance.isSystemPipSupported().then((supported) {
      if (mounted) setState(() => _systemPipSupported = supported);
    });

    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod<double>('getBrightness').then((val) {
        if (val != null && val >= 0.01 && mounted) {
          setState(() => _brightness = val.clamp(0.01, 1.0));
        }
      }).catchError((_) {});
    }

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
      _danmakuOpacity = restored.danmakuOpacity;
      _danmakuFontSize = restored.danmakuFontSize;
      _fitMode = restored.fitMode;
      _volume = restored.volume;
      _resolvedPlayUrl = restored.resolvedPlayUrl;
      final livePos = _player.state.position;
      final anchorPos = livePos.inSeconds > 0 ? livePos : restored.lastPosition;
      _position = anchorPos;
      _bufferPosition = _player.state.buffer > Duration.zero
          ? _player.state.buffer
          : restored.bufferPosition;
      _duration = _player.state.duration;
      _clock.syncVisibleControls(currentPosition: _position, currentDuration: _duration, currentBuffer: _bufferPosition);
      _isPlaying = restored.wasPlaying || _player.state.playing;
      _isInitialized = true;
      _hasRenderedFirstFrame = true;
      _episodeRequest = Completer<void>();
      _avTrackController.attach(_player, () => _mutateState(() {}));
      _pipRestoreGuard.arm(anchorPos, wasPlaying: restored.wasPlaying);
      _attachPlayerListeners();
      _schedulePipContinuityCheck(wasPlaying: restored.wasPlaying);
      _startHideTimer();
    } else {
      VideoPipManager.instance.closePip();
      _player = Player(configuration: buildDeepCloudPlayerConfiguration(title: widget.title.isNotEmpty ? widget.title : 'DeepCloud Player'));
      unawaited(configurePlayerDirectAndUa(_player));
      _controller = VideoController(_player);
      _avTrackController.attach(_player, () => _mutateState(() {}));
      _initPlayer(widget.videoUrl);
    }
    _registerPlayerAgentHandle();
    SleepTimerService.instance.registerVideoPauseHandler(_handleSleepTimerExpired);
    unawaited(_loadSeriesSkipRule());
  }

  void _handleSleepTimerExpired() {
    if (!mounted) return;
    if (_isPlaying) unawaited(_player.pause());
    _showOsd(text: '睡眠定时已到，已自动暂停播放', icon: Icons.bedtime_rounded);
  }

  void _onSystemPipChanged() {
    if (!mounted) return;
    final wasInPip = _inSystemPip;
    final nowInPip = VideoPipManager.instance.isInSystemPip.value;
    if (wasInPip && !nowInPip && _position.inSeconds >= 3) {
      _pipRestoreGuard.arm(_position, wasPlaying: _isPlaying);
      _schedulePipContinuityCheck(wasPlaying: _isPlaying);
    }
    setState(() => _inSystemPip = nowInPip);
  }

  void _schedulePipContinuityCheck({required bool wasPlaying}) {
    _pipRestoreVerifyTimer?.cancel();
    var attempts = 0;
    _pipRestoreVerifyTimer = Timer.periodic(const Duration(milliseconds: 350), (timer) {
      attempts++;
      if (!mounted || !_pipRestoreGuard.isArmed || attempts > 8) {
        timer.cancel();
        return;
      }
      final driftTarget = _pipRestoreGuard.checkPostRestoreDrift(_player.state.position, duration: _duration);
      if (driftTarget != null) unawaited(_player.seek(driftTarget));
      if (wasPlaying && !_player.state.playing) unawaited(_player.play());
    });
  }

  @override
  void dispose() {
    SleepTimerService.instance.registerVideoPauseHandler(null);
    _unregisterPlayerAgentHandle();
    _episodeRequest?.complete();
    VideoPipManager.instance.isInSystemPip.removeListener(_onSystemPipChanged);
    VideoPipManager.instance.setAutoPipOnLeave(false);
    DeviceProfile.playerFullscreenNotifier.value = false;
    if (_isFullscreen || _lastMobileLandscapeImmersive) {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      } else if (!kIsWeb && Platform.isWindows && _isFullscreen) {
        _windowChannel.invokeMethod('setFullscreen', {'fullscreen': false}).catchError((_) {});
      }
    }
    _hideControlsTimer?.cancel(); _osdTimer?.cancel(); _pipRestoreVerifyTimer?.cancel();
    _avTrackController.disposeSubscriptions();
    for (final sub in _subscriptions) { sub.cancel(); }
    _subscriptions.clear();
    _clock.dispose();
    for (final node in [
      _keyboardFocusNode, _progressBarFocusNode, _playPauseFocusNode, _episodesFocusNode,
      _speedFocusNode, _qualityFocusNode, _fitFocusNode, _danmakuFocusNode,
      _moreSettingsFocusNode, _prevEpFocusNode, _nextEpFocusNode, _rewindFocusNode,
      _fastForwardFocusNode, _topBackFocusNode, _topPipFocusNode, _topCastFocusNode,
    ]) { node.dispose(); }
    if (!kIsWeb && Platform.isAndroid) _windowChannel.invokeMethod('resetBrightness').catchError((_) {});
    _saveDisposeProgressAndHandoff();
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    if (!_handedOffToPip) { _player.dispose(); MagnetStreamingManager.instance.stopTask(); }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isTv = DeviceProfile.isTv(context);
    final isSmallScreen = screenWidth < 600;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS) && !_inSystemPip) {
      final shouldImmerse = _isFullscreen || screenWidth > screenHeight;
      if (shouldImmerse != _lastMobileLandscapeImmersive) {
        _lastMobileLandscapeImmersive = shouldImmerse;
        SystemChrome.setEnabledSystemUIMode(shouldImmerse ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
      }
    }

    return PopScope(
      canPop: !_showEpisodeDrawer && !_showControls && !_isFullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _handleBackAction() && mounted) Navigator.maybePop(context);
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBody: true,
        extendBodyBehindAppBar: true,
        resizeToAvoidBottomInset: false,
        body: KeyboardListener(
          focusNode: _keyboardFocusNode,
          autofocus: true,
          onKeyEvent: _handleRootKeyEvent,
          child: Listener(
            onPointerSignal: _handlePointerSignal,
            child: MouseRegion(
              cursor: (_isFullscreen && !_showControls && !_showEpisodeDrawer)
                  ? SystemMouseCursors.none
                  : SystemMouseCursors.basic,
              onHover: (event) {
                if (event.kind != PointerDeviceKind.mouse || _isLocked || _showEpisodeDrawer) return;
                if (!_showControls) {
                  _clock.syncVisibleControls(currentPosition: _position, currentDuration: _duration, currentBuffer: _bufferPosition);
                  setState(() => _showControls = true);
                }
                _startHideTimer();
              },
              child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              key: const ValueKey('hiker-video-surface'),
              onTap: _toggleControls,
              onDoubleTapDown: (d) => _doubleTapDetails = d,
              onDoubleTap: () => _handleDoubleTap(screenWidth),
              onLongPressStart: _handleLongPressStart,
              onLongPressEnd: _handleLongPressEnd,
              onLongPressCancel: _handleLongPressCancel,
              onVerticalDragStart: (d) => _handleVerticalDragStart(d, screenWidth),
              onVerticalDragUpdate: (d) => _handleVerticalDragUpdate(d, screenHeight),
              onVerticalDragEnd: _handleDragEnd,
              onHorizontalDragStart: _handleHorizontalDragStart,
              onHorizontalDragUpdate: (d) => _handleHorizontalDragUpdate(d, screenWidth),
              onHorizontalDragEnd: _handleDragEnd,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: RepaintBoundary(
                      child: Video(
                        controller: _controller, width: screenWidth, height: screenHeight,
                        fit: _fitMode, alignment: Alignment.center, fill: Colors.black,
                        controls: NoVideoControls, pauseUponEnteringBackgroundMode: false,
                        subtitleViewConfiguration: _avTrackController.buildSubtitleViewConfig(),
                      ),
                    ),
                  ),
                  IgnorePointer(
                    ignoring: _hasRenderedFirstFrame,
                    child: AnimatedOpacity(
                      opacity: _hasRenderedFirstFrame ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOut,
                      child: _buildLoadingStage(),
                    ),
                  ),
                  DanmakuView(
                    danmakuList: _danmakuList, positionListenable: _clock.position,
                    enabled: _danmakuEnabled, opacity: _danmakuOpacity, fontSize: _danmakuFontSize,
                  ),
                  IgnorePointer(
                    child: Container(
                      color: (!kIsWeb && Platform.isAndroid)
                          ? Colors.transparent
                          : Colors.black.withOpacity((1.0 - _brightness) * 0.75),
                    ),
                  ),
                  ..._buildPlayerOverlayWidgets(screenWidth, screenHeight, isSmallScreen, isTv),
                ],
              ),
            ),
          ),
          ),
        ),
      ),
    );
  }
}
