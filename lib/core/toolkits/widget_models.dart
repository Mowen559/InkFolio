/// Forward / CapyPlayer 组件参数定义
class WidgetParam {
  final String name;
  final String title;
  final String type; // input | constant | enumeration | count | page | offset
  final String description;
  final String value;
  final List<Map<String, String>> enumOptions;
  final String? belongTo;

  const WidgetParam({
    required this.name,
    required this.title,
    this.type = 'input',
    this.description = '',
    this.value = '',
    this.enumOptions = const [],
    this.belongTo,
  });

  factory WidgetParam.fromMap(Map<String, dynamic> map) {
    final opts = <Map<String, String>>[];
    final rawOpts = map['enumOptions'] ?? map['options'];
    if (rawOpts is List) {
      for (final o in rawOpts) {
        if (o is Map) {
          opts.add({
            'title': '${o['title'] ?? o['label'] ?? o['name'] ?? o['value'] ?? ''}',
            'value': '${o['value'] ?? o['id'] ?? o['title'] ?? ''}',
          });
        } else if (o != null) {
          opts.add({'title': '$o', 'value': '$o'});
        }
      }
    }
    String? belong;
    if (map['belongTo'] is Map) {
      belong = '${map['belongTo']['paramName'] ?? ''}';
    } else if (map['belongTo'] != null) {
      belong = '${map['belongTo']}';
    }
    return WidgetParam(
      name: '${map['name'] ?? ''}'.trim(),
      title: '${map['title'] ?? map['name'] ?? ''}'.trim(),
      type: '${map['type'] ?? 'input'}'.trim(),
      description: '${map['description'] ?? ''}'.trim(),
      value: '${map['value'] ?? ''}',
      enumOptions: opts,
      belongTo: belong,
    );
  }

  Map<String, dynamic> toMap() => {
        'name': name,
        'title': title,
        'type': type,
        if (description.isNotEmpty) 'description': description,
        if (value.isNotEmpty) 'value': value,
        if (enumOptions.isNotEmpty) 'enumOptions': enumOptions,
        if (belongTo != null && belongTo!.isNotEmpty) 'belongTo': belongTo,
      };
}

/// Forward / CapyPlayer 组件导出模块定义
class WidgetModule {
  final String id;
  final String title;
  final String description;
  final bool requiresWebView;
  final String functionName;
  final bool sectionMode;
  final int cacheDuration;
  final String type; // video | danmu | live | subtitle
  final List<WidgetParam> params;

  const WidgetModule({
    required this.id,
    required this.title,
    this.description = '',
    this.requiresWebView = false,
    required this.functionName,
    this.sectionMode = false,
    this.cacheDuration = 3600,
    this.type = 'video',
    this.params = const [],
  });

  factory WidgetModule.fromMap(Map<String, dynamic> map, int index) {
    final rawParams = map['params'] is List ? (map['params'] as List).whereType<Map>().toList() : const <Map>[];
    final fn = '${map['functionName'] ?? map['id'] ?? 'module_$index'}'.trim();
    return WidgetModule(
      id: '${map['id'] ?? fn}'.trim(),
      title: '${map['title'] ?? map['name'] ?? fn}'.trim(),
      description: '${map['description'] ?? ''}'.trim(),
      requiresWebView: map['requiresWebView'] == true,
      functionName: fn,
      sectionMode: map['sectionMode'] == true,
      cacheDuration: int.tryParse('${map['cacheDuration'] ?? 3600}') ?? 3600,
      type: '${map['type'] ?? 'video'}'.trim(),
      params: [for (final p in rawParams) WidgetParam.fromMap(Map<String, dynamic>.from(p))],
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        if (description.isNotEmpty) 'description': description,
        'requiresWebView': requiresWebView,
        'functionName': functionName,
        'sectionMode': sectionMode,
        'cacheDuration': cacheDuration,
        'type': type,
        'params': [for (final p in params) p.toMap()],
      };
}

/// 已安装的 Forward / CapyPlayer JS 组件实体
class ForwardWidgetEntry {
  final String id;
  final String title;
  final String description;
  final String author;
  final String site;
  final String version;
  final String requiredVersion;
  final int detailCacheDuration;
  final String sourceUrl;
  final String scriptCode;
  final int importedAtMs;
  final List<WidgetModule> modules;
  final List<WidgetParam> globalParams;

  const ForwardWidgetEntry({
    required this.id,
    required this.title,
    this.description = '',
    this.author = '',
    this.site = '',
    this.version = '1.0.0',
    this.requiredVersion = '0.0.1',
    this.detailCacheDuration = 60,
    this.sourceUrl = '',
    required this.scriptCode,
    this.importedAtMs = 0,
    this.modules = const [],
    this.globalParams = const [],
  });

  factory ForwardWidgetEntry.fromMap(Map<String, dynamic> map) {
    final rawMods = map['modules'] is List ? (map['modules'] as List).whereType<Map>().toList() : const <Map>[];
    final rawGParams = map['globalParams'] is List ? (map['globalParams'] as List).whereType<Map>().toList() : const <Map>[];
    return ForwardWidgetEntry(
      id: '${map['id'] ?? ''}'.trim(),
      title: '${map['title'] ?? '未命名组件'}'.trim(),
      description: '${map['description'] ?? ''}'.trim(),
      author: '${map['author'] ?? ''}'.trim(),
      site: '${map['site'] ?? ''}'.trim(),
      version: '${map['version'] ?? '1.0.0'}'.trim(),
      requiredVersion: '${map['requiredVersion'] ?? '0.0.1'}'.trim(),
      detailCacheDuration: int.tryParse('${map['detailCacheDuration'] ?? 60}') ?? 60,
      sourceUrl: '${map['sourceUrl'] ?? ''}'.trim(),
      scriptCode: '${map['scriptCode'] ?? ''}',
      importedAtMs: int.tryParse('${map['importedAtMs'] ?? 0}') ?? 0,
      modules: [
        for (var i = 0; i < rawMods.length; i++) WidgetModule.fromMap(Map<String, dynamic>.from(rawMods[i]), i),
      ],
      globalParams: [for (final p in rawGParams) WidgetParam.fromMap(Map<String, dynamic>.from(p))],
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'description': description,
        'author': author,
        'site': site,
        'version': version,
        'requiredVersion': requiredVersion,
        'detailCacheDuration': detailCacheDuration,
        'sourceUrl': sourceUrl,
        'scriptCode': scriptCode,
        'importedAtMs': importedAtMs,
        'modules': [for (final m in modules) m.toMap()],
        'globalParams': [for (final p in globalParams) p.toMap()],
      };
}

/// 自定义页面区块展示风格
class CustomSectionStyles {
  CustomSectionStyles._();

  static const String carousel = 'carousel';
  static const String posterRow = 'posterRow';
  static const String landscapeRow = 'landscapeRow';
  static const String grid = 'grid';
  static const String rankedList = 'rankedList';

  static String labelOf(String style) {
    switch (style) {
      case carousel:
        return '轮播图';
      case posterRow:
        return '横滑海报';
      case landscapeRow:
        return '横屏卡片';
      case grid:
        return '多列网格';
      case rankedList:
        return '榜单列表';
      default:
        return '轮播图';
    }
  }
}

/// 自定义页面中的一个组件区块
class CustomPageSection {
  final String id;
  final String title;
  final String style; // carousel | posterRow | landscapeRow | grid | rankedList
  final String sourceKind; // widget | tmdb | toolkit
  final String widgetId;
  final String moduleFunction;
  final String tmdbEndpoint; // trending_all | trending_movie | trending_tv | discover_movie | discover_tv
  final String toolkitSourceId;
  final Map<String, dynamic> params;
  final int maxItems;

  const CustomPageSection({
    required this.id,
    required this.title,
    this.style = CustomSectionStyles.carousel,
    this.sourceKind = 'widget',
    this.widgetId = '',
    this.moduleFunction = '',
    this.tmdbEndpoint = 'trending_all',
    this.toolkitSourceId = '',
    this.params = const {},
    this.maxItems = 12,
  });

  factory CustomPageSection.fromMap(Map<String, dynamic> map) {
    return CustomPageSection(
      id: '${map['id'] ?? ''}'.trim(),
      title: '${map['title'] ?? '未命名区块'}'.trim(),
      style: '${map['style'] ?? CustomSectionStyles.carousel}'.trim(),
      sourceKind: '${map['sourceKind'] ?? 'widget'}'.trim(),
      widgetId: '${map['widgetId'] ?? ''}'.trim(),
      moduleFunction: '${map['moduleFunction'] ?? ''}'.trim(),
      tmdbEndpoint: '${map['tmdbEndpoint'] ?? 'trending_all'}'.trim(),
      toolkitSourceId: '${map['toolkitSourceId'] ?? ''}'.trim(),
      params: map['params'] is Map ? Map<String, dynamic>.from(map['params']) : const {},
      maxItems: int.tryParse('${map['maxItems'] ?? 12}') ?? 12,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'style': style,
        'sourceKind': sourceKind,
        'widgetId': widgetId,
        'moduleFunction': moduleFunction,
        'tmdbEndpoint': tmdbEndpoint,
        'toolkitSourceId': toolkitSourceId,
        'params': params,
        'maxItems': maxItems,
      };
}

/// 自定义首页定义（在「自定义组件」换源分组中切换）
class CustomPageDef {
  final String id;
  final String title;
  final List<CustomPageSection> sections;
  final int updatedAtMs;

  const CustomPageDef({
    required this.id,
    required this.title,
    this.sections = const [],
    this.updatedAtMs = 0,
  });

  String get summaryText {
    if (sections.isEmpty) return '0 个组件 · 点击添加区块';
    final styles = sections.map((s) => CustomSectionStyles.labelOf(s.style)).toSet().take(3).join(' / ');
    return '${sections.length} 个组件 · $styles';
  }

  String get sourceKey => 'custom_page:$id';

  factory CustomPageDef.fromMap(Map<String, dynamic> map) {
    final rawSecs = map['sections'] is List ? (map['sections'] as List).whereType<Map>().toList() : const <Map>[];
    return CustomPageDef(
      id: '${map['id'] ?? ''}'.trim(),
      title: '${map['title'] ?? '新页面'}'.trim(),
      sections: [for (final s in rawSecs) CustomPageSection.fromMap(Map<String, dynamic>.from(s))],
      updatedAtMs: int.tryParse('${map['updatedAtMs'] ?? 0}') ?? 0,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'title': title,
        'sections': [for (final s in sections) s.toMap()],
        'updatedAtMs': updatedAtMs,
      };
}
