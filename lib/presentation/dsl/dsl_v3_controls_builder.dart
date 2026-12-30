import 'package:flutter/material.dart';
import '../../core/dsl/dsl_action_condition_helper.dart';
import '../../core/dsl/dsl_web_embed_controller.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../kernel/dsl_extension_slot_widget.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_v3_widgets.dart';
import 'dsl_web_embed_widget.dart';
import 'kit/dsl_kit_dispatcher.dart';

/// Isolated builder for DSL v3 navigation shells, control flow (`If`/`Match`/`Repeat`),
/// and general UI primitives (`Progress`/`Slider`/`ChipGroup`/`KeyValue`) keeping
/// `dsl_freeform_builder_part.dart` safely under 500 lines.
class DslV3ControlsBuilder {
  DslV3ControlsBuilder._();

  static const int maxRepeatItems = 500;
  static const int maxComponentDepth = 6;
  static const int maxRenderNodes = 2000;

  static Widget? buildIfMatched({
    required DeepNodeDefinition node,
    required Map<String, dynamic> props,
    required dynamic bound,
    required Map<String, dynamic> exprScope,
    required DslNodeBuilder buildChild,
    required DslActionCallback onTrigger,
    DslWebEmbedRegistry? webRegistry,
    bool boundedViewport = false,
    String hostAppId = '',
    Map<String, dynamic>? item,
    int? index,
  }) {
    switch (node.type) {
      case 'ExtensionSlot':
        final rawPropEvent = node.props['onEvent'];
        final propEventActs = rawPropEvent is List
            ? rawPropEvent
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : (rawPropEvent is Map
                ? [Map<String, dynamic>.from(rawPropEvent)]
                : const <Map<String, dynamic>>[]);
        final namedEvents = node.events['onEvent']?.isNotEmpty == true
            ? node.events['onEvent']!
            : (node.events['slotEvent'] ?? const <Map<String, dynamic>>[]);
        final eventActs = node.onChange.isNotEmpty
            ? node.onChange
            : (node.onClick.isNotEmpty
                ? node.onClick
                : (namedEvents.isNotEmpty ? namedEvents : propEventActs));
        return DslExtensionSlotWidget(
          hostAppId: hostAppId,
          props: props,
          onSlotEvent: (eventName, payload) {
            final targetActs = (node.events[eventName]?.isNotEmpty == true)
                ? node.events[eventName]!
                : eventActs;
            if (targetActs.isEmpty) return;
            onTrigger(
              targetActs,
              item: item,
              index: index,
              event: {...payload, 'payload': payload, 'name': eventName, 'event': eventName},
            );
          },
        );
      case 'TopTabs':
      case 'BottomNav':
        final isBottom = node.type == 'BottomNav';
        final rawItems = props['items'] is List
            ? (props['items'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : [
                for (final c in node.children)
                  {
                    'key': '${c.props['viewKey'] ?? c.id}',
                    'label':
                        '${c.props['title'] ?? c.props['label'] ?? c.props['viewKey'] ?? c.id}'
                  }
              ];
        final activeKey =
            '${bound ?? props['activeValue'] ?? (rawItems.isNotEmpty ? rawItems.first['key'] : '')}';
        DeepNodeDefinition? matched;
        if (node.children.isNotEmpty) {
          matched = node.children.first;
          for (final c in node.children) {
            if ('${c.props['viewKey'] ?? c.id}' == activeKey) {
              matched = c;
              break;
            }
          }
        }
        return DslV3NavBar(
          items: rawItems,
          activeKey: activeKey,
          isBottom: isBottom,
          presentation: '${props['presentation'] ?? ''}',
          expandBody: boundedViewport,
          body: matched != null
              ? buildChild(matched, item: item, index: index)
              : null,
          onSelect: (key, label) {
            if (node.onChange.isNotEmpty) {
              onTrigger(node.onChange,
                  item: item,
                  index: index,
                  event: {'value': key, 'label': label});
              return;
            }
            final actions = <Map<String, dynamic>>[];
            final expr =
                '${node.props['activeValue'] ?? node.bind ?? ''}'.trim();
            final m =
                RegExp(r'^\$\{state\.([a-zA-Z0-9_]+)\}$').firstMatch(expr);
            if (m != null) {
              actions.add({
                'type': 'setState',
                'patch': {m.group(1)!: key}
              });
            }
            Map<String, dynamic>? navItem;
            for (final entry in rawItems) {
              if ('${entry['key'] ?? ''}' == key) {
                navItem = entry;
                break;
              }
            }
            final page = navItem?['page']?.toString().trim() ?? '';
            if (page.isNotEmpty) {
              actions.add({'type': 'navigate', 'page': page});
            }
            if (actions.isNotEmpty) {
              onTrigger(actions,
                  item: item,
                  index: index,
                  event: {'value': key, 'label': label});
            }
          },
        );

      case 'BottomSheet':
        if (props['open'] == false) return const SizedBox.shrink();
        final expanded =
            props['expanded'] == true || node.variant == 'expanded';
        final peekHeight =
            double.tryParse('${props['peekHeight'] ?? 46}') ?? 46;
        final expandedHeight =
            double.tryParse('${props['expandedHeight'] ?? 92}') ?? 92;
        final scrollChildren = node.children
            .where((child) => child.props['sheetSlot'] != 'footer');
        final footerChildren = node.children
            .where((child) => child.props['sheetSlot'] == 'footer');
        return DslV3BottomSheet(
          expanded: expanded,
          peekHeight: peekHeight,
          expandedHeight: expandedHeight,
          showHandle: props['showHandle'] != false,
          onDismiss: node.onClick.isEmpty
              ? null
              : () => onTrigger(node.onClick, item: item, index: index),
          onToggle: node.onChange.isEmpty
              ? null
              : () => onTrigger(node.onChange,
                  item: item, index: index, event: {'value': !expanded}),
          footer: footerChildren.isEmpty
              ? null
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final c in footerChildren)
                      buildChild(c, item: item, index: index)
                  ],
                ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final c in scrollChildren)
                buildChild(c, item: item, index: index)
            ],
          ),
        );

      case 'If':
        final rawCond = node.props['condition'];
        final passed = rawCond is bool
            ? rawCond
            : DslActionConditionHelper.matches(rawCond, exprScope);
        final target = passed
            ? (node.thenChild ??
                (node.children.isNotEmpty ? node.children.first : null))
            : node.elseChild;
        return target != null
            ? buildChild(target, item: item, index: index)
            : const SizedBox.shrink();

      case 'Match':
        final key = '${props['value'] ?? ''}';
        final target = node.cases[key] ?? node.defaultCase;
        return target != null
            ? buildChild(target, item: item, index: index)
            : const SizedBox.shrink();

      case 'Repeat':
        if (node.itemTemplate == null) return const SizedBox.shrink();
        final rawList = bound is List ? bound : const [];
        final truncated = rawList.length > maxRepeatItems;
        final items = truncated ? rawList.sublist(0, maxRepeatItems) : rawList;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++)
              Padding(
                padding: EdgeInsets.only(bottom: i + 1 < items.length ? 8 : 0),
                child: buildChild(
                  node.itemTemplate!,
                  item: items[i] is Map
                      ? Map<String, dynamic>.from(items[i] as Map)
                      : {'value': items[i]},
                  index: i,
                ),
              ),
            if (truncated)
              DslV3TruncationBanner(
                  text:
                      '列表超出单次渲染上限 $maxRepeatItems 项，已安全截断剩余 ${rawList.length - maxRepeatItems} 项。'),
          ],
        );

      case 'Progress':
        final val = double.tryParse('${props['value'] ?? 0}') ?? 0;
        final max = double.tryParse('${props['max'] ?? 100}') ?? 100;
        return DslV3ProgressWidget(
            value: val,
            max: max,
            ring: props['mode'] == 'ring',
            label: '${props['label'] ?? ''}');

      case 'Slider':
        final min = double.tryParse('${props['min'] ?? 0}') ?? 0;
        final max = double.tryParse('${props['max'] ?? 100}') ?? 100;
        final val = double.tryParse('${props['value'] ?? min}') ?? min;
        final step = double.tryParse('${props['step'] ?? ''}');
        final divs = (step != null && step > 0 && max > min)
            ? ((max - min) / step).round()
            : null;
        return DslV3SliderWidget(
          value: val,
          min: min,
          max: max,
          divisions: divs != null && divs > 0 ? divs : null,
          label: '${props['label'] ?? ''}',
          showValue: props['showValue'] != false,
          onChange: node.onChange.isNotEmpty
              ? (v) => onTrigger(node.onChange,
                  item: item, index: index, event: {'value': v})
              : null,
          onChangeEnd: node.onChangeEnd.isNotEmpty
              ? (v) => onTrigger(node.onChangeEnd,
                  item: item, index: index, event: {'value': v})
              : null,
        );

      case 'ChipGroup':
        final opts = props['options'] is List
            ? (props['options'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        final acts = node.onChange.isNotEmpty ? node.onChange : node.onClick;
        return DslV3ChipGroupWidget(
          options: opts,
          value: props['value'],
          multiple: props['multiple'] == true,
          onSelect: (nextVal, label) => onTrigger(acts,
              item: item,
              index: index,
              event: {'value': nextVal, 'label': label}),
        );

      case 'KeyValue':
        final items = props['items'] is List
            ? (props['items'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList()
            : const <Map<String, dynamic>>[];
        return DslV3KeyValueWidget(
            items: items, stacked: props['layout'] == 'stacked');

      case 'WebEmbed':
      case 'WebSurface':
        return DslWebEmbedWidget(
          node: node,
          props: props,
          registry: webRegistry,
          onEmitEvent: (acts, {event}) =>
              onTrigger(acts, item: item, index: index, event: event),
        );

      case 'VideoSurface':
      case 'AudioSurface':
        final isVideo = node.type == 'VideoSurface';
        final mediaUrl = '${props['url'] ?? props['src'] ?? ''}'.trim();
        final mediaTitle = '${props['title'] ?? (isVideo ? '视频播放' : '音频播放')}'.trim();
        final mediaSub = '${props['subtitle'] ?? props['artist'] ?? ''}'.trim();
        return Builder(
          builder: (context) {
            final theme = Theme.of(context);
            return Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: theme.dividerColor.withOpacity(0.35)),
              ),
              child: Row(
                children: [
                  Icon(
                    isVideo ? Icons.videocam_rounded : Icons.headphones_rounded,
                    color: theme.colorScheme.primary,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          mediaTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                        if (mediaSub.isNotEmpty)
                          Text(
                            mediaSub,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (mediaUrl.isNotEmpty || node.onClick.isNotEmpty)
                    FilledButton.tonalIcon(
                      onPressed: () {
                        if (node.onClick.isNotEmpty) {
                          onTrigger(node.onClick, item: item, index: index);
                        } else {
                          onTrigger(
                            [
                              {
                                'type': 'playMedia',
                                'mediaType': isVideo ? 'video' : 'audio',
                                'url': mediaUrl,
                                'title': mediaTitle,
                              },
                            ],
                            item: item,
                            index: index,
                          );
                        }
                      },
                      icon: const Icon(Icons.play_arrow_rounded, size: 18),
                      label: const Text('播放'),
                    ),
                ],
              ),
            );
          },
        );

      default:
        return DslUniversalKitDispatcher.buildIfMatched(
          node: node,
          props: props,
          bound: bound,
          buildChild: buildChild,
          onTrigger: onTrigger,
          item: item,
          index: index,
        );
    }
  }

  static Widget? buildCustomOrSlot({
    required BuildContext context,
    required DeepAppPackage pkg,
    required DeepNodeDefinition node,
    required Map<String, dynamic> outerScope,
    required int componentDepth,
    required List<DeepNodeDefinition>? slotChildren,
    Map<String, List<DeepNodeDefinition>>? namedSlots,
    required Map<String, List<Map<String, dynamic>>>? compEvents,
    required Widget Function(
      DeepNodeDefinition nextNode, {
      Map<String, dynamic>? compProps,
      List<DeepNodeDefinition>? slotChildren,
      Map<String, List<DeepNodeDefinition>>? namedSlots,
      Map<String, List<Map<String, dynamic>>>? compEvents,
      int componentDepth,
    }) renderScoped,
    required dynamic Function(dynamic template, Map<String, dynamic> scope)
        evalFn,
  }) {
    String? matchedSlotExpr;
    for (final v in node.props.values) {
      if (v is String && RegExp(r'^\$\{slot\.[a-zA-Z0-9_-]+\}$').hasMatch(v)) {
        matchedSlotExpr = v;
        break;
      }
    }
    if (node.type == 'Slot' || matchedSlotExpr != null) {
      final slotName = node.type == 'Slot'
          ? '${node.props['name'] ?? 'default'}'
          : matchedSlotExpr!.substring(7, matchedSlotExpr.length - 1);
      final kids = (slotName != 'default' ? (namedSlots == null ? null : namedSlots[slotName]) : null) ??
          (slotName == 'default' ? ((namedSlots == null ? null : namedSlots['default']) ?? slotChildren) : null) ??
          node.children;
      if (kids.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final sc in kids)
            renderScoped(sc,
                compProps: null,
                slotChildren: null,
                namedSlots: null,
                compEvents: compEvents,
                componentDepth: componentDepth),
        ],
      );
    }
    if (!node.type.startsWith('custom:')) return null;
    final compKey = node.type.substring('custom:'.length);
    final def = pkg.components[compKey];
    final nextDepth = componentDepth + 1;
    if (def == null || nextDepth > maxComponentDepth) {
      return Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
            nextDepth > maxComponentDepth
                ? '组件 "$compKey" 超出嵌套深度上限'
                : '未定义组件: $compKey',
            style: Theme.of(context).textTheme.bodySmall),
      );
    }
    final evaluated = evalFn(node.props, outerScope);
    final nextProps = <String, dynamic>{
      ...def.effectiveDefaults,
      if (evaluated is Map) ...Map<String, dynamic>.from(evaluated),
    };
    return renderScoped(
      def.root,
      compProps: nextProps,
      slotChildren: node.children,
      namedSlots: node.slots,
      compEvents: node.events,
      componentDepth: nextDepth,
    );
  }
}
