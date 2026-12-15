import 'package:flutter/material.dart';
import '../../../core/player/dlna_service.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../components/cast_control_sheet.dart';
import '../../kernel/kernel_slot_bar.dart';

/// 播放器顶部渐变导航栏与操作工具条 (PlayerTopBar)
///
/// 专职负责：
/// 1. 返回导航与影视标题/分集标题渲染；
/// 2. 小屏幕/竖屏响应式折叠菜单；
/// 3. 大屏幕/横屏宽幅工具栏（DLNA 投屏、弹幕、画质清晰度、画面比例、播放倍速、小窗与画中画）。
class PlayerTopBar extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String resolvedPlayUrl;
  final bool isSmallScreen;
  final bool danmakuEnabled;
  final bool systemPipSupported;
  final List<M3u8Track> m3u8Tracks;
  final M3u8Track? currentTrack;
  final double playbackRate;
  final VoidCallback onBack;
  final VoidCallback onToggleDanmaku;
  final VoidCallback onOpenDanmakuSettings;
  final VoidCallback onOpenMoreSettings;
  final ValueChanged<M3u8Track> onSelectTrack;
  final ValueChanged<BoxFit> onSelectFitMode;
  final ValueChanged<double> onSelectPlaybackRate;
  final VoidCallback onEnterInAppPip;
  final VoidCallback onEnterSystemPip;
  final VoidCallback onPausePlayer;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;

  const PlayerTopBar({
    super.key,
    required this.title,
    this.subtitle,
    required this.resolvedPlayUrl,
    required this.isSmallScreen,
    required this.danmakuEnabled,
    required this.systemPipSupported,
    required this.m3u8Tracks,
    required this.currentTrack,
    required this.playbackRate,
    required this.onBack,
    required this.onToggleDanmaku,
    required this.onOpenDanmakuSettings,
    required this.onOpenMoreSettings,
    required this.onSelectTrack,
    required this.onSelectFitMode,
    required this.onSelectPlaybackRate,
    required this.onEnterInAppPip,
    required this.onEnterSystemPip,
    required this.onPausePlayer,
    required this.onInteractionStart,
    required this.onInteractionEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => onInteractionStart(),
        onPointerUp: (_) => onInteractionEnd(),
        onPointerCancel: (_) => onInteractionEnd(),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: isSmallScreen ? 12 : 16,
            vertical: isSmallScreen ? 8 : 12,
          ),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.black87, Colors.transparent],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: SafeArea(
            child: Row(
              children: [
                Semantics(
                  label: '返回上一页',
                  button: true,
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white),
                    tooltip: '返回',
                    padding: const EdgeInsets.all(4),
                    constraints: const BoxConstraints(),
                    onPressed: onBack,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isSmallScreen ? 15 : 16,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(
                          subtitle!,
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: isSmallScreen ? 10.5 : 11,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
                if (isSmallScreen) ...[
                  // 窄屏 / 竖屏：保留线路切换、顶栏插槽、核心 DLNA 投屏、弹幕快速开关与更多菜单
                  if (m3u8Tracks.isNotEmpty) _buildTrackPopupMenu(),
                  const KernelSlotBar(
                    slotName: 'player.controlBar',
                    evalContext: {'mediaType': 'video'},
                    foregroundColor: Colors.white,
                    compactIconOnly: true,
                  ),
                  _buildCastButton(context, size: 22),
                  const SizedBox(width: 6),
                  _buildDanmakuToggleButton(size: 22),
                  const SizedBox(width: 6),
                  IconButton(
                    icon: const Icon(Icons.more_vert_rounded, color: Colors.white, size: 22),
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                    tooltip: '播放设置',
                    onPressed: onOpenMoreSettings,
                  ),
                ] else ...[
                  // 宽屏 / 横屏全屏：平铺展开高级操作
                  IconButton(
                    icon: const Icon(Icons.picture_in_picture_alt_rounded, color: Colors.white),
                    tooltip: '应用内小窗',
                    onPressed: onEnterInAppPip,
                  ),
                  if (systemPipSupported)
                    IconButton(
                      icon: const Icon(Icons.picture_in_picture_rounded, color: Colors.white),
                      tooltip: '系统画中画 (切出桌面)',
                      onPressed: onEnterSystemPip,
                    ),
                  const KernelSlotBar(
                    slotName: 'player.controlBar',
                    evalContext: {'mediaType': 'video'},
                    foregroundColor: Colors.white,
                    compactIconOnly: false,
                  ),
                  _buildCastButton(context, size: 24),
                  _buildDanmakuToggleButton(size: 24),
                  IconButton(
                    icon: const Icon(Icons.tune_rounded, color: Colors.white, size: 20),
                    tooltip: '弹幕设置',
                    onPressed: onOpenDanmakuSettings,
                  ),
                  if (m3u8Tracks.isNotEmpty) _buildTrackPopupMenu(),
                  _buildFitModePopupMenu(),
                  _buildRatePopupMenu(),
                  IconButton(
                    icon: const Icon(Icons.more_horiz_rounded, color: Colors.white),
                    tooltip: '播放设置',
                    onPressed: onOpenMoreSettings,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCastButton(BuildContext context, {required double size}) {
    return IconButton(
      icon: Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(Icons.cast, color: Colors.white, size: size),
          if (DlnaService.instance.isCasting)
            Positioned(
              top: -2,
              right: -2,
              child: Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.greenAccent,
                ),
              ),
            ),
        ],
      ),
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(),
      tooltip: DlnaService.instance.isCasting ? '投屏控制' : 'DLNA 投屏',
      onPressed: () {
        CastControlSheet.show(
          context,
          videoUrl: resolvedPlayUrl,
          title: title,
          onCastStarted: onPausePlayer,
        );
      },
    );
  }

  Widget _buildDanmakuToggleButton({required double size}) {
    return IconButton(
      icon: Icon(
        danmakuEnabled ? Icons.comment : Icons.comments_disabled_outlined,
        color: danmakuEnabled ? Colors.white : Colors.white54,
        size: size,
      ),
      padding: const EdgeInsets.all(6),
      constraints: const BoxConstraints(),
      tooltip: '弹幕开关',
      onPressed: onToggleDanmaku,
    );
  }

  Widget _buildTrackPopupMenu() {
    return PopupMenuButton<M3u8Track>(
      icon: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white24,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          M3u8QualityService.resolveDisplayBadgeLabel(
            trackLabel: currentTrack?.label,
            trackUrl: currentTrack?.url ?? resolvedPlayUrl,
            trackResolution: currentTrack?.resolution,
            trackBandwidth: currentTrack?.bandwidth ?? 0,
          ),
          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
        ),
      ),
      tooltip: '画质清晰度',
      onSelected: onSelectTrack,
      itemBuilder: (ctx) {
        final labels = PlayerTrackQualityEnricher.formatMenuLabels(m3u8Tracks);
        return List<PopupMenuEntry<M3u8Track>>.generate(m3u8Tracks.length, (i) {
          final t = m3u8Tracks[i];
          final isCur = PlayerTrackQualityEnricher.isSameTrackUrl(t, currentTrack);
          return PopupMenuItem<M3u8Track>(
            value: t,
            child: Row(
              children: [
                if (isCur) ...[
                  Icon(Icons.check_rounded, size: 16, color: Theme.of(ctx).colorScheme.primary),
                  const SizedBox(width: 6),
                ],
                Text(
                  labels[i],
                  style: TextStyle(
                    fontWeight: isCur ? FontWeight.bold : FontWeight.normal,
                    color: isCur ? Theme.of(ctx).colorScheme.primary : null,
                  ),
                ),
              ],
            ),
          );
        });
      },
    );
  }

  Widget _buildFitModePopupMenu() {
    return PopupMenuButton<BoxFit>(
      icon: const Icon(Icons.aspect_ratio, color: Colors.white),
      tooltip: '画面比例',
      onSelected: onSelectFitMode,
      itemBuilder: (_) => const [
        PopupMenuItem(value: BoxFit.contain, child: Text('默认比例保持黑边')),
        PopupMenuItem(value: BoxFit.cover, child: Text('铺满裁剪消除黑边')),
        PopupMenuItem(value: BoxFit.fill, child: Text('强制拉伸')),
      ],
    );
  }

  Widget _buildRatePopupMenu() {
    return Builder(
      builder: (context) => InkWell(
        onTap: () => _showRateSliderDialog(context),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            border: Border.all(color: Colors.white70),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(
            '${playbackRate.toStringAsFixed(2)}倍速',
            style: const TextStyle(color: Colors.white, fontSize: 11),
          ),
        ),
      ),
    );
  }

  void _showRateSliderDialog(BuildContext context) {
    var current = playbackRate.clamp(0.25, 3.0);
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Row(
            children: [
              const Text('播放倍速', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text(
                '${current.toStringAsFixed(2)}x',
                style: TextStyle(fontSize: 14, color: Theme.of(ctx).colorScheme.primary),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Slider(
                min: 0.25,
                max: 3.0,
                divisions: 275,
                value: current,
                onChanged: (v) {
                  final next = (v * 100).round() / 100;
                  setDialogState(() => current = next);
                  onSelectPlaybackRate(next);
                },
              ),
              const Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('0.25x', style: TextStyle(fontSize: 11)),
                  Text('1.00x', style: TextStyle(fontSize: 11)),
                  Text('3.00x', style: TextStyle(fontSize: 11)),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                setDialogState(() => current = 1.0);
                onSelectPlaybackRate(1.0);
              },
              child: const Text('重置 1.0x'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('完成'),
            ),
          ],
        ),
      ),
    );
  }
}
