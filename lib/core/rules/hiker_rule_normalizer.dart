import 'dart:convert';
import '../../domain/models/rule.dart';

/// 子页面规范化实体（对应 HikerRule.pages 数组项）
class HikerSubPageDraft {
  final String name;
  final String path;
  final String url;
  final String colType;
  final String rule;

  const HikerSubPageDraft({
    required this.name,
    required this.path,
    this.url = 'hiker://page/empty',
    this.colType = '',
    this.rule = 'js:\nsetResult([]);',
  });

  factory HikerSubPageDraft.fromMap(Map<String, dynamic> map) {
    return HikerSubPageDraft(
      name: (map['name'] ?? map['title'] ?? '').toString(),
      path: (map['path'] ?? '').toString(),
      url: (map['url'] ?? '').toString(),
      colType: (map['col_type'] ?? map['colType'] ?? '').toString(),
      rule: (map['rule'] ?? map['find_rule'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'name': name,
        'path': path,
        'url': url,
        'col_type': colType,
        'rule': rule,
      };

  HikerSubPageDraft copyWith({
    String? name,
    String? path,
    String? url,
    String? colType,
    String? rule,
  }) {
    return HikerSubPageDraft(
      name: name ?? this.name,
      path: path ?? this.path,
      url: url ?? this.url,
      colType: colType ?? this.colType,
      rule: rule ?? this.rule,
    );
  }
}

/// 海阔规则标准化、草稿构建与 JSON 互转工具
///
/// 统一供端内规则编辑器与端侧 MCP 工具调用，严格遵循零内置第三方规则规范。
class HikerRuleNormalizer {
  HikerRuleNormalizer._();

  static const Set<String> _extraKnownKeys = {
    'titleColor',
    'firstHeader',
    'area_name',
    'area_url',
    'year_name',
    'year_url',
    'sort_name',
    'sort_url',
    'detail_col_type',
    'sdetail_col_type',
    'tips',
    'proxy',
    'last_chapter_rule',
  };

  /// 创建完全中立的空白规则草稿骨架（零内置站点代码）
  static HikerRule createEmptyDraft({String? group}) {
    final cleanGroup = (group ?? '').trim();
    return HikerRule(
      id: '',
      title: '',
      author: '',
      version: '0',
      url: 'hiker://empty',
      colType: 'movie_3',
      type: 'video',
      findRule: 'js:\nsetResult([]);',
      pages: '[]',
      group: cleanGroup.isEmpty ? '默认' : cleanGroup,
      ua: 'mobile',
    );
  }

  /// 解析并规整整型版本号字符串（供 "+1" 按钮与导出对齐 FastJSON 整数约束）
  static int parseIntVersion(String raw) {
    final clean = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final direct = int.tryParse(clean);
    if (direct != null) return direct;
    final numeric = double.tryParse(clean);
    return numeric != null ? numeric.toInt() : 0;
  }

  /// 版本号自增 1
  static String bumpVersion(String raw) {
    return (parseIntVersion(raw) + 1).toString();
  }

  /// 解析 pages JSON 为结构化子页面列表
  static List<HikerSubPageDraft> parsePages(String? pagesJson) {
    final raw = pagesJson?.trim() ?? '';
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((e) => HikerSubPageDraft.fromMap(Map<String, dynamic>.from(e)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 将子页面列表序列化为标准紧凑 JSON 字符串
  static String encodePages(List<HikerSubPageDraft> pages) {
    return jsonEncode(pages.map((p) => p.toJson()).toList());
  }

  /// 从 HikerRule.sourceJson 提取额外扩展字段（如 area_name、detail_col_type 等）
  static Map<String, dynamic> extractSourceExtras(String? sourceJson) {
    final raw = sourceJson?.trim() ?? '';
    if (raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return {};
  }

  /// 将任意输入 JSON Map（支持海阔多别名）规范化为 HikerRule 与标准 JSON
  static ({HikerRule rule, Map<String, dynamic> normalizedMap}) normalizeFromMap(
    Map<String, dynamic> input, {
    String? existingId,
    bool generateIdIfMissing = true,
  }) {
    final rawMap = Map<String, dynamic>.from(input);
    final rawSourceExtras = extractSourceExtras(rawMap['source_json']?.toString());
    final mergedExtras = <String, dynamic>{...rawSourceExtras};
    for (final k in _extraKnownKeys) {
      if (rawMap.containsKey(k) && rawMap[k] != null) {
        mergedExtras[k] = rawMap[k];
      }
    }

    String? pickText(List<String> keys) {
      for (final k in keys) {
        final v = rawMap[k] ?? mergedExtras[k];
        if (v == null) continue;
        return v.toString();
      }
      return null;
    }

    final title = (pickText(['title', 'rule_name', 'name', 'ruleName']) ?? '').trim();
    final explicitId = (pickText(['id', 'rule_id', 'ruleId']) ?? existingId ?? '').trim();
    final id = explicitId.isNotEmpty
        ? explicitId
        : (generateIdIfMissing && title.isNotEmpty ? HikerRule.generateStableId(title) : '');

    final rawPages = rawMap['pages'] ?? rawMap['page'] ?? rawMap['pageList'];
    final String? pagesStr;
    if (rawPages == null) {
      pagesStr = null;
    } else if (rawPages is String) {
      pagesStr = rawPages;
    } else {
      pagesStr = jsonEncode(rawPages);
    }

    final versionRaw = rawMap['version'];
    final versionStr = versionRaw == null
        ? '0'
        : parseIntVersion(versionRaw.toString()).toString();

    final group = (pickText(['group', 'rule_group', 'group_lpcolumn']) ?? '默认').trim();
    final colType = (pickText(['col_type', 'colType']) ?? 'movie_3').trim();
    final url = (pickText(['url', 'rule_url', 'ruleUrl', 'home_url', 'homeUrl']) ?? 'hiker://empty').trim();

    final rule = HikerRule(
      id: id,
      title: title,
      author: pickText(['author', 'author_name']) ?? '',
      version: versionStr,
      url: url.isEmpty ? 'hiker://empty' : url,
      colType: colType.isEmpty ? 'movie_3' : colType,
      type: pickText(['type']),
      className: pickText(['class_name', 'className']),
      classUrl: pickText(['class_url', 'classUrl']),
      findRule: pickText(['find_rule', 'findRule', 'findrule', 'home_rule', 'homeRule']),
      searchUrl: pickText(['search_url', 'searchUrl', 'searchurl']),
      searchFind: pickText(['searchFind', 'search_find', 'searchfind', 'searchRule', 'search_rule']),
      detailFindRule: pickText(['detail_find_rule', 'detailFindRule', 'detail_find', 'detailFind']),
      sdetailFindRule: pickText(['sdetail_find_rule', 'sdetailFindRule', 'sdetail_find']),
      preRule: pickText(['preRule', 'prerule', 'pre_rule', 'preprocess']),
      pages: pagesStr,
      icon: pickText(['icon']),
      group: group.isEmpty ? '默认' : group,
      ua: pickText(['ua']),
      sourceJson: mergedExtras.isEmpty ? null : jsonEncode(mergedExtras),
    );

    return (rule: rule, normalizedMap: toEditableJsonMap(rule, includeId: rule.id.isNotEmpty));
  }

  /// 生成可读且兼容海阔官方导入导出的标准 JSON Map
  static Map<String, dynamic> toEditableJsonMap(
    HikerRule rule, {
    bool includeId = false,
    bool decodePagesList = true,
  }) {
    final extras = extractSourceExtras(rule.sourceJson);
    dynamic pagesValue = rule.pages ?? '[]';
    if (decodePagesList && rule.pages != null && rule.pages!.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(rule.pages!);
        if (decoded is List) pagesValue = decoded;
      } catch (_) {}
    }

    final map = <String, dynamic>{
      if (includeId && rule.id.isNotEmpty) 'id': rule.id,
      'title': rule.title,
      'author': rule.author,
      'version': parseIntVersion(rule.version),
      'url': rule.url,
      'col_type': rule.colType,
      if ((rule.type ?? '').isNotEmpty) 'type': rule.type,
      'group': (rule.group ?? '').trim().isEmpty ? '默认' : rule.group!.trim(),
      'ua': (rule.ua ?? '').trim().isEmpty ? 'mobile' : rule.ua!.trim(),
      if ((rule.icon ?? '').isNotEmpty) 'icon': rule.icon,
      if ((rule.className ?? '').isNotEmpty) 'class_name': rule.className,
      if ((rule.classUrl ?? '').isNotEmpty) 'class_url': rule.classUrl,
      if ((rule.preRule ?? '').isNotEmpty) 'preRule': rule.preRule,
      'find_rule': rule.findRule ?? '',
      if ((rule.searchUrl ?? '').isNotEmpty) 'search_url': rule.searchUrl,
      if ((rule.searchFind ?? '').isNotEmpty) 'searchFind': rule.searchFind,
      if ((rule.detailFindRule ?? '').isNotEmpty) 'detail_find_rule': rule.detailFindRule,
      if ((rule.sdetailFindRule ?? '').isNotEmpty) 'sdetail_find_rule': rule.sdetailFindRule,
      'pages': pagesValue,
    };

    for (final k in _extraKnownKeys) {
      final v = extras[k];
      if (v != null && v.toString().isNotEmpty) {
        map[k] = v;
      }
    }
    return map;
  }
}
