part of 'deep_page_models.dart';

Map<String, dynamic> _expandDataTemplates(Map<String, dynamic> raw) {
  final extendsData = raw['extendsData'];
  if (extendsData is! Map) return raw;
  final tpl = '${extendsData['template'] ?? ''}';
  final params = extendsData['params'] is Map ? Map<String, dynamic>.from(extendsData['params']) : const <String, dynamic>{};
  final base = (params['baseUrl']?.toString() ?? r'${env.baseUrl}').replaceAll(RegExp(r'/+$'), '');

  Map<String, dynamic>? inherited;
  if (tpl == 'maccms-json-v10') {
    inherited = {
      'fetchHome': {
        'steps': [
          {'op': 'http', 'method': 'GET', 'url': '$base?ac=detail&pg=\${state.page}&t=\${state.category}'},
          {
            'op': 'jsonExtract',
            'root': r'$.list[*]',
            'fields': {'id': 'vod_id', 'title': 'vod_name | trim', 'cover': 'vod_pic | resolveUrl', 'badge': 'vod_remarks'},
          },
        ],
      },
      'fetchDetail': {
        'steps': [
          {'op': 'http', 'method': 'GET', 'url': '$base?ac=detail&ids=\${route.id}'},
          {
            'op': 'jsonExtract',
            'single': true,
            'root': r'$.list[0]',
            'fields': {'id': 'vod_id', 'title': 'vod_name | trim', 'playFrom': 'vod_play_from', 'playUrl': 'vod_play_url'},
          },
          {'op': 'parsePlaylists'},
        ],
      },
    };
  } else if (tpl == 'host-media-catalog') {
    inherited = {
      'fetchCategories': {
        'steps': [
          {'op': 'hostQuery', 'target': 'mediaCatalog', 'stage': 'categories', 'sourceId': r'${state.activeSourceId}', 'apiBaseUrl': r'${state.apiBaseUrl}'},
        ],
      },
      'fetchHome': {
        'steps': [
          {'op': 'hostQuery', 'target': 'mediaCatalog', 'stage': 'list', 'sourceId': r'${state.activeSourceId}', 'apiBaseUrl': r'${state.apiBaseUrl}', 'category': r'${state.category}', 'page': r'${state.page}'},
        ],
      },
      'searchMedia': {
        'steps': [
          {'op': 'hostQuery', 'target': 'mediaCatalog', 'stage': 'search', 'sourceId': r'${state.activeSourceId}', 'apiBaseUrl': r'${state.apiBaseUrl}', 'keyword': r'${state.keyword}', 'page': 1},
        ],
      },
      'search': {
        'steps': [
          {'op': 'hostQuery', 'target': 'mediaCatalog', 'stage': 'search', 'sourceId': r'${state.activeSourceId}', 'apiBaseUrl': r'${state.apiBaseUrl}', 'keyword': r'${params.keyword}', 'page': r'${params.page}'},
        ],
      },
      'fetchDetail': {
        'steps': [
          {'op': 'hostQuery', 'target': 'mediaCatalog', 'stage': 'detail', 'sourceId': r'${route.sourceId}', 'sourceType': r'${route.sourceType}', 'apiBaseUrl': r'${route.apiBase}', 'id': r'${route.id}', 'title': r'${route.title}', 'cover': r'${route.cover}', 'detailUrl': r'${route.detailUrl}'},
        ],
      },
    };
  } else if (tpl == 'federated-vod-matrix') {
    final sources = params['sources'] is List && (params['sources'] as List).isNotEmpty
        ? params['sources']
        : [
            {'id': 'primary', 'categoryMap': {'': ''}, 'urls': ['$base?ac=videolist&pg=\${state.page}&t=\${source.category}']}
          ];
    const extract = {
      'root': r'$.list[*]',
      'fields': {
        'id': 'vod_id || id',
        'title': 'vod_name || title | trim',
        'cover': 'vod_pic || cover | resolveUrl',
        'banner': 'vod_pic_slide || vod_pic || cover | resolveUrl',
        'badge': 'vod_remarks || badge | trim',
        'playFrom': 'vod_play_from',
        'playUrl': 'vod_play_url',
      },
    };
    inherited = {
      'fetchHome': {
        'steps': [
          {'op': 'federate', 'mode': 'list', 'category': r'${state.category}', 'sources': sources, 'extract': extract},
        ],
      },
      'search': {
        'steps': [
          {'op': 'federate', 'mode': 'search', 'keyword': r'${params.keyword}', 'sources': sources, 'extract': extract},
        ],
      },
      'fetchDetail': {
        'steps': [
          {'op': 'federate', 'mode': 'detail', 'single': true, 'keyword': r'${route.title}', 'sources': sources, 'extract': extract},
        ],
      },
    };
  }

  if (inherited == null) return raw;
  return {
    ...raw,
    'pipelines': {...inherited, ...(raw['pipelines'] is Map ? Map<String, dynamic>.from(raw['pipelines']) : {})},
  };
}

DeepNodeDefinition _interpolateCustomProps(
  DeepNodeDefinition node,
  Map<String, dynamic> propsMap,
  String nextId,
  List<Map<String, dynamic>> outerClick,
) {
  dynamic replaceVal(dynamic v) {
    if (v is String) {
      return v.replaceAllMapped(RegExp(r'\$\{props\.([a-zA-Z0-9_]+)\}'), (m) => '${propsMap[m.group(1)] ?? ''}');
    }
    if (v is List) return v.map(replaceVal).toList();
    if (v is Map) return v.map((k, val) => MapEntry(k.toString(), replaceVal(val)));
    return v;
  }

  return DeepNodeDefinition(
    id: nextId,
    type: node.type,
    variant: replaceVal(node.variant) as String?,
    props: Map<String, dynamic>.from(replaceVal(node.props) as Map),
    bind: node.bind,
    pagination: node.pagination,
    visibleWhen: node.visibleWhen,
    itemTemplate: node.itemTemplate,
    mobileFallback: node.mobileFallback,
    onClick: node.onClick.isNotEmpty ? node.onClick : outerClick,
    onRemove: node.onRemove,
    onChange: node.onChange,
    onSubmit: node.onSubmit,
    onRefresh: node.onRefresh,
    onLoadMore: node.onLoadMore,
    children: node.children
        .map((c) => _interpolateCustomProps(c, propsMap, '${nextId}__${c.id}', const []))
        .toList(),
  );
}

DeepNodeDefinition _resolveMobileNodeHelper(DeepAppPackage pkg, DeepNodeDefinition node, int depth) {
  if (depth > 8) return node;
  var cur = node;
  if (cur.type.startsWith('custom:') && !pkg.isV3Contract) {
    final key = cur.type.substring('custom:'.length);
    final def = pkg.components[key];
    if (def != null && !def.usesRuntimeScope) {
      final mergedProps = {...def.effectiveDefaults, ...cur.props};
      cur = _interpolateCustomProps(def.root, mergedProps, '${cur.id}__${def.root.id}', cur.onClick);
    }
  }
  var resolvedType = cur.type;
  var resolvedVariant = cur.variant;
  if (DeepAppPackage.desktopSupersetTypes.contains(cur.type)) {
    if (cur.mobileFallback != null) {
      cur = cur.mobileFallback!;
      resolvedType = cur.type;
      resolvedVariant = cur.variant;
    } else {
      final fb = DeepAppPackage._defaultMobileFallbacks[cur.type];
      if (fb != null) {
        resolvedType = fb.type;
        resolvedVariant = fb.variant;
      }
    }
  }
  return DeepNodeDefinition(
    id: cur.id,
    type: resolvedType,
    variant: resolvedVariant,
    props: cur.props,
    style: cur.style,
    bind: cur.bind,
    pagination: cur.pagination,
    visibleWhen: cur.visibleWhen,
    thenChild: cur.thenChild != null ? _resolveMobileNodeHelper(pkg, cur.thenChild!, depth + 1) : null,
    elseChild: cur.elseChild != null ? _resolveMobileNodeHelper(pkg, cur.elseChild!, depth + 1) : null,
    cases: cur.cases.map((k, v) => MapEntry(k, _resolveMobileNodeHelper(pkg, v, depth + 1))),
    defaultCase: cur.defaultCase != null ? _resolveMobileNodeHelper(pkg, cur.defaultCase!, depth + 1) : null,
    itemTemplate: cur.itemTemplate != null ? _resolveMobileNodeHelper(pkg, cur.itemTemplate!, depth + 1) : null,
    onClick: cur.onClick,
    onRemove: cur.onRemove,
    onChange: cur.onChange,
    onChangeEnd: cur.onChangeEnd,
    onSubmit: cur.onSubmit,
    onRefresh: cur.onRefresh,
    onLoadMore: cur.onLoadMore,
    events: cur.events,
    children: cur.children.map((c) => _resolveMobileNodeHelper(pkg, c, depth + 1)).toList(),
  );
}

Map<String, ({String pipelinePrefix, String pagePrefix})> _parsePackageReplaces(dynamic raw) {
  final out = <String, ({String pipelinePrefix, String pagePrefix})>{};
  if (raw is List) {
    for (final item in raw) {
      final id = '$item'.trim();
      if (id.isNotEmpty) out[id] = (pipelinePrefix: '', pagePrefix: '');
    }
    return out;
  }
  if (raw is Map) {
    raw.forEach((k, v) {
      final id = '$k'.trim();
      if (id.isEmpty) return;
      if (v is Map) {
        out[id] = (
          pipelinePrefix: '${v['pipelinePrefix'] ?? ''}'.trim(),
          pagePrefix: '${v['pagePrefix'] ?? ''}'.trim(),
        );
      } else {
        out[id] = (pipelinePrefix: '', pagePrefix: '');
      }
    });
  }
  return out;
}
