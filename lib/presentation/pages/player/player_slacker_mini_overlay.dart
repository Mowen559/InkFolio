import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../../core/window/compact_window_controller.dart';
import '../../../core/window/window_service.dart';
export '../../../core/window/compact_window_controller.dart';
export '../../../core/window/window_service.dart';

/// 独立播放器与桌面摸鱼小窗/老板键生命周期绑定器
class PlayerSlackerMiniBinder {
  final CompactWindowController controller;

  bool _attached = false;
  bool _wasMutedBeforeBoss = false;
  double _volumeBeforeBoss = 80.0;
  VoidCallback? _listener;

  PlayerSlackerMiniBinder({CompactWindowController? controller})
      : controller = controller ?? CompactWindowController.instance;

  bool get isActive => controller.isSlackerMini;

  void attach({
    required Player player,
    required double Function() getVolume,
    required bool Function() getIsMuted,
    required void Function(double vol, bool muted) syncVolumeState,
    required Future<bool> Function() onToggleSlacker,
    required VoidCallback onChanged,
  }) {
    if (_attached) return;
    _attached = true;
    controller.setActivePlayerSlackerToggle(onToggleSlacker);
    _listener = onChanged;
    controller.addListener(onChanged);
    unawaited(
      controller.registerBossHotKey(
        onBossHidePlayback: () async {
          _wasMutedBeforeBoss = getIsMuted();
          _volumeBeforeBoss = getVolume();
          await player.pause();
          await player.setVolume(0.0);
          syncVolumeState(0.0, true);
        },
        onBossRestorePlayback: () async {
          final restoreVol = _wasMutedBeforeBoss
              ? 0.0
              : (_volumeBeforeBoss > 0 ? _volumeBeforeBoss : 80.0);
          await player.setVolume(restoreVol);
          syncVolumeState(restoreVol, _wasMutedBeforeBoss);
        },
      ),
    );
  }

  void dispose() {
    if (!_attached) return;
    _attached = false;
    controller.setActivePlayerSlackerToggle(null);
    if (_listener != null) {
      controller.removeListener(_listener!);
      _listener = null;
    }
    unawaited(controller.unregisterBossHotKey());
    if (controller.isSlackerMini || controller.isBossHidden) {
      unawaited(controller.exitSlackerMini());
    }
  }
}

/// 16:9 摸鱼小窗极简悬停浮层（全区域拖拽、双击还原、透明度滑条、老板键）
class PlayerSlackerMiniOverlay extends StatefulWidget {
  final String title;
  final bool isPlaying;
  final bool isMuted;
  final bool isLiveStream;
  final ValueListenable<Duration> positionListenable;
  final Duration duration;
  final double opacity;
  final String bossHotKeyLabel;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onToggleMute;
  final ValueChanged<double> onOpacityChanged;
  final VoidCallback onBossKey;
  final VoidCallback onExitSlackerMini;
  final VoidCallback? onCloseWindow;
  final VoidCallback? onStartDragging;

  const PlayerSlackerMiniOverlay({
    super.key,
    required this.title,
    required this.isPlaying,
    required this.isMuted,
    required this.isLiveStream,
    required this.positionListenable,
    required this.duration,
    required this.opacity,
    required this.bossHotKeyLabel,
    required this.onTogglePlayPause,
    required this.onToggleMute,
    required this.onOpacityChanged,
    required this.onBossKey,
    required this.onExitSlackerMini,
    this.onCloseWindow,
    this.onStartDragging,
  });

  @override
  State<PlayerSlackerMiniOverlay> createState() =>
      _PlayerSlackerMiniOverlayState();
}

class _PlayerSlackerMiniOverlayState extends State<PlayerSlackerMiniOverlay> {
  bool _hovered = false;
  bool _draggingOpacity = false;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    if (widget.isPlaying) {
      _hovered = true;
      _scheduleHide();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    super.dispose();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!widget.isPlaying || _draggingOpacity) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && !_draggingOpacity) {
        setState(() => _hovered = false);
      }
    });
  }

  void _revealHud({bool autoHide = true}) {
    if (!_hovered) {
      setState(() => _hovered = true);
    }
    if (autoHide) {
      _scheduleHide();
    } else {
      _hideTimer?.cancel();
    }
  }

  @override
  Widget build(BuildContext context) {
    final showHud = _hovered || _draggingOpacity || !widget.isPlaying;
    final dragStart = widget.onStartDragging ?? WindowService.startDragging;
    final closeWin = widget.onCloseWindow ?? WindowService.close;
    final hotkeySuffix = widget.bossHotKeyLabel.isNotEmpty
        ? ' (${widget.bossHotKeyLabel})'
        : '';

    return Positioned.fill(
      child: MouseRegion(
        onEnter: (_) => _revealHud(autoHide: false),
        onHover: (_) => _revealHud(autoHide: false),
        onExit: (_) => _scheduleHide(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 居中视频区域支持直接拖拽移动窗口与双击还原
            Positioned.fill(
              child: GestureDetector(
                key: const Key('slacker-drag-surface'),
                behavior: HitTestBehavior.translucent,
                onTap: () => _revealHud(autoHide: true),
                onDoubleTap: widget.onExitSlackerMini,
                onPanStart: (_) => dragStart(),
                child: const SizedBox.expand(),
              ),
            ),
            if (showHud && !widget.isPlaying)
              Center(
                child: Material(
                  color: Colors.black.withOpacity(0.55),
                  shape: const CircleBorder(),
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: widget.onTogglePlayPause,
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ),
                ),
              ),
            AnimatedOpacity(
              opacity: showHud ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !showHud,
                child: Align(
                  alignment: Alignment.topCenter,
                  child: _buildTopBar(dragStart, closeWin, hotkeySuffix),
                ),
              ),
            ),
            AnimatedOpacity(
              opacity: showHud ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 180),
              child: IgnorePointer(
                ignoring: !showHud,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: _buildBottomBar(),
                ),
              ),
            ),
            if (!widget.isLiveStream && widget.duration > Duration.zero)
              Align(
                alignment: Alignment.bottomCenter,
                child: _buildThinProgressLine(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    VoidCallback dragStart,
    VoidCallback closeWin,
    String hotkeySuffix,
  ) {
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 5, 6, 8),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xB8000000), Colors.transparent],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onPanStart: (_) => dragStart(),
              onDoubleTap: widget.onExitSlackerMini,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  widget.title.isNotEmpty ? widget.title : '摸鱼小窗',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
          _SlackerIconBtn(
            key: const Key('slacker-boss-btn'),
            icon: Icons.visibility_off_rounded,
            tooltip: '老板键隐藏$hotkeySuffix',
            onTap: widget.onBossKey,
          ),
          _SlackerIconBtn(
            key: const Key('slacker-restore-btn'),
            icon: Icons.open_in_full_rounded,
            tooltip: '还原常规窗口 (Esc)',
            onTap: widget.onExitSlackerMini,
          ),
          _SlackerIconBtn(
            key: const Key('slacker-close-btn'),
            icon: Icons.close_rounded,
            tooltip: '关闭',
            onTap: closeWin,
          ),
        ],
      ),
    );
  }

  Widget _buildBottomBar() {
    final pct = (widget.opacity.clamp(0.25, 1.0) * 100).round();
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 10, 8, 6),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Color(0xC8000000), Colors.transparent],
        ),
      ),
      child: Row(
        children: [
          _SlackerIconBtn(
            key: const Key('slacker-play-btn'),
            icon: widget.isPlaying
                ? Icons.pause_rounded
                : Icons.play_arrow_rounded,
            tooltip: widget.isPlaying ? '暂停' : '播放',
            onTap: widget.onTogglePlayPause,
          ),
          _SlackerIconBtn(
            key: const Key('slacker-mute-btn'),
            icon: widget.isMuted
                ? Icons.volume_off_rounded
                : Icons.volume_up_rounded,
            tooltip: widget.isMuted ? '取消静音' : '静音',
            onTap: widget.onToggleMute,
          ),
          const SizedBox(width: 4),
          const Icon(
            Icons.opacity_rounded,
            color: Colors.white70,
            size: 14,
          ),
          Expanded(
            child: SizedBox(
              height: 28,
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 2.5,
                  thumbShape:
                      const RoundSliderThumbShape(enabledThumbRadius: 5.5),
                  overlayShape:
                      const RoundSliderOverlayShape(overlayRadius: 10),
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                  overlayColor: Colors.white24,
                ),
                child: Slider(
                  key: const Key('slacker-opacity-slider'),
                  value: widget.opacity.clamp(0.25, 1.0),
                  min: 0.25,
                  max: 1.0,
                  onChangeStart: (_) => setState(() => _draggingOpacity = true),
                  onChanged: (v) => widget.onOpacityChanged(v),
                  onChangeEnd: (_) {
                    setState(() => _draggingOpacity = false);
                    _scheduleHide();
                  },
                ),
              ),
            ),
          ),
          SizedBox(
            width: 32,
            child: Text(
              '$pct%',
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 10,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThinProgressLine() {
    final totalMs = widget.duration.inMilliseconds;
    if (totalMs <= 0) return const SizedBox.shrink();
    return ValueListenableBuilder<Duration>(
      valueListenable: widget.positionListenable,
      builder: (_, pos, __) {
        final ratio = (pos.inMilliseconds / totalMs).clamp(0.0, 1.0);
        return SizedBox(
          height: 2,
          child: LinearProgressIndicator(
            value: ratio,
            backgroundColor: Colors.white12,
            valueColor: const AlwaysStoppedAnimation<Color>(Colors.white70),
          ),
        );
      },
    );
  }
}

class _SlackerIconBtn extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _SlackerIconBtn({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: SizedBox(
            width: 26,
            height: 26,
            child: Icon(icon, color: Colors.white, size: 16),
          ),
        ),
      ),
    );
  }
}
