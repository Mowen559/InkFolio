import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';
import 'rule_import_service.dart';

/// 市场规则条目实体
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
  final String? updatedAt;
  final String? findRule;
  final String? searchRule;
  final String? pages;
  final String? className;
  final String? classUrl;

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
    this.updatedAt,
    this.findRule,
    this.searchRule,
    this.pages,
    this.className,
    this.classUrl,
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

  factory MarketRuleItem.fromJson(Map<String, dynamic> json) {
    final rawCat = json['category']?.toString() ?? '综合';
    return MarketRuleItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? json['name']?.toString() ?? '未知规则',
      author: json['author']?.toString() ?? '社区开源',
      version: json['version']?.toString() ?? '1.0.0',
      category: normalizeCategory(rawCat),
      rawCategory: rawCat,
      description: json['description']?.toString() ?? '海阔视界精选生态规则',
      icon: json['icon']?.toString() ?? '',
      ruleUrl: json['ruleUrl']?.toString() ?? '',
      updatedAt: json['updatedAt']?.toString(),
      findRule: json['findRule']?.toString() ?? json['find_rule']?.toString(),
      searchRule: json['searchRule']?.toString() ?? json['search_find']?.toString(),
      pages: json['pages'] is List ? jsonEncode(json['pages']) : json['pages']?.toString(),
      className: json['className']?.toString() ?? json['class_name']?.toString(),
      classUrl: json['classUrl']?.toString() ?? json['class_url']?.toString(),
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

/// 规则生态市场与订阅中枢服务 (MarketService)
///
/// 对齐 PC 端 `community-market.ts`，接入 `Mowen559/deepcloud-rules`
/// 官方规则仓库与多路 CDN 镜像容错拉取，支持一键下载完整 `rule.json` 并入库。
class MarketService {
  static final MarketService instance = MarketService._internal();
  factory MarketService() => instance;
  MarketService._internal();

  /// 与 PC 端一致的默认公共规则仓库源与镜像加速节点列表
  static const List<String> communityIndexSources = [
    'https://fastly.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/rules-index.json',
    'https://ghproxy.net/https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/rules-index.json',
    'https://testingcf.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/rules-index.json',
    'https://cdn.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/rules-index.json',
    'https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/rules-index.json',
  ];

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 7),
      receiveTimeout: const Duration(seconds: 12),
      responseType: ResponseType.plain,
    ),
  );

  /// 内存缓存最近一次拉取的仓库规则列表
  List<MarketRuleItem>? _cachedRemoteRules;

  /// 语义版本 / 数字版本对比（返回 >0 表示 v1 > v2）
  static int compareVersions(String v1, String v2) {
    final p1 = v1.replaceAll(RegExp(r'^v', caseSensitive: false), '').trim().split('.');
    final p2 = v2.replaceAll(RegExp(r'^v', caseSensitive: false), '').trim().split('.');
    final maxLen = p1.length > p2.length ? p1.length : p2.length;
    for (int i = 0; i < maxLen; i++) {
      final n1 = i < p1.length ? (int.tryParse(p1[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0) : 0;
      final n2 = i < p2.length ? (int.tryParse(p2[i].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0) : 0;
      if (n1 > n2) return 1;
      if (n1 < n2) return -1;
    }
    return 0;
  }

  /// 为 GitHub / jsDelivr 规则直链构造多路镜像备选列表
  List<String> _buildMirrorUrls(String rawUrl) {
    final urls = <String>[rawUrl];
    const jsDelivrPrefix = 'https://fastly.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/';
    const rawPrefix = 'https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/';

    String? relativePath;
    if (rawUrl.startsWith(jsDelivrPrefix)) {
      relativePath = rawUrl.substring(jsDelivrPrefix.length);
    } else if (rawUrl.startsWith(rawPrefix)) {
      relativePath = rawUrl.substring(rawPrefix.length);
    } else {
      final m = RegExp(r'Mowen559/deepcloud-rules(?:@main|/main)/(.+)$').firstMatch(rawUrl);
      if (m != null) {
        relativePath = m.group(1);
      }
    }

    if (relativePath != null && relativePath.isNotEmpty) {
      final candidates = [
        'https://fastly.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/$relativePath',
        'https://ghproxy.net/https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/$relativePath',
        'https://testingcf.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/$relativePath',
        'https://cdn.jsdelivr.net/gh/Mowen559/deepcloud-rules@main/$relativePath',
        'https://raw.githubusercontent.com/Mowen559/deepcloud-rules/main/$relativePath',
      ];
      for (final c in candidates) {
        if (!urls.contains(c)) urls.add(c);
      }
    }
    return urls;
  }

  Future<dynamic> _fetchJsonWithFallback(List<String> urls) async {
    final ts = DateTime.now().millisecondsSinceEpoch;
    for (final base in urls) {
      final sep = base.contains('?') ? '&' : '?';
      final url = '$base${sep}_t=$ts';
      try {
        final resp = await _dio.get<String>(url);
        if (resp.statusCode != null && resp.statusCode! >= 200 && resp.statusCode! < 300 && resp.data != null) {
          final parsed = jsonDecode(resp.data!);
          if (parsed != null) return parsed;
        }
      } catch (e) {
        debugPrint('[MarketService] 镜像节点请求失败 ($base): $e');
      }
    }
    return null;
  }

  /// 预置高品质生态规则精选集（离线兜底，纯净空列表，遵循用户设置零内置原则）
  static const List<MarketRuleItem> defaultPresetRules = <MarketRuleItem>[];

  /// 获取市场规则列表（优先实时同步 Mowen559/deepcloud-rules 规则仓库）
  Future<List<MarketRuleItem>> fetchMarketRules({
    String? subscriptionUrl,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh && _cachedRemoteRules != null && subscriptionUrl == null) {
      return List.from(_cachedRemoteRules!);
    }

    final List<MarketRuleItem> remoteRules = [];
    final sources = (subscriptionUrl != null && subscriptionUrl.trim().isNotEmpty)
        ? [subscriptionUrl.trim()]
        : communityIndexSources;

    final data = await _fetchJsonWithFallback(sources);
    if (data is Map && data['rules'] is List) {
      for (final item in data['rules']) {
        if (item is Map) {
          remoteRules.add(MarketRuleItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    } else if (data is List) {
      for (final item in data) {
        if (item is Map) {
          remoteRules.add(MarketRuleItem.fromJson(Map<String, dynamic>.from(item)));
        }
      }
    }

    if (remoteRules.isNotEmpty) {
      _cachedRemoteRules = List.from(remoteRules);
      return remoteRules;
    }

    return List.from(defaultPresetRules);
  }

  /// 检查规则是否已经安装在本地 SQLite
  Future<Map<String, HikerRule>> getInstalledRuleMap() async {
    final installedRules = await AppDatabase.instance.getAllRules();
    final Map<String, HikerRule> map = {};
    for (final r in installedRules) {
      map[r.title] = r;
    }
    return map;
  }

  /// 一键下载并安装/升级规则至本地 SQLite
  Future<HikerRule> installOrUpdateRule(
    MarketRuleItem item, {
    bool setActive = false,
  }) async {
    // 查找本地同名规则，避免重复插入产生多条记录
    final installedMap = await getInstalledRuleMap();
    final existing = installedMap[item.title];

    HikerRule finalRule;

    // 如果是远程 ruleUrl（如 rules-index.json 指向的 rule.json），下载完整规则包
    if (item.ruleUrl.startsWith('http://') || item.ruleUrl.startsWith('https://')) {
      final mirrorUrls = _buildMirrorUrls(item.ruleUrl);
      final rawData = await _fetchJsonWithFallback(mirrorUrls);
      if (rawData is! Map) {
        throw Exception('无法下载规则文件，请检查网络或镜像节点');
      }

      final jsonMap = Map<String, dynamic>.from(rawData);
      // 补全/对齐元信息
      jsonMap['title'] ??= item.title;
      jsonMap['author'] ??= item.author;
      jsonMap['version'] ??= item.version;
      if ((jsonMap['type'] == null || jsonMap['type'].toString().isEmpty) &&
          item.rawCategory.isNotEmpty) {
        jsonMap['type'] = item.rawCategory;
      }
      if ((jsonMap['icon'] == null || jsonMap['icon'].toString().isEmpty) &&
          item.icon.isNotEmpty) {
        jsonMap['icon'] = item.icon;
      }
      jsonMap['source_json'] = jsonEncode(rawData);

      final parsed = HikerRule.fromJson(jsonMap);
      final targetId = existing?.id ?? (item.id.isNotEmpty ? item.id : parsed.id);
      finalRule = HikerRule(
        id: targetId,
        title: parsed.title,
        author: parsed.author,
        version: parsed.version,
        url: parsed.url,
        colType: parsed.colType,
        type: parsed.type ?? (item.rawCategory.isNotEmpty ? item.rawCategory : null),
        className: parsed.className,
        classUrl: parsed.classUrl,
        findRule: parsed.findRule,
        searchUrl: parsed.searchUrl,
        searchFind: parsed.searchFind,
        detailFindRule: parsed.detailFindRule,
        sdetailFindRule: parsed.sdetailFindRule,
        preRule: parsed.preRule,
        pages: parsed.pages,
        icon: parsed.icon,
        group: parsed.group,
        ua: parsed.ua,
        sourceJson: parsed.sourceJson,
      );
    } else {
      finalRule = item.toHikerRule(existingId: existing?.id);
    }

    await AppDatabase.instance.insertOrUpdateRule(finalRule);
    if (setActive) {
      await AppDatabase.instance.setActiveRuleId(finalRule.id);
    }
    RuleImportService.changeNotifier.notifyRuleChanged();
    return finalRule;
  }
}
