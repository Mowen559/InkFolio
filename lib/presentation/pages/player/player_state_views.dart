import 'package:flutter/material.dart';
import 'package:flutter_spinkit/flutter_spinkit.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/tv_focusable_card.dart';

/// 播放器各类状态层与指示器视图组件 (PlayerStateViews)
///
/// 专职负责：
/// 1. 媒体加载中骨架屏与直链嗅探指示；
/// 2. 弱网缓冲中提示微气泡；
/// 3. 播放受阻/异常重试面板（换线路、切集、重试）；
/// 4. 屏幕中央 OSD 动态提示气泡（音量、亮度、倍速、全屏）；
/// 5. 屏幕锁定/解锁悬浮按钮；
/// 6. 片尾倒计时自动下一集悬浮卡片。
class PlayerStateViews {
  /// 1. 加载阶段骨架与首帧解码直连动效指示
  static Widget buildLoadingStage({
    required BuildContext context,
    required String title,
    required bool isResolvingSource,
    bool isBufferingFirstFrame = false,
  }) {
    final cleanTitle = HikerRichText.getPlainText(title).trim();
    final primary = Theme.of(context).colorScheme.primary;
    final stageHint = isResolvingSource
        ? '正在解析媒体直链与线路凭据...'
        : (isBufferingFirstFrame ? '正在缓冲视频首帧画面，即将起播...' : '正在建立流媒体直连播放通道...');
    return Container(
      color: Colors.black,
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withOpacity(0.06),
              border: Border.all(
                color: primary.withOpacity(0.35),
                width: 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: primary.withOpacity(0.22),
                  blurRadius: 22,
                  spreadRadius: 2,
                ),
              ],
            ),
            child: const Center(
              child: SpinKitFadingCircle(
                color: Colors.white,
                size: 36,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            cleanTitle.isNotEmpty ? cleanTitle : '正在准备播放',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 8),
          Text(
            stageHint,
            style: TextStyle(
              color: Colors.white.withOpacity(0.70),
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }

  /// 2. 缓冲中提示微气泡
  static Widget buildBufferingIndicator() {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
            ),
            SizedBox(width: 10),
            Text('正在缓冲...', style: TextStyle(color: Colors.white, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  /// 3. 播放受阻/异常重试面板
  static Widget buildPlaybackErrorCard({
    required BuildContext context,
    required String errorMessage,
    required VoidCallback onRetry,
    required VoidCallback onSwitchTrack,
    required bool hasAlternativeTracks,
    required VoidCallback onOpenEpisodeDrawer,
    required bool hasEpisodes,
    required VoidCallback onNextEpisode,
    required bool hasNextEpisode,
    required VoidCallback onBack,
  }) {
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 360),
        margin: const EdgeInsets.symmetric(horizontal: 24),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.85),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white24),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, color: Colors.orangeAccent, size: 36),
            const SizedBox(height: 10),
            const Text(
              '视频加载受阻',
              style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            Text(
              errorMessage,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('重试加载'),
                ),
                if (hasAlternativeTracks)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: onSwitchTrack,
                    icon: const Icon(Icons.shuffle, size: 16),
                    label: const Text('换线路'),
                  ),
                if (hasEpisodes)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: onOpenEpisodeDrawer,
                    icon: const Icon(Icons.format_list_bulleted, size: 16),
                    label: const Text('选集'),
                  ),
                if (hasNextEpisode)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                    onPressed: onNextEpisode,
                    icon: const Icon(Icons.skip_next, size: 16),
                    label: const Text('下一集'),
                  ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white70),
                  onPressed: onBack,
                  child: const Text('返回'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 4. 屏幕中央 OSD 动态指示气泡
  static Widget buildOsdPrompt({
    required String text,
    IconData? icon,
    bool isTv = false,
  }) {
    return Center(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.85),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white24),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: Colors.white, size: 26),
              const SizedBox(width: 10),
            ],
            Text(
              text,
              style: TextStyle(
                color: Colors.white,
                fontSize: isTv ? 22 : 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 5. 屏幕锁定控制按钮（避开横屏挖孔屏安全区）
  static Widget buildLockControl({
    required double screenHeight,
    required bool isLocked,
    required VoidCallback onToggleLock,
  }) {
    return Positioned(
      left: 0,
      top: screenHeight / 2 - 24,
      child: SafeArea(
        top: false,
        bottom: false,
        right: false,
        minimum: const EdgeInsets.only(left: 16),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: IconButton(
            style: IconButton.styleFrom(
              backgroundColor: Colors.black54,
              padding: const EdgeInsets.all(12),
            ),
            icon: Icon(
              isLocked ? Icons.lock : Icons.lock_open,
              color: isLocked ? Colors.orange : Colors.white,
              size: 24,
            ),
            onPressed: onToggleLock,
          ),
        ),
      ),
    );
  }

  /// 6. 片尾自动连播悬浮卡片
  static Widget buildAutoNextEpisodeOverlay({
    required BuildContext context,
    required String nextTitle,
    required int remainingSecs,
    required bool showControls,
    required VoidCallback onPlayNext,
    required VoidCallback onDismiss,
  }) {
    return Positioned(
      bottom: showControls ? 96 : 32,
      right: 24,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {},
        child: Material(
          color: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.85),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Theme.of(context).colorScheme.primary.withOpacity(0.6),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.4),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.play_circle_fill_rounded,
                  color: Theme.of(context).colorScheme.primary,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Text(
                  '$remainingSecs秒后自动连播: $nextTitle',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(width: 10),
                TvFocusable(
                  onTap: onPlayNext,
                  child: FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    ),
                    onPressed: onPlayNext,
                    child: const Text('立即播放', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
                  visualDensity: VisualDensity.compact,
                  tooltip: '取消自动连播',
                  onPressed: onDismiss,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
