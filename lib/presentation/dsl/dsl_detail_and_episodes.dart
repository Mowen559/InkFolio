import 'dart:ui';
import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/hiker_rich_text.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';

/// 全通顶电影级详情幕布头部（使用超清防裂图 HikerImage + 20px 细腻底边过渡）
class DslDetailHeroHeader extends StatelessWidget {
  final Map<String, dynamic> props;
  final bool fullBleed;
  final VoidCallback? onQuickPlayFirst;

  const DslDetailHeroHeader({
    super.key,
    required this.props,
    this.fullBleed = false,
    this.onQuickPlayFirst,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isWide = MediaQuery.sizeOf(context).width >= 760;
    final topPad = fullBleed ? MediaQuery.of(context).viewPadding.top + 56.0 : 24.0;
    final cover = HikerImageUrl.promoteToUltraHd((props['cover'] ?? '').toString());
    final backdrop = HikerImageUrl.promoteToUltraHd((props['backdrop'] ?? '').toString());
    final bgImage = backdrop.isNotEmpty ? backdrop : cover;
    final referer = '${props['referer'] ?? ''}'.trim();
    final title = HikerRichText.getPlainText((props['title'] ?? '影片详情').toString());
    final desc = HikerRichText.getPlainText((props['description'] ?? '').toString());
    final year = (props['year'] ?? '').toString();
    final region = (props['region'] ?? '').toString();
    final genres = (props['genres'] ?? '').toString().trim();
    final tmdbMatched = props['tmdbMatched'] == true;
    final ratingNum = double.tryParse('${props['rating'] ?? 0}') ?? 0;
    final tags = [
      if (tmdbMatched) 'TMDB',
      if (year.isNotEmpty) year,
      if (region.isNotEmpty) region,
      if (genres.isNotEmpty) genres,
      if (ratingNum > 0) '★ ${ratingNum.toStringAsFixed(1)}',
    ];

    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: fullBleed ? BorderRadius.zero : BorderRadius.circular(24),
        color: const Color(0xFF0E111B),
      ),
      child: Stack(
        children: [
          if (bgImage.isNotEmpty)
            Positioned.fill(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: backdrop.isNotEmpty ? 14 : 32, sigmaY: backdrop.isNotEmpty ? 14 : 32),
                child: Transform.scale(
                  scale: 1.15,
                  child: Opacity(opacity: backdrop.isNotEmpty ? 0.62 : 0.48, child: HikerImage(imageUrl: bgImage, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null)),
                ),
              ),
            ),
          const Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xA8090C14), Color(0xD80D101B)],
                ),
              ),
            ),
          ),
          if (fullBleed)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: isDark ? 42 : 16,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [theme.scaffoldBackgroundColor, theme.scaffoldBackgroundColor.withOpacity(0.0)],
                  ),
                ),
              ),
            ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1320),
              child: Padding(
                padding: EdgeInsets.fromLTRB(isWide ? 32 : 20, topPad, isWide ? 32 : 20, 32),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (cover.isNotEmpty) ...[
                      Container(
                        width: isWide ? 156 : 112,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white.withOpacity(0.22)),
                          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.5), blurRadius: 22, offset: const Offset(0, 10))],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: AspectRatio(aspectRatio: 3 / 4, child: HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null)),
                      ),
                      SizedBox(width: isWide ? 28 : 18),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: TextStyle(color: Colors.white, fontSize: isWide ? 28 : 21, fontWeight: FontWeight.w800, letterSpacing: -0.3),
                          ),
                          if (tags.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                for (final t in tags)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withOpacity(0.14),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: Colors.white.withOpacity(0.18)),
                                    ),
                                    child: Text(t, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w600)),
                                  ),
                              ],
                            ),
                          ],
                          if (desc.isNotEmpty) ...[
                            const SizedBox(height: 14),
                            Text(
                              desc,
                              maxLines: 4,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: Colors.white.withOpacity(0.84), fontSize: 13.5, height: 1.58),
                            ),
                          ],
                          if (onQuickPlayFirst != null) ...[
                            const SizedBox(height: 18),
                            TvFocusable(
                              scaleMultiplier: 1.05,
                              borderRadius: BorderRadius.circular(999),
                              onTap: onQuickPlayFirst,
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(999),
                                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.3), blurRadius: 12, offset: const Offset(0, 4))],
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.play_arrow_rounded, color: Color(0xFF0E111B), size: 20),
                                    SizedBox(width: 5),
                                    Text('立即播放正片', style: TextStyle(color: Color(0xFF0E111B), fontSize: 13.5, fontWeight: FontWeight.w800)),
                                  ],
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
          ),
        ],
      ),
    );
  }
}

/// 精致石板质感选集矩阵卡片（原生收敛模式下自动合并同类线路并支持一键切回全部原线、TV 首集自动获焦与正/倒序切换）
class DslEpisodeMatrixCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final List<Map<String, dynamic>> playlists;
  final List<Map<String, dynamic>> rawPlaylists;
  final bool hideSourceTabs;
  final DslActionCallback onTrigger;

  const DslEpisodeMatrixCard({
    super.key,
    required this.node,
    required this.playlists,
    this.rawPlaylists = const [],
    this.hideSourceTabs = false,
    required this.onTrigger,
  });

  @override
  State<DslEpisodeMatrixCard> createState() => _DslEpisodeMatrixCardState();
}

class _DslEpisodeMatrixCardState extends State<DslEpisodeMatrixCard> {
  int _lineIdx = 0;
  bool _reversed = false;
  bool _showRawLines = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final hasRawLines = widget.rawPlaylists.length > 1;
    final activePlaylists = (_showRawLines && hasRawLines) ? widget.rawPlaylists : widget.playlists;

    if (activePlaylists.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06), width: 0.8),
        ),
        child: Row(
          children: [
            SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: theme.colorScheme.primary)),
            const SizedBox(width: 10),
            Text('正在加载剧集...', style: TextStyle(fontSize: 13, color: theme.hintColor)),
          ],
        ),
      );
    }

    final safeIdx = _lineIdx.clamp(0, activePlaylists.length - 1);
    final activeLine = activePlaylists[safeIdx];
    final rawEps = (activeLine['episodes'] is List)
        ? (activeLine['episodes'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];
    final episodes = _reversed ? rawEps.reversed.toList() : rawEps;
    final width = MediaQuery.sizeOf(context).width;
    final crossCount = width >= 1100 ? 8 : (width >= 760 ? 6 : 3);
    final showLineTabs = activePlaylists.length > 1 && !widget.hideSourceTabs && activeLine['unified'] != true;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06), width: 0.8),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(isDark ? 0.25 : 0.04), blurRadius: 14, offset: const Offset(0, 4))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showLineTabs || hasRawLines || rawEps.length > 1) ...[
            Row(
              children: [
                if (showLineTabs)
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < activePlaylists.length; i++)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: TvFocusable(
                                scaleMultiplier: 1.05,
                                borderRadius: BorderRadius.circular(20),
                                onTap: () => setState(() => _lineIdx = i),
                                builder: (_, isFocused) => Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: i == safeIdx
                                        ? theme.colorScheme.primary
                                        : (isFocused
                                            ? theme.colorScheme.primary.withOpacity(0.14)
                                            : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9))),
                                    borderRadius: BorderRadius.circular(20),
                                  ),
                                  child: Text(
                                    (activePlaylists[i]['sourceName'] ?? activePlaylists[i]['name'] ?? '线路 ${i + 1}').toString(),
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: i == safeIdx ? Colors.white : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155)),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                else
                  Expanded(
                    child: Text(
                      hasRawLines ? '选集 · 已收敛 ${widget.rawPlaylists.length} 路共 ${rawEps.length} 集' : '选集 · 共 ${rawEps.length} 集',
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
                    ),
                  ),
                if (hasRawLines) ...[
                  TvFocusable(
                    scaleMultiplier: 1.04,
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => setState(() {
                      _showRawLines = !_showRawLines;
                      _lineIdx = 0;
                    }),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6.5),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        _showRawLines ? '收敛线路' : '查看 ${widget.rawPlaylists.length} 线',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.primary),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                if (rawEps.length > 1)
                  TvFocusable(
                    scaleMultiplier: 1.04,
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => setState(() => _reversed = !_reversed),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_reversed ? Icons.south_rounded : Icons.north_rounded, size: 14, color: theme.colorScheme.primary),
                          const SizedBox(width: 4),
                          Text(_reversed ? '倒序' : '正序', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: theme.colorScheme.primary)),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
          ],
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: episodes.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossCount,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 2.65,
            ),
            itemBuilder: (_, idx) {
              final ep = episodes[idx];
              return TvFocusable(
                autoFocus: isTv && idx == 0,
                scaleMultiplier: 1.05,
                borderRadius: BorderRadius.circular(12),
                onTap: () => widget.onTrigger(widget.node.onClick, item: ep, index: idx),
                builder: (_, isFocused) => AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  alignment: Alignment.center,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: isFocused ? theme.colorScheme.primary : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC)),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: isFocused ? theme.colorScheme.primary : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                      width: 0.9,
                    ),
                  ),
                  child: Text(
                    (ep['name'] ?? '第 ${idx + 1} 集').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: isFocused ? FontWeight.w700 : FontWeight.w500,
                      color: isFocused ? Colors.white : (isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B)),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
