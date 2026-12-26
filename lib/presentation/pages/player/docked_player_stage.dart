import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../components/hiker_image.dart';
import '../../theme/system_ui_style_helper.dart';
import 'docked_cinema_poster_stage.dart';

/// 详情页顶部停靠 16:9 流媒体播放器舞台容器 (DockedPlayerStage)
///
/// 布局规范：
/// - 手机/竖屏视口：黑色状态栏安全区下方全宽 `16:9` 停靠渲染，上方留出系统状态栏安全避让；
/// - 桌面/宽屏横屏视口：限制播放器舞台最大高度（46% 视口高度，区间 `240~400px`），居中保持 `16:9`。
class DockedPlayerStage extends StatelessWidget {
  final Widget child;
  final bool includeTopSafeArea;

  const DockedPlayerStage({
    super.key,
    required this.child,
    this.includeTopSafeArea = true,
  });

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final brightness = Theme.of(context).brightness;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiStyleHelper.overlayStyle(brightness, forceLightStatusBar: true),
      child: ColoredBox(
        color: Colors.black,
        child: SafeArea(
          top: includeTopSafeArea,
          bottom: false,
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              final availWidth = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : mediaSize.width;
              final availHeight = (constraints.maxHeight.isFinite &&
                      constraints.maxHeight < mediaSize.height)
                  ? constraints.maxHeight
                  : mediaSize.height;
              final isWideStage =
                  availWidth >= 700 && mediaSize.width >= mediaSize.height;
              final isShortHeight = availHeight < 540;
              if (!isWideStage && !isShortHeight) {
                return ClipRect(
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: child,
                  ),
                );
              }
              final minStageH = isShortHeight ? 150.0 : 240.0;
              final stageHeight = (availHeight * 0.46).clamp(minStageH, 400.0);
              return ClipRect(
                child: SizedBox(
                  width: double.infinity,
                  height: stageHeight,
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: 16 / 9,
                      child: child,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 播放器黑底剧场与浅色详情区之间的柔性氛围过渡条 (DockedPlayerTransitionStrip)
///
/// 消除「黑色播放器直接生硬盖在白色详情页上方」的视觉割裂：
/// 以暗色海报微虚化渐变向下柔化，承载精简播放状态胶囊，随后由下方 `18px` 圆角详情卡自然承接。
class DockedPlayerTransitionStrip extends StatelessWidget {
  final String? coverUrl;
  final String? statusLabel;
  final String? episodeBadge;
  final bool isLoading;

  const DockedPlayerTransitionStrip({
    super.key,
    this.coverUrl,
    this.statusLabel,
    this.episodeBadge,
    this.isLoading = false,
  });

  @override
  Widget build(BuildContext context) {
    final rawCover = (coverUrl ?? '').trim();
    final hasValidCover = rawCover.isNotEmpty && !rawCover.startsWith('hiker://');
    final text = (statusLabel ?? '').trim().isNotEmpty
        ? statusLabel!.trim()
        : (isLoading ? '正在加载详情与播放线路...' : '影院舞台已就绪 · 下方可直接切集');
    final badge = (episodeBadge ?? '').trim();
    final primary = Theme.of(context).colorScheme.primary;

    return ClipRect(
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40, minWidth: double.infinity),
        child: IntrinsicHeight(
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.hardEdge,
            children: [
              CinemaBlurredCoverBackdrop(coverUrl: coverUrl, imageOpacity: 0.34, sigma: 18),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.black87, Color(0xFF16181E)],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Row(
              children: [
                if (hasValidCover) ...[
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      width: 18,
                      height: 24,
                      child: HikerImage(imageUrl: rawCover, fit: BoxFit.cover),
                    ),
                  ),
                  const SizedBox(width: 8),
                ] else ...[
                  Icon(
                    isLoading ? Icons.hourglass_top_rounded : Icons.equalizer_rounded,
                    size: 14,
                    color: primary.withOpacity(0.95),
                  ),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withOpacity(0.88),
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                if (badge.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withOpacity(0.16), width: 0.6),
                    ),
                    child: Text(
                      badge,
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.92),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
  }
}

/// 响应式内嵌播放详情页双形态容器 (DockedDetailSplitHost)
class DockedDetailSplitHost extends StatefulWidget {
  final Widget player;
  final Widget detail;
  final bool includeTopSafeArea;
  final String? coverUrl;
  final String? statusLabel;
  final String? episodeBadge;
  final bool isLoading;

  const DockedDetailSplitHost({
    super.key,
    required this.player,
    required this.detail,
    this.includeTopSafeArea = true,
    this.coverUrl,
    this.statusLabel,
    this.episodeBadge,
    this.isLoading = false,
  });

  /// 判断给定容器与屏幕尺寸是否应启用「左播右详」宽屏双栏（含手机横屏 560dp+）
  static bool isWideSplitLayout(double availableWidth, Size viewportSize) =>
      availableWidth >= 560 && viewportSize.width > viewportSize.height;

  /// 为剧场态切换构建统一的柔和淡入微缩放动效
  static Widget buildSmoothStageTransition(Widget child, Animation<double> animation) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.985, end: 1.0).animate(curved),
        child: child,
      ),
    );
  }

  @override
  State<DockedDetailSplitHost> createState() => _DockedDetailSplitHostState();
}

class _DockedDetailSplitHostState extends State<DockedDetailSplitHost> {
  // 通过跨布局形态稳定的 GlobalKey 保活内嵌播放器与详情面板状态，避免横竖屏切换时重建播放器导致中断
  final GlobalKey _playerSlotKey = GlobalKey();
  final GlobalKey _detailSlotKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final mediaSize = MediaQuery.sizeOf(context);
    final theme = Theme.of(context);
    final keyedPlayer = KeyedSubtree(key: _playerSlotKey, child: widget.player);
    final keyedDetail = KeyedSubtree(key: _detailSlotKey, child: widget.detail);
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : mediaSize.width;
        if (!DockedDetailSplitHost.isWideSplitLayout(availW, mediaSize)) {
          return Column(
            children: [
              DockedPlayerStage(includeTopSafeArea: widget.includeTopSafeArea, child: keyedPlayer),
              DockedPlayerTransitionStrip(
                coverUrl: widget.coverUrl,
                statusLabel: widget.statusLabel,
                episodeBadge: widget.episodeBadge,
                isLoading: widget.isLoading,
              ),
              Expanded(
                child: ColoredBox(
                  color: const Color(0xFF16181E),
                  child: Container(
                    width: double.infinity,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: theme.scaffoldBackgroundColor,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.18),
                          blurRadius: 10,
                          offset: const Offset(0, -2),
                        ),
                      ],
                    ),
                    child: AnnotatedRegion<SystemUiOverlayStyle>(
                      value: SystemUiStyleHelper.overlayStyle(theme.brightness, forceLightStatusBar: true),
                      child: SafeArea(
                        top: false,
                        bottom: false,
                        child: keyedDetail,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        final sidebarWidth = availW < 900
            ? (availW * 0.42).clamp(240.0, 350.0)
            : (availW * 0.34).clamp(330.0, 420.0);
        return ColoredBox(
          color: theme.scaffoldBackgroundColor,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: AnnotatedRegion<SystemUiOverlayStyle>(
                  value: SystemUiStyleHelper.overlayStyle(theme.brightness, forceLightStatusBar: true),
                  child: ColoredBox(
                    color: Colors.black,
                    child: SafeArea(
                      top: widget.includeTopSafeArea,
                      right: false,
                      bottom: false,
                      child: keyedPlayer,
                    ),
                  ),
                ),
              ),
              const VerticalDivider(width: 1, thickness: 1),
              SizedBox(
                width: sidebarWidth,
                child: SafeArea(
                  top: widget.includeTopSafeArea,
                  left: false,
                  bottom: false,
                  child: keyedDetail,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
