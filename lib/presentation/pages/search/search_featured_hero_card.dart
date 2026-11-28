import 'dart:ui';
import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../components/hiker_image.dart';
import '../../components/tv_focusable_card.dart';
import 'search_top_hit_hydrator.dart';

/// 搜索页首个精确命中的影视巨幕选集卡片（海报 + 信息 + 立即播放 + 行内直接选集 + 查看详情）
class SearchFeaturedHeroCard extends StatelessWidget {
  final SearchTopHitDetail detail;
  final FocusNode? primaryPlayFocusNode;
  final VoidCallback onOpenDetail;
  final ValueChanged<SearchFeaturedEpisode> onPlayEpisode;

  const SearchFeaturedHeroCard({
    super.key,
    required this.detail,
    this.primaryPlayFocusNode,
    required this.onOpenDetail,
    required this.onPlayEpisode,
  });

  static String formatCompactEpisodeLabel(String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return '正片';
    final epNum = RegExp(r'^第\s*0*(\d+)\s*[集话期]?$').firstMatch(trimmed);
    if (epNum != null) return epNum.group(1)!;
    final numOnly = RegExp(r'^0*(\d+)$').firstMatch(trimmed);
    if (numOnly != null) return numOnly.group(1)!;
    return trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final coverUrl = HikerImageUrl.promoteToUltraHd(detail.cover);

    final tags = <String>[
      if (detail.badge.isNotEmpty) detail.badge,
      if (detail.year.isNotEmpty) detail.year,
      if (detail.region.isNotEmpty) detail.region,
      if (detail.rating > 0) '★ ${detail.rating.toStringAsFixed(1)}',
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final availWidth = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(context).width;
        final isWide = availWidth >= 560;
        final maxInline = availWidth >= 820 ? 18 : (isWide ? 14 : 10);
        final visibleEps = detail.episodes.take(maxInline).toList();
        final hasOverflowEps = detail.episodes.length > maxInline;

        return Container(
          width: double.infinity,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: const Color(0xFF131722),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withOpacity(0.10), width: 0.9),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.24),
                blurRadius: 22,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: Stack(
            children: [
              if (coverUrl.isNotEmpty)
                Positioned.fill(
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                    child: Transform.scale(
                      scale: 1.24,
                      child: Opacity(
                        opacity: 0.36,
                        child: HikerImage(imageUrl: coverUrl, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xCC0D111C), Color(0xEB131826), Color(0xF5111521)],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: EdgeInsets.all(isWide ? 22 : 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildHeroTopRow(context, theme, isWide, isTv, coverUrl, tags),
                    if (detail.isLoadingEpisodes || visibleEps.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Divider(height: 1, color: Colors.white.withOpacity(0.09)),
                      const SizedBox(height: 14),
                      _buildInlineEpisodesSection(theme, isTv, visibleEps, hasOverflowEps),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHeroTopRow(
    BuildContext context,
    ThemeData theme,
    bool isWide,
    bool isTv,
    String coverUrl,
    List<String> tags,
  ) {
    final posterWidth = isWide ? 132.0 : 94.0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TvFocusable(
          scaleMultiplier: 1.04,
          borderRadius: BorderRadius.circular(13),
          onTap: onOpenDetail,
          child: Container(
            width: posterWidth,
            decoration: BoxDecoration(
              color: const Color(0xFF1C2233),
              borderRadius: BorderRadius.circular(13),
              border: Border.all(color: Colors.white.withOpacity(0.18)),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.45),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (coverUrl.isNotEmpty)
                    HikerImage(imageUrl: coverUrl, fit: BoxFit.cover)
                  else
                    const Center(
                      child: Icon(Icons.movie_creation_rounded, size: 32, color: Colors.white38),
                    ),
                  if (detail.badge.isNotEmpty)
                    Positioned(
                      left: 6,
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.68),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          detail.badge,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        SizedBox(width: isWide ? 20 : 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      detail.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: isWide ? 22 : 17.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withOpacity(0.24),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: theme.colorScheme.primary.withOpacity(0.42)),
                    ),
                    child: Text(
                      detail.rule.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
              if (tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final t in tags)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.11),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white.withOpacity(0.12)),
                        ),
                        child: Text(
                          t,
                          style: const TextStyle(color: Color(0xFFE2E8F0), fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                  ],
                ),
              ],
              if (detail.subtitle.isNotEmpty && detail.subtitle != detail.badge) ...[
                const SizedBox(height: 8),
                Text(
                  detail.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withOpacity(0.72), fontSize: 12),
                ),
              ],
              if (detail.description.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  detail.description,
                  maxLines: isWide ? 2 : 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: Colors.white.withOpacity(0.78), fontSize: 12.5, height: 1.5),
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TvFocusable(
                    focusNode: primaryPlayFocusNode,
                    scaleMultiplier: isTv ? 1.06 : 1.03,
                    borderRadius: BorderRadius.circular(999),
                    onTap: detail.episodes.isNotEmpty
                        ? () => onPlayEpisode(detail.episodes.first)
                        : onOpenDetail,
                    builder: (_, isFocused) => Container(
                      padding: EdgeInsets.symmetric(horizontal: isWide ? 20 : 16, vertical: 9),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(999),
                        border: isFocused ? Border.all(color: theme.colorScheme.primary, width: 2) : null,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.28),
                            blurRadius: 12,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            detail.episodes.isNotEmpty
                                ? (detail.isPlayable ? Icons.play_arrow_rounded : Icons.open_in_new_rounded)
                                : Icons.arrow_forward_rounded,
                            color: const Color(0xFF0E111B),
                            size: 18,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            detail.effectivePrimaryActionLabel,
                            style: const TextStyle(
                              color: Color(0xFF0E111B),
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  TvFocusable(
                    scaleMultiplier: isTv ? 1.06 : 1.03,
                    borderRadius: BorderRadius.circular(999),
                    onTap: onOpenDetail,
                    builder: (_, isFocused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                      decoration: BoxDecoration(
                        color: isFocused ? Colors.white.withOpacity(0.22) : Colors.white.withOpacity(0.11),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isFocused ? Colors.white : Colors.white.withOpacity(0.20),
                          width: isFocused ? 1.6 : 0.9,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.info_outline_rounded, color: Colors.white, size: 15),
                          SizedBox(width: 5),
                          Text('查看详情', style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildInlineEpisodesSection(
    ThemeData theme,
    bool isTv,
    List<SearchFeaturedEpisode> visibleEps,
    bool hasOverflowEps,
  ) {
    if (visibleEps.isEmpty && detail.isLoadingEpisodes) {
      return Row(
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
          ),
          const SizedBox(width: 8),
          Text(
            '正在解析详情与快捷项...',
            style: TextStyle(color: Colors.white.withOpacity(0.75), fontSize: 12.5),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              detail.effectiveSubSectionTitle,
              style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const Spacer(),
            if (hasOverflowEps)
              TvFocusable(
                scaleMultiplier: 1.04,
                borderRadius: BorderRadius.circular(14),
                onTap: onOpenDetail,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('查看全部', style: TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 12)),
                      const SizedBox(width: 2),
                      Icon(Icons.chevron_right_rounded, size: 16, color: Colors.white.withOpacity(0.8)),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final ep in visibleEps)
              TvFocusable(
                scaleMultiplier: isTv ? 1.07 : 1.04,
                borderRadius: BorderRadius.circular(10),
                showFocusBorder: false,
                onTap: () => onPlayEpisode(ep),
                builder: (_, isFocused) {
                  final label = formatCompactEpisodeLabel(ep.title);
                  return AnimatedContainer(
                    duration: const Duration(milliseconds: 140),
                    constraints: const BoxConstraints(minWidth: 50, minHeight: 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: isFocused ? theme.colorScheme.primary : const Color(0xFF21283B),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isFocused ? Colors.white : Colors.white.withOpacity(0.12),
                        width: isFocused ? 1.8 : 0.8,
                      ),
                    ),
                    child: Text(
                      label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isFocused ? Colors.white : const Color(0xFFE2E8F0),
                        fontSize: 12.5,
                        fontWeight: isFocused ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
            if (hasOverflowEps)
              TvFocusable(
                scaleMultiplier: isTv ? 1.06 : 1.03,
                borderRadius: BorderRadius.circular(10),
                showFocusBorder: false,
                onTap: onOpenDetail,
                builder: (_, isFocused) => Container(
                  constraints: const BoxConstraints(minHeight: 36),
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                  decoration: BoxDecoration(
                    color: isFocused ? Colors.white.withOpacity(0.24) : Colors.white.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isFocused ? Colors.white : Colors.white.withOpacity(0.18),
                      width: isFocused ? 1.8 : 0.8,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        detail.effectiveAllItemsLabel,
                        style: const TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(width: 2),
                      const Icon(Icons.chevron_right_rounded, size: 15, color: Colors.white),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
