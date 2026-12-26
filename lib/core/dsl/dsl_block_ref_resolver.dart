import 'dart:convert';
import '../../domain/dsl/deep_page_models.dart';
import '../agent/generated_ui_kit_blocks.g.dart';

Map<String, dynamic> _cloneJsonMap(Map<String, dynamic> raw) {
  return jsonDecode(jsonEncode(raw)) as Map<String, dynamic>;
}

void _prefixNodeIds(Map<String, dynamic> node, String prefix) {
  final id = node['id']?.toString();
  if (id != null && id.isNotEmpty) {
    node['id'] = '${prefix}__$id';
  }
  final children = node['children'];
  if (children is List) {
    for (final child in children) {
      if (child is Map<String, dynamic>) {
        _prefixNodeIds(child, prefix);
      }
    }
  }
  final itemTpl = node['itemTemplate'];
  if (itemTpl is Map<String, dynamic>) {
    _prefixNodeIds(itemTpl, prefix);
  }
}

void _patchActions(dynamic actions, {String? pipeline, String? navigatePage}) {
  if (actions is! List) return;
  for (final act in actions) {
    if (act is! Map) continue;
    final type = act['type']?.toString();
    if (pipeline != null && pipeline.isNotEmpty && (type == 'fetchPipeline' || type == 'submitForm')) {
      act['pipeline'] = pipeline;
    }
    if (navigatePage != null && navigatePage.isNotEmpty && type == 'navigate') {
      act['page'] = navigatePage;
    }
  }
}

/// 将 `type: "BlockRef"` 节点展开为标准组件树并应用参数覆盖（与 JS 端 resolveBlockRefNode 语义对齐）。
DeepNodeDefinition? resolveDslBlockRefNode(
  DeepNodeDefinition refNode, {
  Map<String, Map<String, dynamic>>? externalBlocks,
}) {
  if (refNode.type != 'BlockRef') return null;
  final blockId = refNode.props['block']?.toString().trim() ?? '';
  if (blockId.isEmpty) return null;

  Map<String, dynamic>? templateMap;
  final ext = externalBlocks?[blockId];
  if (ext != null) {
    templateMap = _cloneJsonMap(ext);
  } else {
    for (final b in kGeneratedUiKitBlocks) {
      if (b['id'] == blockId && b['snippet'] != null) {
        templateMap = jsonDecode(b['snippet']!) as Map<String, dynamic>;
        break;
      }
    }
  }
  if (templateMap == null) return null;

  final prefix = refNode.id.trim().isNotEmpty ? refNode.id.trim() : 'ref_$blockId';
  _prefixNodeIds(templateMap, prefix);

  final title = refNode.props['title'];
  final columns = refNode.props['columns'];
  final placeholder = refNode.props['placeholder'];
  final pipeline = refNode.props['pipeline']?.toString();
  final navigatePage = refNode.props['navigatePage']?.toString();

  if (title != null) {
    final rootProps = templateMap['props'] is Map
        ? Map<String, dynamic>.from(templateMap['props'] as Map)
        : <String, dynamic>{};
    rootProps['title'] = title;
    templateMap['props'] = rootProps;
  }
  final extraProps = refNode.props['props'];
  if (extraProps is Map && extraProps.isNotEmpty) {
    final rootProps = templateMap['props'] is Map
        ? Map<String, dynamic>.from(templateMap['props'] as Map)
        : <String, dynamic>{};
    rootProps.addAll(Map<String, dynamic>.from(extraProps));
    templateMap['props'] = rootProps;
  }
  if (refNode.variant != null && templateMap['variant'] == null) {
    templateMap['variant'] = refNode.variant;
  }

  var bindApplied = false;
  void walk(Map<String, dynamic> node) {
    if (!bindApplied && refNode.bind != null && node['bind'] != null) {
      node['bind'] = refNode.bind;
      bindApplied = true;
    }
    final type = node['type']?.toString();
    if (columns != null && type == 'Grid') {
      final p = node['props'] is Map ? Map<String, dynamic>.from(node['props'] as Map) : <String, dynamic>{};
      p['columns'] = columns;
      node['props'] = p;
    }
    if (placeholder != null && (type == 'SearchBar' || type == 'Input')) {
      final p = node['props'] is Map ? Map<String, dynamic>.from(node['props'] as Map) : <String, dynamic>{};
      p['placeholder'] = placeholder;
      node['props'] = p;
    }
    _patchActions(node['onClick'], pipeline: pipeline, navigatePage: navigatePage);
    _patchActions(node['onChange'], pipeline: pipeline, navigatePage: navigatePage);
    _patchActions(node['onSubmit'], pipeline: pipeline, navigatePage: navigatePage);
    _patchActions(node['onSearch'], pipeline: pipeline, navigatePage: navigatePage);

    final children = node['children'];
    if (children is List) {
      for (final c in children) {
        if (c is Map<String, dynamic>) walk(c);
      }
    }
    if (node['itemTemplate'] is Map<String, dynamic>) {
      walk(node['itemTemplate'] as Map<String, dynamic>);
    }
  }

  walk(templateMap);
  if (!bindApplied && refNode.bind != null) {
    templateMap['bind'] = refNode.bind;
  }
  if (refNode.onClick.isNotEmpty) templateMap['onClick'] = refNode.onClick;
  if (refNode.onChange.isNotEmpty) templateMap['onChange'] = refNode.onChange;
  if (refNode.onSubmit.isNotEmpty) templateMap['onSubmit'] = refNode.onSubmit;
  if (refNode.onRemove.isNotEmpty) templateMap['onRemove'] = refNode.onRemove;
  if (refNode.onRefresh.isNotEmpty) templateMap['onRefresh'] = refNode.onRefresh;
  if (refNode.onLoadMore.isNotEmpty) templateMap['onLoadMore'] = refNode.onLoadMore;
  if (refNode.style.isNotEmpty) {
    final tplStyle = templateMap['style'] is Map ? Map<String, dynamic>.from(templateMap['style'] as Map) : <String, dynamic>{};
    templateMap['style'] = {...tplStyle, ...refNode.style};
  }
  if (refNode.children.isNotEmpty) {
    final injected = refNode.children.map((c) => _cloneJsonMap(c.toJson())).toList();
    if (!_replaceSlotNodes(templateMap, injected)) {
      final existing = templateMap['children'] is List ? List<dynamic>.from(templateMap['children'] as List) : <dynamic>[];
      templateMap['children'] = [...existing, ...injected];
    }
  }

  return DeepNodeDefinition.fromJson(templateMap);
}

bool _replaceSlotNodes(Map<String, dynamic> node, List<Map<String, dynamic>> injected) {
  var replaced = false;
  final rawChildren = node['children'];
  if (rawChildren is List) {
    final next = <dynamic>[];
    for (final child in rawChildren) {
      if (child is Map<String, dynamic> && child['type'] == 'Slot') {
        next.addAll(injected.map(_cloneJsonMap));
        replaced = true;
      } else {
        if (child is Map<String, dynamic> && _replaceSlotNodes(child, injected)) replaced = true;
        next.add(child);
      }
    }
    node['children'] = next;
  }
  return replaced;
}
