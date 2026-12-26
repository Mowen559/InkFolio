import 'dart:ui';
import 'package:flutter/material.dart';
import '../../core/device/deep_breakpoints.dart';
import '../components/hiker_image.dart';
import '../components/hiker_rich_text.dart';
import '../components/media_detail_primitives.dart';
import '../components/tv_focusable_card.dart';
import '../theme/cover_ambient_palette.dart';
import '../theme/deep_ui_primitives.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_editorial_theme_scope.dart';

/// 电影级详情幕布头部（顶部剧照自然渐变融合宿主主题 + 竖版海报 + 玻璃标签 + TMDB 评分徽章）
class DslDetailHeroHeader extends StatelessWidget {
  final Map<String, dynamic> props;
  final bool fullBleed;
  final VoidCallback? onQuickPlayFirst;
  final String? quickPlayLabel;
  final List<Widget> actionButtons;

  const DslDetailHeroHeader({
    super.key,
    required this.props,
    this.fullBleed = false,
    this.onQuickPlayFirst,
    this.quickPlayLabel,
    this.actionButtons = const [],
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final accent = tokens.accent;
    final topInset = fullBleed ? MediaQuery.viewPaddingOf(context).top : 0.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(context).width;
        final isWide = width >= DeepBreakpoints.mediumMax;

    final cover = HikerImageUrl.promoteToUltraHd((props['cover'] ?? '').toString());
    final backdrop = HikerImageUrl.promoteToUltraHd((props['backdrop'] ?? '').toString());
    final bgImage = backdrop.isNotEmpty ? backdrop : cover;
    final referer = '${props['referer'] ?? ''}'.trim();
    final title = HikerRichText.getPlainText((props['title'] ?? '影片详情').toString());
    final desc = HikerRichText.getPlainText((props['description'] ?? '').toString());
    final year = (props['year'] ?? '').toString().trim();
    final region = (props['region'] ?? '').toString().trim();
    final genresRaw = (props['genres'] ?? '').toString().trim();
    final genreTags = genresRaw
        .split(RegExp(r'[,，/·|]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(3)
        .toList();
    final tmdbMatched = props['tmdbMatched'] == true;
    final ratingNum = double.tryParse('${props['rating'] ?? 0}') ?? 0;
    final headerOverlapTop = fullBleed
        ? (isWide ? (132.0 + topInset * 0.4) : (topInset + 64.0))
        : (isWide ? 22.0 : 16.0);

    return ClipRRect(
      borderRadius: fullBleed ? BorderRadius.zero : BorderRadius.circular(18),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.bg,
          borderRadius: fullBleed ? BorderRadius.zero : BorderRadius.circular(18),
          border: fullBleed
              ? null
              : Border.all(
                  color: isDark
                      ? Colors.white.withOpacity(0.08)
                      : Colors.black.withOpacity(0.06),
                  width: 0.8,
                ),
        ),
        child: Stack(
        children: [
          if (bgImage.isNotEmpty)
            Positioned.fill(
              child: CoverAmbientGlow(
                imageUrl: cover.isNotEmpty ? cover : bgImage,
                fallbackReferer: referer.isNotEmpty ? referer : null,
              ),
            ),
          if (bgImage.isNotEmpty)
            Positioned.fill(
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0.0, 0.36, 0.78, 1.0],
                  colors: [Colors.white, Colors.white, Color(0x55FFFFFF), Colors.transparent],
                ).createShader(rect),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ImageFiltered(
                      imageFilter: ImageFilter.blur(
                        sigmaX: backdrop.isNotEmpty ? (fullBleed ? 2 : 12) : 22,
                        sigmaY: backdrop.isNotEmpty ? (fullBleed ? 2 : 12) : 22,
                      ),
                      child: Transform.scale(
                        scale: backdrop.isNotEmpty ? (fullBleed ? 1.02 : 1.08) : 1.15,
                        child: HikerImage(
                          imageUrl: bgImage,
                          fit: BoxFit.cover,
                          fallbackReferer: referer.isNotEmpty ? referer : null,
                        ),
                      ),
                    ),
                    const Positioned.fill(child: DetailBackdropScrim()),
                  ],
                ),
              ),
            ),
          if (bgImage.isNotEmpty && !fullBleed)
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0.0, 0.42, 0.82, 1.0],
                    colors: [
                      tokens.bg.withOpacity(isDark ? 0.40 : 0.56),
                      tokens.bg.withOpacity(isDark ? 0.68 : 0.78),
                      tokens.bg.withOpacity(isDark ? 0.90 : 0.93),
                      tokens.bg,
                    ],
                  ),
                ),
              ),
            ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  isWide ? 28 : 16,
                  bgImage.isNotEmpty ? headerOverlapTop : (fullBleed ? topInset + 64 : 16),
                  isWide ? 28 : 16,
                  fullBleed ? 18 : 16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (cover.isNotEmpty) ...[
                          Container(
                            width: isWide ? 148 : (fullBleed ? 96 : 86),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: isDark ? Colors.white.withOpacity(0.18) : Colors.white.withOpacity(0.88),
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withOpacity(isDark ? 0.48 : 0.18),
                                  blurRadius: 22,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: AspectRatio(
                              aspectRatio: 3 / 4,
                              child: HikerImage(
                                imageUrl: cover,
                                fit: BoxFit.cover,
                                fallbackReferer: referer.isNotEmpty ? referer : null,
                              ),
                            ),
                          ),
                          SizedBox(width: isWide ? 24 : 14),
                        ],
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: isWide ? 2 : 3,
                                overflow: TextOverflow.ellipsis,
                                style: DeepTypography.display(
                                  tokens,
                                  size: isWide ? 26 : 19,
                                  color: tokens.textPrimary,
                                ).copyWith(height: 1.24),
                              ),
                          if (genreTags.isNotEmpty || year.isNotEmpty || region.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final g in genreTags) _buildTagPill(theme, isDark, g),
                                if (year.isNotEmpty) _buildTagPill(theme, isDark, year),
                                if (region.isNotEmpty) _buildTagPill(theme, isDark, region),
                              ],
                            ),
                          ],
                          if (tmdbMatched || ratingNum > 0) ...[
                            const SizedBox(height: 8),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (tmdbMatched) ...[
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF01B4E4).withOpacity(0.16),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: const Color(0xFF01B4E4).withOpacity(0.45), width: 0.7),
                                    ),
                                    child: const Text(
                                      'TMDB',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w900,
                                        color: Color(0xFF0284C7),
                                        letterSpacing: 0.4,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                ],
                                if (ratingNum > 0) ...[
                                  Icon(Icons.star_rounded, size: 15, color: Colors.amber.shade600),
                                  const SizedBox(width: 3),
                                  Text(
                                    ratingNum.toStringAsFixed(1),
                                    style: DeepTypography.numeric(
                                      tokens,
                                      size: 13.5,
                                      weight: FontWeight.w800,
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              desc,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: theme.colorScheme.onSurface.withOpacity(isDark ? 0.78 : 0.82),
                                fontSize: 13,
                                height: 1.55,
                              ),
                            ),
                          ],
                              if (isWide && (onQuickPlayFirst != null || actionButtons.isNotEmpty)) ...[
                                const SizedBox(height: 14),
                                _buildActionRow(accent, isWide),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (!isWide && (onQuickPlayFirst != null || actionButtons.isNotEmpty)) ...[
                      const SizedBox(height: 14),
                      _buildActionRow(accent, isWide),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
      },
    );
  }

  Widget _buildActionRow(Color accent, bool isWide) {
    final secondaryActions = actionButtons
        .map((btn) => Align(alignment: Alignment.centerLeft, widthFactor: 1.0, child: btn))
        .toList();
    return Wrap(
      alignment: WrapAlignment.start,
      spacing: isWide ? 10 : 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (onQuickPlayFirst != null) _buildQuickPlayPill(accent, isWide),
        ...secondaryActions,
      ],
    );
  }

  Widget _buildQuickPlayPill(Color accent, bool isWide) {
    final fg = DeepTypography.onColor(accent);
    return TvFocusable(
      scaleMultiplier: 1.04,
      borderRadius: BorderRadius.circular(999),
      onTap: onQuickPlayFirst,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: isWide ? 20 : 16, vertical: 9),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [accent, accent.withOpacity(0.84)]),
          borderRadius: BorderRadius.circular(999),
          boxShadow: [
            BoxShadow(color: accent.withOpacity(0.32), blurRadius: 14, offset: const Offset(0, 5)),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.play_arrow_rounded, color: fg, size: 19),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                (quickPlayLabel?.trim().isNotEmpty ?? false) ? quickPlayLabel!.trim() : '立即播放正片',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
                style: TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTagPill(ThemeData theme, bool isDark, String text) {
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(8),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
      tintColor: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.04),
      borderColor: isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.06),
      boxShadow: const [],
      child: Text(
        text,
        style: TextStyle(
          color: theme.colorScheme.onSurface.withOpacity(0.86),
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          fontFeatures: DeepTypography.tabular,
        ),
      ),
    );
  }
}
