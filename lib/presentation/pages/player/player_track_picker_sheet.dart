import 'package:flutter/material.dart';
import '../../../core/player/m3u8_quality_service.dart';

/// 移动端与桌面端自适应可滚动线路 / 清晰度选择底板 (PlayerTrackPickerSheet)
///
/// 彻底解决窄屏竖屏与矮屏横屏全屏下多条线路堆积溢出、无法点击的问题：
/// - 启用 `isScrollControlled: true` 并按视口高度动态限高（最高 72%）；
/// - 采用弹性 Wrap / 双列大触控区（最小高度 44dp、间距 10dp），长名称省略不碰撞；
/// - 顶部展示线路总数与当前激活高亮标记，支持滚动直达任意线路。
class PlayerTrackPickerSheet {
  static Future<void> show({
    required BuildContext context,
    required List<M3u8Track> tracks,
    required M3u8Track? currentTrack,
    required ValueChanged<M3u8Track> onSelectTrack,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final media = MediaQuery.of(ctx);
        final maxSheetHeight = (media.size.height * 0.72).clamp(240.0, 560.0);

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxSheetHeight),
          child: Container(
            decoration: BoxDecoration(
              color: theme.cardColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            ),
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: Colors.grey.withOpacity(0.35),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      const Text(
                        '切换线路 / 清晰度',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withOpacity(0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '共 ${tracks.length} 条',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20),
                        visualDensity: VisualDensity.compact,
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: LayoutBuilder(
                      builder: (lbCtx, constraints) {
                        final availW = constraints.maxWidth;
                        final colCount = availW >= 540 ? 3 : 2;
                        const gap = 10.0;
                        final tileWidth = ((availW - gap * (colCount - 1)) / colCount).clamp(110.0, 260.0);

                        return SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Wrap(
                            spacing: gap,
                            runSpacing: gap,
                            children: tracks.asMap().entries.map((entry) {
                              final idx = entry.key;
                              final track = entry.value;
                              final isCurrent = track.url == currentTrack?.url;
                              return _buildTrackTile(
                                ctx: ctx,
                                theme: theme,
                                track: track,
                                index: idx,
                                isCurrent: isCurrent,
                                width: tileWidth,
                                onTap: () {
                                  Navigator.pop(ctx);
                                  onSelectTrack(track);
                                },
                              );
                            }).toList(),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  static Widget _buildTrackTile({
    required BuildContext ctx,
    required ThemeData theme,
    required M3u8Track track,
    required int index,
    required bool isCurrent,
    required double width,
    required VoidCallback onTap,
  }) {
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: ValueKey('player-track-option-$index'),
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: width,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isCurrent
                ? theme.colorScheme.primary.withOpacity(isDark ? 0.22 : 0.12)
                : theme.colorScheme.surfaceContainerHighest.withOpacity(isDark ? 0.35 : 0.55),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isCurrent
                  ? theme.colorScheme.primary
                  : theme.dividerColor.withOpacity(0.28),
              width: isCurrent ? 1.5 : 0.9,
            ),
          ),
          child: Row(
            children: [
              Icon(
                isCurrent ? Icons.check_circle_rounded : Icons.bolt_rounded,
                size: 16,
                color: isCurrent ? theme.colorScheme.primary : theme.hintColor,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  track.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isCurrent ? FontWeight.bold : FontWeight.w500,
                    color: isCurrent ? theme.colorScheme.primary : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
