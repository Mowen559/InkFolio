import 'dart:convert';
import '../../domain/models/rule.dart';

/// 市场规则条目实体（含 DeepApp 自身主动声明的 roles 与 protocols 元数据）
class MarketRuleItem {
  final String id;
  final String title;
  final String author;
  final String version;
  final String category;
  final String rawCategory;
  final String description;
  final String icon;
  final String ruleUrl;
  final String contentHash;
  final String? updatedAt;
  final String? findRule;
  final String? searchRule;
  final String? pages;
  final String? className;
  final String? classUrl;
  final List<String> roles;
  final List<String> protocols;

  const MarketRuleItem({
    required this.id,
    required this.title,
    required this.author,
    required this.version,
    required this.category,
    this.rawCategory = '',
    required this.description,
    required this.icon,
    required this.ruleUrl,
    this.contentHash = '',
    this.updatedAt,
    this.findRule,
    this.searchRule,
    this.pages,
    this.className,
    this.classUrl,
    this.roles = const [],
    this.protocols = const [],
  });

  static String normalizeCategory(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'video':
        return '影视';
      case 'audio':
        return '音频';
      case 'comic':
        return '漫画';
      case 'crawler':
        return '采集';
      case 'tool':
        return '工具';
      default:
        return raw.trim().isNotEmpty ? raw.trim() : '综合';
    }
  }

  static List<String> _parseStringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
  }

  factory MarketRuleItem.fromJson(Map<String, dynamic> json) {
    final rawCat = json['category']?.toString() ?? '综合';
    final rawUrl = json['ruleUrl']?.toString() ?? '';

    return MarketRuleItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? json['name']?.toString() ?? '未知规则',
      author: json['author']?.toString() ?? '社区开源',
      version: json['version']?.toString() ?? '1.0.0',
      category: normalizeCategory(rawCat),
      rawCategory: rawCat,
      description: json['description']?.toString() ?? '海阔视界精选生态规则',
      icon: json['icon']?.toString() ?? '',
      ruleUrl: rawUrl,
      contentHash: json['contentHash']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString(),
      findRule: json['findRule']?.toString() ?? json['find_rule']?.toString(),
      searchRule: json['searchRule']?.toString() ?? json['search_find']?.toString(),
      pages: json['pages'] is List ? jsonEncode(json['pages']) : json['pages']?.toString(),
      className: json['className']?.toString() ?? json['class_name']?.toString(),
      classUrl: json['classUrl']?.toString() ?? json['class_url']?.toString(),
      roles: _parseStringList(json['roles']),
      protocols: _parseStringList(json['protocols']),
    );
  }

  HikerRule toHikerRule({String? existingId}) {
    return HikerRule(
      id: (existingId != null && existingId.isNotEmpty)
          ? existingId
          : (id.isNotEmpty ? id : DateTime.now().millisecondsSinceEpoch.toString()),
      title: title,
      author: author,
      version: version,
      url: ruleUrl.isNotEmpty ? ruleUrl : 'hiker://empty##$title',
      type: rawCategory.isNotEmpty ? rawCategory : null,
      findRule: findRule ?? "js:\$.require('csdown')",
      searchFind: searchRule,
      pages: pages ?? '[]',
      className: className,
      classUrl: classUrl,
      icon: icon.isNotEmpty ? icon : null,
    );
  }
}
