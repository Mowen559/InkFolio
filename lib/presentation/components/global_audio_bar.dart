import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/audio/audio_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/desktop_lyric_controller.dart';
import '../../core/player/floating_overlay_focus_bridge.dart';
import '../../core/player/models/audio_metadata_cleaner.dart';
import '../../core/player/player_launch_guard.dart';
import '../pages/audio_stage_page.dart';
import 'audio/desktop_lyric_settings_sheet.dart';
import 'tv_focusable_card.dart';

/// 全局常驻微型拟物化音频悬浮条 (GlobalAudioBar)
class GlobalAudioBar extends StatefulWidget {
  final GlobalKey<NavigatorState>? navigatorKey;

  const GlobalAudioBar({super.key, this.navigatorKey});

  @override
  State<GlobalAudioBar> createState() => _GlobalAudioBarState();
}

class _GlobalAudioBarState extends State<GlobalAudioBar>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _rotationController;
  final FocusNode _stageEntryFocusNode = FocusNode(debugLabel: 'mini_audio_stage');
  final FocusNode _playPauseFocusNode = FocusNode(debugLabel: 'mini_audio_play');
  final FocusNode _nextFocusNode = FocusNode(debugLabel: 'mini_audio_next');
  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'mini_audio_close');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    if (GlobalAudioService.instance.isPlaying) {
      _rotationController.repeat();
    }
    FloatingOverlayFocusBridge.instance.registerAudioEntryNode(_playPauseFocusNode);
    FloatingOverlayFocusBridge.instance.addListener(_onAudioChange);
    GlobalAudioService.instance.addListener(_onAudioChange);
  }

  @override
  void dispose() {
    FloatingOverlayFocusBridge.instance.registerAudioEntryNode(null);
    FloatingOverlayFocusBridge.instance.removeListener(_onAudioChange);
    WidgetsBinding.instance.removeObserver(this);
    GlobalAudioService.instance.removeListener(_onAudioChange);
    _stageEntryFocusNode.dispose();
    _playPauseFocusNode.dispose();
    _nextFocusNode.dispose();
    _closeFocusNode.dispose();
    _rotationController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      GlobalAudioService.instance.syncOnResume();
      _syncRotation();
    } else if (_rotationController.isAnimating) {
      _rotationController.stop();
    }
  }

  void _onAudioChange() {
    if (mounted) {
      _syncRotation();
      setState(() {});
    }
  }

  void _syncRotation() {
    if (GlobalAudioService.instance.isPlaying) {
      if (!_rotationController.isAnimating) _rotationController.repeat();
    } else {
      _rotationController.stop();
    }
  }

  void _openAudioStage() {
    FloatingOverlayFocusBridge.instance.releaseToPageFocus();
    final nav = widget.navigatorKey?.currentState ?? Navigator.of(context);
    PlayerLaunchGuard.pushAudioStageIfClosed(
      nav,
      () => MaterialPageRoute(
        builder: (_) => const AudioStagePage(),
        fullscreenDialog: true,
        settings: const RouteSettings(name: '/audio_stage'),
      ),
    );
  }

  KeyEventResult _handleSiblingArrows(int index, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final nodes = [_stageEntryFocusNode, _playPauseFocusNode, _nextFocusNode, _closeFocusNode];
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      nodes[(index - 1 + nodes.length) % nodes.length].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      nodes[(index + 1) % nodes.length].requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      FloatingOverlayFocusBridge.instance.releaseToPageFocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final audio = GlobalAudioService.instance;
    final track = audio.currentTrack;

    if (track == null || audio.isStageOpen) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final progress = audio.duration.inMilliseconds > 0
        ? audio.position.inMilliseconds / audio.duration.inMilliseconds
        : 0.0;

    final cleanTitle = AudioMetadataCleaner.cleanTitle(track.title, fallbackTitle: track.artist);
    final cleanArtist = AudioMetadataCleaner.cleanArtist(track.artist, fallbackArtist: track.ruleTitle);
    final playbackErr = audio.lastPlaybackError;
    final trackSourceSummary = '${track.pageParams?['sourceSummary'] ?? ''}'.trim();
    final subtext = (playbackErr != null && playbackErr.isNotEmpty)
        ? playbackErr
        : (audio.currentLyricLine.isNotEmpty
            ? AudioMetadataCleaner.cleanTitle(audio.currentLyricLine)
            : (trackSourceSummary.isNotEmpty
                ? '$cleanArtist · $trackSourceSummary'
                : cleanArtist));

    final bridge = FloatingOverlayFocusBridge.instance;
    final isOverlayFocused = bridge.isAudioFocused || bridge.audioScopeNode.hasFocus;
    final isTv = DeviceProfile.isTv(context);

    return ExcludeFocus(
      excluding: bridge.isPipFocused,
      child: FocusScope(
        node: bridge.audioScopeNode,
        onFocusChange: (focused) {
          if (mounted) setState(() {});
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          constraints: const BoxConstraints(maxHeight: 68.0),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.95),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: isOverlayFocused
                    ? theme.colorScheme.primary.withOpacity(0.45)
                    : Colors.black.withOpacity(0.12),
                blurRadius: isOverlayFocused ? 18 : 12,
                spreadRadius: isOverlayFocused ? 2 : 0,
                offset: const Offset(0, 4),
              ),
            ],
            border: Border.all(
              color: isOverlayFocused
                  ? theme.colorScheme.primary
                  : theme.colorScheme.primary.withOpacity(0.2),
              width: isOverlayFocused ? 2.2 : 1.0,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TvFocusable(
                      key: const Key('mini_audio_open_stage'),
                      focusNode: _stageEntryFocusNode,
                      onCustomKeyEvent: (_, e) => _handleSiblingArrows(0, e),
                      onTap: _openAudioStage,
                      borderRadius: BorderRadius.circular(14),
                      scaleMultiplier: isTv ? 1.02 : 1.0,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                        child: Row(
                          children: [
                            RotationTransition(
                              turns: _rotationController,
                              child: Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black87,
                                  border: Border.all(color: Colors.grey.shade800, width: 2),
                                ),
                                child: Center(
                                  child: Container(
                                    width: 13,
                                    height: 13,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    cleanTitle,
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 1),
                                  AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 200),
                                    child: Text(
                                      subtext,
                                      key: ValueKey(subtext),
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: (playbackErr != null && playbackErr.isNotEmpty)
                                            ? theme.colorScheme.error
                                            : (audio.currentLyricLine.isNotEmpty
                                                ? theme.colorScheme.primary
                                                : theme.textTheme.bodySmall?.color?.withOpacity(0.7)),
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TvFocusable(
                    key: const Key('mini_audio_play_pause'),
                    focusNode: _playPauseFocusNode,
                    onCustomKeyEvent: (_, e) => _handleSiblingArrows(1, e),
                    onTap: () => audio.togglePlay(),
                    borderRadius: BorderRadius.circular(16),
                    scaleMultiplier: 1.12,
                    child: Padding(
                      padding: const EdgeInsets.all(2),
                      child: Icon(
                        audio.isPlaying
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_filled_rounded,
                        size: 30,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  TvFocusable(
                    key: const Key('mini_audio_next'),
                    focusNode: _nextFocusNode,
                    onCustomKeyEvent: (_, e) => _handleSiblingArrows(2, e),
                    onTap: () => audio.next(),
                    borderRadius: BorderRadius.circular(16),
                    scaleMultiplier: 1.12,
                    child: const Padding(
                      padding: EdgeInsets.all(3),
                      child: Icon(Icons.skip_next_rounded, size: 23),
                    ),
                  ),
                  const SizedBox(width: 2),
                  if (DesktopLyricController.isDesktopSupported)
                    ListenableBuilder(
                      listenable: DesktopLyricController.instance,
                      builder: (ctx, _) {
                        final dlc = DesktopLyricController.instance;
                        final name = DesktopLyricController.isWindowsTaskbarMode ? '任务栏歌词' : '桌面歌词';
                        final lyricLabel = dlc.isLocked
                            ? '点击解锁$name'
                            : (dlc.isEnabled ? '关闭$name（长按设置）' : '开启$name（长按设置）');
                        return Semantics(
                          label: lyricLabel,
                          button: true,
                          child: InkWell(
                            key: const Key('mini_audio_desktop_lyric'),
                            borderRadius: BorderRadius.circular(14),
                            onTap: () => dlc.isLocked ? dlc.setLocked(false) : dlc.toggleEnabled(),
                            onLongPress: () => DesktopLyricSettingsSheet.show(widget.navigatorKey?.currentContext ?? ctx),
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(
                                dlc.isLocked ? Icons.lock_open_rounded : Icons.subtitles_rounded,
                                size: 17,
                                color: dlc.isEnabled ? theme.colorScheme.primary : theme.hintColor,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  Semantics(
                    label: '关闭音频',
                    button: true,
                    child: TvFocusable(
                      key: const Key('mini_audio_close'),
                      focusNode: _closeFocusNode,
                      onCustomKeyEvent: (_, e) => _handleSiblingArrows(3, e),
                      onTap: () {
                        bridge.releaseToPageFocus();
                        audio.stop();
                      },
                      borderRadius: BorderRadius.circular(14),
                      scaleMultiplier: 1.12,
                      child: const Padding(
                        padding: EdgeInsets.all(3),
                        child: Icon(Icons.close_rounded, size: 18),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress.clamp(0.0, 1.0),
                  minHeight: 2.5,
                  backgroundColor: theme.dividerColor.withOpacity(0.15),
                  valueColor: AlwaysStoppedAnimation<Color>(theme.colorScheme.primary),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 挂载在 MaterialApp 根顶层的全局浮动音频胶囊 (全页面悬浮常驻，支持手势拖拽与防遮挡自适应)
class GlobalFloatingAudioOverlay extends StatefulWidget {
  final GlobalKey<NavigatorState> navigatorKey;

  const GlobalFloatingAudioOverlay({super.key, required this.navigatorKey});

  @override
  State<GlobalFloatingAudioOverlay> createState() => _GlobalFloatingAudioOverlayState();
}

class _GlobalFloatingAudioOverlayState extends State<GlobalFloatingAudioOverlay> {
  double _userDragOffsetY = 0.0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        DeviceProfile.playerFullscreenNotifier,
        DeviceProfile.overrideModeNotifier,
        GlobalAudioService.instance.isStageOpenNotifier,
        GlobalAudioService.instance,
      ]),
      builder: (context, _) {
        final audio = GlobalAudioService.instance;
        if (DeviceProfile.playerFullscreenNotifier.value ||
            audio.isStageOpen ||
            audio.currentTrack == null) {
          return const SizedBox.shrink();
        }

        final media = MediaQuery.of(context);
        final isCompact = DeviceProfile.isCompact(context);
        final hasDebugPcBadge = kDebugMode &&
            DesktopLyricController.isDesktopSupported &&
            !DeviceProfile.isTv(context) &&
            DeviceProfile.overrideModeNotifier.value == FormFactorOverride.auto;
        final baseBottom = isCompact
            ? (media.padding.bottom + 88.0)
            : (media.padding.bottom + (hasDebugPcBadge ? 60.0 : 16.0));

        final maxDragUp = (media.size.height - baseBottom - 100.0).clamp(0.0, 500.0);
        final effectiveBottom = (baseBottom + _userDragOffsetY).clamp(
          media.padding.bottom + 12.0,
          baseBottom + maxDragUp,
        );

        return Positioned(
          left: isCompact ? 8.0 : null,
          right: isCompact ? 8.0 : 16.0,
          bottom: effectiveBottom,
          width: isCompact ? null : 380.0,
          child: GestureDetector(
            onVerticalDragUpdate: (details) {
              setState(() => _userDragOffsetY -= details.delta.dy);
            },
            child: Material(
              color: Colors.transparent,
              elevation: 10,
              borderRadius: BorderRadius.circular(20),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 84.0),
                child: GlobalAudioBar(navigatorKey: widget.navigatorKey),
              ),
            ),
          ),
        );
      },
    );
  }
}
