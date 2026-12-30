import 'dart:convert';
import 'dart:io';
import 'deep_app_onboarding_guide.dart';

part 'deep_page_models_templates_part.dart';

class DeepStyleRecipe {
  final String preset;
  final String? brandAccent;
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
    this.brandAccent,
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
      brandAccent: json['brandAccent']?.toString(),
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
        if (brandAccent != null) 'brandAccent': brandAccent,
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
  final Map<String, dynamic> style;
  final String? bind;
  final Map<String, dynamic>? pagination;
  final dynamic visibleWhen;
  final DeepNodeDefinition? thenChild;
  final DeepNodeDefinition? elseChild;
  final Map<String, DeepNodeDefinition> cases;
  final DeepNodeDefinition? defaultCase;
  final DeepNodeDefinition? itemTemplate;
  final DeepNodeDefinition? mobileFallback;
  final List<Map<String, dynamic>> onClick;
  final List<Map<String, dynamic>> onRemove;
  final List<Map<String, dynamic>> onChange;
  final List<Map<String, dynamic>> onChangeEnd;
  final List<Map<String, dynamic>> onSubmit;
  final List<Map<String, dynamic>> onRefresh;
  final List<Map<String, dynamic>> onLoadMore;
  final Map<String, List<Map<String, dynamic>>> events;
  final Map<String, List<DeepNodeDefinition>> slots;
  final List<DeepNodeDefinition> children;

  const DeepNodeDefinition({
    required this.id, required this.type, this.variant,
    this.props = const {}, this.style = const {}, this.bind, this.pagination, this.visibleWhen,
    this.thenChild, this.elseChild, this.cases = const {}, this.defaultCase, this.itemTemplate, this.mobileFallback,
    this.onClick = const [], this.onRemove = const [], this.onChange = const [], this.onChangeEnd = const [],
    this.onSubmit = const [], this.onRefresh = const [], this.onLoadMore = const [],
    this.events = const {}, this.slots = const {}, this.children = const [],
  });

  factory DeepNodeDefinition.fromJson(Map<String, dynamic> json) {
    List<Map<String, dynamic>> parseActs(dynamic raw) {
      if (raw is! List) return const [];
      return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
    DeepNodeDefinition? parseOpt(dynamic raw) => raw is Map ? DeepNodeDefinition.fromJson(Map<String, dynamic>.from(raw)) : null;
    final parsedCases = <String, DeepNodeDefinition>{};
    if (json['cases'] is Map) {
      (json['cases'] as Map).forEach((k, v) { if (v is Map) parsedCases['$k'] = DeepNodeDefinition.fromJson(Map<String, dynamic>.from(v)); });
    }
    final parsedEvents = <String, List<Map<String, dynamic>>>{};
    if (json['events'] is Map) {
      (json['events'] as Map).forEach((k, v) => parsedEvents['$k'] = parseActs(v));
    }
    final parsedSlots = <String, List<DeepNodeDefinition>>{};
    if (json['slots'] is Map) {
      (json['slots'] as Map).forEach((k, v) {
        if (v is List) parsedSlots['$k'] = v.whereType<Map>().map((c) => DeepNodeDefinition.fromJson(Map<String, dynamic>.from(c))).toList();
      });
    }

    return DeepNodeDefinition(
      id: json['id']?.toString() ?? 'node',
      type: json['type']?.toString() ?? 'Box',
      variant: json['variant']?.toString(),
      props: json['props'] is Map ? Map<String, dynamic>.from(json['props']) : const {},
      style: json['style'] is Map ? Map<String, dynamic>.from(json['style']) : const {},
      bind: json['bind']?.toString(),
      pagination: json['pagination'] is Map ? Map<String, dynamic>.from(json['pagination']) : null,
      visibleWhen: json['visibleWhen'],
      thenChild: parseOpt(json['thenChild']),
      elseChild: parseOpt(json['elseChild']),
      cases: parsedCases,
      defaultCase: parseOpt(json['defaultCase']),
      itemTemplate: parseOpt(json['itemTemplate']),
      mobileFallback: parseOpt(json['mobileFallback']),
      onClick: parseActs(json['onClick'] ?? json['itemTap'] ?? json['onItemTap']),
      onRemove: parseActs(json['onRemove']),
      onChange: parseActs(json['onChange']),
      onChangeEnd: parseActs(json['onChangeEnd']),
      onSubmit: parseActs(json['onSubmit']),
      onRefresh: parseActs(json['onRefresh']),
      onLoadMore: parseActs(json['onLoadMore']),
      events: parsedEvents,
      slots: parsedSlots,
      children: (json['children'] is List)
          ? (json['children'] as List).whereType<Map>().map((c) => DeepNodeDefinition.fromJson(Map<String, dynamic>.from(c))).toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id, 'type': type,
        if (variant != null) 'variant': variant,
        if (props.isNotEmpty) 'props': props,
        if (style.isNotEmpty) 'style': style,
        if (bind != null) 'bind': bind,
        if (pagination != null) 'pagination': pagination,
        if (visibleWhen != null) 'visibleWhen': visibleWhen,
        if (thenChild != null) 'thenChild': thenChild!.toJson(),
        if (elseChild != null) 'elseChild': elseChild!.toJson(),
        if (cases.isNotEmpty) 'cases': cases.map((k, v) => MapEntry(k, v.toJson())),
        if (defaultCase != null) 'defaultCase': defaultCase!.toJson(),
        if (itemTemplate != null) 'itemTemplate': itemTemplate!.toJson(),
        if (mobileFallback != null) 'mobileFallback': mobileFallback!.toJson(),
        if (onClick.isNotEmpty) 'onClick': onClick,
        if (onRemove.isNotEmpty) 'onRemove': onRemove,
        if (onChange.isNotEmpty) 'onChange': onChange,
        if (onChangeEnd.isNotEmpty) 'onChangeEnd': onChangeEnd,
        if (onSubmit.isNotEmpty) 'onSubmit': onSubmit,
        if (onRefresh.isNotEmpty) 'onRefresh': onRefresh,
        if (onLoadMore.isNotEmpty) 'onLoadMore': onLoadMore,
        if (events.isNotEmpty) 'events': events,
        if (slots.isNotEmpty) 'slots': slots.map((k, v) => MapEntry(k, v.map((e) => e.toJson()).toList())),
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
  final Map<String, dynamic> propsSchema;
  final List<String> events;
  final DeepNodeDefinition root;

  const CompositeComponentDef({
    required this.name,
    this.defaultProps = const {},
    this.propsSchema = const {},
    this.events = const [],
    required this.root,
  });

  Map<String, dynamic> get effectiveDefaults {
    final d = propsSchema['defaults'];
    return d is Map ? {...defaultProps, ...Map<String, dynamic>.from(d)} : defaultProps;
  }

  bool get usesRuntimeScope => propsSchema.isNotEmpty || events.isNotEmpty;

  factory CompositeComponentDef.fromJson(Map<String, dynamic> json) => CompositeComponentDef(
        name: json['name']?.toString() ?? '自定义组件',
        defaultProps: _coerceJsonMap(json['defaultProps']),
        propsSchema: _coerceJsonMap(json['propsSchema']),
        events: json['events'] is List ? (json['events'] as List).map((e) => e.toString()).toList() : const [],
        root: DeepNodeDefinition.fromJson(_coerceJsonMap(json['root'])),
      );

  Map<String, dynamic> toJson() => {
        'name': name,
        if (defaultProps.isNotEmpty) 'defaultProps': defaultProps,
        if (propsSchema.isNotEmpty) 'propsSchema': propsSchema,
        if (events.isNotEmpty) 'events': events,
        'root': root.toJson(),
      };
}

class DeepPageDefinition {
  final String title;
  final List<String> targets;
  final Map<String, dynamic> paramsSchema;
  final Map<String, dynamic> state;
  final Map<String, dynamic> computed;
  final List<Map<String, dynamic>> onLoad;
  final List<Map<String, dynamic>> onResume;
  final List<Map<String, dynamic>> onReachBottom;
  final Map<String, dynamic>? pagination;
  final DeepNodeDefinition root;

  const DeepPageDefinition({
    required this.title,
    this.targets = const ['desktop', 'mobile'],
    this.paramsSchema = const {},
    this.state = const {},
    this.computed = const {},
    this.onLoad = const [],
    this.onResume = const [],
    this.onReachBottom = const [],
    this.pagination,
    required this.root,
  });

  bool get supportsMobile => targets.isEmpty || targets.contains('mobile');

  factory DeepPageDefinition.fromJson(Map<String, dynamic> json) => DeepPageDefinition(
        title: json['title']?.toString() ?? '',
        targets: (json['targets'] is List)
            ? (json['targets'] as List).map((e) => e.toString()).toList()
            : const ['desktop', 'mobile'],
        paramsSchema: _coerceJsonMap(json['paramsSchema']),
        state: _coerceJsonMap(json['state']),
        computed: _coerceJsonMap(json['computed']),
        onLoad: (json['onLoad'] is List)
            ? (json['onLoad'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [],
        onResume: (json['onResume'] is List)
            ? (json['onResume'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [],
        onReachBottom: (json['onReachBottom'] is List)
            ? (json['onReachBottom'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const [],
        pagination: json['pagination'] is Map ? Map<String, dynamic>.from(json['pagination']) : null,
        root: DeepNodeDefinition.fromJson(_coerceJsonMap(json['root'])),
      );

  Map<String, dynamic> toJson() => {
        'title': title,
        'targets': targets,
        if (paramsSchema.isNotEmpty) 'paramsSchema': paramsSchema,
        'state': state,
        if (computed.isNotEmpty) 'computed': computed,
        if (onLoad.isNotEmpty) 'onLoad': onLoad,
        if (onResume.isNotEmpty) 'onResume': onResume,
        if (onReachBottom.isNotEmpty) 'onReachBottom': onReachBottom,
        if (pagination != null) 'pagination': pagination,
        'root': root.toJson(),
      };
}

class DeepAppPackage {
  final String id;
  final String name;
  final int version;
  final String entryPage;
  final String? dslContract;
  final DeepAppOnboardingGuide? onboardingGuide;
  final Map<String, dynamic> appState;
  final DeepStyleRecipe styleRecipe;
  final List<String> roles;
  final List<String> protocols;
  final Map<String, dynamic> compatibility;
  final Map<String, ({String pipelinePrefix, String pagePrefix})> replaces;
  final Map<String, dynamic> exports;
  final Map<String, dynamic> contributes;
  final Map<String, CompositeComponentDef> components;
  final Map<String, Map<String, dynamic>> functions;
  final Map<String, List<Map<String, dynamic>>> pipelines;
  final Map<String, Map<String, dynamic>> pipelineMeta;
  final Map<String, DeepPageDefinition> pages;

  const DeepAppPackage({
    required this.id,
    required this.name,
    required this.version,
    required this.entryPage,
    this.dslContract,
    this.onboardingGuide,
    this.appState = const {},
    this.styleRecipe = const DeepStyleRecipe(),
    this.roles = const [],
    this.protocols = const [],
    this.compatibility = const {},
    this.replaces = const {},
    this.exports = const {},
    this.contributes = const {},
    this.components = const {},
    this.functions = const {},
    this.pipelines = const {},
    this.pipelineMeta = const {},
    required this.pages,
  });

  bool get isV2Contract => isStrictContract;
  bool get isV3Contract => dslContract == 'v3' || dslContract == 'v4';
  bool get isStrictContract => dslContract == 'v2' || dslContract == 'v3' || dslContract == 'v4';

  String? pipelineCachePolicy(String pipelineName) => pipelineMeta[pipelineName]?['cachePolicy']?.toString();

  int? pipelineCacheTtlMs(String pipelineName) {
    final raw = pipelineMeta[pipelineName]?['cacheTtlMs'];
    return raw is num ? raw.toInt() : int.tryParse('${raw ?? ''}');
  }

  static const Set<String> desktopSupersetTypes = {'BentoBoard', 'ProDataTable', 'ChartCard'};
  static const Map<String, ({String type, String variant})> _defaultMobileFallbacks = {
    'BentoBoard': (type: 'Section', variant: 'minimal-clean'),
    'ProDataTable': (type: 'DataList', variant: 'compact'),
    'ChartCard': (type: 'DataList', variant: 'ranked'),
  };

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

    final pMeta = <String, Map<String, dynamic>>{};
    rawPipelines.forEach((k, v) {
      final m = _coerceJsonMap(v);
      if (m.isNotEmpty) pMeta[k] = m;
    });

    return DeepAppPackage(
      id: app['id']?.toString() ?? 'unknown-app',
      name: app['name']?.toString() ?? '微应用',
      version: int.tryParse(app['version']?.toString() ?? '1') ?? 1,
      entryPage: app['entryPage']?.toString() ?? (pages.keys.isNotEmpty ? pages.keys.first : 'home'),
      dslContract: json['dslContract']?.toString(),
      onboardingGuide: DeepAppOnboardingGuide.tryParse(app['onboardingGuide']),
      appState: _coerceJsonMap(json['appState']),
      styleRecipe: DeepStyleRecipe.fromJson(styleMap.isNotEmpty ? styleMap : null),
      roles: (json['roles'] is List) ? (json['roles'] as List).map((e) => e.toString()).toList() : const [],
      protocols: (json['protocols'] is List) ? (json['protocols'] as List).map((e) => e.toString()).toList() : const [],
      compatibility: _coerceJsonMap(json['compatibility']),
      replaces: _parsePackageReplaces(json['replaces']),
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
      pipelineMeta: pMeta,
      pages: pages,
    );
  }

  Map<String, DeepPageDefinition> get mobilePages =>
      Map.fromEntries(pages.entries.where((e) => e.value.supportsMobile));

  bool get isViewportBrowserShell {
    final entry = pages[entryPage];
    if (entry == null || entry.root.type != 'Page') return false;
    return entry.root.children.any((c) =>
        c.type == 'WebEmbed' &&
        '${c.props['chrome'] ?? ''}'.trim().toLowerCase() == 'quark');
  }

  bool get isAppShell {
    if (styleRecipe.chrome == 'app-shell') return true;
    final entry = pages[entryPage];
    return entry?.root.type == 'SidebarShell' || isViewportBrowserShell;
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

  /// 工具/能力底座或无全网搜索能力的 DeepApp 不应叠加主页「或全网搜索」悬浮胶囊
  static bool shouldHideHomeSearchForSourceJson(String? raw) {
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return false;
      final map = Map<String, dynamic>.from(decoded);
      final appMap = map['app'] is Map ? Map<String, dynamic>.from(map['app'] as Map) : const <String, dynamic>{};
      final slots = map['contributes'] is Map ? (map['contributes'] as Map)['slots'] : null;
      final hasSidebarPanel = slots is List && slots.any((s) => s is Map && '${s['slot'] ?? ''}'.trim() == 'sidebar.panel');
      if (map['capabilityBase'] == true ||
          appMap['capabilityBase'] == true ||
          appMap['hiddenInLauncher'] == true ||
          hasSidebarPanel) {
        return true;
      }
      final pkg = DeepAppPackage.fromJson(map);
      return pkg.roles.contains('system-utility') || (!pkg.pipelines.containsKey('search') && !pkg.isAppShell);
    } catch (_) {
      return false;
    }
  }

  DeepNodeDefinition resolveMobileNode(DeepNodeDefinition node, [int depth = 0]) =>
      _resolveMobileNodeHelper(this, node, depth);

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

