import 'dart:convert';
import '../../domain/models/rule.dart';

/// 规则仓库归档历史版本快照元数据（对应方案 A GitHub history/ 快照）
class MarketRuleVersion {
  final String version;
  final String contentHash;
  final String? updatedAt;
  final String? notes;
  final String ruleUrl;

  const MarketRuleVersion({
    required this.version,
    this.contentHash = '',
    this.updatedAt,
    this.notes,
    required this.ruleUrl,
  });

  factory MarketRuleVersion.fromJson(Map<String, dynamic> json) => MarketRuleVersion(
        version: json['version']?.toString() ?? '1.0.0',
        contentHash: json['contentHash']?.toString() ?? '',
        updatedAt: json['updatedAt']?.toString(),
        notes: json['notes']?.toString(),
        ruleUrl: json['ruleUrl']?.toString() ?? '',
      );
}

/// 市场规则条目实体（含 DeepApp roles/protocols、推荐分级 recommendTier 与历史版本快照）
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
  final List<String> replaces;
  final bool removeReplaced;
  final bool capabilityBase;
  final bool? hiddenInLauncher;
  final Map<String, dynamic> compatibility;
  final String recommendTier;
  final int sortOrder;
  final List<MarketRuleVersion> versions;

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
    this.replaces = const [],
    this.removeReplaced = false,
    this.capabilityBase = false,
    this.hiddenInLauncher,
    this.compatibility = const {},
    this.recommendTier = 'standard',
    this.sortOrder = 500,
    this.versions = const [],
  });

  bool get isCoreRecommended => recommendTier == 'core';
  bool get isOptionalRecommended => recommendTier == 'recommended';
  bool get isCapabilityBase =>
      capabilityBase || rawCategory.trim().toLowerCase() == 'capability' || category == '能力底座';
  /// 是否在「我的程序 / 获取更多」中可见：纯能力底座隔离隐藏，双重身份（hiddenInLauncher: false）保留展示
  bool get isVisibleInAppsMarket => !isCapabilityBase || hiddenInLauncher == false;

  MarketRuleItem withVersionSnapshot(MarketRuleVersion snapshot) => MarketRuleItem(
        id: id,
        title: title,
        author: author,
        version: snapshot.version,
        category: category,
        rawCategory: rawCategory,
        description: description,
        icon: icon,
        ruleUrl: snapshot.ruleUrl.isNotEmpty ? snapshot.ruleUrl : ruleUrl,
        contentHash: snapshot.contentHash.isNotEmpty ? snapshot.contentHash : contentHash,
        updatedAt: snapshot.updatedAt ?? updatedAt,
        findRule: findRule,
        searchRule: searchRule,
        pages: pages,
        className: className,
        classUrl: classUrl,
        roles: roles,
        protocols: protocols,
        replaces: replaces,
        removeReplaced: removeReplaced,
        capabilityBase: capabilityBase,
        hiddenInLauncher: hiddenInLauncher,
        compatibility: compatibility,
        recommendTier: recommendTier,
        sortOrder: sortOrder,
        versions: versions,
      );

  static String normalizeCategory(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'video':
      case '影视':
        return '影视';
      case 'short_drama':
      case 'short-drama':
      case 'drama':
      case 'duanju':
      case '短剧':
        return '短剧';
      case 'audiobook':
      case 'tingshu':
      case '听书':
        return '听书';
      case 'audio':
      case '音频':
        return '音频';
      case 'music':
      case '音乐':
        return '音乐';
      case 'novel':
      case 'book':
      case 'read':
      case '小说':
        return '小说';
      case 'comic':
      case '漫画':
        return '漫画';
      case 'crawler':
      case '采集':
        return '采集';
      case 'tool':
      case '工具':
        return '工具';
      case 'capability':
      case 'capability-base':
      case '能力底座':
        return '能力底座';
      default:
        return raw.trim().isNotEmpty ? raw.trim() : '综合';
    }
  }

  static List<String> _parseStringList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
  }

  static List<String> _parseReplaces(dynamic raw) {
    if (raw is List) return _parseStringList(raw);
    if (raw is Map) {
      return raw.keys.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList();
    }
    return const [];
  }

  static List<MarketRuleVersion> _parseVersions(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((m) => MarketRuleVersion.fromJson(Map<String, dynamic>.from(m)))
        .where((v) => v.ruleUrl.isNotEmpty)
        .toList();
  }

  factory MarketRuleItem.fromJson(Map<String, dynamic> json) {
    final rawCat = json['category']?.toString() ?? '综合';
    final rawTier = json['recommendTier']?.toString().trim().toLowerCase() ?? 'standard';
    final sortRaw = json['sortOrder'];
    return MarketRuleItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? json['name']?.toString() ?? '未知规则',
      author: json['author']?.toString() ?? '社区开源',
      version: json['version']?.toString() ?? '1.0.0',
      category: normalizeCategory(rawCat),
      rawCategory: rawCat,
      description: json['description']?.toString() ?? '精选生态规则',
      icon: json['icon']?.toString() ?? '',
      ruleUrl: json['ruleUrl']?.toString() ?? '',
      contentHash: json['contentHash']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString(),
      findRule: json['findRule']?.toString() ?? json['find_rule']?.toString(),
      searchRule: json['searchRule']?.toString() ?? json['search_find']?.toString(),
      pages: json['pages'] is List ? jsonEncode(json['pages']) : json['pages']?.toString(),
      className: json['className']?.toString() ?? json['class_name']?.toString(),
      classUrl: json['classUrl']?.toString() ?? json['class_url']?.toString(),
      roles: _parseStringList(json['roles']),
      protocols: _parseStringList(json['protocols']),
      replaces: _parseReplaces(json['replaces']),
      removeReplaced: json['removeReplaced'] == true,
      capabilityBase: json['capabilityBase'] == true || rawCat.trim().toLowerCase() == 'capability',
      hiddenInLauncher: json['hiddenInLauncher'] is bool ? json['hiddenInLauncher'] as bool : null,
      compatibility: json['compatibility'] is Map ? Map<String, dynamic>.from(json['compatibility'] as Map) : const {},
      recommendTier: (rawTier == 'core' || rawTier == 'recommended') ? rawTier : 'standard',
      sortOrder: sortRaw is num ? sortRaw.toInt() : (int.tryParse('$sortRaw') ?? 500),
      versions: _parseVersions(json['versions']),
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
