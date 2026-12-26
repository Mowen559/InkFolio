import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/history/history_display_formatter.dart';
import '../../core/history/history_episode_snapshot.dart';
import '../../core/player/floating_overlay_focus_bridge.dart';
import '../../core/player/player_launch_guard.dart';
import '../../core/player/video_pip_manager.dart';
import '../pages/player/player_session_handoff.dart';
import 'video_pip_controls_overlay.dart';

/// 全局应用内悬浮视频小窗 (兼容手机 / 平板 / 桌面 / TV)
/// 支持任意页面顶部悬浮、手势拖拽定位与边缘磁吸、TV 遥控器四国角落切换、快捷进度/暂停/播放、无损形变还原全屏播放器与一键关闭。
class GlobalVideoPipOverlay extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;

  const GlobalVideoPipOverlay({
    super.key,
    required this.navigatorKey,
  });

  @override
  State<GlobalVideoPipOverlay> createState() => _GlobalVideoPipOverlayState();
}

class _GlobalVideoPipOverlayState extends State<GlobalVideoPipOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final GlobalKey _pipBoxKey = GlobalKey();
  late final AnimationController _morphCtrl;
  Rect? _morphStartRect;
  double? _left;
  double? _top;
  double? _snapStartLeft;
  double? _snapStartTop;
  bool _isDragging = false;
  int _cornerIndex = 0; // 0: 右下, 1: 左下, 2: 左上, 3: 右上
  bool _showControls = true;
  bool _isPlaying = true;
  bool _resumeOnForeground = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  VideoPipSession? _boundSession;
  Timer? _hideTimer;

  final FocusNode _cornerFocusNode = FocusNode(debugLabel: 'pip_corner');
  final FocusNode _restoreFocusNode = FocusNode(debugLabel: 'pip_restore');
  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'pip_close');
  final FocusNode _rewindFocusNode = FocusNode(debugLabel: 'pip_rewind');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'pip_play_pause');
  final FocusNode _forwardFocusNode = FocusNode(debugLabel: 'pip_forward');

  @override
  void initState() {
    super.initState();
    _morphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        if (mounted) setState(() {});
      })..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _morphStartRect = null;
          _snapStartLeft = null;
          _snapStartTop = null;
        }
      });
    FloatingOverlayFocusBridge.instance.registerPipEntryNode(_playPauseFocusNode);
    WidgetsBinding.instance.addObserver(this);
    FloatingOverlayFocusBridge.instance.addListener(_onPipChanged);
    VideoPipManager.instance.addListener(_onPipChanged);
    _syncSessionBindings();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final session = _boundSession;
    if (session == null) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _resumeOnForeground = _isPlaying || session.player.state.playing;
      unawaited(VideoPipManager.instance.updateKeepaliveMeta(title: session.title, isPlaying: _resumeOnForeground));
      unawaited(VideoPipManager.instance.setAutoPipOnLeave(_resumeOnForeground));
    } else if (state == AppLifecycleState.resumed && _resumeOnForeground) {
      _resumeOnForeground = false;
      if (!session.player.state.playing) unawaited(session.player.play());
      unawaited(VideoPipManager.instance.syncSystemPipState());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _morphCtrl.dispose();
    _hideTimer?.cancel();
    _playingSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    FloatingOverlayFocusBridge.instance.registerPipEntryNode(null);
    FloatingOverlayFocusBridge.instance.removeListener(_onPipChanged);
    VideoPipManager.instance.removeListener(_onPipChanged);
    _cornerFocusNode.dispose();
    _restoreFocusNode.dispose();
    _closeFocusNode.dispose();
    _rewindFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _forwardFocusNode.dispose();
    super.dispose();
  }

  void _onPipChanged() {
    _syncSessionBindings();
    if (mounted) {
      if (FloatingOverlayFocusBridge.instance.isPipFocused && !_showControls) {
        _showControls = true;
      }
      setState(() {});
    }
  }

  void _syncSessionBindings() {
    final session = VideoPipManager.instance.session;
    if (identical(_boundSession, session)) return;

    _playingSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _boundSession = session;
    if (session == null) {
      _resumeOnForeground = false;
      unawaited(VideoPipManager.instance.setAutoPipOnLeave(false));
    }

    if (session != null) {
      final morphFrom = VideoPipManager.instance.morphFromRect;
      if (morphFrom != null) {
        VideoPipManager.instance.clearMorphFromRect();
        _morphStartRect = morphFrom;
        _snapStartLeft = null;
        _snapStartTop = null;
        _morphCtrl.forward(from: 0.0);
      }
      _isPlaying = session.player.state.playing;
      _position = session.player.state.position;
      _duration = session.player.state.duration;
      _showControls = true;
      _restartHideTimer();

      _playingSub = session.player.stream.playing.listen((playing) {
        if (mounted) setState(() => _isPlaying = playing);
        unawaited(VideoPipManager.instance.updateKeepaliveMeta(title: session.title, isPlaying: playing));
        unawaited(VideoPipManager.instance.setAutoPipOnLeave(playing));
      });
      unawaited(VideoPipManager.instance.updateKeepaliveMeta(title: session.title, isPlaying: _isPlaying));
      unawaited(VideoPipManager.instance.setAutoPipOnLeave(_isPlaying));
      int lastSavedSec = session.player.state.position.inSeconds;
      _posSub = session.player.stream.position.listen((pos) {
        if (!mounted) return;
        setState(() => _position = pos);
        if ((pos.inSeconds - lastSavedSec).abs() >= 5 && _duration.inSeconds > 0 && session.detailUrl != null) {
          lastSavedSec = pos.inSeconds;
          _recordSnapshotHistory(session, pos);
        }
      });
      _durSub = session.player.stream.duration.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      });
    }
  }

  void _recordSnapshotHistory(VideoPipSession session, Duration pos) {
    final rawEp = session.episodes != null && session.currentEpIndex < session.episodes!.length
        ? session.episodes![session.currentEpIndex]['title']
        : null;
    final epSourceUrl = session.episodes != null && session.currentEpIndex < session.episodes!.length
        ? (session.episodes![session.currentEpIndex]['url'] ?? '')
        : '';
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: session.title,
      episodeTitle: rawEp,
      ruleTitle: session.ruleTitle,
      episodeIndex: session.currentEpIndex,
      episodeCount: session.episodes?.length ?? 0,
    );
    AppDatabase.instance.recordHistory(
      ruleTitle: session.ruleTitle ?? '未知规则',
      seriesTitle: parsed.seriesTitle,
      episodeTitle: parsed.episodeTitle,
      detailUrl: session.detailUrl!,
      videoUrl: session.currentTrack?.url ?? session.videoUrl,
      picUrl: HistoryEpisodeSnapshot.extractPersistedCoverUrl(session.detailExtra ?? const {}),
      mediaType: 'video',
      sourceUrl: epSourceUrl,
      extraJson: HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: session.episodes,
        episodeIndex: session.currentEpIndex,
        inlineRule: session.detailInlineRule,
        detailExtra: session.detailExtra,
      ),
      progress: pos.inSeconds,
      duration: _duration.inSeconds,
    );
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      if (FloatingOverlayFocusBridge.instance.isPipFocused ||
          FloatingOverlayFocusBridge.instance.pipScopeNode.hasFocus) {
        return;
      }
      if (_showControls && _isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _restoreToFullPlayer() {
    final navigator = widget.navigatorKey.currentState;
    if (navigator == null || !navigator.mounted || !PlayerLaunchGuard.canPushVideoPlayer()) {
      return;
    }
    Rect? pipRect;
    final box = _pipBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      pipRect = box.localToGlobal(Offset.zero) & box.size;
    }
    FloatingOverlayFocusBridge.instance.releaseToPageFocus();
    final rawSession = VideoPipManager.instance.takeSession();
    if (rawSession == null) return;
    final livePos = rawSession.player.state.position;
    final effectivePos = livePos.inSeconds > 0 ? livePos : _position;
    final effectiveBuf = rawSession.player.state.buffer > Duration.zero
        ? rawSession.player.state.buffer
        : rawSession.bufferPosition;
    final session = rawSession.copyWithSnapshot(
      lastPosition: effectivePos,
      bufferPosition: effectiveBuf,
      wasPlaying: rawSession.player.state.playing || _isPlaying,
    );
    unawaited(
      PlayerSessionHandoff.pushRestoredPlayerRoute(
        navigator,
        session,
        sourceRect: pipRect,
      ),
    );
  }

  String _resolvePipTitle(VideoPipSession session) {
    final eps = session.episodes;
    final curEp = (eps != null && session.currentEpIndex >= 0 && session.currentEpIndex < eps.length)
        ? eps[session.currentEpIndex]['title']
        : null;
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: session.title,
      explicitSeriesTitle: session.seriesTitle,
      episodeTitle: curEp,
      ruleTitle: session.ruleTitle,
      episodeIndex: session.currentEpIndex,
      episodeCount: eps?.length ?? 0,
    );
    return (parsed.episodeTitle.isNotEmpty && parsed.episodeTitle != parsed.seriesTitle)
        ? '${parsed.seriesTitle} - ${parsed.episodeTitle}'
        : parsed.seriesTitle;
  }

  void _cyclePipCorner(double minLeft, double maxLeft, double minTop, double maxTop) {
    _snapStartLeft = _left ?? maxLeft;
    _snapStartTop = _top ?? maxTop;
    _morphStartRect = null;
    setState(() {
      _cornerIndex = (_cornerIndex + 1) % 4;
      switch (_cornerIndex) {
        case 0:
          _left = maxLeft;
          _top = maxTop;
        case 1:
          _left = minLeft;
          _top = maxTop;
        case 2:
          _left = minLeft;
          _top = minTop;
        case 3:
          _left = maxLeft;
          _top = minTop;
      }
    });
    _morphCtrl.forward(from: 0.0);
  }

  KeyEventResult _handlePipButtonKey({
    required bool isTopRow,
    required int index,
    required KeyEvent event,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final topRow = [_cornerFocusNode, _restoreFocusNode, _closeFocusNode];
    final midRow = [_rewindFocusNode, _playPauseFocusNode, _forwardFocusNode];

    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      FloatingOverlayFocusBridge.instance.releaseToPageFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (isTopRow) midRow[index.clamp(0, midRow.length - 1)].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (!isTopRow) topRow[index.clamp(0, topRow.length - 1)].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      final row = isTopRow ? topRow : midRow;
      final step = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      row[(index + step + row.length) % row.length].requestFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final session = VideoPipManager.instance.session;
    if (session == null) return const SizedBox.shrink();

    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isCompact = DeviceProfile.isCompact(context);
    final isTv = DeviceProfile.isTv(context);

    final pipWidth = isCompact ? 196.0 : 288.0;
    final pipHeight = pipWidth * 9 / 16;

    final minLeft = 8.0 + media.padding.left;
    final maxLeft = (screenWidth - pipWidth - 8.0 - media.padding.right).clamp(minLeft, double.infinity);
    final minTop = 8.0 + media.padding.top;
    final maxTop = (screenHeight - pipHeight - (isCompact ? 84.0 : 20.0) - media.padding.bottom)
        .clamp(minTop, double.infinity);

    final targetLeft = (_left ?? maxLeft).clamp(minLeft, maxLeft);
    final targetTop = (_top ?? maxTop).clamp(minTop, maxTop);
    final targetRect = Rect.fromLTWH(targetLeft, targetTop, pipWidth, pipHeight);
    final morphT = Curves.easeOutCubic.transform(_morphCtrl.value);
    final activeRect = (_morphStartRect != null && _morphCtrl.isAnimating)
        ? (Rect.lerp(_morphStartRect, targetRect, morphT) ?? targetRect)
        : (_snapStartLeft != null && _snapStartTop != null && _morphCtrl.isAnimating)
            ? Rect.fromLTWH(
                _snapStartLeft! + (targetLeft - _snapStartLeft!) * morphT,
                _snapStartTop! + (targetTop - _snapStartTop!) * morphT,
                pipWidth,
                pipHeight,
              )
            : targetRect;
    final currentRadius = (_morphStartRect != null && _morphCtrl.isAnimating)
        ? (14.0 * morphT)
        : 14.0;
    final progress = (_duration.inMilliseconds > 0)
        ? (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    final bridge = FloatingOverlayFocusBridge.instance;
    final hasFocus = bridge.isPipFocused || bridge.pipScopeNode.hasFocus;
    final showOverlay = !_isDragging && (_showControls || hasFocus);

    return Positioned.fromRect(
      rect: activeRect,
      child: ExcludeFocus(
        excluding: bridge.isAudioFocused,
        child: FocusScope(
          node: bridge.pipScopeNode,
          onFocusChange: (_) {
            if (mounted) setState(() {});
          },
          child: Material(
            key: _pipBoxKey,
            color: Colors.transparent,
            elevation: 14,
            borderRadius: BorderRadius.circular(currentRadius),
            child: GestureDetector(
              onPanStart: (_) {
                _morphCtrl.stop();
                _morphStartRect = null;
                _snapStartLeft = null;
                _snapStartTop = null;
                setState(() => _isDragging = true);
              },
              onPanUpdate: (details) {
                setState(() {
                  _left = (targetLeft + details.delta.dx).clamp(minLeft, maxLeft);
                  _top = (targetTop + details.delta.dy).clamp(minTop, maxTop);
                });
              },
              onPanEnd: (_) {
                final curL = _left ?? targetLeft;
                final curT = _top ?? targetTop;
                final snapLeft = (curL + pipWidth / 2) < screenWidth / 2 ? minLeft : maxLeft;
                _snapStartLeft = curL;
                _snapStartTop = curT;
                setState(() {
                  _isDragging = false;
                  _left = snapLeft;
                  _cornerIndex = (snapLeft == maxLeft) ? (curT < screenHeight / 2 ? 3 : 0) : (curT < screenHeight / 2 ? 2 : 1);
                });
                _morphCtrl.forward(from: 0.0);
              },
              onTap: () {
                setState(() => _showControls = !_showControls);
                if (_showControls) _restartHideTimer();
              },
              onDoubleTap: _restoreToFullPlayer,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(currentRadius),
                child: Container(
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(currentRadius),
                    border: Border.all(
                      color: hasFocus ? Theme.of(context).colorScheme.primary : Colors.white24,
                      width: hasFocus ? 2.5 : 1.2,
                    ),
                  ),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Video(
                        controller: session.controller,
                        fit: BoxFit.contain,
                        controls: NoVideoControls,
                        pauseUponEnteringBackgroundMode: false,
                      ),
                      if (showOverlay)
                        VideoPipControlsOverlay(
                          title: _resolvePipTitle(session),
                          progress: progress,
                          isPlaying: _isPlaying,
                          isCompact: isCompact,
                          isTv: isTv,
                          cornerFocusNode: _cornerFocusNode,
                          restoreFocusNode: _restoreFocusNode,
                          closeFocusNode: _closeFocusNode,
                          rewindFocusNode: _rewindFocusNode,
                          playPauseFocusNode: _playPauseFocusNode,
                          forwardFocusNode: _forwardFocusNode,
                          onCycleCorner: () => _cyclePipCorner(minLeft, maxLeft, minTop, maxTop),
                          onRestoreFullPlayer: _restoreToFullPlayer,
                          onClosePip: () {
                            bridge.releaseToPageFocus();
                            VideoPipManager.instance.closePip();
                          },
                          onTogglePlayPause: () {
                            VideoPipManager.instance.togglePlayPause();
                            _restartHideTimer();
                          },
                          onSeekBack: () {
                            VideoPipManager.instance.seekRelative(const Duration(seconds: -10));
                            _restartHideTimer();
                          },
                          onSeekForward: () {
                            VideoPipManager.instance.seekRelative(const Duration(seconds: 10));
                            _restartHideTimer();
                          },
                          onButtonKey: _handlePipButtonKey,
                        ),
                      if (!showOverlay)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: progress,
                            minHeight: 2,
                            backgroundColor: Colors.transparent,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Theme.of(context).colorScheme.primary.withOpacity(0.85),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
