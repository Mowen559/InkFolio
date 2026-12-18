import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_clean_poster_card.dart';
import 'dsl_detail_and_episodes.dart';
import 'dsl_detail_resume_helper.dart';
import 'dsl_floating_capsule_shell.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_freeform_widgets.dart';
import 'dsl_hero_overlays.dart';
import 'dsl_hero_showcase.dart';
import 'dsl_immersive_hero_banner.dart';
import 'dsl_v3_style_tokens.dart';

typedef DslActionCallback = void Function(
  List<Map<String, dynamic>> actions, {
  Map<String, dynamic>? item,
  int? index,
  Map<String, dynamic>? event,
});

typedef DslNodeBuilder = Widget Function(
  DeepNodeDefinition node, {
  Map<String, dynamic>? item,
  int? index,
  List<Map<String, dynamic>>? siblingItems,
});

/// 旗舰高定海报卡（对齐 MovieCardTile 细腻 0.8px 描边 + HikerImage 超清直连防裂图 + 悬停/TV寻焦微动效）
class DslModernMediaCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final String variant;
  final DslActionCallback onTrigger;

  const DslModernMediaCard({
    super.key,
    required this.node,
    required this.props,
    required this.record,
    required this.index,
    required this.variant,
    required this.onTrigger,
  });

  @override
  State<DslModernMediaCard> createState() => _DslModernMediaCardState();
}

class _DslModernMediaCardState extends State<DslModernMediaCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rec = widget.record;
    final title = (widget.props['title'] ?? rec['title'] ?? rec['name'] ?? '未命名').toString();
    final cover = HikerImageUrl.promoteToUltraHd((widget.props['cover'] ?? rec['cover'] ?? rec['pic'] ?? '').toString());
    final badge = (widget.props['badge'] ?? rec['badge'] ?? '').toString();
    final subtitle = (widget.props['subtitle'] ?? rec['subtitle'] ?? '').toString();
    final rating = double.tryParse('${widget.props['rating'] ?? rec['rating'] ?? 0}') ?? 0;
    final referer = '${widget.props['referer'] ?? rec['referer'] ?? ''}'.trim();
    final (rTop, rSub, rColors) = DslHeroShowcaseDock.resolveCornerRibbon(rec, widget.index);

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          scaleMultiplier: 1.045,
          borderRadius: BorderRadius.circular(12),
          showFocusBorder: false,
          onTap: () => widget.onTrigger(widget.node.onClick, item: rec, index: widget.index),
          builder: (_, isFocused) {
            final active = _hovered || isFocused;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    transform: Matrix4.translationValues(0, active ? -4 : 0, 0),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: isFocused
                            ? theme.colorScheme.primary
                            : (_hovered
                                ? theme.colorScheme.primary.withOpacity(0.6)
                                : (isDark ? Colors.white.withOpacity(0.10) : Colors.black.withOpacity(0.06))),
                        width: isFocused ? 2.2 : (_hovered ? 1.4 : 0.8),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(active ? (isDark ? 0.45 : 0.14) : (isDark ? 0.24 : 0.05)),
                          blurRadius: active ? 18 : 8,
                          offset: Offset(0, active ? 7 : 2.5),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: active ? 1.05 : 1.0,
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          child: DslAtomicAndCards.buildNetworkOrPlaceholderImage(
                            cover,
                            ratio: 0.72,
                            fallbackReferer: referer.isNotEmpty ? referer : null,
                          ),
                        ),
                        // 左上角优酷式热度/高分角标
                        Positioned(
                          top: 0,
                          left: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 3),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: rColors, begin: Alignment.topLeft, end: Alignment.bottomRight),
                              borderRadius: const BorderRadius.only(bottomRight: Radius.circular(8)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(rTop, style: const TextStyle(color: Colors.white, fontSize: 9.5, fontWeight: FontWeight.w700, height: 1.1)),
                                if (rSub != null)
                                  Text(rSub, style: const TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w900, height: 1.1)),
                              ],
                            ),
                          ),
                        ),
                        if (rating > 0 && rating < 8.0)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 2),
                              decoration: BoxDecoration(color: Colors.black.withOpacity(0.55), borderRadius: BorderRadius.circular(5)),
                              child: Text(rating.toStringAsFixed(1), style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 10, fontWeight: FontWeight.w800)),
                            ),
                          ),
                        if (badge.isNotEmpty)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(8, 22, 8, 6),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [Colors.black.withOpacity(0.86), Colors.black.withOpacity(0.35), Colors.transparent],
                                ),
                              ),
                              alignment: Alignment.bottomLeft,
                              child: Text(
                                badge,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: Color(0xFFE5E7EB), fontSize: 10.5, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        AnimatedOpacity(
                          opacity: active ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 160),
                          child: Container(
                            color: Colors.black.withOpacity(0.18),
                            alignment: Alignment.center,
                            child: Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.92),
                                shape: BoxShape.circle,
                                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 12)],
                              ),
                              child: const Icon(Icons.play_arrow_rounded, color: Color(0xFF0E111B), size: 25),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                          color: active ? (isDark ? Colors.white : theme.colorScheme.primary) : theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle.isNotEmpty ? subtitle : (badge.isNotEmpty ? badge : '精选热映'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                      ),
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
}

class DslAtomicAndCards {
  static double parseAspectRatio(String? raw, [double fallback = 16 / 9]) {
    switch (raw) {
      case '3:4':
        return 3 / 4;
      case '1:1':
        return 1.0;
      case '21:9':
        return 21 / 9;
      case '16:9':
        return 16 / 9;
      default:
        return fallback;
    }
  }

  static Widget buildNetworkOrPlaceholderImage(String src, {double ratio = 16 / 9, int memCacheWidth = 480, String? fallbackReferer}) {
    if (src.trim().isEmpty) {
      return Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF1E2436), Color(0xFF121622)]),
        ),
        alignment: Alignment.center,
        child: const Icon(Icons.movie_filter_rounded, size: 28, color: Colors.white38),
      );
    }
    return HikerImage(
      imageUrl: HikerImageUrl.promoteToUltraHd(src),
      fit: BoxFit.cover,
      fallbackReferer: fallbackReferer,
    );
  }

  static Widget buildAtomicOrCard({
    required BuildContext context,
    required DeepNodeDefinition node,
    required Map<String, dynamic> props,
    required dynamic boundData,
    required String variant,
    bool fullBleedHero = false,
    bool loading = true,
    bool boundedViewport = false,
    FocusNode? stageFocusNode,
    VoidCallback? onJumpLeftSidebar,
    VoidCallback? onQuickPlayFirst,
    DslDetailResumeHint? resumeHint,
    Map<String, dynamic>? item,
    int? index,
    required DslActionCallback onTrigger,
    required DslNodeBuilder buildChild,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    switch (node.type) {
      case 'Box':
        final boxContent = Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B).withOpacity(0.65) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0), width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: node.children.map((c) => buildChild(c, item: item, index: index)).toList(),
          ),
        );
        if (node.onClick.isEmpty) return boxContent;
        return TvFocusable(
          scaleMultiplier: 1.01,
          borderRadius: BorderRadius.circular(14),
          onTap: () => onTrigger(node.onClick, item: item, index: index),
          child: boxContent,
        );

      case 'Spacer':
        return SizedBox(height: double.tryParse('${props['size'] ?? 12}') ?? 12, width: double.tryParse('${props['size'] ?? 12}') ?? 12);

      case 'Row':
        final gap = double.tryParse(props['gap']?.toString() ?? '8') ?? 8;
        final isNarrow = MediaQuery.sizeOf(context).width < 600;
        final isMobileViewport = MediaQuery.sizeOf(context).width < 720;
        Widget wrapBetweenNarrow() => SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: gap,
                runSpacing: gap,
                children: node.children.map((c) => buildChild(c, item: item, index: index)).toList(),
              ),
            );
        final builtRow = DslV3StyleTokens.buildFlexRowIfNeeded(
              children: node.children,
              props: {...props, ...node.style},
              gap: gap,
              renderChild: (c) => buildChild(c, item: item, index: index),
            ) ??
            (props['justify'] == 'between' && node.children.length == 2
                ? (isNarrow
                    ? wrapBetweenNarrow()
                    : Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: buildChild(node.children[0], item: item, index: index)), Flexible(child: buildChild(node.children[1], item: item, index: index))]))
                : Wrap(
                    alignment: props['justify'] == 'end' ? WrapAlignment.end : WrapAlignment.start,
                    spacing: gap,
                    runSpacing: gap,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: node.children.map((c) => buildChild(c, item: item, index: index)).toList(),
                  ));
        if (isMobileViewport && props['floatingTop'] == true) return DslFloatingTopTag(child: builtRow);
        if (isMobileViewport && props['safeTopOnFlat'] == true) {
          return Padding(padding: EdgeInsets.fromLTRB(14, MediaQuery.viewPaddingOf(context).top + 8, 14, 0), child: builtRow);
        }
        return builtRow;

      case 'Column':
        return DslV3StyleTokens.buildColumn(
          children: node.children,
          props: props,
          boundedViewport: boundedViewport,
          overlayFloatingTop: MediaQuery.sizeOf(context).width < 720,
          renderChild: (c) => buildChild(c, item: item, index: index),
        );

      case 'Stack':
        final ratio = parseAspectRatio(props['ratio']?.toString());
        final align = '${props['align'] ?? 'topLeft'}';
        final inset = double.tryParse('${props['inset'] ?? 8}') ?? 8;
        return ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: AspectRatio(
            aspectRatio: ratio,
            child: Stack(
              fit: StackFit.expand,
              children: [
                for (var i = 0; i < node.children.length; i++)
                  DslV3StyleTokens.buildAnchoredStackChild(
                    child: node.children[i],
                    index: i,
                    defaultAlign: align,
                    inset: inset,
                    built: buildChild(node.children[i], item: item, index: index),
                  ),
              ],
            ),
          ),
        );

      case 'Image':
        return ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: AspectRatio(
            aspectRatio: parseAspectRatio(props['ratio']?.toString()),
            child: buildNetworkOrPlaceholderImage(props['src']?.toString() ?? ''),
          ),
        );

      case 'QrCode':
        final qrData = '${props['data'] ?? props['text'] ?? boundData ?? ''}'.trim();
        final qrSize = (double.tryParse('${props['size'] ?? 184}') ?? 184).clamp(72.0, 360.0);
        return Center(
          child: Container(
            width: qrSize + 20,
            height: qrSize + 20,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.dividerColor.withOpacity(0.45)),
            ),
            alignment: Alignment.center,
            child: qrData.isNotEmpty
                ? (qrData.contains('passport.baidu.com/v2/api/qrcode')
                    ? Image.network(qrData, width: qrSize, height: qrSize, fit: BoxFit.contain)
                    : QrImageView(data: qrData, size: qrSize, backgroundColor: Colors.white))
                : const Icon(Icons.qr_code_2_rounded, size: 56, color: Colors.black38),
          ),
        );

      case 'Text':
        final isMuted = props['tone'] == 'muted';
        final isBold = props['weight'] == 'bold';
        final isSemibold = props['weight'] == 'semibold' || isBold;
        final sz = switch ('${props['size'] ?? ''}') { '2xl' => 26.0, 'xl' => 20.0, 'lg' => 16.0, 'xs' => 11.5, _ => 13.0 };
        return Text(
          props['text']?.toString() ?? '',
          maxLines: int.tryParse(props['maxLines']?.toString() ?? '2') ?? 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: sz,
            fontWeight: isBold ? FontWeight.w900 : (isSemibold ? FontWeight.w600 : FontWeight.w400),
            color: isMuted ? theme.hintColor : theme.colorScheme.onSurface,
          ),
        );

      case 'Badge':
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withOpacity(0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(props['text']?.toString() ?? '', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
        );

      case 'IconButton':
      case 'ActionButton':
        return DslActionIconButton(
          node: node,
          props: props,
          variant: variant,
          item: item,
          index: index,
          onTrigger: onTrigger,
        );

      case 'MediaCard':
        if (variant == 'clean-poster') return DslCleanPosterCard(node: node, props: props, record: item ?? const <String, dynamic>{}, index: index ?? 0, onTrigger: onTrigger);
        if (props['showCornerRibbon'] == false) {
          return DslEditorialMediaCard(node: node, props: props, record: item ?? const <String, dynamic>{}, index: index ?? 0, onTrigger: onTrigger);
        }
        return DslModernMediaCard(
          node: node,
          props: props,
          record: item ?? const <String, dynamic>{},
          index: index ?? 0,
          variant: variant,
          onTrigger: onTrigger,
        );

      case 'HeroBanner':
        final slides = boundData is List
            ? boundData.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        if (variant == 'immersive-backdrop') return DslImmersiveHeroBanner(node: node, slides: slides, fullBleed: fullBleedHero, onTrigger: onTrigger);
        if (variant == 'split-poster-card') {
          return DslSplitHeroBanner(node: node, slides: slides, onTrigger: onTrigger);
        }
        return DslHeroShowcase(
          node: node,
          slides: slides,
          variant: variant,
          fullBleed: fullBleedHero,
          loading: loading,
          stageFocusNode: stageFocusNode,
          onJumpLeftSidebar: onJumpLeftSidebar,
          onTrigger: onTrigger,
        );

      case 'DetailHeader':
        final qpLabel = resumeHint != null && resumeHint.hasEpisode ? DslDetailResumeHelper.formatQuickPlayLabel(resumeEpisodeTitle: resumeHint.episodeTitle, resumeProgressSeconds: resumeHint.progressSeconds) : null;
        return DslDetailHeroHeader(props: props, fullBleed: fullBleedHero, onQuickPlayFirst: onQuickPlayFirst, quickPlayLabel: qpLabel, actionButtons: node.children.map((c) => buildChild(c, item: item, index: index)).toList());

      case 'EpisodeMatrix':
        final rawList = boundData is List && boundData.isNotEmpty ? boundData : (props['fallbackPlaylists'] is List ? props['fallbackPlaylists'] : null);
        final playlists = rawList is List ? rawList.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const <Map<String, dynamic>>[];
        final rawPls = props['rawPlaylists'] is List ? (props['rawPlaylists'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const <Map<String, dynamic>>[];
        return DslEpisodeMatrixCard(node: node, playlists: playlists, rawPlaylists: rawPls, hideSourceTabs: props['hideSourceTabs'] == true, isLoading: loading, resumeEpisodeTitle: resumeHint?.episodeTitle, isPlayingActive: resumeHint?.isPlaying == true, onTrigger: onTrigger);

      default:
        return const SizedBox.shrink();
    }
  }
}
