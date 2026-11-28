part of 'deep_page_renderer.dart';

extension _DslFreeformBuilderPart on _DeepPageRendererState {
  Widget? _buildFreeformNodeIfMatched(
    BuildContext context,
    DeepNodeDefinition node,
    Map<String, dynamic> props,
    dynamic bound, {
    FocusNode? stageFocusNode,
    Map<String, dynamic>? item,
    int? index,
  }) {
    final theme = Theme.of(context);
    switch (node.type) {
      case 'SidebarShell':
        final rawSecs = props['sections'] is List
            ? (props['sections'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        final rawFooter = props['footerItems'] is List
            ? (props['footerItems'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        final sbWidth = double.tryParse('${props['width'] ?? 208}') ?? 208;
        final innerStage = node.children.length == 1
            ? _buildBoxWidget(context, node.children.first, item: item, index: index)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [for (final c in node.children) _buildBoxWidget(context, c, item: item, index: index)],
              );
        return DslSidebarShell(
          brandTitle: '${props['brandTitle'] ?? widget.pkg.name}',
          activeValue: '${props['activeValue'] ?? ''}',
          sections: rawSecs,
          footerItems: rawFooter,
          sidebarWidth: sbWidth,
          loading: widget.loading,
          scrollController: widget.scrollController,
          stageFocusNode: stageFocusNode ?? _heroStageFocus,
          onSelect: (val, label) => widget.onTriggerActions(node.onChange, event: {'value': val, 'label': label}),
          child: innerStage,
        );

      case 'ViewSwitch':
        final curVal = '${bound ?? props['value'] ?? ''}'.trim();
        if (node.children.isEmpty) return const SizedBox.shrink();
        DeepNodeDefinition matched = node.children.first;
        for (final c in node.children) {
          final cProps = _resolveProps(c, item: item, index: index);
          if ('${cProps['viewKey'] ?? c.id}' == curVal) {
            matched = c;
            break;
          }
        }
        return KeyedSubtree(
          key: ValueKey('view_switch_${node.id}_${matched.id}'),
          child: _buildBoxWidget(context, matched, item: item, index: index),
        );

      case 'SplitRow':
        final gap = double.tryParse('${props['gap'] ?? 18}') ?? 18;
        final ratios = props['ratios'] is List ? (props['ratios'] as List).map((e) => int.tryParse('$e') ?? 50).toList() : const <int>[];
        if (MediaQuery.sizeOf(context).width >= 680 && node.children.length >= 2) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < node.children.length; i++) ...[
                if (i > 0) SizedBox(width: gap),
                Expanded(
                  flex: i < ratios.length && ratios[i] > 0 ? ratios[i] : 50,
                  child: _buildBoxWidget(context, node.children[i], item: item, index: index),
                ),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final child in node.children)
              Padding(padding: EdgeInsets.only(bottom: gap), child: _buildBoxWidget(context, child, item: item, index: index)),
          ],
        );

      case 'Rail':
        final recs = bound is List ? bound.whereType<Map>().toList() : const <Map>[];
        return DslHorizontalRail(
          node: node,
          props: props,
          records: recs,
          buildChild: (c, {item, index}) => _buildBoxWidget(context, c, item: item, index: index),
        );

      case 'Grid':
        final fullRecs = bound is List ? bound.whereType<Map>().toList() : const <Map>[];
        final maxItems = int.tryParse('${props['maxItems'] ?? 0}') ?? 0;
        final recs = maxItems > 0 && fullRecs.length > maxItems ? fullRecs.take(maxItems).toList() : fullRecs;
        final colsMap = props['columns'] is Map ? props['columns'] as Map : const {};
        final w = MediaQuery.sizeOf(context).width;
        final cols = (w >= 1100
                ? (int.tryParse('${colsMap['tv'] ?? colsMap['desktop'] ?? 6}') ?? 6)
                : w >= 720
                    ? (int.tryParse('${colsMap['desktop'] ?? 4}') ?? 4)
                    : (int.tryParse('${colsMap['mobile'] ?? 3}') ?? 3))
            .clamp(1, 8);
        final gap = double.tryParse('${props['gap'] ?? 14}') ?? 14;
        final isSourceGrid = node.itemTemplate?.type == 'SourceCard';
        final aspect = isSourceGrid ? (cols == 1 ? 2.6 : 1.72) : 0.64;
        if (recs.isEmpty) {
          return Container(
            padding: const EdgeInsets.symmetric(vertical: 28),
            alignment: Alignment.center,
            child: Text('暂无数据 · 可在右上角切换或添加数据源', style: TextStyle(fontSize: 13, color: theme.hintColor)),
          );
        }
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: gap, crossAxisSpacing: gap, childAspectRatio: aspect),
          itemCount: recs.length,
          itemBuilder: (ctx, idx) => node.itemTemplate != null
              ? _buildBoxWidget(ctx, node.itemTemplate!, item: Map<String, dynamic>.from(recs[idx]), index: idx)
              : const SizedBox.shrink(),
        );

      case 'ListGroup':
        return DslListGroup(children: [for (final c in node.children) _buildBoxWidget(context, c, item: item, index: index)]);

      case 'ListRow':
        return DslListRow(node: node, props: props, onTrigger: widget.onTriggerActions);

      case 'SourceCard':
        return DslSourceCard(node: node, props: props, record: item ?? const <String, dynamic>{}, index: index ?? 0, onTrigger: widget.onTriggerActions);

      case 'SelectPill':
        return DslSelectPill(node: node, props: props, onTrigger: widget.onTriggerActions);

      case 'FloatingBar':
        return DslFloatingBar(children: [for (final c in node.children) _buildBoxWidget(context, c, item: item, index: index)]);

      default:
        return null;
    }
  }
}
