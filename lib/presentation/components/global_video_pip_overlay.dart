import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../core/database/app_database.dart';
import '../../core/history/history_display_formatter.dart';
import '../../core/history/history_episode_snapshot.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/video_pip_manager.dart';

/// 全局应用内悬浮视频小窗 (兼容手机 / 平板 / 桌面 / TV)
/// 支持任意页面顶部悬浮、手势拖拽定位、快捷暂停/播放、无损还原全屏播放器与一键关闭。
class GlobalVideoPipOverlay extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;

  const GlobalVideoPipOverlay({
    super.key,
    required this.navigatorKey,
  });

  @override
  State<GlobalVideoPipOverlay> createState() => _GlobalVideoPipOverlayState();
}

class _GlobalVideoPipOverlayState extends State<GlobalVideoPipOverlay> {
  double? _left;
  double? _top;
  bool _showControls = true;
  bool _isPlaying = true;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration>? _durSub;
  VideoPipSession? _boundSession;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    VideoPipManager.instance.addListener(_onPipChanged);
    _syncSessionBindings();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _playingSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    VideoPipManager.instance.removeListener(_onPipChanged);
    super.dispose();
  }

  void _onPipChanged() {
    _syncSessionBindings();
    if (mounted) setState(() {});
  }

  void _syncSessionBindings() {
    final session = VideoPipManager.instance.session;
    if (identical(_boundSession, session)) return;

    _playingSub?.cancel();
    _posSub?.cancel();
    _durSub?.cancel();
    _boundSession = session;

    if (session != null) {
      _isPlaying = session.player.state.playing;
      _position = session.player.state.position;
      _duration = session.player.state.duration;
      _showControls = true;
      _restartHideTimer();

      _playingSub = session.player.stream.playing.listen((playing) {
        if (mounted) setState(() => _isPlaying = playing);
      });
      int lastSavedSec = session.player.state.position.inSeconds;
      _posSub = session.player.stream.position.listen((pos) {
        if (mounted) {
          setState(() => _position = pos);
          if ((pos.inSeconds - lastSavedSec).abs() >= 5 && _duration.inSeconds > 0 && session.detailUrl != null) {
            lastSavedSec = pos.inSeconds;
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
        }
      });
      _durSub = session.player.stream.duration.listen((dur) {
        if (mounted) setState(() => _duration = dur);
      });
    }
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && _showControls && _isPlaying) {
        setState(() => _showControls = false);
      }
    });
  }

  void _restoreToFullPlayer() {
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
    widget.navigatorKey.currentState?.pushNamed(
      '/player',
      arguments: {
        'videoUrl': session.videoUrl,
        'sourceUrl': session.sourceUrl,
        'title': session.title,
        'seriesTitle': session.seriesTitle,
        'ruleTitle': session.ruleTitle,
        'detailUrl': session.detailUrl,
        if (session.detailInlineRule != null) 'detailInlineRule': session.detailInlineRule,
        if (session.detailExtra != null) 'detailExtra': session.detailExtra,
        'episodes': session.episodes,
        'initialEpisodeIndex': session.currentEpIndex,
        'restoredSession': session,
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final session = VideoPipManager.instance.session;
    if (session == null) return const SizedBox.shrink();

    final media = MediaQuery.of(context);
    final screenWidth = media.size.width;
    final screenHeight = media.size.height;
    final isCompact = DeviceProfile.isCompact(context);

    final pipWidth = isCompact ? 196.0 : 288.0;
    final pipHeight = pipWidth * 9 / 16;

    final minLeft = 8.0 + media.padding.left;
    final maxLeft = (screenWidth - pipWidth - 8.0 - media.padding.right).clamp(minLeft, double.infinity);
    final minTop = 8.0 + media.padding.top;
    final maxTop = (screenHeight - pipHeight - (isCompact ? 84.0 : 20.0) - media.padding.bottom)
        .clamp(minTop, double.infinity);

    final currentLeft = (_left ?? maxLeft).clamp(minLeft, maxLeft);
    final currentTop = (_top ?? maxTop).clamp(minTop, maxTop);
    final progress = (_duration.inMilliseconds > 0)
        ? (_position.inMilliseconds / _duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return Positioned(
      left: currentLeft,
      top: currentTop,
      width: pipWidth,
      height: pipHeight,
      child: Material(
        color: Colors.transparent,
        elevation: 14,
        borderRadius: BorderRadius.circular(14),
        child: GestureDetector(
          onPanUpdate: (details) {
            setState(() {
              _left = (currentLeft + details.delta.dx).clamp(minLeft, maxLeft);
              _top = (currentTop + details.delta.dy).clamp(minTop, maxTop);
            });
          },
          onTap: () {
            setState(() => _showControls = !_showControls);
            if (_showControls) _restartHideTimer();
          },
          onDoubleTap: _restoreToFullPlayer,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white24, width: 1.2),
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
                  if (_showControls)
                    Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.black.withOpacity(0.62),
                            Colors.transparent,
                            Colors.black.withOpacity(0.68),
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Builder(
                                    builder: (_) {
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
                                      final pipTitle = (parsed.episodeTitle.isNotEmpty && parsed.episodeTitle != parsed.seriesTitle)
                                          ? '${parsed.seriesTitle} - ${parsed.episodeTitle}'
                                          : parsed.seriesTitle;
                                      return Text(
                                        pipTitle,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      );
                                    },
                                  ),
                                ),
                                InkWell(
                                  onTap: _restoreToFullPlayer,
                                  borderRadius: BorderRadius.circular(12),
                                  child: const Padding(
                                    padding: EdgeInsets.all(4),
                                    child: Icon(Icons.open_in_full_rounded, color: Colors.white, size: 16),
                                  ),
                                ),
                                InkWell(
                                  onTap: () => VideoPipManager.instance.closePip(),
                                  borderRadius: BorderRadius.circular(12),
                                  child: const Padding(
                                    padding: EdgeInsets.all(4),
                                    child: Icon(Icons.close_rounded, color: Colors.white, size: 17),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          InkWell(
                            onTap: () {
                              VideoPipManager.instance.togglePlayPause();
                              _restartHideTimer();
                            },
                            borderRadius: BorderRadius.circular(24),
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: const BoxDecoration(
                                color: Colors.black54,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                color: Colors.white,
                                size: 24,
                              ),
                            ),
                          ),
                          LinearProgressIndicator(
                            value: progress,
                            minHeight: 2.5,
                            backgroundColor: Colors.white24,
                            valueColor: AlwaysStoppedAnimation<Color>(
                              Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (!_showControls)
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
    );
  }
}
