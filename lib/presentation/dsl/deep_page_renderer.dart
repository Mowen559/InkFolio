import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../core/device/device_profile.dart';
import '../../core/dsl/dsl_action_condition_helper.dart';
import '../../core/dsl/dsl_block_ref_resolver.dart';
import '../../core/dsl/dsl_expression_and_extractors.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../toolkits/dsl_capability_providers_panel.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_cinema_sidebar.dart';
import 'dsl_controls_and_host.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_form_widgets.dart';
import 'dsl_freeform_widgets.dart';
import 'dsl_shell_widgets.dart';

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

  Map<String, dynamic> _scope({Map<String, dynamic>? item, int? index}) => {
        'state': widget.state,
        'appState': widget.appState,
        'route': widget.route,
        if (!widget.pkg.isV2Contract) 'params': widget.route,
        'form': widget.form,
        if (item != null) 'item': item,
        if (index != null) 'index': index,
      };

  Map<String, dynamic> _resolveProps(DeepNodeDefinition node, {Map<String, dynamic>? item, int? index}) {
    final evaluated = DslExpressionAndExtractors.evaluate(node.props, _scope(item: item, index: index));
    return evaluated is Map ? Map<String, dynamic>.from(evaluated) : const {};
  }

  dynamic _resolveBind(DeepNodeDefinition node, {Map<String, dynamic>? item, int? index}) {
    final raw = node.bind?.trim();
    if (raw == null || raw.isEmpty) return null;
    final scope = _scope(item: item, index: index);
    if (!raw.contains(r'${') &&
        (raw.startsWith('state.') ||
            raw.startsWith('appState.') ||
            raw.startsWith('route.') ||
            (!widget.pkg.isV2Contract && raw.startsWith('params.')) ||
            raw.startsWith('item.') ||
            raw.startsWith('form.'))) {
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
  }) {
    final theme = Theme.of(context);
    final title = props['title']?.toString() ?? '';
    final subtitle = props['subtitle']?.toString() ?? '';
    final trailingText = props['trailingText']?.toString() ?? '';
    if (title.isEmpty && trailingWidget == null && trailingText.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title.isNotEmpty)
                  Text(title, style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: theme.colorScheme.onSurface, letterSpacing: 0.2)),
                if (subtitle.isNotEmpty) ...[
                  if (title.isNotEmpty) const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12.5, color: theme.hintColor),
                  ),
                ],
              ],
            ),
          ),
          if (trailingWidget != null) ...[
            const SizedBox(width: 10),
            trailingWidget,
          ] else if (trailingText.isNotEmpty) ...[
            const SizedBox(width: 10),
            TvFocusable(
              scaleMultiplier: 1.04,
              borderRadius: BorderRadius.circular(8),
              onTap: onTrailingTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                child: Text(trailingText, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.hintColor)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  VoidCallback? _resolveQuickPlayFirst(DeepNodeDefinition tree) {
    DeepNodeDefinition? epNode;
    void walk(DeepNodeDefinition n) {
      if (n.type == 'EpisodeMatrix') epNode = n;
      for (final c in n.children) {
        walk(c);
      }
    }

    walk(tree);
    if (epNode == null || epNode!.onClick.isEmpty) return null;
    final epProps = _resolveProps(epNode!);
    final rawBound = _resolveBind(epNode!);
    final bound = (rawBound is List && rawBound.isNotEmpty) ? rawBound : epProps['fallbackPlaylists'];
    if (bound is! List || bound.isEmpty || bound.first is! Map) return null;
    final eps = (bound.first as Map)['episodes'];
    if (eps is! List || eps.isEmpty || eps.first is! Map) return null;
    final firstEp = Map<String, dynamic>.from(eps.first as Map);
    return () => widget.onTriggerActions(epNode!.onClick, item: firstEp, index: 0);
  }

  Widget _buildBoxWidget(
    BuildContext context,
    DeepNodeDefinition node, {
    bool fullBleedHero = false,
    FocusNode? stageFocusNode,
    VoidCallback? onJumpLeftSidebar,
    VoidCallback? onQuickPlayFirst,
    Map<String, dynamic>? item,
    int? index,
    List<Map<String, dynamic>>? siblingItems,
  }) {
    if (widget.autoInfiniteScroll && node.type == 'Pagination') return const SizedBox.shrink();
    if (node.visibleWhen != null && !DslActionConditionHelper.matches(node.visibleWhen, _scope(item: item, index: index))) {
      return const SizedBox.shrink();
    }
    if (node.type == 'BlockRef') {
      final expanded = resolveDslBlockRefNode(node);
      if (expanded != null) {
        return _buildBoxWidget(context, expanded, fullBleedHero: fullBleedHero, stageFocusNode: stageFocusNode, onJumpLeftSidebar: onJumpLeftSidebar, onQuickPlayFirst: onQuickPlayFirst, item: item, index: index);
      }
    }
    final props = _resolveProps(node, item: item, index: index);
    final bound = _resolveBind(node, item: item, index: index);
    final variant = node.variant ?? 'default';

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
          onSubmit: (kw) => widget.onTriggerActions(node.onSubmit, event: {'keyword': kw}),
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
            _buildSectionHeader(
              context,
              props,
              onTrailingTap: node.onClick.isNotEmpty ? () => widget.onTriggerActions(node.onClick, item: item, index: index) : null,
            ),
            for (final child in node.children)
              if (!(widget.autoInfiniteScroll && child.type == 'Pagination'))
                Padding(padding: const EdgeInsets.only(bottom: 12), child: _buildBoxWidget(context, child, item: item, index: index)),
          ],
        );

      default:
        final effectiveTrigger = siblingItems != null
            ? (List<Map<String, dynamic>> acts,
                    {Map<String, dynamic>? item,
                    int? index,
                    Map<String, dynamic>? event}) =>
                widget.onTriggerActions(
                  acts,
                  item: item,
                  index: index,
                  event: {...?event, if (event?['__siblingItems'] == null) '__siblingItems': siblingItems},
                )
            : widget.onTriggerActions;
        final freeform = _buildFreeformNodeIfMatched(
          context,
          node,
          props,
          bound,
          stageFocusNode: stageFocusNode,
          item: item,
          index: index,
          siblingItems: siblingItems,
        );
        if (freeform != null) return freeform;
        return DslAtomicAndCards.buildAtomicOrCard(
          context: context,
          node: node,
          props: props,
          boundData: bound,
          variant: variant,
          fullBleedHero: fullBleedHero,
          loading: widget.loading,
          stageFocusNode: stageFocusNode,
          onJumpLeftSidebar: onJumpLeftSidebar,
          onQuickPlayFirst: onQuickPlayFirst,
          item: item,
          index: index,
          onTrigger: effectiveTrigger,
          buildChild: (c, {item, index, siblingItems}) =>
              _buildBoxWidget(context, c, item: item, index: index, siblingItems: siblingItems),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final mobileTree = widget.pkg.resolveMobileNode(widget.root);
    final isFreeformShell = mobileTree.type == 'SidebarShell' || widget.pkg.isAppShell;
    final isCinema = widget.pkg.styleRecipe.preset == 'cinema' && !isFreeformShell;

    return DslCinemaThemeScope(
      enabled: isCinema,
      child: DslEditorialThemeScope(
        surfaceMode: widget.pkg.styleRecipe.surfaceMode,
        enabled: !isCinema,
        child: Builder(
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

          Widget scrollBody = CustomScrollView(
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
                          colors: [const Color(0xFF0D0F14).withOpacity(0.82), Colors.transparent],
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
    );
  }
}
