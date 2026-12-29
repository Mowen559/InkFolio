import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule_item.dart';
import '../../theme/deep_ui_tokens.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../image/adaptive_hiker_cover.dart';
import '../tv_focusable_card.dart';
import 'marquee_title_text.dart';

/// 电影与海报卡片组件构建器 (MovieCardTile)
///
/// 专职负责：`movie_2`, `movie_3`, `movie_3_marquee`, `pic_2`, `pic_3`, `pic_3_square` 多列影视海报卡片。
class MovieCardTile {
  /// 构建多列电影/海报卡片（支持桌面 Hover 微上浮、封面微放大、镜面内高光与中心磨砂播放按钮）
  static Widget buildMovieCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
    String? coverGroupKey,
  ]) {
    return _MoviePosterCard(
      item: item,
      onTap: onTap,
      onLongPress: onLongPress,
      coverGroupKey: coverGroupKey,
    );
  }
}

class _MoviePosterCard extends StatefulWidget {
  final RuleItem item;
  final VoidCallback onTap;
  final void Function(RuleItem)? onLongPress;
  final String? coverGroupKey;

  const _MoviePosterCard({
    required this.item,
    required this.onTap,
    this.onLongPress,
    this.coverGroupKey,
  });

  @override
  State<_MoviePosterCard> createState() => _MoviePosterCardState();
}

class _MoviePosterCardState extends State<_MoviePosterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final item = widget.item;
    final rawDesc = (item.desc ?? '').trim();
    final cleanStatus = item.extra['remarks'] != null
        ? HikerRichText.getPlainText(item.extra['remarks'].toString()).trim()
        : HikerRichText.getPlainText(rawDesc).trim();
    final hasStatus = cleanStatus.isNotEmpty && cleanStatus.length <= 20;

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress != null ? () => widget.onLongPress!(item) : null,
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          scaleMultiplier: 1.04,
          showFocusBorder: false,
          builder: (_, isFocused) {
            final active = _hovered || isFocused;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  transform: Matrix4.translationValues(0, active ? -3.0 : 0.0, 0),
                  decoration: BoxDecoration(
                    color: tokens.surfaceSubtle,
                    borderRadius: BorderRadius.circular(tokens.radiusCard),
                    boxShadow: [
                      BoxShadow(
                        color: tokens.shadowColor.withOpacity(
                          active ? (isDark ? 0.56 : 0.16) : (isDark ? 0.34 : 0.07),
                        ),
                        blurRadius: active ? tokens.shadowElevatedBlur : tokens.shadowCardBlur,
                        offset: Offset(0, active ? 8 : 3),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(tokens.radiusCard),
                    child: Stack(
                      children: [
                        AnimatedScale(
                          scale: active ? 1.045 : 1.0,
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          child: _buildPosterFrame(
                            item,
                            hasStatus ? cleanStatus : null,
                            widget.coverGroupKey,
                          ),
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: active ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 180),
                              child: Container(
                                color: Colors.black.withOpacity(0.18),
                                alignment: Alignment.center,
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.92),
                                    shape: BoxShape.circle,
                                    boxShadow: const [
                                      BoxShadow(color: Colors.black26, blurRadius: 12),
                                    ],
                                  ),
                                  child: const Icon(
                                    Icons.play_arrow_rounded,
                                    color: Color(0xFF09090B),
                                    size: 24,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(tokens.radiusCard),
                                border: Border.all(
                                  color: isFocused
                                      ? tokens.accent
                                      : (active
                                          ? tokens.borderStrong
                                          : (isDark
                                              ? tokens.specularHighlight
                                              : tokens.borderSubtle)),
                                  width: isFocused ? 2.0 : (active ? 1.2 : 0.75),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  constraints: const BoxConstraints(minHeight: 40),
                  padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
                  alignment: Alignment.topLeft,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (item.colType == ArticleColType.movie3Marquee)
                        MarqueeTitleText(
                          text: item.title,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                            height: 1.28,
                            letterSpacing: -0.1,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: active ? (isDark ? Colors.white : tokens.accent) : tokens.textPrimary,
                          ),
                        )
                      else
                        HikerRichText(
                          text: item.title,
                          textAlign: TextAlign.left,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                            height: 1.28,
                            letterSpacing: -0.1,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: active ? (isDark ? Colors.white : tokens.accent) : tokens.textPrimary,
                          ),
                        ),
                      if (!hasStatus && rawDesc.isNotEmpty) ...[
                        const SizedBox(height: 2.5),
                        Text(
                          HikerRichText.getPlainText(rawDesc),
                          textAlign: TextAlign.left,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.25,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  static Widget _buildPosterFrame(
    RuleItem item,
    String? statusBadge, [
    String? coverGroupKey,
  ]) {
    final promotedImg = HikerImageUrl.promoteToUltraHd(item.img ?? '');
    final overlay = statusBadge != null
        ? Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: _buildPosterStatusPillOverlay(statusBadge),
          )
        : null;

    if (item.customHeight != null && item.customHeight! > 0) {
      return SizedBox(
        height: item.customHeight,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            HikerImage(imageUrl: promotedImg, fit: BoxFit.cover),
            if (overlay != null) overlay,
          ],
        ),
      );
    }
    if (item.customAspectRatio != null && item.customAspectRatio! > 0) {
      return AspectRatio(
        aspectRatio: item.customAspectRatio!,
        child: Stack(
          fit: StackFit.expand,
          children: [
            HikerImage(imageUrl: promotedImg, fit: BoxFit.cover),
            if (overlay != null) overlay,
          ],
        ),
      );
    }
    return AdaptiveHikerCover(
      imageUrl: promotedImg,
      defaultAspectRatio: 0.72,
      groupKey: coverGroupKey,
      borderRadius: BorderRadius.zero,
      overlay: overlay,
    );
  }

  static Widget _buildPosterStatusPillOverlay(String cleanStatus) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 18, 7, 7),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withOpacity(0.52),
            Colors.transparent,
          ],
        ),
      ),
      alignment: Alignment.bottomLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 160),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.62),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: Colors.white.withOpacity(0.20),
              width: 0.7,
            ),
          ),
          child: Text(
            cleanStatus,
            textAlign: TextAlign.left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.15,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
