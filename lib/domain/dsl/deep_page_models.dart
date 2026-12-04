import 'dart:convert';
import 'dart:io';

class DeepStyleRecipe {
  final String preset;
  final String chrome;
  final String surfaceMode;
  final String heroVariant;
  final String cardVariant;
  final String filterVariant;
  final String sectionHeaderVariant;
  final String episodeVariant;
  final String density;

  const DeepStyleRecipe({
    this.preset = 'cinema',
    this.chrome = 'standard',
    this.surfaceMode = 'auto',
    this.heroVariant = 'cinema-bleed',
    this.cardVariant = 'poster',
    this.filterVariant = 'glass',
    this.sectionHeaderVariant = 'accent-bar',
    this.episodeVariant = 'soft',
    this.density = 'default',
  });

  factory DeepStyleRecipe.fromJson(Map<String, dynamic>? json) {
    if (json == null) return const DeepStyleRecipe();
    final preset = json['preset']?.toString() ?? 'cinema';
    return DeepStyleRecipe(
      preset: preset,
      chrome: json['chrome']?.toString() ?? (preset == 'editorial' ? 'app-shell' : 'standard'),
      surfaceMode: json['surfaceMode']?.toString() ?? (preset == 'cinema' ? 'dark' : 'auto'),
      heroVariant: json['heroVariant']?.toString() ?? (preset == 'editorial' ? 'split-poster-card' : 'cinema-bleed'),
      cardVariant: json['cardVariant']?.toString() ?? 'poster',
      filterVariant: json['filterVariant']?.toString() ?? 'glass',
      sectionHeaderVariant: json['sectionHeaderVariant']?.toString() ?? 'accent-bar',
      episodeVariant: json['episodeVariant']?.toString() ?? 'soft',
      density: json['density']?.toString() ?? 'default',
    );
  }

  Map<String, dynamic> toJson() => {
        'preset': preset,
        'chrome': chrome,
        'surfaceMode': surfaceMode,
        'heroVariant': heroVariant,
        'cardVariant': cardVariant,
        'filterVariant': filterVariant,
        'sectionHeaderVariant': sectionHeaderVariant,
        'episodeVariant': episodeVariant,
        'density': density,
      };
}

class DeepNodeDefinition {
  final String id;
  final String type;
  final String? variant;
  final Map<String, dynamic> props;
  final String? bind;
  final dynamic visibleWhen;
  final DeepNodeDefinition? itemTemplate;
  final DeepNodeDefinition? mobileFallback;
  final List<Map<String, dynamic>> onClick;
  final List<Map<String, dynamic>> onRemove;
  final List<Map<String, dynamic>> onChange;
  final List<Map<String, dynamic>> onSubmit;
  final List<DeepNodeDefinition> children;

  const DeepNodeDefinition({
    required this.id,
    required this.type,
    this.variant,
    this.props = const {},
    this.bind,
    this.visibleWhen,
    this.itemTemplate,
    this.mobileFallback,
    this.onClick = const [],
    this.onRemove = const [],
    this.onChange = const [],
    this.onSubmit = const [],
    this.children = const [],
  });

  factory DeepNodeDefinition.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> parseActs(dynamic raw) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }

    return DeepNodeDefinition(
      id: json['id']?.toString() ?? 'node',
      type: json['type']?.toString() ?? 'Box',
      variant: json['variant']?.toString(),
      props: json['props'] is Map ? Map<String, dynamic>.from(json['props']) : const {},
      bind: json['bind']?.toString(),
      visibleWhen: json['visibleWhen'],
      itemTemplate: json['itemTemplate'] is Map
          ? DeepNodeDefinition.fromJson(Map<String, dynamic>.from(json['itemTemplate']))
          : null,
      mobileFallback: json['mobileFallback'] is Map
          ? DeepNodeDefinition.fromJson(Map<String, dynamic>.from(json['mobileFallback']))
          : null,
      onClick: parseActs(json['onClick']),
      onRemove: parseActs(json['onRemove']),
      onChange: parseActs(json['onChange']),
      onSubmit: parseActs(json['onSubmit']),
      children: (json['children'] is List)
          ? (json['children'] as List)
              .whereType<Map>()
              .map((c) => DeepNodeDefinition.fromJson(Map<String, dynamic>.from(c)))
              .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        if (variant != null) 'variant': variant,
        if (props.isNotEmpty) 'props': props,
        if (bind != null) 'bind': bind,
        if (visibleWhen != null) 'visibleWhen': visibleWhen,
        if (itemTemplate != null) 'itemTemplate': itemTemplate!.toJson(),
        if (mobileFallback != null) 'mobileFallback': mobileFallback!.toJson(),
        if (onClick.isNotEmpty) 'onClick': onClick,
        if (onRemove.isNotEmpty) 'onRemove': onRemove,
        if (onChange.isNotEmpty) 'onChange': onChange,
        if (onSubmit.isNotEmpty) 'onSubmit': onSubmit,
        if (children.isNotEmpty) 'children': children.map((e) => e.toJson()).toList(),
      };
}

Map<String, dynamic> _coerceJsonMap(dynamic raw) {
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
  }
  return const <String, dynamic>{};
}

class CompositeComponentDef {
  final String name;
  final Map<String, dynamic> defaultProps;
  final DeepNodeDefinition root;

  const CompositeComponentDef({
    required this.name,
    this.defaultProps = const {},
    required this.root,
  });

  factory CompositeComponentDef.fromJson(Map<String, dynamic> json) => CompositeComponentDef(
        name: json['name']?.toString() ?? '自定义组件',
        defaultProps: _coerceJsonMap(json['defaultProps']),
        root: DeepNodeDefinition.fromJson(_coerceJsonMap(json['root'])),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        if (defaultProps.isNotEmpty) 'defaultProps': defaultProps,
        'root': root.toJson(),
      };
}

class DeepPageDefinition {
  final String title;
  final List<String> targets;
  final Map<String, dynamic> state;
  final List<Map<String, dynamic>> onLoad;
  final List<Map<String, dynamic>> onReachBottom;
  final DeepNodeDefinition root;

  const DeepPageDefinition({
    required this.title,
    this.targets = const ['desktop', 'mobile'],
    this.state = const {},
    this.onLoad = const [],
    this.onReachBottom = const [],
    required this.root,
  });

  bool get supportsMobile => targets.isEmpty || targets.contains('mobile');

  factory DeepPageDefinition.fromJson(Map<String, dynamic> json) => DeepPageDefinition(
        title: json['title']?.toString() ?? '',
        targets: (json['targets'] is List)
            ? (json['targets'] as List).map((e) => e.toString()).toList()
            : const ['desktop', 'mobile'],
        state: _coerceJsonMap(json['state']),
        onLoad: (json['onLoad'] is List)
            ? (json['onLoad'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [],
        onReachBottom: (json['onReachBottom'] is List)
            ? (json['onReachBottom'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [],
        root: DeepNodeDefinition.fromJson(_coerceJsonMap(json['root'])),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'targets': targets,
        'state': state,
        if (onLoad.isNotEmpty) 'onLoad': onLoad,
        if (onReachBottom.isNotEmpty) 'onReachBottom': onReachBottom,
        'root': root.toJson(),
      };
}

class DeepAppPackage {
  final String id;
  final String name;
  final int version;
  final String entryPage;
  final DeepStyleRecipe styleRecipe;
  final List<String> roles;
  final List<String> protocols;
  final Map<String, dynamic> exports;
  final Map<String, dynamic> contributes;
  final Map<String, CompositeComponentDef> components;
  final Map<String, Map<String, dynamic>> functions;
  final Map<String, List<Map<String, dynamic>>> pipelines;
  final Map<String, DeepPageDefinition> pages;

  const DeepAppPackage({
    required this.id,
    required this.name,
    required this.version,
    required this.entryPage,
    this.styleRecipe = const DeepStyleRecipe(),
    this.roles = const [],
    this.protocols = const [],
    this.exports = const {},
    this.contributes = const {},
    this.components = const {},
    this.functions = const {},
    this.pipelines = const {},
    required this.pages,
  });

  static const Set<String> desktopSupersetTypes = {'BentoBoard', 'ProDataTable', 'ChartCard'};

  static bool isValidJson(Map<String, dynamic> json) {
    return json['kind'] == 'DeepApp' &&
        json['schemaVersion'] == '1.0' &&
        json['app'] is Map &&
        json['pages'] is Map &&
        (json['pages'] as Map).isNotEmpty;
  }

  factory DeepAppPackage.fromJson(Map<String, dynamic> rawJson) {
    final json = _expandDataTemplates(rawJson);
    final app = _coerceJsonMap(json['app']);
    final rawPages = _coerceJsonMap(json['pages']);
    final rawPipelines = _coerceJsonMap(json['pipelines']);
    final rawComps = _coerceJsonMap(json['components']);
    final styleMap = _coerceJsonMap(json['styleRecipe']);

    final comps = <String, CompositeComponentDef>{};
    rawComps.forEach((k, v) { final m = _coerceJsonMap(v); if (m.isNotEmpty) comps[k] = CompositeComponentDef.fromJson(m); });
    final pages = <String, DeepPageDefinition>{};
    rawPages.forEach((k, v) { final m = _coerceJsonMap(v); if (m.isNotEmpty) pages[k] = DeepPageDefinition.fromJson(m); });

    return DeepAppPackage(
      id: app['id']?.toString() ?? 'unknown-app',
      name: app['name']?.toString() ?? '微应用',
      version: int.tryParse(app['version']?.toString() ?? '1') ?? 1,
      entryPage: app['entryPage']?.toString() ?? (pages.keys.isNotEmpty ? pages.keys.first : 'home'),
      styleRecipe: DeepStyleRecipe.fromJson(styleMap.isNotEmpty ? styleMap : null),
      roles: (json['roles'] is List) ? (json['roles'] as List).map((e) => e.toString()).toList() : const [],
      protocols: (json['protocols'] is List) ? (json['protocols'] as List).map((e) => e.toString()).toList() : const [],
      exports: _coerceJsonMap(json['exports']),
      contributes: _coerceJsonMap(json['contributes']),
      components: comps,
      functions: _coerceJsonMap(json['functions']).map((k, v) => MapEntry(k, _coerceJsonMap(v))),
      pipelines: rawPipelines.map((k, v) {
        dynamic stepsRaw = _coerceJsonMap(v)['steps'];
        if (stepsRaw == null && v is String && v.trim().startsWith('[')) {
          try { stepsRaw = jsonDecode(v.trim()); } catch (_) {}
        }
        final steps = stepsRaw is List ? stepsRaw : (v is List ? v : const []);
        return MapEntry(k, steps.whereType<Map>().map((s) => Map<String, dynamic>.from(s)).toList());
      }),
      pages: pages,
    );
  }

  Map<String, DeepPageDefinition> get mobilePages =>
      Map.fromEntries(pages.entries.where((e) => e.value.supportsMobile));

  bool get isAppShell {
    if (styleRecipe.chrome == 'app-shell') return true;
    final entry = pages[entryPage];
    return entry?.root.type == 'SidebarShell';
  }

  static bool isAppShellSourceJson(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final pkg = DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded));
      return pkg.isAppShell;
    } catch (_) {
      return false;
    }
  }

  DeepNodeDefinition resolveMobileNode(DeepNodeDefinition node, [int depth = 0]) {
    if (depth > 8) return node;
    var cur = node;
    if (cur.type.startsWith('custom:')) {
      final key = cur.type.substring('custom:'.length);
      final def = components[key];
      if (def != null) {
        final mergedProps = {...def.defaultProps, ...cur.props};
        cur = _interpolateCustomProps(def.root, mergedProps, '${cur.id}__${def.root.id}', cur.onClick);
      }
    }
    if (desktopSupersetTypes.contains(cur.type) && cur.mobileFallback != null) {
      cur = cur.mobileFallback!;
    }
    return DeepNodeDefinition(
      id: cur.id,
      type: cur.type,
      variant: cur.variant,
      props: cur.props,
      bind: cur.bind,
      visibleWhen: cur.visibleWhen,
      itemTemplate: cur.itemTemplate != null ? resolveMobileNode(cur.itemTemplate!, depth + 1) : null,
      onClick: cur.onClick,
      onChange: cur.onChange,
      onSubmit: cur.onSubmit,
      children: cur.children.map((c) => resolveMobileNode(c, depth + 1)).toList(),
    );
  }

  static Map<String, dynamic> decodeShareCommandMap(String rawCommand) {
    final trimmed = rawCommand.trim();
    if (trimmed.startsWith('dcapp1j:')) {
      final payload = base64Url.normalize(trimmed.substring('dcapp1j:'.length));
      final map = jsonDecode(utf8.decode(base64Url.decode(payload))) as Map<String, dynamic>;
      if (!isValidJson(map)) throw const FormatException('分享口令内容未通过 DeepPage 校验');
      return map;
    }
    if (!trimmed.startsWith('dcapp1:')) {
      throw const FormatException('非法的 DeepApp 分享口令前缀');
    }
    final payload = base64Url.normalize(trimmed.substring('dcapp1:'.length));
    final inflated = ZLibCodec(raw: true).decode(base64Url.decode(payload));
    final map = jsonDecode(utf8.decode(inflated)) as Map<String, dynamic>;
    if (!isValidJson(map)) throw const FormatException('分享口令内容未通过 DeepPage 校验');
    return map;
  }

  static DeepAppPackage decodeShareCommand(String rawCommand) =>
      DeepAppPackage.fromJson(decodeShareCommandMap(rawCommand));
}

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
    onClick: node.onClick.isNotEmpty ? node.onClick : outerClick,
    children: node.children
        .map((c) => _interpolateCustomProps(c, propsMap, '${nextId}__${c.id}', const []))
        .toList(),
  );
}
