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
    List<Map<String, dynamic>>? siblingItems,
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
        final activeExpr = '${node.props['activeValue'] ?? ''}'.trim();
        final stateMatch = RegExp(r'^\$\{state\.([a-zA-Z0-9_]+)\}$').firstMatch(activeExpr);
        return DslSidebarShell(
          brandTitle: '${props['brandTitle'] ?? widget.pkg.name}',
          activeValue: '${props['activeValue'] ?? ''}',
          sections: rawSecs,
          footerItems: rawFooter,
          sidebarWidth: sbWidth,
          loading: widget.loading,
          scrollController: widget.scrollController,
          stageFocusNode: stageFocusNode ?? _heroStageFocus,
          onSelect: (val, label) {
            if (node.onChange.isNotEmpty) {
              widget.onTriggerActions(node.onChange, event: {'value': val, 'label': label});
            } else if (stateMatch != null) {
              widget.onTriggerActions([{'type': 'setState', 'patch': {stateMatch.group(1)!: val}}]);
            }
          },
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
          buildChild: (c, {item, index, siblingItems}) =>
              _buildBoxWidget(context, c, item: item, index: index, siblingItems: siblingItems),
        );

      case 'Grid':
        final fullRecs = bound is List ? bound.whereType<Map>().toList() : const <Map>[];
        final offset = (int.tryParse('${props['offset'] ?? 0}') ?? 0).clamp(0, fullRecs.length);
        final afterOffset = offset > 0 ? fullRecs.skip(offset).toList() : fullRecs;
        final maxItems = int.tryParse('${props['maxItems'] ?? 0}') ?? 0;
        final recs = maxItems > 0 && afterOffset.length > maxItems ? afterOffset.take(maxItems).toList() : afterOffset;
        final typedRecs = recs.map((e) => Map<String, dynamic>.from(e)).toList();
        final colsMap = props['columns'] is Map ? props['columns'] as Map : const {};
        final cols = DeviceProfile.resolveGridColumns(
          context,
          colsMap,
          availableWidth: MediaQuery.sizeOf(context).width,
        );
        final gap = double.tryParse('${props['gap'] ?? 14}') ?? 14;
        final isSourceGrid = node.itemTemplate?.type == 'SourceCard';
        final aspect = isSourceGrid ? (cols == 1 ? 2.6 : 1.72) : 0.64;
        if (recs.isEmpty) {
          final emptyText = '${props['emptyText'] ?? '暂无数据 · 可在右上角切换或添加数据源'}';
          final accent = theme.colorScheme.primary;
          return DslGlassSurface(
            borderRadius: BorderRadius.circular(18),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 34),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: accent.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.inbox_rounded, size: 21, color: accent),
                ),
                const SizedBox(height: 10),
                Text(
                  emptyText,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: theme.hintColor),
                ),
              ],
            ),
          );
        }
        if (node.variant == 'staggered') {
          return MasonryGridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: cols,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
            itemCount: typedRecs.length,
            itemBuilder: (ctx, idx) => node.itemTemplate != null
                ? _buildBoxWidget(ctx, node.itemTemplate!, item: typedRecs[idx], index: idx, siblingItems: typedRecs)
                : const SizedBox.shrink(),
          );
        }
        return GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cols, mainAxisSpacing: gap, crossAxisSpacing: gap, childAspectRatio: aspect),
          itemCount: typedRecs.length,
          itemBuilder: (ctx, idx) => node.itemTemplate != null
              ? _buildBoxWidget(ctx, node.itemTemplate!, item: typedRecs[idx], index: idx, siblingItems: typedRecs)
              : const SizedBox.shrink(),
        );

      case 'ListGroup':
        if (node.itemTemplate != null && bound is List) {
          final rows = bound.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          return DslListGroup(children: [
            for (var i = 0; i < rows.length; i++)
              _buildBoxWidget(context, node.itemTemplate!, item: rows[i], index: i, siblingItems: rows),
          ]);
        }
        return DslListGroup(children: [
          for (final c in node.children)
            if (c.visibleWhen == null || DslActionConditionHelper.matches(c.visibleWhen, _scope(item: item, index: index)))
              _buildBoxWidget(context, c, item: item, index: index),
        ]);

      case 'ListRow':
        return DslListRow(node: node, props: props, item: item, index: index, onTrigger: widget.onTriggerActions);

      case 'Form':
        return DslFormCard(
          node: node,
          props: props,
          children: [for (final c in node.children) _buildBoxWidget(context, c, item: item, index: index)],
          onTrigger: (acts) => widget.onTriggerActions(acts, item: item, index: index),
        );

      case 'Input':
        return DslFormInput.fromProps(nodeId: node.id, props: props, form: widget.form, onFormChanged: widget.onFormChanged);

      case 'SourceCard':
        return DslSourceCard(node: node, props: props, record: item ?? const <String, dynamic>{}, index: index ?? 0, onTrigger: widget.onTriggerActions);

      case 'SelectPill':
        return DslSelectPill(node: node, props: props, onTrigger: widget.onTriggerActions);

      case 'FloatingBar':
        return DslFloatingBar(children: [for (final c in node.children) _buildBoxWidget(context, c, item: item, index: index)]);

      case 'CapabilityProviders':
        return DslCapabilityProvidersPanel(
          hostPkg: widget.pkg,
          props: props,
          boundData: bound,
          appId: widget.pkg.id,
          onBackToSettings: '${props['backView'] ?? ''}'.trim().isNotEmpty
              ? () => widget.onTriggerActions([
                    {'type': 'setState', 'patch': {'activeView': '${props['backView']}'}}
                  ])
              : null,
          onOpenProvider: (providerId) async {
            if (node.onClick.isNotEmpty) {
              widget.onTriggerActions(
                node.onClick,
                item: {'providerId': providerId, 'appId': providerId},
              );
            } else {
              widget.onTriggerActions([
                {'type': 'navigate', 'app': providerId, 'page': 'home'},
              ]);
            }
          },
          onCapabilityMutated: node.onChange.isEmpty ? null : () => widget.onTriggerActions(node.onChange),
        );

      case 'BentoBoard':
        final bentoCols = MediaQuery.sizeOf(context).width >= 600
            ? (int.tryParse('${props['columns'] ?? 2}') ?? 2).clamp(1, 4)
            : 1;
        final bentoGap = double.tryParse('${props['gap'] ?? 12}') ?? 12;
        if (bentoCols == 1) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < node.children.length; i++) ...[
                if (i > 0) SizedBox(height: bentoGap),
                _buildBoxWidget(context, node.children[i], item: item, index: index),
              ],
            ],
          );
        }
        return LayoutBuilder(
          builder: (ctx, c) {
            final cellW = ((c.maxWidth - bentoGap * (bentoCols - 1)) / bentoCols).clamp(120.0, double.infinity);
            return Wrap(
              spacing: bentoGap,
              runSpacing: bentoGap,
              children: [
                for (final child in node.children)
                  SizedBox(width: cellW, child: _buildBoxWidget(ctx, child, item: item, index: index)),
              ],
            );
          },
        );

      case 'ProDataTable':
        final rawRows = (bound is List ? bound : props['rows']) is List
            ? ((bound is List ? bound : props['rows']) as List).whereType<Map>().toList()
            : const <Map>[];
        final rawCols = props['columns'] is List ? (props['columns'] as List).whereType<Map>().toList() : const <Map>[];
        if (rawRows.isEmpty) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(child: Text('${props['emptyText'] ?? '暂无表格数据'}', style: TextStyle(color: theme.hintColor, fontSize: 12.5))),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rawRows.take(50))
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.cardColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: theme.dividerColor.withOpacity(0.2)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: rawCols.isNotEmpty
                      ? [
                          for (final col in rawCols.take(5))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 1.5),
                              child: Row(
                                children: [
                                  Text('${col['label'] ?? col['key'] ?? ''}: ', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                                  Expanded(child: Text('${row[col['key']] ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500))),
                                ],
                              ),
                            ),
                        ]
                      : [
                          for (final entry in row.entries.take(4))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 1.5),
                              child: Row(
                                children: [
                                  Text('${entry.key}: ', style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                                  Expanded(child: Text('${entry.value ?? '-'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12))),
                                ],
                              ),
                            ),
                        ],
                ),
              ),
          ],
        );

      case 'ChartCard':
        final chartTitle = '${props['title'] ?? '数据概览'}';
        final series = (bound is List ? bound : props['data']) is List
            ? ((bound is List ? bound : props['data']) as List).whereType<Map>().toList()
            : const <Map>[];
        double maxVal = 1;
        for (final s in series) {
          final v = double.tryParse('${s['value'] ?? s['y'] ?? 0}') ?? 0;
          if (v > maxVal) maxVal = v;
        }
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: theme.dividerColor.withOpacity(0.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(chartTitle, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              if (series.isEmpty)
                Text('暂无图表数据', style: TextStyle(fontSize: 12, color: theme.hintColor))
              else
                for (final s in series.take(8))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(child: Text('${s['label'] ?? s['name'] ?? s['x'] ?? ''}', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5))),
                            Text('${s['value'] ?? s['y'] ?? 0}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: theme.colorScheme.primary)),
                          ],
                        ),
                        const SizedBox(height: 3),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: ((double.tryParse('${s['value'] ?? s['y'] ?? 0}') ?? 0) / maxVal).clamp(0.0, 1.0),
                            minHeight: 5,
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        );

      default:
        return null;
    }
  }

  Widget _buildDataListWidget(
    BuildContext context,
    DeepNodeDefinition node,
    Map<String, dynamic> props,
    dynamic bound,
    String variant,
  ) {
    final theme = Theme.of(context);
    final rows = bound is List ? bound.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() : const <Map<String, dynamic>>[];
    if (rows.isEmpty) {
      final emptyText = '${props['emptyText'] ?? '暂无条目'}';
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: theme.dividerColor, width: 0.8),
        ),
        child: Text(emptyText, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor, width: 0.8),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++)
            TvFocusable(
              scaleMultiplier: 1.01,
              borderRadius: BorderRadius.circular(12),
              onTap: node.onClick.isNotEmpty
                  ? () => widget.onTriggerActions(
                        node.onClick,
                        item: rows[i],
                        index: i,
                        event: {'__siblingItems': rows},
                      )
                  : null,
              child: Builder(
                builder: (_) {
                  final row = rows[i];
                  final rowMap = Map<String, dynamic>.from(row);
                  final rowProps = node.props.isNotEmpty ? _resolveProps(node, item: rowMap, index: i) : const <String, dynamic>{};
                  String pickText(String propKey, List<String> fallbackKeys) {
                    if (node.props.containsKey(propKey)) {
                      final resolved = '${rowProps[propKey] ?? ''}'.trim();
                      if (resolved.isNotEmpty) return resolved;
                    }
                    for (final k in fallbackKeys) {
                      final v = '${row[k] ?? ''}'.trim();
                      if (v.isNotEmpty) return v;
                    }
                    return '';
                  }

                  final coverUrl = pickText('cover', ['cover', 'picUrl', 'pic_url']);
                  final titleText = pickText('title', ['title', 'name']);
                  final subText = pickText('subtitle', ['subtitle', 'desc']);
                  final badgeText = pickText('badge', ['badge']);
                  final trailingText = pickText('trailing', ['trailing']);
                  final numAvatar = CircleAvatar(
                    radius: 12,
                    backgroundColor: theme.colorScheme.primary.withOpacity(0.16),
                    child: Text('${i + 1}', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
                  );
                  final leadingWidget = coverUrl.startsWith('http')
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.network(
                            coverUrl,
                            width: 42,
                            height: 54,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => numAvatar,
                          ),
                        )
                      : numAvatar;
                  return ListTile(
                    dense: variant == 'compact' && !coverUrl.startsWith('http'),
                    leading: leadingWidget,
                    title: Text(
                      titleText,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                    ),
                    subtitle: subText.isNotEmpty
                        ? Text(subText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: theme.hintColor))
                        : null,
                    trailing: (trailingText.isNotEmpty || badgeText.isNotEmpty)
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (trailingText.isNotEmpty)
                                Text(trailingText, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                              if (trailingText.isNotEmpty && badgeText.isNotEmpty) const SizedBox(width: 8),
                              if (badgeText.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary.withOpacity(0.1),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(badgeText, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: theme.colorScheme.primary)),
                                ),
                            ],
                          )
                        : null,
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
