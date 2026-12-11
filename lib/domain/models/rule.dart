import 'dart:convert';
import 'package:crypto/crypto.dart';

/// 海阔小程序完整规则聚合根实体
class HikerRule {
  static int _fallbackIdSeq = 0;

  /// 为缺少显式 ID 的规则生成确定性唯一 ID（同名规则自动幂等覆盖升级，批量同毫秒导入绝不撞车）
  static String generateStableId(String title) {
    final normalized = title.trim();
    if (normalized.isNotEmpty && normalized != '未命名规则') {
      final digest = sha256.convert(utf8.encode(normalized)).toString().substring(0, 16);
      return 'rule_$digest';
    }
    return 'rule_${DateTime.now().microsecondsSinceEpoch}_${_fallbackIdSeq++}';
  }
  bool? nativeJavaCompatibility; // Transient page policy; never serialized.
  final String id;
  final String title;
  final String author;
  final String version;
  final String url;
  final String colType;
  final String? type;
  final String? className;
  final String? classUrl;
  final String? findRule;
  final String? searchUrl;
  final String? searchFind;
  final String? detailFindRule;
  final String? sdetailFindRule;
  final String? preRule;
  final String? pages; // JSON string or page list
  final String? icon;
  final String? group;
  final String? ua;
  final String? sourceJson;

  HikerRule({
    required this.id,
    this.nativeJavaCompatibility,
    required this.title,
    this.author = '',
    this.version = '1.0.0',
    required this.url,
    this.colType = 'movie_3',
    this.type,
    this.className,
    this.classUrl,
    this.findRule,
    this.searchUrl,
    this.searchFind,
    this.detailFindRule,
    this.sdetailFindRule,
    this.preRule,
    this.pages,
    this.icon,
    this.group = '默认',
    this.ua,
    this.sourceJson,
  });

  /// 计算规则核心代码与版本的内容指纹 (用于 SWR 缓存精准感知代码变动与自动失效)
  String computeFingerprint() {
    final raw =
        '$version|${findRule?.hashCode ?? 0}|${preRule?.hashCode ?? 0}|${pages?.hashCode ?? 0}|${url.hashCode}|${searchFind?.hashCode ?? 0}|${detailFindRule?.hashCode ?? 0}|${sdetailFindRule?.hashCode ?? 0}|${sourceJson?.hashCode ?? 0}|${className?.hashCode ?? 0}|${classUrl?.hashCode ?? 0}';
    return md5.convert(utf8.encode(raw)).toString().substring(0, 12);
  }

  factory HikerRule.fromJson(Map<String, dynamic> json) {
    return HikerRule._fromPackage(json, importing: true);
  }

  factory HikerRule.fromMap(Map<String, dynamic> map) {
    return HikerRule._fromPackage(map, importing: false);
  }

  factory HikerRule._fromPackage(
    Map<String, dynamic> fields, {
    required bool importing,
  }) {
    final rawSource = fields['source_json'] ?? fields['sourceJson'];
    Map<dynamic, dynamic> source = const {};
    try {
      final decoded = rawSource is String ? jsonDecode(rawSource) : rawSource;
      if (decoded is Map) source = decoded;
    } catch (_) {
      // Older or malformed SQLite rows may have a damaged snapshot but usable columns.
    }

    Object? pick(List<String> keys) {
      Object? empty;
      for (final values in [fields, source]) {
        for (final key in keys) {
          final value = values[key];
          if (value == null) continue;
          if (value is! String || value.isNotEmpty) return value;
          empty = value;
        }
      }
      return empty;
    }

    String? text(List<String> keys) => pick(keys)?.toString();
    final isDeepDsl = fields['kind'] == 'DeepApp' || source['kind'] == 'DeepApp';
    final appMeta = (fields['app'] is Map ? fields['app'] : (source['app'] is Map ? source['app'] : null)) as Map?;
    final resolvedTitle = text(['title', 'rule_name', 'name', 'ruleName']) ??
        appMeta?['name']?.toString() ??
        (importing ? '未命名规则' : '');
    final explicitId = text(['id', 'rule_id', 'ruleId'])?.trim() ??
        (isDeepDsl && appMeta?['id'] != null ? 'deepapp_${appMeta!['id']}' : null);
    final pages =
        pick(['pages', 'page', 'pageList', 'page_list', 'innerPages']);
    return HikerRule(
      id: (explicitId != null && explicitId.isNotEmpty)
          ? explicitId
          : (importing ? generateStableId(resolvedTitle) : ''),
      title: resolvedTitle,
      author: text(['author', 'author_name']) ?? appMeta?['author']?.toString() ?? '',
      version: text(['version']) ?? appMeta?['version']?.toString() ?? '1.0.0',
      url: text(['url', 'rule_url', 'ruleUrl', 'home_url', 'homeUrl']) ??
          (isDeepDsl ? 'deepapp://${appMeta?['id'] ?? 'app'}' : 'hiker://empty'),
      colType: text(['col_type', 'colType']) ?? 'movie_3',
      type: isDeepDsl ? 'deep_app' : text(['type']),
      className: text(['class_name', 'className']),
      classUrl: text(['class_url', 'classUrl']),
      findRule:
          text(['find_rule', 'findRule', 'findrule', 'home_rule', 'homeRule']),
      searchUrl: text(['search_url', 'searchUrl', 'searchurl']),
      searchFind: text([
        'search_find',
        'searchFind',
        'searchfind',
        'searchRule',
        'search_rule'
      ]),
      detailFindRule: text([
        'detail_find_rule',
        'detailFindRule',
        'detail_find',
        'detailFind',
        'detail_rule'
      ]),
      sdetailFindRule: text([
        'sdetail_find_rule',
        'sdetailFindRule',
        'sdetail_find',
        'search_detail_find'
      ]),
      preRule:
          text(['preRule', 'prerule', 'pre_rule', 'preprocess', 'preProcess']),
      pages: _encodePagesFieldSafely(pages),
      icon: text(['icon', 'icon_url', 'iconUrl']) ?? appMeta?['icon']?.toString(),
      group: text(importing
              ? ['group_lpcolumn', 'group', 'rule_group']
              : ['rule_group', 'group_lpcolumn', 'group']) ??
          '默认',
      ua: text(['ua']),
      sourceJson: _encodeSourceJsonFieldSafely(rawSource, fields, importing: importing),
    );
  }

  static String? _encodePagesFieldSafely(Object? pages) {
    if (pages == null) return null;
    if (pages is String) return pages;
    try {
      return jsonEncode(pages);
    } catch (_) {
      return pages.toString();
    }
  }

  static String? _encodeSourceJsonFieldSafely(
    Object? rawSource,
    Map<String, dynamic> fields, {
    required bool importing,
  }) {
    if (rawSource is String) return rawSource;
    if (rawSource == null && !importing) return null;
    try {
      return jsonEncode(rawSource ?? fields);
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'author': author,
      'version': version,
      'url': url,
      'col_type': colType,
      'type': type,
      'class_name': className,
      'class_url': classUrl,
      'find_rule': findRule,
      'search_url': searchUrl,
      'search_find': searchFind,
      'detail_find_rule': detailFindRule,
      'sdetail_find_rule': sdetailFindRule,
      'preRule': preRule,
      'pages': pages,
      'icon': icon,
      'rule_group': group,
      'ua': ua,
      'source_json': sourceJson,
    };
  }

  HikerRule copyWith({
    String? id,
    String? title,
    String? author,
    String? version,
    String? url,
    String? colType,
    String? type,
    String? className,
    String? classUrl,
    String? findRule,
    String? searchUrl,
    String? searchFind,
    String? detailFindRule,
    String? sdetailFindRule,
    String? preRule,
    String? pages,
    String? icon,
    String? group,
    String? ua,
    String? sourceJson,
  }) {
    return HikerRule(
      id: id ?? this.id,
      title: title ?? this.title,
      author: author ?? this.author,
      version: version ?? this.version,
      url: url ?? this.url,
      colType: colType ?? this.colType,
      type: type ?? this.type,
      className: className ?? this.className,
      classUrl: classUrl ?? this.classUrl,
      findRule: findRule ?? this.findRule,
      searchUrl: searchUrl ?? this.searchUrl,
      searchFind: searchFind ?? this.searchFind,
      detailFindRule: detailFindRule ?? this.detailFindRule,
      sdetailFindRule: sdetailFindRule ?? this.sdetailFindRule,
      preRule: preRule ?? this.preRule,
      pages: pages ?? this.pages,
      icon: icon ?? this.icon,
      group: group ?? this.group,
      ua: ua ?? this.ua,
      sourceJson: sourceJson ?? this.sourceJson,
      nativeJavaCompatibility: nativeJavaCompatibility,
    );
  }

  /// 是否为新一代 DeepPage DSL v1 原生微应用规则包（兼容历史未标记 type 的 SQLite 存量记录）
  bool get isDeepApp =>
      type == 'deep_app' ||
      url.startsWith('deepapp://') ||
      (sourceJson != null && sourceJson!.contains('"kind":"DeepApp"'));

  /// 智能研判当前规则是否拥有二级详情规则链 (支持 detail_find_rule 与 pages 模块化二级)
  bool get hasDetailRule {
    if (detailFindRule != null && detailFindRule!.trim().isNotEmpty)
      return true;
    if (sdetailFindRule != null && sdetailFindRule!.trim().isNotEmpty)
      return true;
    if (pages != null && pages!.isNotEmpty) {
      try {
        final decoded = jsonDecode(pages!);
        if (decoded is List) {
          for (final p in decoded) {
            if (p is Map) {
              final path = p['path']?.toString().toLowerCase() ?? '';
              final name = p['name']?.toString() ?? '';
              if (path == 'erji' ||
                  path == 'detail' ||
                  name.contains('二级') ||
                  name.contains('详情')) {
                final r = p['rule']?.toString() ?? '';
                if (r.isNotEmpty) return true;
              }
            }
          }
        }
      } catch (_) {}
    }
    return false;
  }
}
