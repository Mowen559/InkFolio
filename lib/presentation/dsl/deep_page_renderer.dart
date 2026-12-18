import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../core/device/device_profile.dart';
import '../../core/dsl/dsl_action_condition_helper.dart';
import '../../core/dsl/dsl_block_ref_resolver.dart';
import '../../core/dsl/dsl_expression_and_extractors.dart';
import '../../core/dsl/dsl_v3_action_helper.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../core/together/together_room_service.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../toolkits/dsl_capability_providers_panel.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_cinema_sidebar.dart';
import 'dsl_controls_and_host.dart';
import 'dsl_detail_credits_and_reviews.dart';
import 'dsl_detail_resume_helper.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_form_widgets.dart';
import 'dsl_freeform_widgets.dart';
import 'dsl_shell_widgets.dart';
import 'dsl_v3_controls_builder.dart';
import 'dsl_v3_style_tokens.dart';
import 'dsl_v3_widgets.dart';

export 'dsl_controls_and_host.dart' show DeepAppHostPage;

part 'dsl_freeform_builder_part.dart';
part 'dsl_sliver_builder_part.dart';

class DeepPageRenderer extends StatefulWidget {
  final DeepAppPackage pkg;
  final DeepNodeDefinition root;
  final Map<String, dynamic> state;
  final Map<String, dynamic> appState;
  final Map<String, dynamic> route;
  final Map<String, dynamic> form;
  final bool loading;
  final bool loadingMore;
  final bool hasMore;
  final bool autoInfiniteScroll;
  final bool immersiveTopBleed;
  final ScrollController? scrollController;
  final Future<void> Function()? onRefresh;
  final VoidCallback? onReachBottom;
  final void Function(String field, dynamic value)? onFormChanged;
  final DslPipelineQueryCallback? onQueryPipeline;
  final DslActionCallback onTriggerActions;
  final DslWebEmbedRegistry? webRegistry;

  const DeepPageRenderer({
    super.key,
    required this.pkg,
    required this.root,
    required this.state,
    this.appState = const {},
    this.route = const {},
    this.form = const {},
    this.loading = false,
    this.loadingMore = false,
    this.hasMore = true,
    this.autoInfiniteScroll = false,
    this.immersiveTopBleed = false,
    this.scrollController,
    this.onRefresh,
    this.onReachBottom,
    this.onFormChanged,
    this.onQueryPipeline,
    required this.onTriggerActions,
    this.webRegistry,
  });

  @override
  State<DeepPageRenderer> createState() => _DeepPageRendererState();
}

class _DeepPageRendererState extends State<DeepPageRenderer> {
  final FocusNode _heroStageFocus = FocusNode();
  final List<FocusNode> _sidebarFocusNodes = [];

  @override
  void dispose() {
    _heroStageFocus.dispose();
    for (final n in _sidebarFocusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  void _syncSidebarNodes(int len) {
    while (_sidebarFocusNodes.length < len) {
      _sidebarFocusNodes.add(FocusNode());
    }
    while (_sidebarFocusNodes.length > len) {
      _sidebarFocusNodes.removeLast().dispose();
    }
  }

  void _focusSelectedSidebar(List<Map<dynamic, dynamic>> cats, String activeVal) {
    if (_sidebarFocusNodes.isEmpty) return;
    var idx = cats.indexWhere((c) => '${c['value'] ?? ''}' == activeVal);
    if (idx < 0 || idx >= _sidebarFocusNodes.length) idx = 0;
    _sidebarFocusNodes[idx].requestFocus();
  }

  Map<String, dynamic> _scope({Map<String, dynamic>? item, int? index, Map<String, dynamic>? compProps}) => {
        if (compProps == null) ...{
          'state': widget.state,
          'appState': widget.appState,
          'route': widget.route,
          if (!widget.pkg.isStrictContract) 'params': widget.route,
          'form': widget.form,
          'room': TogetherRoomService.instance.toSnapshotMap(),
          'env': DslV3StyleTokens.buildEnvScope(context),
        },
        if (compProps != null) 'props': compProps,
        if (item != null) 'item': item,
        if (index != null) 'index': index,
      };

  Map<String, dynamic> _resolveProps(DeepNodeDefinition node, {Map<String, dynamic>? item, int? index, Map<String, dynamic>? compProps}) {
    final evaluated = DslExpressionAndExtractors.evaluate(node.props, _scope(item: item, index: index, compProps: compProps));
    return evaluated is Map ? Map<String, dynamic>.from(evaluated) : const {};
  }

  dynamic _resolveBind(DeepNodeDefinition node, {Map<String, dynamic>? item, int? index, Map<String, dynamic>? compProps}) {
    final raw = node.bind?.trim();
    if (raw == null || raw.isEmpty) return null;
    final scope = _scope(item: item, index: index, compProps: compProps);
    if (!raw.contains(r'${') &&
        (raw.startsWith('state.') || raw.startsWith('appState.') || raw.startsWith('route.') ||
            (!widget.pkg.isStrictContract && raw.startsWith('params.')) ||
            raw.startsWith('props.') || raw.startsWith('item.') || raw.startsWith('form.') || raw.startsWith('room.'))) {
      return DslExpressionAndExtractors.readPath(scope, raw);
    }
    return DslExpressionAndExtractors.evaluate(raw, scope);
  }

  Widget _constrainWidth(BuildContext context, Widget child, {double bottomGap = 14}) {
    final hPad = MediaQuery.sizeOf(context).width >= 760 ? 28.0 : 16.0;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1520),
        child: Padding(padding: EdgeInsets.fromLTRB(hPad, 0, hPad, bottomGap), child: child),
      ),
    );
  }

  Widget _buildSectionHeader(
    BuildContext context,
    Map<String, dynamic> props, {
    Widget? trailingWidget,
    VoidCallback? onTrailingTap,
  }) =>
      buildDslSectionHeaderWidget(context, props, trailingWidget: trailingWidget, onTrailingTap: onTrailingTap);

  VoidCallback? _resolveQuickPlayFirst(DeepNodeDefinition tree) {
    final target = DslDetailResumeHelper.findQuickPlayTarget(
      root: tree,
      state: widget.state,
      resolvePlaylists: (n) {
        final rawBound = _resolveBind(n);
        return (rawBound is List && rawBound.isNotEmpty) ? rawBound : _resolveProps(n)['fallbackPlaylists'];
      },
    );
    if (target == null) return null;
    return () => widget.onTriggerActions(
          target.epNode.onClick,
          item: target.episode,
          index: target.episodeIndex,
          event: {if (target.progressSeconds > 0) 'initialProgress': target.progressSeconds},
        );
  }

  int _renderNodeCount = 0;

  Widget _buildBoxWidget(
    BuildContext context,
    DeepNodeDefinition node, {
    bool fullBleedHero = false,
    bool boundedViewport = false,
    FocusNode? stageFocusNode,
    VoidCallback? onJumpLeftSidebar,
    VoidCallback? onQuickPlayFirst,
    Map<String, dynamic>? item,
    int? index,
    List<Map<String, dynamic>>? siblingItems,
    Map<String, dynamic>? compProps,
    List<DeepNodeDefinition>? slotChildren,
    Map<String, List<Map<String, dynamic>>>? compEvents,
    int componentDepth = 0,
  }) {
    _renderNodeCount += 1;
    if (_renderNodeCount > DslV3ControlsBuilder.maxRenderNodes) {
      return _renderNodeCount == DslV3ControlsBuilder.maxRenderNodes + 1
          ? const DslV3TruncationBanner(text: '页面展开节点已触及渲染上限 2000，超出部分已安全截断。')
          : const SizedBox.shrink();
    }
    final exprScope = _scope(item: item, index: index, compProps: compProps);
    if (widget.autoInfiniteScroll && node.type == 'Pagination') return const SizedBox.shrink();
    if (node.visibleWhen != null && !DslActionConditionHelper.matches(node.visibleWhen, exprScope)) {
      return const SizedBox.shrink();
    }
    if (node.type == 'BlockRef') {
      final expanded = resolveDslBlockRefNode(node);
      if (expanded != null) {
        return _buildBoxWidget(context, expanded, fullBleedHero: fullBleedHero, stageFocusNode: stageFocusNode, onJumpLeftSidebar: onJumpLeftSidebar, onQuickPlayFirst: onQuickPlayFirst, item: item, index: index, compProps: compProps, slotChildren: slotChildren, compEvents: compEvents, componentDepth: componentDepth);
      }
    }
    final customOrSlot = DslV3ControlsBuilder.buildCustomOrSlot(
      context: context, pkg: widget.pkg, node: node, outerScope: _scope(item: item, index: index),
      componentDepth: componentDepth, slotChildren: slotChildren, compEvents: compEvents ?? node.events,
      evalFn: DslExpressionAndExtractors.evaluate,
      renderScoped: (nextNode, {compProps, slotChildren, compEvents, componentDepth = 0}) => _buildBoxWidget(
        context, nextNode, boundedViewport: boundedViewport, item: item, index: index, siblingItems: siblingItems,
        compProps: compProps, slotChildren: slotChildren, compEvents: compEvents, componentDepth: componentDepth,
      ),
    );
    if (customOrSlot != null) return customOrSlot;
    final props = _resolveProps(node, item: item, index: index, compProps: compProps);
    final bound = _resolveBind(node, item: item, index: index, compProps: compProps);
    final variant = node.variant ?? 'default';

    void scopedTrigger(List<Map<String, dynamic>> acts, {Map<String, dynamic>? item, int? index, Map<String, dynamic>? event}) {
      final resolved = DslV3ActionHelper.resolveEmittedEvents(acts, compEvents ?? node.events);
      if (resolved.isNotEmpty) {
        widget.onTriggerActions(resolved, item: item, index: index, event: {...?event, if (siblingItems != null && event?['__siblingItems'] == null) '__siblingItems': siblingItems});
      }
    }
    Widget scopedChild(DeepNodeDefinition c, {Map<String, dynamic>? item, int? index, List<Map<String, dynamic>>? siblingItems}) =>
        _buildBoxWidget(context, c, boundedViewport: boundedViewport, item: item, index: index, siblingItems: siblingItems, compProps: compProps, slotChildren: slotChildren, compEvents: compEvents, componentDepth: componentDepth);

    Widget wrapStyle(Widget built) => node.style.isEmpty ? built : DslV3StyleTokens.wrapNodeStyle(context, node.style, built);

    final v3Widget = DslV3ControlsBuilder.buildIfMatched(
      node: node, props: props, bound: bound, exprScope: exprScope,
      buildChild: scopedChild, onTrigger: scopedTrigger,
      webRegistry: widget.webRegistry, boundedViewport: boundedViewport,
      item: item, index: index,
    );
    if (v3Widget != null) return wrapStyle(v3Widget);

    switch (node.type) {
      case 'FilterBar':
        final opts = props['options'] is List ? (props['options'] as List).whereType<Map>().toList() : const <Map>[];
        return DslModernFilterStrip(
          options: opts,
          activeValue: props['activeValue']?.toString() ?? '',
          variant: variant,
          onSelect: (val, label) => widget.onTriggerActions(node.onChange, event: {'value': val, 'label': label}),
        );

      case 'SearchBar':
        return DslModernSearchBox(
          initialText: props['defaultValue']?.toString() ?? '',
          placeholder: props['placeholder']?.toString() ?? '聚合搜索剧名、电影、演员...',
          appId: widget.pkg.id,
          showHistory: props['showHistory'] != false,
          suggestPipeline: props['suggestPipeline']?.toString() ?? '',
          hotSearchPipeline: props['hotSearchPipeline']?.toString() ?? '',
          onQueryPipeline: widget.onQueryPipeline,
          onSubmit: (kw) => widget.onTriggerActions(node.onSubmit, event: {'keyword': kw, 'value': kw}),
        );

      case 'DataList':
        return _buildDataListWidget(context, node, props, bound, variant);

      case 'Section':
      case 'Page':
        if (props['hideWhenEmpty'] == true && node.children.isNotEmpty) {
          final hasBoundData = node.children.any((c) {
            final b = _resolveBind(c, item: item, index: index);
            return b is List && b.isNotEmpty;
          });
          if (!hasBoundData) return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            buildDslSectionHeaderWidget(
              context,
              props,
              variant: variant,
              onTrailingTap: node.onClick.isNotEmpty ? () => widget.onTriggerActions(node.onClick, item: item, index: index) : null,
            ),
            for (final child in node.children)
              if (!(widget.autoInfiniteScroll && child.type == 'Pagination'))
                Padding(padding: const EdgeInsets.only(bottom: 12), child: scopedChild(child, item: item, index: index)),
          ],
        );

      default:
        final freeform = _buildFreeformNodeIfMatched(
          context,
          node,
          props,
          bound,
          stageFocusNode: stageFocusNode,
          boundedViewport: boundedViewport,
          item: item,
          index: index,
          siblingItems: siblingItems,
        );
        if (freeform != null) return wrapStyle(freeform);
        return wrapStyle(DslAtomicAndCards.buildAtomicOrCard(
          context: context,
          node: node,
          props: props,
          boundData: bound,
          variant: variant,
          fullBleedHero: fullBleedHero,
          loading: widget.loading,
          boundedViewport: boundedViewport,
          stageFocusNode: stageFocusNode,
          onJumpLeftSidebar: onJumpLeftSidebar,
          onQuickPlayFirst: onQuickPlayFirst,
          resumeHint: DslDetailResumeHelper.readHintFromState(widget.state),
          item: item,
          index: index,
          onTrigger: scopedTrigger,
          buildChild: scopedChild,
        ));
    }
  }

  @override
  Widget build(BuildContext context) {
    _renderNodeCount = 0;
    final mobileTree = widget.pkg.resolveMobileNode(widget.root);
    final isFreeformShell = mobileTree.type == 'SidebarShell' || widget.pkg.isAppShell;
    final isCinema = widget.pkg.styleRecipe.preset == 'cinema' && !isFreeformShell;

    return Theme(
      data: DslV3StyleTokens.applyBrandAccent(Theme.of(context), widget.pkg.styleRecipe.brandAccent),
      child: DslCinemaThemeScope(
        enabled: isCinema,
        child: DslEditorialThemeScope(
        surfaceMode: widget.pkg.styleRecipe.surfaceMode,
        enabled: !isCinema,
        child: DslDetailContextScope.fromState(state: widget.state, route: widget.route, child: Builder(
          builder: (innerCtx) {
            if (mobileTree.type == 'SidebarShell') {
              Widget shellView = _buildBoxWidget(innerCtx, mobileTree, stageFocusNode: _heroStageFocus);
              if (widget.autoInfiniteScroll && widget.onReachBottom != null) {
                shellView = NotificationListener<ScrollNotification>(
                  onNotification: (notif) {
                    if (!widget.loading && !widget.loadingMore && widget.hasMore && notif.metrics.maxScrollExtent > 0) {
                      if (notif.metrics.pixels >= notif.metrics.maxScrollExtent - 380) widget.onReachBottom!();
                    }
                    return false;
                  },
                  child: shellView,
                );
              }
              return shellView;
            }
            final screenW = MediaQuery.sizeOf(innerCtx).width;
            final isTv = DeviceProfile.isTv(innerCtx);
            final isWide = screenW >= 780;
            final rawNodes = mobileTree.type == 'Page' ? mobileTree.children : [mobileTree];
            final hasHero = rawNodes.any((n) => n.type == 'HeroBanner');
            final filterBars = rawNodes.where((n) => n.type == 'FilterBar').toList();

            DeepNodeDefinition? sidebarCatNode;
            var sidebarCats = const <Map<dynamic, dynamic>>[];
            var activeCatVal = '';
            var activeCatLabel = '';
            if (isCinema && widget.immersiveTopBleed && hasHero && filterBars.isNotEmpty && (isWide || isTv)) {
            sidebarCatNode = filterBars.length >= 2 ? filterBars[1] : filterBars.first;
            final catProps = _resolveProps(sidebarCatNode);
            sidebarCats = catProps['options'] is List ? (catProps['options'] as List).whereType<Map>().toList() : const [];
            activeCatVal = catProps['activeValue']?.toString() ?? '';
            for (final c in sidebarCats) {
              if ('${c['value'] ?? ''}' == activeCatVal) {
                activeCatLabel = '${c['label'] ?? ''}';
                break;
              }
            }
          }
          _syncSidebarNodes(sidebarCats.length);

          final sidebarW = sidebarCats.isNotEmpty ? (isTv ? 156.0 : 142.0) : 0.0;
          final topSafe = MediaQuery.of(innerCtx).viewPadding.top + (isTv ? 58.0 : 46.0);

          final isViewportPage = mobileTree.type == 'Page' && DslV3StyleTokens.containsViewportWebEmbed(mobileTree);
          Widget scrollBody;
          if (isViewportPage) {
            final pagePad = isTv ? 24.0 : 12.0;
            scrollBody = SafeArea(
              top: false,
              bottom: true,
              child: Padding(
                padding: EdgeInsets.fromLTRB(pagePad, 10, pagePad, 10),
                child: DslV3StyleTokens.buildColumn(
                  children: rawNodes,
                  props: const {'gap': 8},
                  boundedViewport: true,
                  renderChild: (c) => _buildBoxWidget(
                    innerCtx,
                    c,
                    stageFocusNode: _heroStageFocus,
                    boundedViewport: DslV3StyleTokens.containsViewportWebEmbed(c) ||
                        (c.style['flex'] is num && (c.style['flex'] as num) > 0),
                  ),
                ),
              ),
            );
          } else {
            scrollBody = CustomScrollView(
              controller: widget.scrollController,
              cacheExtent: 900,
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: _buildVirtualizedSlivers(
                innerCtx,
                mobileTree,
                stageWidth: screenW - sidebarW,
                sidebarCatNode: sidebarCatNode,
                onJumpLeftSidebar: sidebarCats.isNotEmpty ? () => _focusSelectedSidebar(sidebarCats, activeCatVal) : null,
                activeChannelTitle: activeCatLabel,
              ),
            );

            if (widget.onRefresh != null) {
              scrollBody = RefreshIndicator(onRefresh: widget.onRefresh!, child: scrollBody);
            }

            if (widget.autoInfiniteScroll && widget.onReachBottom != null) {
              scrollBody = NotificationListener<ScrollNotification>(
                onNotification: (notif) {
                  if (!widget.loading && !widget.loadingMore && widget.hasMore && notif.metrics.maxScrollExtent > 0) {
                    if (notif.metrics.pixels >= notif.metrics.maxScrollExtent - 380) {
                      widget.onReachBottom!();
                    }
                  }
                  return false;
                },
                child: scrollBody,
              );
            }
          }

          final mainViewport = Stack(
            children: [
              scrollBody,
              if (isCinema && widget.immersiveTopBleed)
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: topSafe + 12,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Theme.of(innerCtx).scaffoldBackgroundColor.withOpacity(0.82), Colors.transparent],
                        ),
                      ),
                    ),
                  ),
                ),
              if (widget.loading && (widget.state['items'] is! List || (widget.state['items'] as List).isEmpty))
                const Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: LinearProgressIndicator(minHeight: 2.0, backgroundColor: Colors.transparent),
                ),
            ],
          );

          if (sidebarCats.isEmpty) return mainViewport;

          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DslCinemaSidebar(
                categories: sidebarCats,
                activeCategory: activeCatVal,
                topSafe: topSafe,
                isTv: isTv,
                focusNodes: _sidebarFocusNodes,
                onFocusRightStage: () => _heroStageFocus.requestFocus(),
                onSelectCategory: (val, label) =>
                    widget.onTriggerActions(sidebarCatNode!.onChange, event: {'value': val, 'label': label}),
              ),
              Expanded(child: mainViewport),
            ],
          );
          },
        ),
      ),
      ),
    ));
  }
}
