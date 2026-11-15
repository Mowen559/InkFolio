import 'dart:convert';

/// 海阔小程序完整规则聚合根实体
class HikerRule {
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

  factory HikerRule.fromJson(Map<String, dynamic> json) {
    return HikerRule(
      id: json['id']?.toString() ?? json['rule_id']?.toString() ?? DateTime.now().millisecondsSinceEpoch.toString(),
      title: json['title']?.toString() ?? json['rule_name']?.toString() ?? json['name']?.toString() ?? '未命名规则',
      author: json['author']?.toString() ?? json['author_name']?.toString() ?? '',
      version: json['version']?.toString() ?? '1.0.0',
      url: json['url']?.toString() ?? 'hiker://empty',
      colType: json['col_type']?.toString() ?? json['colType']?.toString() ?? 'movie_3',
      type: json['type']?.toString(),
      className: json['class_name']?.toString() ?? json['className']?.toString(),
      classUrl: json['class_url']?.toString() ?? json['classUrl']?.toString(),
      findRule: json['find_rule']?.toString() ?? json['findRule']?.toString(),
      searchUrl: json['search_url']?.toString() ?? json['searchUrl']?.toString(),
      searchFind: json['search_find']?.toString() ?? json['searchFind']?.toString(),
      detailFindRule: json['detail_find_rule']?.toString() ?? json['detailFindRule']?.toString(),
      sdetailFindRule: json['sdetail_find_rule']?.toString() ?? json['sdetailFindRule']?.toString(),
      preRule: json['preRule']?.toString() ?? json['prerule']?.toString() ?? json['pre_rule']?.toString(),
      pages: json['pages'] is String ? json['pages'] : (json['pages'] != null ? jsonEncode(json['pages']) : null),
      icon: json['icon']?.toString(),
      group: json['group']?.toString() ?? json['rule_group']?.toString() ?? '默认',
      ua: json['ua']?.toString(),
      sourceJson: json['source_json']?.toString() ?? jsonEncode(json),
    );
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
      'prerule': preRule,
      'pre_rule': preRule,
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
    );
  }

  /// 智能研判当前规则是否拥有二级详情规则链 (支持 detail_find_rule 与 pages 模块化二级)
  bool get hasDetailRule {
    if (detailFindRule != null && detailFindRule!.trim().isNotEmpty) return true;
    if (sdetailFindRule != null && sdetailFindRule!.trim().isNotEmpty) return true;
    if (pages != null && pages!.isNotEmpty) {
      try {
        final decoded = jsonDecode(pages!);
        if (decoded is List) {
          for (final p in decoded) {
            if (p is Map) {
              final path = p['path']?.toString().toLowerCase() ?? '';
              final name = p['name']?.toString() ?? '';
              if (path == 'erji' || path == 'detail' || name.contains('二级') || name.contains('详情')) {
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

  factory HikerRule.fromMap(Map<String, dynamic> map) {
    String? clsName = map['class_name']?.toString();
    String? clsUrl = map['class_url']?.toString();
    if ((clsName == null || clsUrl == null) && map['source_json'] != null) {
      try {
        final raw = jsonDecode(map['source_json'].toString());
        if (raw is Map) {
          clsName ??= raw['class_name']?.toString();
          clsUrl ??= raw['class_url']?.toString();
        }
      } catch (_) {}
    }

    return HikerRule(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      author: map['author']?.toString() ?? '',
      version: map['version']?.toString() ?? '1.0.0',
      url: map['url']?.toString() ?? 'hiker://empty',
      colType: map['col_type']?.toString() ?? 'movie_3',
      type: map['type']?.toString(),
      className: clsName,
      classUrl: clsUrl,
      findRule: map['find_rule']?.toString(),
      searchUrl: map['search_url']?.toString(),
      searchFind: map['search_find']?.toString(),
      detailFindRule: map['detail_find_rule']?.toString(),
      sdetailFindRule: map['sdetail_find_rule']?.toString(),
      preRule: map['preRule']?.toString() ?? map['prerule']?.toString() ?? map['pre_rule']?.toString(),
      pages: map['pages']?.toString(),
      icon: map['icon']?.toString(),
      group: map['rule_group']?.toString() ?? '默认',
      ua: map['ua']?.toString(),
      sourceJson: map['source_json']?.toString(),
    );
  }
}
