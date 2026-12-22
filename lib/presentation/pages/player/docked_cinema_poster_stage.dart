import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../components/hiker_image.dart';
import '../../components/hiker_rich_text.dart';
import '../../components/player/immersive_back_button.dart';
import '../../components/tv_focusable_card.dart';

/// 共享影院模糊封面暗色背景层（用于待播剧场与播放器首帧未出前的平滑视觉延续）
class CinemaBlurredCoverBackdrop extends StatelessWidget {
  final String? coverUrl;
  final double imageOpacity;
  final double sigma;

  const CinemaBlurredCoverBackdrop({
    super.key,
    this.coverUrl,
    this.imageOpacity = 0.45,
    this.sigma = 22.0,
  });

  @override
  Widget build(BuildContext context) {
    final rawCover = (coverUrl ?? '').trim();
    final hasValidCover = rawCover.isNotEmpty && !rawCover.startsWith('hiker://');
    return ClipRect(
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          clipBehavior: Clip.hardEdge,
          children: [
            if (hasValidCover)
              Positioned.fill(
                child: ImageFiltered(
                  imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                  child: Transform.scale(
                    scale: 1.18,
                    child: Opacity(
                      opacity: imageOpacity,
                      child: HikerImage(imageUrl: rawCover, fit: BoxFit.cover),
                    ),
                  ),
                ),
              ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.55),
                      Colors.black.withOpacity(0.35),
                      Colors.black.withOpacity(0.88),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 详情页进入播放前的黑底影院海报剧场舞台 (DockedCinemaPosterStage)
///
/// 布局定位与真实 `PlayerPage(embeddedMode: true)` 完全一致：
/// - 同一纯黑剧场舞台与安全区尺寸；
/// - 左上角 `(top: 6, left: 8)` 固定同一颗极简白色 `<` 返回按钮；
/// - 就绪后通过 `AnimatedSwitcher` 就地淡入真实播放画面，实现零布局跳变、零割裂衔接。
class DockedCinemaPosterStage extends StatelessWidget {
  final String? coverUrl;
  final String title;
  final int episodeCount;
  final bool isLoading;
  final String statusHint;
  final VoidCallback onBack;
  final VoidCallback? onPlay;
  final bool showBackButton;
  final List<Widget> trailingActions;

  const DockedCinemaPosterStage({
    super.key,
    this.coverUrl,
    required this.title,
    this.episodeCount = 0,
    this.isLoading = false,
    this.statusHint = '正在加载详情与播放线路...',
    required this.onBack,
    this.onPlay,
    this.showBackButton = true,
    this.trailingActions = const [],
  });

  @override
  Widget build(BuildContext context) {
    final cleanTitle = HikerRichText.getPlainText(title).trim();
    final primary = Theme.of(context).colorScheme.primary;

    return ColoredBox(
      color: Colors.black,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: isLoading ? null : onPlay,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CinemaBlurredCoverBackdrop(coverUrl: coverUrl),
            Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isLoading)
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.black.withOpacity(0.45),
                            border: Border.all(color: Colors.white24),
                          ),
                          child: const Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.3,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        )
                      else
                        TvFocusable(
                          onTap: onPlay,
                          borderRadius: BorderRadius.circular(32),
                          scaleMultiplier: 1.08,
                          child: Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: primary.withOpacity(0.9),
                              boxShadow: [
                                BoxShadow(
                                  color: primary.withOpacity(0.42),
                                  blurRadius: 18,
                                  spreadRadius: 2,
                                ),
                              ],
                            ),
                            child: const Icon(
                              Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 32,
                            ),
                          ),
                        ),
                      const SizedBox(height: 10),
                      if (cleanTitle.isNotEmpty)
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 280),
                          child: Text(
                            cleanTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600,
                              shadows: [Shadow(color: Colors.black87, blurRadius: 8)],
                            ),
                          ),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        isLoading
                            ? statusHint
                            : (episodeCount > 0 ? '共 $episodeCount 集 · 点击播放' : '点击开始播放'),
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.75),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (showBackButton)
              Positioned(
                top: 6,
                left: 8,
                child: ImmersiveBackButton(
                  overMedia: true,
                  onTap: onBack,
                ),
              ),
            if (trailingActions.isNotEmpty)
              Positioned(
                top: 4,
                right: 6,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: trailingActions,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
