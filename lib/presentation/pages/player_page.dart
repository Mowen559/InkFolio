import 'dart:async'; import 'dart:io'; import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'player/hiker_compat_player_page.dart';
import 'player/player_orientation_helper.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/agent/agent_fuzzy_matcher.dart';
import '../../core/agent/agent_media_bridge.dart';
import '../../core/agent/native_agent_bridge.dart';
import '../../core/config/app_settings.dart';
import '../../core/config/player_kernel_preferences.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart'; import '../../core/device/tv_edition_profile.dart';
import '../components/desktop_window_controls.dart';
import '../../core/device/tv_remote_key_mapper.dart';
import '../../core/download/download_service.dart';
import '../../core/dsl/dsl_episode_play_resolver.dart';
import '../../core/history/history_display_formatter.dart';
import '../../core/history/history_episode_snapshot.dart';
import '../../core/player/active_media_coordinator.dart';
import '../../core/player/danmaku/danmaku_session_coordinator.dart';
import '../../core/player/danmaku_plugin_provider.dart';
import '../../core/player/danmaku_service.dart';
import '../../core/player/dlna_service.dart';
import '../../core/player/pipeline/builtin_media_interceptors.dart';
import '../../core/player/pipeline/media_source_pipeline.dart';
import '../../core/player/png_hls_unwrapper.dart';
import '../../core/player/disc/disc_playback_resolver.dart';
import '../../core/player/episode_preloader_service.dart';
import '../../core/player/hiker_media_action.dart';
import '../../core/player/m3u8_quality_service.dart';
import '../../core/player/magnet/magnet_manager.dart';
import '../../core/player/multi_line_racing_engine.dart';
import '../../core/player/pip_restore_guard.dart';
import '../../core/player/player_av_track_controller.dart';
import '../../core/player/player_config.dart';
import '../../core/player/player_download_url_resolver.dart';
import '../../core/player/player_launch_guard.dart';
import '../../core/player/player_lifecycle_guard.dart';
import '../../core/player/player_lock_and_switch_helper.dart';
import '../../core/player/player_eof_and_progress_guard.dart';
import '../../core/player/player_quality_switch_coordinator.dart';
import '../../core/player/player_recovery_coordinator.dart';
import '../../core/player/player_interaction_math.dart';
import '../../core/player/player_playback_clock.dart'; import '../../core/player/playback_memory_pressure_guard.dart';
import '../../core/player/player_skip_intro_outro.dart'; import '../../core/player/online_skip_countdown.dart'; import '../../core/player/player_external_media_controller.dart';
import '../../core/player/player_video_health_helper.dart';
import '../../core/player/sleep_timer_service.dart';
import '../../core/player/video_fast_loader_service.dart';
import '../../core/player/video_pip_manager.dart';
import '../../core/player/warm_player_slot.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/sync/cloud_handoff_service.dart';
import '../../core/sync/lan_sync_service.dart';
import '../components/audio/sleep_timer_dialog.dart';
import '../components/cast_control_sheet.dart';
import 'player/player_seek_progress_bar.dart'; import 'player/player_video_fit_helper.dart';
import '../components/danmaku_view.dart';
import '../components/hiker_rich_text.dart';
import '../components/magnet_episode_sheet.dart';
import '../components/player/immersive_back_button.dart';
import '../theme/system_ui_style_helper.dart';
import '../components/tv_focusable_card.dart';
import 'player/danmaku_match_sheet.dart';
import 'player/docked_cinema_poster_stage.dart';
import 'player/inline_player_bridge.dart';
import 'player/player_av_tracks_sheet.dart';
import 'player/player_bottom_controls_layout.dart';
import 'player/player_episode_drawer.dart';
import 'player/player_picture_sheet.dart';
import 'player/player_session_handoff.dart';
import 'player/player_settings_sheets.dart';
import 'player/tv_settings_models.dart';
import 'player/player_tv_settings.dart';
import '../components/tv_focus_reveal.dart';
import '../components/tv_focus_navigation.dart';
import 'player/player_skip_settings_section.dart'; import 'player/player_skip_countdown_banner.dart';
import 'player/player_state_views.dart';
import '../../core/together/together_playback_coordinator.dart';
import 'player/player_quality_badge_helper.dart';
import 'player/player_track_controller.dart';
import 'player/player_slacker_mini_overlay.dart';
import '../components/player/together_party_overlay.dart';
import '../components/player/player_seek_thumbnail_worker.dart';
import '../kernel/player_slot_hosts.dart';
part 'player/player_bottom_bar_part.dart';
part 'player/player_controls_part.dart';
part 'player/player_drawer_and_sheets_part.dart';
part 'player/player_gestures_part.dart';
part 'player/player_overlays_part.dart';
part 'player/player_pip_lifecycle_part.dart';
part 'player/player_seek_thumbnail_part.dart';
part 'player/player_playback_part.dart';
part 'player/player_source_heal_part.dart';
part 'player/player_quality_discovery_part.dart';
part 'player/player_stage_part.dart';
part 'player/player_together_bridge_part.dart';
part 'player/player_tv_overlay_part.dart'; part 'player/player_external_media_part.dart';

/// 移动端与电视端全功能流媒体大舞台 (遵循规范 6.3 码率置顶与弹幕双擎网关)
class PlayerPageLegacy extends StatefulWidget {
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
  final bool embeddedMode;
  final bool showEmbeddedBack;
  final bool initialFullscreen;
  final bool returnSessionOnPop;
  final InlinePlayerBridge? inlineBridge;
  final VoidCallback? onEmbeddedBack;
  final VoidCallback? onEmbeddedClose;
  final ValueChanged<int>? onEpisodeChanged;
  const PlayerPageLegacy({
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
    this.embeddedMode = false,
    this.showEmbeddedBack = true,
    this.initialFullscreen = false,
    this.returnSessionOnPop = false,
    this.inlineBridge,
    this.onEmbeddedBack,
    this.onEmbeddedClose,
    this.onEpisodeChanged,
  });
  @override
  State<PlayerPageLegacy> createState() => _PlayerPageState();
}

class _PlayerPageState extends State<PlayerPageLegacy> with WidgetsBindingObserver {
  late final Player _player;
  late final VideoController _controller;
  bool _isPageDisposed = false,
      _isInitialized = false,
      _hasRenderedFirstFrame = false;
  // 断点续播与进度同步守护锁 (规范 6.3)
  Duration? _pendingResumePosition, _initialResumeTarget;
  bool _isResumePending = false,
      _hasAppliedResume = false,
      _isSeekingResume = false,
      _isUserSeeking = false;
  DateTime? _firstShortDurationAt, _resumePendingStartedAt, _resumeSeekSentAt;
  int _resumeRetryCount = 0;
  final PipRestoreGuard _pipRestoreGuard = PipRestoreGuard();
  Timer? _pipRestoreVerifyTimer;
  final _tvSettingsMemory = TvSettingsMemory();
  int _settingsOverlayDepth = 0;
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
  final VideoThumbnailCatalog _seekThumbnailCatalog = VideoThumbnailCatalog();
  final PlayerSkipEpisodeController _skipController = PlayerSkipEpisodeController();
  final PlayerExternalMediaController _extMediaController = PlayerExternalMediaController();
  final PlayerAvTrackController _avTrackController = PlayerAvTrackController();
  List<HikerSubtitleItem> _pendingRuleSubtitles = const [];
  bool _isPlaying = true;
  double _playbackRate = 1.0;
  BoxFit _fitMode = BoxFit.contain; final _pinchZoom = PlayerPinchZoomController();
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
  final Set<String> _triedVideoTrackIds = {};
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _listenersAttached = false;
  bool _isBuffering = false;
  Duration _bufferPosition = Duration.zero;
  DateTime? _lastPositionAdvanceAt;
  String? _playbackError;
  String? _resolvedPlayUrl;
  Completer<void>? _episodeRequest;
  Completer<void>? _qualityPrepareRequest;
  final _nativeQualityUrls = <String>{}, _masterPlaylistUrls = <String>{};
  int _qualitySwitchEpoch = 0;
  bool _resolvingSource = false,
      _recoveringPlayback = false,
      _manualQualityLocked = false,
      _stallDowngradedThisEpisode = false,
      _preloadedNextForCurrent = false;
  final EpisodeRecoveryTracker _recoveryTracker = EpisodeRecoveryTracker();
  final PlayerEofAndProgressGuard _progressGuard = PlayerEofAndProgressGuard();
  final PlayerStallWatchdog _stallWatchdog = PlayerStallWatchdog(
    hardStallThreshold: const Duration(seconds: 12),
    thrashWindow: const Duration(seconds: 30),
    thrashCountThreshold: 5,
    switchCooldown: const Duration(seconds: 20),
  );
  Timer? _stallCheckTimer;
  List<DanmakuItem> _danmakuList = [];
  String? _danmakuSourceLabel;
  bool _danmakuEnabled = AppSettings.instance.danmakuEnabled;
  double _danmakuOpacity = 0.85,
      _danmakuFontSize = 15.0,
      _danmakuArea = AppSettings.instance.danmakuDisplayArea;
  final DanmakuSessionCoordinator _danmakuCoordinator =
      DanmakuSessionCoordinator();
  bool get _isDanmakuRenderReady =>
      DanmakuSessionCoordinator.isVideoReadyForDanmaku(
        danmakuEnabled: _danmakuEnabled,
        hasDanmakuItems: _danmakuList.isNotEmpty,
        isInitialized: _isInitialized,
        hasRenderedFirstFrame: _hasRenderedFirstFrame,
        isResolvingSource: _resolvingSource,
        isResumePending: _isResumePending,
        playbackError: _playbackError,
        duration: _duration,
      );

  void _syncClockForDanmaku() => _clock.updatePosition(
        _position,
        totalDuration: _duration,
        danmakuActive: _isDanmakuRenderReady,
        controlsVisible: _showControls,
        canAutoNext: false,
        force: true,
      );

  final FocusNode _keyboardFocusNode =
      FocusNode(skipTraversal: true, debugLabel: 'playerKeyboard');
  bool _focusOnControls = false;
  final FocusNode _progressBarFocusNode = FocusNode(),
      _playPauseFocusNode = FocusNode(),
      _episodesFocusNode = FocusNode(),
      _speedFocusNode = FocusNode(),
      _qualityFocusNode = FocusNode(),
      _fitFocusNode = FocusNode(),
      _danmakuFocusNode = FocusNode(),
      _moreSettingsFocusNode = FocusNode(),
      _prevEpFocusNode = FocusNode(),
      _nextEpFocusNode = FocusNode(),
      _rewindFocusNode = FocusNode(),
      _fastForwardFocusNode = FocusNode(),
      _topBackFocusNode = FocusNode(debugLabel: 'topBack'),
      _topPipFocusNode = FocusNode(debugLabel: 'topPip'),
      _topCastFocusNode = FocusNode(debugLabel: 'topCast'), _fullscreenFocusNode = FocusNode(debugLabel: 'fullscreen');
  final GlobalKey _qualityButtonKey = GlobalKey();

  static const MethodChannel _windowChannel = MethodChannel('deepcloud/window');
  bool _isFullscreen = false, _handedOffToPip = false, _inSystemPip = false, _systemPipSupported = false, _iosNativeRotationBlocked = false;
  Timer? _iosLandscapeFallbackTimer;
  final _slackerBinder = PlayerSlackerMiniBinder();
  bool _wasBackgroundedBeforeFirstFrame = false,
      _desiredPlayingBeforeBackground = false,
      _retriedAfterBackgroundStall = false;
  bool _lastMobileLandscapeImmersive = false;
  bool _isPhoneOnExit = true;
  int? _mediaSlotToken;
  int? _togetherSlotToken;
  List<Map<String, String>>? _episodesOverride;
  String? _titleOverride, _sourceUrlOverride, _videoUrlOverride;

  List<Map<String, String>>? get _episodes =>
      _episodesOverride ?? widget.episodes;
  String get _effectiveTitle => _titleOverride ?? widget.title;
  String? get _effectiveSourceUrl => _sourceUrlOverride ?? widget.sourceUrl;
  String get _effectiveVideoUrl => _videoUrlOverride ?? widget.videoUrl;

  void _mutateState(VoidCallback fn) {
    if (!mounted) return; final p = WidgetsBinding.instance.schedulerPhase;
    (p == SchedulerPhase.persistentCallbacks || p == SchedulerPhase.midFrameMicrotasks) ? WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(fn); }) : setState(fn);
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
    _syncClockForDanmaku();
  }

  void _userSeek(Duration target) {
    if (_blockIfTogetherMemberLocked()) return;
    _pipRestoreGuard.disarm();
    _clearResumeGuard(userInitiated: true);
    _isUserSeeking = true;
    _position = target;
    _progressGuard.recordManualSeek(target);
    _clock.updatePosition(target,
        totalDuration: _duration,
        danmakuActive: _isDanmakuRenderReady,
        controlsVisible: _showControls,
        canAutoNext: false,
        force: true);
    _player.seek(target);
    TogetherPlaybackCoordinator.instance.onHostLocalVideoEvent(
        action: 'SEEK', positionMs: target.inMilliseconds, playing: _isPlaying);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) _isUserSeeking = false;
    });
  }

  void _checkFirstFrameRendered([Duration? currentEnginePos]) {
    if (_hasRenderedFirstFrame || !mounted) return;
    final pos = currentEnginePos ?? _position;
    if (!PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
      isInitialized: _isInitialized,
      isResolvingSource: _resolvingSource,
      hasPlaybackError: _playbackError != null,
      isBuffering: _isBuffering,
      duration: _duration,
      width: _player.state.width,
      height: _player.state.height,
      position: pos,
      noVideoPlaybackElapsed: _recoveryTracker.swDecodeNoFrameElapsed(),
      hasTriedSwDecode: _recoveryTracker.hasTriedSwDecode,
      isLiveStream: _stallWatchdog.isLiveStream,
    )) return;
    setState(() => _hasRenderedFirstFrame = true);
    _publishActiveVideoToTogether(); unawaited(PlayerLiveChannelQueueHelper.recordSuccessfulStart(widget.detailExtra, _episodes, _currentEpIndex));
    if (_playbackError == null) {
      _syncClockForDanmaku(); _checkAndApplyResumeIfReady(pos);
    }
    _syncAutoPipPolicy();
  }

  @override
  void initState() {
    super.initState();
    _currentEpIndex = widget.initialEpisodeIndex;

    if (!widget.embeddedMode) {
      unawaited(PlayerOrientationHelper.applyMobileOrientations(
        PlayerOrientationHelper.initialOrientationsFor(initialFullscreen: widget.initialFullscreen),
        fullscreen: widget.initialFullscreen ? true : null,
      ));
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) SystemUiStyleHelper.applyEdgeToEdge(brightness: Brightness.dark);
      VideoPipManager.instance.ensureChannelInitialized();
      _inSystemPip = VideoPipManager.instance.isInSystemPip.value;
      VideoPipManager.instance.setAutoPipOnLeave(false, force: true);
    }

    final restored = widget.restoredSession;
    if (restored != null) {
      _player = restored.player;
      _controller = restored.controller;
    } else {
      unawaited(VideoPipManager.instance.closePip().catchError((_) {}));
      final warm =
          widget.embeddedMode ? null : WarmPlayerSlot.instance.takeWarm();
      _player = warm?.player ??
          Player(
              configuration: buildDeepCloudPlayerConfiguration(
                  title: _effectiveTitle.isNotEmpty
                      ? _effectiveTitle
                      : 'DeepCloud Player'));
      _controller = warm?.controller ?? VideoController(_player);
    }
    _mediaSlotToken = ActiveMediaCoordinator.instance.claimVideoSlot(
      player: _player, onPause: _handleCoordinatorVideoPause, isHandoff: restored != null,
    );
    _avTrackController.attach(_player, () => _mutateState(() {}));
    if (restored != null) {
      _applyRestoredSession(restored);
      _episodeRequest = Completer<void>();
      if (restored.isMediaOpened) {
        _pipRestoreGuard.arm(_position, wasPlaying: restored.wasPlaying);
        _attachPlayerListeners();
        _schedulePipContinuityCheck(wasPlaying: restored.wasPlaying);
      } else {
        _initPlayer(_effectiveVideoUrl,
            inheritPosition: restored.lastPosition > Duration.zero
                ? restored.lastPosition
                : null);
      }
      _syncAutoPipPolicy();
      _startHideTimer();
    } else {
      _initPlayer(_effectiveVideoUrl);
    }
    _attachNonEmbeddedObserversAndMini();
    _attachInlineBridge();
    _initTogetherBridge();
    _registerPlayerAgentHandle();
    SleepTimerService.instance
        .registerVideoPauseHandler(_handleSleepTimerExpired);
    unawaited(_loadSeriesSkipRule());
    if (widget.initialFullscreen && !widget.embeddedMode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_setFullscreen(true, showOsd: false));
      });
    }
  }

  @override
  void didUpdateWidget(covariant PlayerPageLegacy oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.episodes != null &&
        widget.episodes!.isNotEmpty &&
        !identical(widget.episodes, oldWidget.episodes)) {
      setState(() => _episodesOverride = widget.episodes);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _handleAppLifecycleStateChanged(state);
  @override
  void didHaveMemoryPressure() { super.didHaveMemoryPressure(); _handlePlayerMemoryPressure(); }

  void _handleSleepTimerExpired() {
    if (!mounted) return;
    if (_isPlaying) unawaited(_player.pause());
    _showOsd(text: '睡眠定时已到，已自动暂停播放', icon: Icons.bedtime_rounded);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _isPhoneOnExit = DeviceProfile.isPhone(context);
  }

  @override
  void dispose() {
    _isPageDisposed = true;
    _qualitySwitchEpoch++;
    if (!(_qualityPrepareRequest?.isCompleted ?? true))
      _qualityPrepareRequest?.complete();
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    widget.inlineBridge?.detach();
    SleepTimerService.instance.registerVideoPauseHandler(null);
    _unregisterPlayerAgentHandle();
    _disposeTogetherBridge();
    if (!widget.embeddedMode) {
      _slackerBinder.dispose();
      WidgetsBinding.instance.removeObserver(this);
      VideoPipManager.instance.isInSystemPip
          .removeListener(_onSystemPipChanged);
      VideoPipManager.instance.systemPipDismissedTick
          .removeListener(_onSystemPipDismissed);
      VideoPipManager.instance.setAutoPipOnLeave(false, force: true);
      DeviceProfile.playerFullscreenNotifier.value = false;
      if (_isFullscreen || _lastMobileLandscapeImmersive) {
        if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
          SystemUiStyleHelper.restoreFromPlatformBrightness();
        } else if (!kIsWeb && Platform.isWindows && _isFullscreen) {
          _windowChannel.invokeMethod(
              'setFullscreen', {'fullscreen': false}).catchError((_) {});
        }
      }
    }
    _hideControlsTimer?.cancel(); _iosLandscapeFallbackTimer?.cancel();
    _osdTimer?.cancel();
    _pipRestoreVerifyTimer?.cancel();
    _stallCheckTimer?.cancel(); PlayerAdaptiveDecodeGovernor.instance.detach(_player);
    _avTrackController.disposeSubscriptions();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    _clock.dispose(); _extMediaController.dispose();
    _seekThumbnailCatalog.dispose();
    for (final node in [
      _keyboardFocusNode,
      _progressBarFocusNode,
      _playPauseFocusNode,
      _episodesFocusNode,
      _speedFocusNode,
      _qualityFocusNode,
      _fitFocusNode,
      _danmakuFocusNode,
      _moreSettingsFocusNode,
      _prevEpFocusNode,
      _nextEpFocusNode,
      _rewindFocusNode,
      _fastForwardFocusNode,
      _topBackFocusNode,
      _topPipFocusNode,
      _topCastFocusNode, _fullscreenFocusNode,
    ]) {
      node.dispose();
    }
    if (!widget.embeddedMode && !kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod('resetBrightness').catchError((_) {});
    }
    _saveDisposeProgressAndHandoff();
    if (!widget.embeddedMode && !kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      unawaited(PlayerOrientationHelper.applyMobileOrientations(
        DeviceProfile.preferredOrientationsFor(_isPhoneOnExit ? DeviceFormFactor.phone : DeviceFormFactor.tablet),
        fullscreen: false,
      ));
    }
    if (!_handedOffToPip) {
      ActiveMediaCoordinator.instance.releaseVideoSlot(_mediaSlotToken);
      disposePlayerSafely(_player);
      PlaybackMemoryPressureGuard.trimAllPlaybackCaches(clearWarmPlayer: !widget.embeddedMode, clearImageCache: false);
      if (!widget.embeddedMode) WarmPlayerSlot.instance.scheduleWarmUp();
      unawaited(MagnetStreamingManager.instance
          .stopStreamForUrl(widget.videoUrl)
          .catchError((_) => false));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embeddedMode) return _buildEmbeddedStage(context);
    final media = MediaQuery.of(context);
    final isTv = DeviceProfile.isTv(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS) && !_inSystemPip) {
      final shouldImmerse = _isFullscreen || screenWidth > screenHeight;
      if (shouldImmerse != _lastMobileLandscapeImmersive) {
        _lastMobileLandscapeImmersive = shouldImmerse;
        shouldImmerse
            ? SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky)
            : SystemUiStyleHelper.applyEdgeToEdge(brightness: Brightness.dark);
      }
    }

    final canDirectExit = SystemPipReadiness.shouldAllowDirectExit(
      hasRenderedFirstFrame: _hasRenderedFirstFrame,
      hasPlaybackError: _playbackError != null,
      showEpisodeDrawer: _showEpisodeDrawer,
    );
    final useSoftwareLandscape = PlayerOrientationHelper.shouldUseSoftwareLandscapeFallback(
      isIos: !kIsWeb && Platform.isIOS, isFullscreen: _isFullscreen, embeddedMode: widget.embeddedMode,
      inSystemPip: _inSystemPip, nativeRotationBlocked: _iosNativeRotationBlocked,
      viewportWidth: screenWidth, viewportHeight: screenHeight,
    );
    return PlayerOrientationHelper.wrapSoftwareLandscapeIfNeeded(
      context: context, active: useSoftwareLandscape,
      child: PopScope(
      canPop: !widget.returnSessionOnPop &&
          !_showEpisodeDrawer &&
          (canDirectExit || (!_showControls && !_isFullscreen)),
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (widget.returnSessionOnPop) {
          if (_showEpisodeDrawer) {
            _mutateState(() {
              _showEpisodeDrawer = false;
              _isBatchDownloadMode = false;
            });
          } else {
            unawaited(_popReturningFullscreenSession());
          }
          return;
        }
        if (_handleBackAction() && mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBody: true,
        extendBodyBehindAppBar: true,
        resizeToAvoidBottomInset: false,
        body: PlayerSplitStageHost(stageBuilder: (w, h) => _buildVideoStage(w, h, w < 600, isTv)),
      ),
    ),
    );
  }
}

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
  final bool embeddedMode;
  final bool showEmbeddedBack;
  final bool initialFullscreen;
  final bool returnSessionOnPop;
  final InlinePlayerBridge? inlineBridge;
  final VoidCallback? onEmbeddedBack;
  final VoidCallback? onEmbeddedClose;
  final ValueChanged<int>? onEpisodeChanged;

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
    this.embeddedMode = false,
    this.showEmbeddedBack = true,
    this.initialFullscreen = false,
    this.returnSessionOnPop = false,
    this.inlineBridge,
    this.onEmbeddedBack,
    this.onEmbeddedClose,
    this.onEpisodeChanged,
  });

  @override
  State<PlayerPage> createState() => _PlayerPageGateState();
}

class _PlayerPageGateState extends State<PlayerPage> {
  @override
  void initState() {
    super.initState();
    unawaited(PlayerKernelPreferences.instance.ensureLoaded());
  }

  bool get _useHikerCompat {
    if (kIsWeb || !Platform.isAndroid) return false;
    if (!PlayerKernelPreferences.instance.hikerCompatEnabled) return false;
    if (widget.restoredSession != null || widget.returnSessionOnPop) {
      return false;
    }
    final raw = widget.videoUrl.trim().toLowerCase();
    if (raw.startsWith('magnet:') ||
        raw.startsWith('ed2k:') ||
        raw.startsWith('thunder:') ||
        raw.startsWith('content:')) {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: PlayerKernelPreferences.instance,
      builder: (context, _) {
        if (!PlayerKernelPreferences.instance.isLoaded) {
          return const Scaffold(
            backgroundColor: Colors.black,
            body: Center(child: CircularProgressIndicator()),
          );
        }
        if (_useHikerCompat) {
          return HikerCompatPlayerPage(
            videoUrl: widget.videoUrl,
            sourceUrl: widget.sourceUrl,
            title: widget.title,
            seriesTitle: widget.seriesTitle,
            ruleTitle: widget.ruleTitle,
            detailUrl: widget.detailUrl,
            detailInlineRule: widget.detailInlineRule,
            detailExtra: widget.detailExtra,
            episodes: widget.episodes,
            initialEpisodeIndex: widget.initialEpisodeIndex,
            initialPosition: widget.initialPosition,
            embeddedMode: widget.embeddedMode,
            showEmbeddedBack: widget.showEmbeddedBack,
            onEmbeddedBack: widget.onEmbeddedBack,
            onEmbeddedClose: widget.onEmbeddedClose,
            onEpisodeChanged: widget.onEpisodeChanged,
          );
        }
        return PlayerPageLegacy(
          videoUrl: widget.videoUrl,
          sourceUrl: widget.sourceUrl,
          title: widget.title,
          seriesTitle: widget.seriesTitle,
          ruleTitle: widget.ruleTitle,
          detailUrl: widget.detailUrl,
          detailInlineRule: widget.detailInlineRule,
          detailExtra: widget.detailExtra,
          episodes: widget.episodes,
          initialEpisodeIndex: widget.initialEpisodeIndex,
          initialPosition: widget.initialPosition,
          restoredSession: widget.restoredSession,
          embeddedMode: widget.embeddedMode,
          showEmbeddedBack: widget.showEmbeddedBack,
          initialFullscreen: widget.initialFullscreen,
          returnSessionOnPop: widget.returnSessionOnPop,
          inlineBridge: widget.inlineBridge,
          onEmbeddedBack: widget.onEmbeddedBack,
          onEmbeddedClose: widget.onEmbeddedClose,
          onEpisodeChanged: widget.onEpisodeChanged,
        );
      },
    );
  }
}
