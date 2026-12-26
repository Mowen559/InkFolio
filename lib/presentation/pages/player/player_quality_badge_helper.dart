import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../components/tv_focusable_card.dart';
import 'player_track_picker_sheet.dart';

/// 顶栏画质徽章视图模型、原生内嵌视频轨合并与单轨信息气泡辅助器
class PlayerQualityBadgeHelper {
  const PlayerQualityBadgeHelper._();

  static const String _nativePrefix = 'native-video-track://';

  static bool isNativeTrackUrl(String url) => url.startsWith(_nativePrefix);

  static String? nativeTrackIdFromUrl(String url) =>
      isNativeTrackUrl(url) ? url.substring(_nativePrefix.length) : null;

  /// 按伪 URL 切换容器/解码器内嵌的原生视频轨道
  static Future<bool> trySwitchNativeTrack(Player player, M3u8Track track) async {
    final tid = nativeTrackIdFromUrl(track.url);
    final target = player.state.tracks.video.where((v) => v.id == tid).firstOrNull;
    if (target == null) return false;
    await player.setVideoTrack(target);
    return true;
  }

  /// 构建真正可供菜单切换的画质/轨道列表：
  /// 1. 过滤掉已被子清晰度展开的冗余 Master URL；
  /// 2. 当外层仅有 0~1 条轨道但容器/解码器内嵌了 ≥2 条真实视频轨时，自动并入原生轨道。
  static ({List<M3u8Track> tracks, M3u8Track? active, bool usesNativeTracks}) resolveMenuTracks({
    required List<M3u8Track> m3u8Tracks,
    required M3u8Track? currentTrack,
    required Set<String> masterUrls,
    required List<VideoTrack> nativeVideoTracks,
    required VideoTrack activeNativeTrack,
    required Map<String, String> currentHeaders,
  }) {
    final visible = PlayerTrackQualityEnricher.filterVisibleMenuTracks(
      m3u8Tracks,
      masterUrls: masterUrls,
    );
    if (visible.length >= 2) {
      return (tracks: visible, active: currentTrack, usesNativeTracks: false);
    }

    final realNative = nativeVideoTracks
        .where((t) =>
            t.id != 'auto' &&
            t.id != 'no' &&
            !(t.title ?? '').toLowerCase().contains('album') &&
            (t.w == null || t.h == null || (t.w! > 0 && t.h! > 0)))
        .toList();
    if (realNative.length >= 2) {
      final mapped = <M3u8Track>[];
      M3u8Track? active;
      for (final vt in realNative) {
        final res = (vt.w != null && vt.h != null && vt.w! > 0 && vt.h! > 0)
            ? '${vt.w}x${vt.h}'
            : null;
        final label = M3u8QualityService.resolveDisplayBadgeLabel(
          trackLabel: vt.title,
          trackResolution: res,
          trackBandwidth: vt.bitrate ?? 0,
          videoWidth: vt.w,
          videoHeight: vt.h,
        );
        final item = M3u8Track(
          label: label,
          url: '$_nativePrefix${vt.id}',
          bandwidth: vt.bitrate ?? 0,
          resolution: res,
          isDefault: vt.id == activeNativeTrack.id,
          headers: currentHeaders,
        );
        mapped.add(item);
        if (vt.id == activeNativeTrack.id) active = item;
      }
      return (tracks: mapped, active: active ?? mapped.first, usesNativeTracks: true);
    }

    return (tracks: visible, active: currentTrack, usesNativeTracks: false);
  }

  /// 构建不会在横向滚动容器内被缩放/渐隐裁切的顶栏画质胶囊
  static Widget buildBadge({
    required GlobalKey badgeKey,
    required FocusNode focusNode,
    required KeyEventResult Function(FocusNode, KeyEvent) onCustomKeyEvent,
    required String label,
    required bool canSwitch,
    required bool isSmallScreen,
    required bool isCompactTopBar,
    required VoidCallback onTap,
    required VoidCallback? onLongPress,
  }) {
    final pill = Container(
      key: badgeKey,
      constraints: BoxConstraints(
        minHeight: 30,
        maxWidth: isCompactTopBar ? 96 : (isSmallScreen ? 92 : 120),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: isSmallScreen ? 7 : 9,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: canSwitch ? Colors.white.withOpacity(0.20) : Colors.white.withOpacity(0.14),
        borderRadius: BorderRadius.circular(7),
        border: Border.all(
          color: canSwitch ? Colors.white.withOpacity(0.28) : Colors.white.withOpacity(0.14),
          width: 0.7,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: canSwitch ? Colors.white : Colors.white.withOpacity(0.88),
                fontSize: isSmallScreen ? 11 : 11.5,
                fontWeight: FontWeight.w700,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (canSwitch) ...[
            const SizedBox(width: 2),
            const Icon(Icons.keyboard_arrow_down_rounded, color: Colors.white70, size: 14),
          ],
        ],
      ),
    );

    if (!canSwitch) {
      return Tooltip(
        message: '查看当前画质信息',
        preferBelow: true,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(7),
          child: InkWell(
            borderRadius: BorderRadius.circular(7),
            onTap: onTap,
            child: pill,
          ),
        ),
      );
    }

    return TvFocusable(
      focusNode: focusNode,
      onCustomKeyEvent: onCustomKeyEvent,
      borderRadius: BorderRadius.circular(7),
      // 横向滚动容器内禁用缩放，避免焦点边框/文字被裁切
      scaleMultiplier: 1.0,
      showFocusShadow: false,
      onTap: onTap,
      onLongPress: onLongPress,
      child: pill,
    );
  }

  /// 点击单轨只读画质徽章时弹出轻量视频信息卡片（替代无意义的「当前画质: 4K」OSD）
  static Future<void> showSingleTrackInfoPopover({
    required BuildContext context,
    required GlobalKey anchorKey,
    required String qualityLabel,
    required int? width,
    required int? height,
    required int bandwidth,
    required String? sourceLabel,
  }) async {
    final renderBox = anchorKey.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (renderBox == null || overlay == null) return;
    final topLeft = renderBox.localToGlobal(Offset.zero, ancestor: overlay);
    final pos = RelativeRect.fromRect(
      Rect.fromLTWH(topLeft.dx, topLeft.dy + renderBox.size.height + 6, renderBox.size.width, 1),
      Offset.zero & overlay.size,
    );
    final resText = (width != null && height != null && width > 0 && height > 0)
        ? '${width}x$height'
        : '自动';
    final bitrateText = bandwidth > 0 ? '${(bandwidth / 1000000).toStringAsFixed(1)} Mbps' : '未知';
    final lines = <String>[
      '画质：$qualityLabel（单一源）',
      '分辨率：$resText',
      if (bandwidth > 0) '码率：$bitrateText',
      if (sourceLabel != null && sourceLabel.trim().isNotEmpty) '线路：$sourceLabel',
    ];
    await showMenu<void>(
      context: context,
      position: pos,
      color: const Color(0xEB181A22),
      elevation: 10,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: Colors.white.withOpacity(0.16)),
      ),
      items: [
        PopupMenuItem<void>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text(line, style: const TextStyle(color: Colors.white, fontSize: 12)),
                ),
            ],
          ),
        ),
      ],
    );
  }

  /// 处理顶栏画质按钮点击：单轨弹信息气泡，多轨弹贴靠下拉菜单
  static void handleBadgeTap({
    required BuildContext context,
    required GlobalKey anchorKey,
    required String qualityLabel,
    required List<M3u8Track> menuTracks,
    required M3u8Track? activeTrack,
    required int? width,
    required int? height,
    required int bandwidth,
    required bool isTv,
    required VoidCallback onShowTvPicker,
    required VoidCallback onCancelHideTimer,
    required VoidCallback onRestartHideTimer,
    required ValueChanged<M3u8Track> onSelectTrack,
  }) {
    if (menuTracks.length <= 1) {
      onCancelHideTimer();
      showSingleTrackInfoPopover(
        context: context,
        anchorKey: anchorKey,
        qualityLabel: qualityLabel,
        width: width,
        height: height,
        bandwidth: bandwidth,
        sourceLabel: activeTrack?.label,
      ).whenComplete(onRestartHideTimer);
      return;
    }
    if (isTv) {
      onShowTvPicker();
      return;
    }
    onCancelHideTimer();
    PlayerTrackPickerSheet.showAnchoredMenu(
      context: context,
      anchorKey: anchorKey,
      tracks: menuTracks,
      currentTrack: activeTrack,
      onSelectTrack: (track) {
        onSelectTrack(track);
        onRestartHideTimer();
      },
    ).whenComplete(onRestartHideTimer);
  }
}
