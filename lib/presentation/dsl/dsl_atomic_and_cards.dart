import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_action_types.dart';
import 'dsl_clean_poster_card.dart';
import 'dsl_detail_and_episodes.dart';
import 'dsl_detail_resume_helper.dart';
import 'dsl_floating_capsule_shell.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_freeform_widgets.dart';
import 'dsl_hero_showcase.dart';
import 'dsl_immersive_hero_banner.dart';
import 'dsl_media_experience_widgets.dart';
import 'dsl_media_network_image.dart';
import 'dsl_modern_media_card.dart';
import 'dsl_poster_template_runtime.dart';
import 'dsl_v3_style_tokens.dart';

export 'dsl_action_types.dart' show DslActionCallback;

typedef DslNodeBuilder = Widget Function(
  DeepNodeDefinition node, {
  Map<String, dynamic>? item,
  int? index,
  List<Map<String, dynamic>>? siblingItems,
});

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

  static Widget buildNetworkOrPlaceholderImage(String src,
      {double ratio = 16 / 9,
      int memCacheWidth = 480,
      String? fallbackReferer}) {
    return buildDslNetworkOrPlaceholderImage(src,
        ratio: ratio,
        memCacheWidth: memCacheWidth,
        fallbackReferer: fallbackReferer);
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
    final tokens = DeepUiTokens.of(context);

    switch (node.type) {
      case 'Box':
        final boxContent = Container(
          padding: EdgeInsets.symmetric(horizontal: tokens.spaceMd + 4, vertical: tokens.spaceMd),
          decoration: BoxDecoration(
            color: tokens.surfaceSubtle,
            borderRadius: BorderRadius.circular(tokens.radiusCard),
            border: Border.all(color: tokens.borderSubtle, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: node.children
                .map((c) => buildChild(c, item: item, index: index))
                .toList(),
          ),
        );
        if (node.onClick.isEmpty) return boxContent;
        return TvFocusable(
          scaleMultiplier: 1.01,
          borderRadius: BorderRadius.circular(tokens.radiusCard),
          onTap: () => onTrigger(node.onClick, item: item, index: index),
          child: boxContent,
        );

      case 'Spacer':
        return SizedBox(
            height: double.tryParse('${props['size'] ?? 12}') ?? 12,
            width: double.tryParse('${props['size'] ?? 12}') ?? 12);

      case 'Row':
        final gap = double.tryParse(props['gap']?.toString() ?? '8') ?? 8;
        final isNarrow = DeepBreakpoints.isCompactWidth(MediaQuery.sizeOf(context).width);
        final isMobileViewport = DeepBreakpoints.ofContext(context) == DeepBreakpointTier.compact;
        Widget wrapBetweenNarrow() => SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: gap,
                runSpacing: gap,
                children: node.children
                    .map((c) => buildChild(c, item: item, index: index))
                    .toList(),
              ),
            );
        final builtRow = DslV3StyleTokens.buildFlexRowIfNeeded(
              children: node.children,
              props: {...props, ...node.style},
              gap: gap,
              renderChild: (c) => buildChild(c, item: item, index: index),
            ) ??
            ((props['justify'] == 'between' || props['justify'] == 'space-between') && node.children.length == 2
                ? (isNarrow
                    ? wrapBetweenNarrow()
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                            Flexible(
                                child: buildChild(node.children[0],
                                    item: item, index: index)),
                            Flexible(
                                child: buildChild(node.children[1],
                                    item: item, index: index))
                          ]))
                : Wrap(
                    alignment: props['justify'] == 'end'
                        ? WrapAlignment.end
                        : WrapAlignment.start,
                    spacing: gap,
                    runSpacing: gap,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: node.children
                        .map((c) => buildChild(c, item: item, index: index))
                        .toList(),
                  ));
        if (isMobileViewport && props['floatingTop'] == true) {
          return DslFloatingTopTag(child: builtRow);
        }
        if (isMobileViewport && props['safeTopOnFlat'] == true) {
          return Padding(
              padding: EdgeInsets.fromLTRB(
                  14, MediaQuery.viewPaddingOf(context).top + 8, 14, 0),
              child: builtRow);
        }
        return builtRow;

      case 'Column':
        return DslV3StyleTokens.buildColumn(
          children: node.children,
          props: props,
          boundedViewport: boundedViewport,
          overlayFloatingTop: DeepBreakpoints.isCompactWidth(MediaQuery.sizeOf(context).width),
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
                    built:
                        buildChild(node.children[i], item: item, index: index),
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
            child:
                buildNetworkOrPlaceholderImage(props['src']?.toString() ?? ''),
          ),
        );

      case 'QrCode':
        final qrData =
            '${props['data'] ?? props['text'] ?? boundData ?? ''}'.trim();
        final qrSize = (double.tryParse('${props['size'] ?? 184}') ?? 184)
            .clamp(72.0, 360.0);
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
                    ? Image.network(qrData,
                        width: qrSize, height: qrSize, fit: BoxFit.contain)
                    : QrImageView(
                        data: qrData,
                        size: qrSize,
                        backgroundColor: Colors.white))
                : const Icon(Icons.qr_code_2_rounded,
                    size: 56, color: Colors.black38),
          ),
        );

      case 'Text':
        final isMuted = props['tone'] == 'muted';
        final isBold = props['weight'] == 'bold';
        final isSemibold = props['weight'] == 'semibold' || isBold;
        final sz = switch ('${props['size'] ?? ''}') {
          '2xl' => 26.0,
          'xl' => 20.0,
          'lg' => 16.0,
          'xs' => 11.5,
          _ => 13.0
        };
        return Text(
          props['text']?.toString() ?? '',
          maxLines: int.tryParse(props['maxLines']?.toString() ?? '2') ?? 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: sz,
            fontWeight: isBold
                ? FontWeight.w900
                : (isSemibold ? FontWeight.w600 : FontWeight.w400),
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
          child: Text(props['text']?.toString() ?? '',
              style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.primary)),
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
        if (variant == 'custom-poster' || props['template'] != null) {
          return DslPosterTemplateRuntime.buildCustomPoster(
            context: context,
            node: node,
            props: props,
            record: item ?? const <String, dynamic>{},
            index: index ?? 0,
            onTrigger: onTrigger,
          );
        }
        if (variant == 'clean-poster' || variant == 'immersive-poster') {
          return DslCleanPosterCard(
              node: node,
              props: props,
              record: item ?? const <String, dynamic>{},
              index: index ?? 0,
              variant: variant,
              onTrigger: onTrigger);
        }
        if (props['showCornerRibbon'] == false) {
          return DslEditorialMediaCard(
              node: node,
              props: props,
              record: item ?? const <String, dynamic>{},
              index: index ?? 0,
              onTrigger: onTrigger);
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
            ? boundData
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        if (variant == 'immersive-backdrop') {
          return DslImmersiveHeroBanner(
              node: node,
              slides: slides,
              fullBleed: fullBleedHero,
              onTrigger: onTrigger);
        }
        if (variant == 'split-poster-card') {
          return DslSplitHeroBanner(
              node: node, slides: slides, onTrigger: onTrigger);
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
        final qpLabel = resumeHint != null && resumeHint.hasEpisode
            ? DslDetailResumeHelper.formatQuickPlayLabel(
                resumeEpisodeTitle: resumeHint.episodeTitle,
                resumeProgressSeconds: resumeHint.progressSeconds)
            : null;
        return DslDetailHeroHeader(
            props: props,
            fullBleed: fullBleedHero,
            onQuickPlayFirst: onQuickPlayFirst,
            quickPlayLabel: qpLabel,
            actionButtons: node.children
                .map((c) => buildChild(c, item: item, index: index))
                .toList());

      case 'EpisodeMatrix':
        final rawList = boundData is List && boundData.isNotEmpty
            ? boundData
            : (props['fallbackPlaylists'] is List
                ? props['fallbackPlaylists']
                : null);
        final playlists = rawList is List
            ? rawList
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        final rawPls = props['rawPlaylists'] is List
            ? (props['rawPlaylists'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        return DslEpisodeMatrixCard(
            node: node,
            playlists: playlists,
            rawPlaylists: rawPls,
            hideSourceTabs: props['hideSourceTabs'] == true,
            isLoading: loading,
            resumeEpisodeTitle: resumeHint?.episodeTitle,
            isPlayingActive: resumeHint?.isPlaying == true,
            onTrigger: onTrigger);

      case 'PosterMarquee':
      case 'FacetFilterSheet':
      case 'SeasonEpisodePicker':
        return DslMediaExperienceWidgets.build(
              context: context,
              type: node.type,
              props: props,
              boundData: boundData,
              onTrigger: onTrigger,
              onClick: node.onClick,
              onChange: node.onChange,
            ) ??
            const SizedBox.shrink();

      default:
        return const SizedBox.shrink();
    }
  }
}
