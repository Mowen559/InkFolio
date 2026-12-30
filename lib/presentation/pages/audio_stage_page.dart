import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/audio/audio_service.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../core/device/device_profile.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/player/desktop_lyric_controller.dart';
import '../../core/player/models/audio_metadata_cleaner.dart';
import '../../core/together/together_playback_coordinator.dart';
import '../../core/kernel/contribution_registry.dart';
import '../components/audio/audio_background_skin_host.dart';
import '../components/audio/audio_stage_controls_panel.dart';
import '../components/audio/audio_stage_more_sheet.dart';
import '../components/audio/desktop_lyric_settings_sheet.dart';
import '../components/audio/lyric_match_sheet.dart';
import '../components/audio/lyric_stream_view.dart';
import '../components/audio/playlist_drawer.dart';
import '../components/audio/vinyl_turntable.dart';
import '../components/player/together_party_overlay.dart';
import '../components/tv_focusable_card.dart';
import '../kernel/player_slot_hosts.dart';
import 'audio/audio_slot_bridge_helper.dart';

enum AudioStageMode { record, lyric, split }

/// 沉浸式全屏黑胶唱机有声听书大舞台 (AudioStagePage)
class AudioStagePage extends StatefulWidget {
  const AudioStagePage({super.key});

  @override
  State<AudioStagePage> createState() => _AudioStagePageState();
}

class _AudioStagePageState extends State<AudioStagePage> {
  AudioStageMode _stageMode = AudioStageMode.record;

  final FocusNode _closeFocusNode = FocusNode(debugLabel: 'audio_close');
  final FocusNode _lyricToggleFocusNode = FocusNode(debugLabel: 'audio_lyric_toggle');
  final FocusNode _queueFocusNode = FocusNode(debugLabel: 'audio_queue');
  final FocusNode _sliderFocusNode = FocusNode(debugLabel: 'audio_slider');
  final List<FocusNode> _transportNodes = List.generate(
    7,
    (idx) => FocusNode(debugLabel: 'audio_transport_$idx'),
  );
  final FocusScopeNode _lyricScopeNode = FocusScopeNode(debugLabel: 'audio_lyric_scope');

  final AudioSlotBridgeHelper _slotBridgeHelper = AudioSlotBridgeHelper();
  final ValueNotifier<AudioBackgroundBannerState?> _bgBanner = ValueNotifier(null);
  int? _slotBridgeToken;
  bool _bgSkinVisualReady = false;

  void _onBgSkinVisualReady(bool ready) {
    if (!mounted || _bgSkinVisualReady == ready) return;
    setState(() => _bgSkinVisualReady = ready);
  }

  @override
  void initState() {
    super.initState();
    registerTogetherPlayerOverlayAdapter();
    _slotBridgeToken = PlayerSlotBridge.instance.attachHandler(
      (cmd, payload) => _slotBridgeHelper.handleCommand(
        cmd,
        payload,
        audio: GlobalAudioService.instance,
        onSendDanmaku: sendTogetherChatFromSlot,
      ),
      capabilitiesProvider: () =>
          _slotBridgeHelper.readCapabilities(audio: GlobalAudioService.instance),
      configApplier: (patch) =>
          _slotBridgeHelper.applyConfig(patch, audio: GlobalAudioService.instance),
    );
    TogetherPlaybackCoordinator.instance.syncAudioSnapshot(GlobalAudioService.instance);
    _publishAudioSnapshot(force: true);
    GlobalAudioService.instance.isStageOpen = true;
    GlobalAudioService.instance.addListener(_onAudioUpdate);
  }

  @override
  void dispose() {
    PlayerSlotBridge.instance.detachHandler(_slotBridgeToken);
    _slotBridgeToken = null;
    GlobalAudioService.instance.isStageOpen = false;
    GlobalAudioService.instance.removeListener(_onAudioUpdate);
    _closeFocusNode.dispose();
    _lyricToggleFocusNode.dispose();
    _queueFocusNode.dispose();
    _sliderFocusNode.dispose();
    for (final node in _transportNodes) {
      node.dispose();
    }
    _lyricScopeNode.dispose();
    _bgBanner.dispose();
    super.dispose();
  }

  void _onAudioUpdate() {
    _publishAudioSnapshot();
    if (mounted) setState(() {});
  }

  void _publishAudioSnapshot({bool force = false}) {
    final audio = GlobalAudioService.instance;
    final track = audio.currentTrack;
    if (track == null) return;
    final lyrics = audio.parsedLyrics;
    final idx = audio.currentLyricIndex;
    final curLyric = (idx >= 0 && idx < lyrics.length) ? lyrics[idx].text : '';
    final nextLyric = (idx >= 0 && idx + 1 < lyrics.length) ? lyrics[idx + 1].text : '';
    PlayerSlotBridge.instance.publishSnapshot(
      PlayerSlotContextSnapshot(
        mediaType: 'audio',
        title: track.title,
        artist: track.artist,
        album: track.album ?? '',
        coverUrl: track.coverUrl ?? '',
        positionMs: audio.position.inMilliseconds,
        durationMs: audio.duration.inMilliseconds,
        paused: !audio.isPlaying,
        playbackRate: audio.playbackRate,
        lyricText: curLyric,
        nextLyricText: nextLyric,
        lyricIndex: idx,
      ),
      force: force,
    );
  }

  void _openMoreSheet(BuildContext context, AudioService audio, AudioTrack track) {
    AudioStageMoreSheet.show(context, audio: audio, track: track);
  }

  void _focusLyricsPane() {
    if (_lyricScopeNode.canRequestFocus) {
      _lyricScopeNode.requestFocus();
    }
  }

  void _focusTopBarStart() {
    if (_closeFocusNode.canRequestFocus) _closeFocusNode.requestFocus();
  }

  KeyEventResult _handleTopBarKeyEvent(
    FocusNode node,
    KeyEvent event, {
    required bool isWide,
  }) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      if (_sliderFocusNode.canRequestFocus) {
        _sliderFocusNode.requestFocus();
      } else {
        _transportNodes[3].requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.arrowRight) {
      final nodes = <FocusNode>[
        _closeFocusNode,
        if (!isWide) _lyricToggleFocusNode,
        _queueFocusNode,
      ];
      final idx = nodes.indexOf(node);
      if (idx == -1) return KeyEventResult.ignored;
      if (key == LogicalKeyboardKey.arrowRight) {
        if (idx + 1 < nodes.length) {
          nodes[idx + 1].requestFocus();
        } else if (isWide) {
          _focusLyricsPane();
        }
      } else if (idx > 0) {
        nodes[idx - 1].requestFocus();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final audio = GlobalAudioService.instance;
    final track = audio.currentTrack;

    if (track == null) {
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) GlobalAudioService.instance.isStageOpen = false;
        },
        child: Scaffold(
          appBar: AppBar(
            leading: Padding(
              padding: const EdgeInsets.all(6),
              child: TvFocusable(
                autoFocus: DeviceProfile.isTv(context),
                borderRadius: BorderRadius.circular(20),
                onTap: () => SafeNavigator.safePop(context),
                child: const Icon(Icons.close_rounded),
              ),
            ),
          ),
          body: const Center(child: Text('当前暂无正在播放的音频')),
        ),
      );
    }

    final theme = Theme.of(context);
    final size = MediaQuery.of(context).size;
    final isWide = DeepBreakpoints.canSplitColumns(size.width);
    final activeMode = isWide ? AudioStageMode.split : _stageMode;
    final isTv = DeviceProfile.isTv(context);
    final isDark = theme.brightness == Brightness.dark;

    final cleanTrackTitle = AudioMetadataCleaner.cleanTitle(
      track.title,
      fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle,
    );

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) GlobalAudioService.instance.isStageOpen = false;
      },
      child: Focus(
        autofocus: false,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;

          if (key == LogicalKeyboardKey.mediaPlayPause || key == LogicalKeyboardKey.space) {
            audio.togglePlay(); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.mediaPlay) {
            if (!audio.isPlaying) audio.resume(); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.mediaPause) {
            if (audio.isPlaying) audio.pause(); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.mediaTrackNext) {
            audio.next(); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
            audio.previous(); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.mediaFastForward) {
            audio.seekStepSeconds(10); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.mediaRewind) {
            audio.seekStepSeconds(-10); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.contextMenu) {
            _openMoreSheet(context, audio, track); return KeyEventResult.handled;
          } else if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
            Navigator.of(context).maybePop(); return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: AnimatedBuilder(
          animation: ContributionRegistry.instance,
          builder: (context, _) {
            final hasBgSkin = ContributionRegistry.instance.extensions.resolveActiveAudioBackground() != null;
            final skinActive = hasBgSkin && _bgSkinVisualReady;
            final stageTheme = skinActive ? buildAudioSkinForegroundTheme(theme) : theme;
            return Theme(
              data: stageTheme,
              child: Scaffold(
              extendBodyBehindAppBar: hasBgSkin,
              backgroundColor: skinActive ? const Color(0xFF060914) : null,
              appBar: AppBar(
                backgroundColor: hasBgSkin ? Colors.transparent : null,
                foregroundColor: skinActive ? Colors.white : null,
                elevation: hasBgSkin ? 0 : null,
                scrolledUnderElevation: hasBgSkin ? 0 : null,
            leading: Padding(
              padding: const EdgeInsets.all(6),
              child: TvFocusable(
                focusNode: _closeFocusNode,
                borderRadius: BorderRadius.circular(20),
                scaleMultiplier: isTv ? 1.15 : 1.05,
                showFocusBorder: isTv,
                onCustomKeyEvent: (n, e) => _handleTopBarKeyEvent(n, e, isWide: isWide),
                onTap: () => SafeNavigator.safePop(context),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
                  ),
                  child: const Icon(Icons.close_rounded, size: 22),
                ),
              ),
            ),
            title: Text(cleanTrackTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              if (!isWide)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: TvFocusable(
                    focusNode: _lyricToggleFocusNode,
                    borderRadius: BorderRadius.circular(16),
                    scaleMultiplier: 1.15,
                    onCustomKeyEvent: (n, e) => _handleTopBarKeyEvent(n, e, isWide: isWide),
                    onTap: () => setState(() => _stageMode =
                        activeMode == AudioStageMode.record ? AudioStageMode.lyric : AudioStageMode.record),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(activeMode == AudioStageMode.record ? Icons.lyrics_rounded : Icons.album_rounded),
                    ),
                  ),
                ),
              if (DesktopLyricController.isDesktopSupported)
                ListenableBuilder(
                  listenable: DesktopLyricController.instance,
                  builder: (_, __) {
                    final lyricCtrl = DesktopLyricController.instance;
                    return InkWell(
                      key: const Key('audio_stage_desktop_lyric_btn'),
                      borderRadius: BorderRadius.circular(18),
                      onTap: lyricCtrl.toggleEnabled,
                      onLongPress: () => DesktopLyricSettingsSheet.show(context),
                      child: Tooltip(
                        message: DesktopLyricController.isWindowsTaskbarMode
                            ? (lyricCtrl.isEnabled ? '任务栏歌词已开启（点击切换 / 长按设置）' : '开启任务栏歌词')
                            : (lyricCtrl.isEnabled ? '桌面歌词已开启（点击切换 / 长按设置）' : '开启桌面悬浮歌词'),
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Icon(
                            Icons.subtitles_rounded,
                            color: lyricCtrl.isEnabled ? theme.colorScheme.primary : null,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              const AudioBackgroundSkinPickerButton(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: TvFocusable(
                  key: const Key('audio_stage_queue_button'),
                  focusNode: _queueFocusNode,
                  borderRadius: BorderRadius.circular(16),
                  scaleMultiplier: 1.15,
                  onCustomKeyEvent: (n, e) => _handleTopBarKeyEvent(n, e, isWide: isWide),
                  onTap: () => PlaylistDrawer.show(context, audio),
                  child: const Padding(
                    padding: EdgeInsets.all(6),
                    child: Icon(Icons.queue_music_rounded),
                  ),
                ),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Stack(
            children: [
              AudioBackgroundSkinHost(
                onVisualReadyChanged: _onBgSkinVisualReady,
                bannerNotifier: _bgBanner,
              ),
              SafeArea(
                child: Stack(
                  children: [
                    isWide ? _buildWideSplitLayout(audio, track, isTv) : _buildCompactLayout(activeMode, audio, track, isTv),
                    const Positioned.fill(
                      child: PlayerOverlaySlotHost(mediaType: 'audio', overDarkVideo: false, showTopStatusPill: false),
                    ),
                    const PlayerDanmakuFloatingLayer(),
                  ],
                ),
              ),
              AudioBackgroundSkinBannerLayer(bannerListenable: _bgBanner),
            ],
          ),
            ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildControlsColumn(
    AudioService audio,
    AudioTrack track,
    bool isTv, {
    required bool isWide,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AudioStageTrackHeader(track: track, audio: audio),
        const SizedBox(height: 8),
        AudioStageSeekBar(
          audio: audio,
          focusNode: _sliderFocusNode,
          onMoveUp: _focusTopBarStart,
          onMoveDown: () => _transportNodes[3].requestFocus(),
        ),
        const SizedBox(height: 4),
        AudioStageTransportBar(
          audio: audio,
          isTv: isTv,
          focusNodes: _transportNodes,
          onMoveUp: () => _sliderFocusNode.requestFocus(),
          onMoveRightToLyrics: isWide ? _focusLyricsPane : null,
          onOpenMore: () => _openMoreSheet(context, audio, track),
        ),
      ],
    );
  }

  Widget _buildWideSplitLayout(AudioService audio, AudioTrack track, bool isTv) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 5,
          child: ClipRect(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: VinylTurntable(
                        isPlaying: audio.isPlaying,
                        coverUrl: track.coverUrl,
                        size: 260,
                      ),
                    ),
                  ),
                  _buildControlsColumn(audio, track, isTv, isWide: true),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ),
        const VerticalDivider(width: 1, thickness: 1),
        Expanded(
          flex: 6,
          child: ClipRect(
            child: FocusScope(
              node: _lyricScopeNode,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                  _transportNodes[6].requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: LyricStreamView(
                lyrics: audio.parsedLyrics,
                currentIndex: audio.currentLyricIndex,
                offsetMs: audio.lyricOffsetMs,
                position: audio.position,
                lyricSource: track.lyricSource,
                onSeekToLyric: audio.seekToLyric,
                onOpenLyricMatcher: () => LyricMatchSheet.show(context, audio),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactLayout(
    AudioStageMode mode,
    AudioService audio,
    AudioTrack track,
    bool isTv,
  ) {
    return Column(
      children: [
        Expanded(
          child: mode == AudioStageMode.lyric
              ? LyricStreamView(
                  lyrics: audio.parsedLyrics,
                  currentIndex: audio.currentLyricIndex,
                  offsetMs: audio.lyricOffsetMs,
                  position: audio.position,
                  lyricSource: track.lyricSource,
                  onSeekToLyric: audio.seekToLyric,
                  onOpenLyricMatcher: () => LyricMatchSheet.show(context, audio),
                )
              : Center(child: VinylTurntable(isPlaying: audio.isPlaying, coverUrl: track.coverUrl, size: 250)),
        ),
        _buildControlsColumn(audio, track, isTv, isWide: false),
        const SizedBox(height: 16),
      ],
    );
  }
}
