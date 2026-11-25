import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../tv_focusable_card.dart';
import 'poster_url_extractor.dart';

/// 电影与海报 Hero Banner 构建器 (HeroPosterBannerTile)
///
/// 负责将海阔/聚阅 X5 二级海报 WebView 与本地海报网页 URL 升级为原生大屏电影海报横幅。
class HeroPosterBannerTile {
  static String safeDecodePercent(String input) => PosterUrlExtractor.safeDecodePercent(input);

  static RuleItem? extractPosterItemFromWebUrl(RuleItem original, String rawUrl) =>
      PosterUrlExtractor.extractPosterItemFromWebUrl(original, rawUrl);

  /// 构建原生大屏高斯模糊电影海报横幅
  static Widget buildLargeHeroPosterBanner(BuildContext context, RuleItem item, VoidCallback onTap) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isWide = MediaQuery.of(context).size.width >= 640;

    final posterHeight = isWide ? 220.0 : 160.0;
    final coverWidth = isWide ? 140.0 : 105.0;
    final coverHeight = isWide ? 196.0 : 147.0;

    Widget content = TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.01,
      child: Container(
        height: posterHeight,
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.45 : 0.18),
              blurRadius: 16,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(child: _buildBlurredBackdrop(item, isDark)),
            _buildForegroundContent(context, item, isWide, coverWidth, coverHeight),
          ],
        ),
      ),
    );

    if (isWide) {
      content = Center(
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 1100), child: content),
      );
    }
    return content;
  }

  static Widget _buildBlurredBackdrop(RuleItem item, bool isDark) {
    final hasValidImg = item.img != null && item.img!.isNotEmpty && !item.img!.startsWith('hiker://');
    return Stack(
      fit: StackFit.expand,
      children: [
        hasValidImg
            ? ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 35, sigmaY: 35),
                child: Transform.scale(scale: 1.3, child: HikerImage(imageUrl: item.img, fit: BoxFit.cover)),
              )
            : Container(color: isDark ? Colors.black87 : Colors.blueGrey.shade900),
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Colors.black.withOpacity(0.70), Colors.black.withOpacity(0.88)],
            ),
          ),
        ),
      ],
    );
  }

  static Widget _buildForegroundContent(
    BuildContext context,
    RuleItem item,
    bool isWide,
    double coverWidth,
    double coverHeight,
  ) {
    final year = item.extra['year']?.toString() ?? '';
    final type = item.extra['type']?.toString() ?? '';
    final status = item.extra['status']?.toString() ?? '';
    final rawDesc = item.extra['rawDesc']?.toString().trim() ?? '';
    final displayDesc = rawDesc.isNotEmpty ? rawDesc : (item.desc ?? '');

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: isWide ? 20 : 12, vertical: isWide ? 14 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: Colors.white.withOpacity(0.15), width: 1),
              boxShadow: [
                BoxShadow(color: Colors.black.withOpacity(0.6), blurRadius: 12, offset: const Offset(0, 4)),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: coverWidth,
                height: coverHeight,
                child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
              ),
            ),
          ),
          SizedBox(width: isWide ? 20 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                HikerRichText(
                  text: item.title,
                  style: TextStyle(
                    fontSize: isWide ? 22 : 17,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                    letterSpacing: -0.3,
                    shadows: const [Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1))],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (status.isNotEmpty)
                      for (final st in status.split(RegExp(r'\s*[·•.]\s*')))
                        if (st.trim().isNotEmpty && st.trim() != year)
                          _buildPosterBadge(
                            context,
                            st.trim(),
                            isHighlight: st.contains('⭐') || st.contains('集') || st.contains('完结'),
                          ),
                    if (year.isNotEmpty && !status.contains(year)) _buildPosterBadge(context, year),
                    if (type.isNotEmpty) _buildPosterBadge(context, type),
                  ],
                ),
                if (displayDesc.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  HikerRichText(
                    text: displayDesc,
                    style: TextStyle(fontSize: isWide ? 13 : 11.5, color: Colors.white.withOpacity(0.82), height: 1.35),
                    maxLines: isWide ? 4 : 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildPosterBadge(BuildContext context, String text, {bool isHighlight = false}) {
    final cleanText = HikerRichText.getPlainText(text).trim();
    if (cleanText.isEmpty || cleanText.length > 15 || cleanText.contains('导演') || cleanText.contains('主演')) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: isHighlight ? theme.colorScheme.primary.withOpacity(0.85) : Colors.white.withOpacity(0.18),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isHighlight ? theme.colorScheme.primary : Colors.white.withOpacity(0.25),
          width: 0.6,
        ),
      ),
      child: Text(
        cleanText,
        style: TextStyle(fontSize: 11, fontWeight: isHighlight ? FontWeight.bold : FontWeight.w500, color: Colors.white),
      ),
    );
  }
}
