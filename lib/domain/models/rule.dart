import 'dart:convert';

/// 海阔小程序完整规则聚合根实体
class HikerRule {
  final String id;
  final String title;
  final String author;
  final String version;
  final String url;
  final String colType;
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
      title: json['title']?.toString() ?? '未命名规则',
      author: json['author']?.toString() ?? '',
      version: json['version']?.toString() ?? '1.0.0',
      url: json['url']?.toString() ?? 'hiker://empty',
      colType: json['col_type']?.toString() ?? 'movie_3',
      className: json['class_name']?.toString(),
      classUrl: json['class_url']?.toString(),
      findRule: json['find_rule']?.toString(),
      searchUrl: json['search_url']?.toString(),
      searchFind: json['search_find']?.toString(),
      detailFindRule: json['detail_find_rule']?.toString(),
      sdetailFindRule: json['sdetail_find_rule']?.toString(),
      preRule: json['preRule']?.toString(),
      pages: json['pages'] is String ? json['pages'] : (json['pages'] != null ? jsonEncode(json['pages']) : null),
      icon: json['icon']?.toString(),
      group: json['group']?.toString() ?? '默认',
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
      className: clsName,
      classUrl: clsUrl,
      findRule: map['find_rule']?.toString(),
      searchUrl: map['search_url']?.toString(),
      searchFind: map['search_find']?.toString(),
      detailFindRule: map['detail_find_rule']?.toString(),
      sdetailFindRule: map['sdetail_find_rule']?.toString(),
      preRule: map['preRule']?.toString(),
      pages: map['pages']?.toString(),
      icon: map['icon']?.toString(),
      group: map['rule_group']?.toString() ?? '默认',
      ua: map['ua']?.toString(),
      sourceJson: map['source_json']?.toString(),
    );
  }
}
