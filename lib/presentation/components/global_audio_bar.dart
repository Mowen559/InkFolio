import 'package:flutter/material.dart';
import '../../core/audio/audio_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/models/audio_metadata_cleaner.dart';
import '../pages/audio_stage_page.dart';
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

    GlobalAudioService.instance.addListener(_onAudioChange);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    GlobalAudioService.instance.removeListener(_onAudioChange);
    _rotationController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      GlobalAudioService.instance.syncOnResume();
      _syncRotation();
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
    GlobalAudioService.instance.isStageOpen = true;
    final nav = widget.navigatorKey?.currentState ?? Navigator.of(context);
    nav.push(
      MaterialPageRoute(
        builder: (_) => const AudioStagePage(),
        fullscreenDialog: true,
        settings: const RouteSettings(name: '/audio_stage'),
      ),
    ).whenComplete(() {
      GlobalAudioService.instance.isStageOpen = false;
    });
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
    final subtext = audio.currentLyricLine.isNotEmpty
        ? AudioMetadataCleaner.cleanTitle(audio.currentLyricLine)
        : cleanArtist;

    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      onTap: _openAudioStage,
      borderRadius: BorderRadius.circular(20),
      scaleMultiplier: isTv ? 1.03 : 1.0,
      showFocusBorder: isTv,
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: const BoxConstraints(maxHeight: 68.0),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.92),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.12),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
          border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.2),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                // 1. 拟物化旋转黑胶唱片
                RotationTransition(
                  turns: _rotationController,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black87,
                      border: Border.all(color: Colors.grey.shade800, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.3),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // 2. 标题与单行实时歌词/歌手
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        cleanTitle,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Text(
                          subtext,
                          key: ValueKey(subtext),
                          style: TextStyle(
                            fontSize: 12,
                            color: audio.currentLyricLine.isNotEmpty
                                ? theme.colorScheme.primary
                                : theme.textTheme.bodySmall?.color?.withOpacity(0.7),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),

                // 3. 控制按钮组 (支持 TV 空间寻焦)
                TvFocusable(
                  onTap: () => audio.togglePlay(),
                  borderRadius: BorderRadius.circular(16),
                  scaleMultiplier: 1.15,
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
                const SizedBox(width: 6),
                TvFocusable(
                  onTap: () => audio.next(),
                  borderRadius: BorderRadius.circular(16),
                  scaleMultiplier: 1.15,
                  child: const Padding(
                    padding: EdgeInsets.all(2),
                    child: Icon(Icons.skip_next_rounded, size: 24),
                  ),
                ),
                const SizedBox(width: 4),
                Semantics(
                  label: '关闭音频',
                  button: true,
                  child: TvFocusable(
                    onTap: () => audio.stop(),
                    borderRadius: BorderRadius.circular(14),
                    scaleMultiplier: 1.15,
                    child: const Padding(
                      padding: EdgeInsets.all(3),
                      child: Icon(Icons.close_rounded, size: 18),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // 细线进度条
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 2.5,
                backgroundColor: theme.dividerColor.withOpacity(0.15),
                valueColor: AlwaysStoppedAnimation<Color>(
                  theme.colorScheme.primary,
                ),
              ),
            ),
          ],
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
        final baseBottom = isCompact
            ? (media.padding.bottom + 88.0)
            : (media.padding.bottom + 16.0);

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
              setState(() {
                _userDragOffsetY -= details.delta.dy;
              });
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
