import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../../domain/models/rule.dart';
import 'market_index_cache.dart';
import 'rule_import_service.dart';
import 'rule_subcommand_importer.dart';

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
  final String contentHash;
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
    this.contentHash = '',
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
/// 遵循 100% 纯白盒技术中立沙箱架构，不内置任何默认规则仓库地址；
/// 所有市场规则均严格从用户在「规则仓库管理」中填写并激活的地址拉取。
class MarketService {
  static final MarketService instance = MarketService._internal();
  factory MarketService() => instance;
  MarketService._internal();

  Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 7),
      receiveTimeout: const Duration(seconds: 12),
      responseType: ResponseType.plain,
    ),
  );

  @visibleForTesting
  void setDioForTesting(Dio? dio) {
    _dio = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 7),
            receiveTimeout: const Duration(seconds: 12),
            responseType: ResponseType.plain,
          ),
        );
  }

  /// 内存缓存最近一次拉取的仓库规则列表（按激活源隔离 + 30 秒短效 TTL）
  List<MarketRuleItem>? _cachedRemoteRules;
  String? _cachedSubscriptionUrl;
  int _cachedAtMs = 0;
  static const int _cacheTtlMs = 30000;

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

  /// 为 GitHub / jsDelivr 规则直链构造通用多路镜像备选列表 (完全技术中立与源解耦)
  static List<String> buildMirrorUrls(String rawUrl, {bool preferFreshOrigin = false}) {
    final urls = <String>[];
    if (rawUrl.isEmpty) return urls;

    // 通用 GitHub / jsDelivr 直链模式匹配
    final jsDelivrMatch = RegExp(r'^https?://[^/]+/gh/([^/@]+)/([^/@]+)@([^/]+)/(.+)$').firstMatch(rawUrl);
    final rawGithubMatch = RegExp(r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$').firstMatch(rawUrl);
    final match = jsDelivrMatch ?? rawGithubMatch;

    if (match != null) {
      final owner = match.group(1)!;
      final repo = match.group(2)!;
      final ref = match.group(3)!;
      final path = match.group(4)!;

      final candidates = preferFreshOrigin
          ? [
              'https://raw.githubusercontent.com/$owner/$repo/$ref/$path',
              'https://ghproxy.net/https://raw.githubusercontent.com/$owner/$repo/$ref/$path',
              'https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path',
              'https://testingcf.jsdelivr.net/gh/$owner/$repo@$ref/$path',
              'https://cdn.jsdelivr.net/gh/$owner/$repo@$ref/$path',
            ]
          : [
              'https://fastly.jsdelivr.net/gh/$owner/$repo@$ref/$path',
              'https://ghproxy.net/https://raw.githubusercontent.com/$owner/$repo/$ref/$path',
              'https://testingcf.jsdelivr.net/gh/$owner/$repo@$ref/$path',
              'https://cdn.jsdelivr.net/gh/$owner/$repo@$ref/$path',
              'https://raw.githubusercontent.com/$owner/$repo/$ref/$path',
            ];
      for (final c in candidates) {
        if (!urls.contains(c)) urls.add(c);
      }
    }

    if (!urls.contains(rawUrl)) urls.add(rawUrl);
    return urls;
  }

  List<String> _buildMirrorUrls(String rawUrl, {bool preferFreshOrigin = false}) =>
      buildMirrorUrls(rawUrl, preferFreshOrigin: preferFreshOrigin);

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

  List<MarketRuleItem> _parseRulesPayload(dynamic data) {
    final out = <MarketRuleItem>[];
    final list = (data is Map && data['rules'] is List) ? data['rules'] as List : (data is List ? data : const []);
    for (final item in list) {
      if (item is Map) out.add(MarketRuleItem.fromJson(Map<String, dynamic>.from(item)));
    }
    return out;
  }

  /// 获取市场规则列表（支持 ETag/304 零流量条件请求 + 离线持久化快照回退）
  Future<List<MarketRuleItem>> fetchMarketRules({
    String? subscriptionUrl,
    bool forceRefresh = false,
  }) async {
    final targetUrl = (subscriptionUrl ?? await getSubscriptionUrl())?.trim();
    if (targetUrl == null || targetUrl.isEmpty) {
      _cachedRemoteRules = null;
      _cachedSubscriptionUrl = null;
      _cachedAtMs = 0;
      return const <MarketRuleItem>[];
    }

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (!forceRefresh &&
        _cachedRemoteRules != null &&
        _cachedSubscriptionUrl == targetUrl &&
        (nowMs - _cachedAtMs < _cacheTtlMs)) {
      return List.from(_cachedRemoteRules!);
    }

    final expanded = _buildMirrorUrls(targetUrl, preferFreshOrigin: forceRefresh);
    final rawBody = await MarketIndexCache.fetchIndexBodyWithCache(
      dio: _dio,
      targetUrl: targetUrl,
      sources: expanded.isNotEmpty ? expanded : [targetUrl],
      forceRefresh: forceRefresh,
    );
    if (rawBody != null && rawBody.isNotEmpty) {
      try {
        final parsed = _parseRulesPayload(jsonDecode(rawBody));
        if (parsed.isNotEmpty) {
          _cachedRemoteRules = List.from(parsed);
          _cachedSubscriptionUrl = targetUrl;
          _cachedAtMs = nowMs;
          return parsed;
        }
      } catch (_) {}
    }
    return List.from(defaultPresetRules);
  }

  /// 检查规则是否已经安装在本地 SQLite
  Future<Map<String, HikerRule>> getInstalledRuleMap() async {
    final installedRules = await AppDatabase.instance.getAllRuleMetadata();
    final Map<String, HikerRule> map = {};
    for (final r in installedRules) {
      map[r.title] = r;
    }
    return map;
  }

  static const String _installedInterfacesVarKey = 'market_installed_interfaces';

  /// 获取已注入母体的子规则扩展版本映射 (`item.id -> version`)
  Future<Map<String, String>> getInstalledInterfaceVersions() async {
    try {
      final raw = await AppDatabase.instance.getVar(_installedInterfacesVarKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
        }
      }
    } catch (_) {}
    return <String, String>{};
  }

  Future<void> _markInterfaceInstalled(String itemId, String version) async {
    if (itemId.trim().isEmpty) return;
    final current = await getInstalledInterfaceVersions();
    current[itemId] = version;
    await AppDatabase.instance.putVar(_installedInterfacesVarKey, jsonEncode(current));
  }

  Future<Map<String, String>> getInstalledHashes() => MarketIndexCache.getInstalledHashes();

  /// 优先按稳定 ruleId（完整 ID 或 slug）匹配本地已安装规则，再回退 title
  static HikerRule? findInstalledRule(MarketRuleItem item, Map<String, HikerRule> installedMap) {
    final rawId = item.id.trim();
    if (rawId.isNotEmpty) {
      final slug = rawId.contains(':') ? rawId.split(':').last.trim() : rawId;
      for (final r in installedMap.values) {
        if (r.id == rawId || (slug.isNotEmpty && r.id == slug)) return r;
      }
    }
    return installedMap[item.title];
  }

  /// 判断远端规则是否有可用更新（版本号递增 或 同版本内容指纹变更）
  static bool isRuleUpdateAvailable(
    MarketRuleItem item, {
    required Map<String, HikerRule> installedMap,
    required Map<String, String> installedInterfaces,
    Map<String, String> installedHashes = const {},
  }) {
    final installedRule = findInstalledRule(item, installedMap);
    final installedInterfaceVer = installedInterfaces[item.id];
    if (installedRule == null && installedInterfaceVer == null) return false;
    final localVer = installedRule?.version ?? installedInterfaceVer ?? '';
    if (compareVersions(item.version, localVer) > 0) return true;
    final localHash = (installedHashes[item.id] ?? '').trim();
    if (item.contentHash.isNotEmpty && localHash.isNotEmpty && item.contentHash != localHash) return true;
    return false;
  }

  /// 批量并发限流升级所有可更新规则
  Future<({int updated, int failed})> batchUpdateRules(
    List<MarketRuleItem> items, {
    int concurrency = 3,
    void Function(int done, int total)? onProgress,
  }) async {
    var done = 0;
    var updated = 0;
    var failed = 0;
    for (var i = 0; i < items.length; i += concurrency) {
      final chunk = items.sublist(i, (i + concurrency) > items.length ? items.length : i + concurrency);
      await Future.wait(chunk.map((item) async {
        try {
          await installOrUpdateRule(item);
          updated++;
        } catch (_) {
          failed++;
        } finally {
          done++;
          onProgress?.call(done, items.length);
        }
      }));
    }
    return (updated: updated, failed: failed);
  }

  /// 一键下载并安装/升级规则至本地 SQLite（默认不自动切换激活规则）
  Future<HikerRule> installOrUpdateRule(
    MarketRuleItem item, {
    bool setActive = false,
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
  }) async {
    // 查找本地已安装规则（优先按稳定 ruleId/slug 匹配，再回退同名规则）
    final installedMap = await getInstalledRuleMap();
    final existing = findInstalledRule(item, installedMap);

    HikerRule finalRule;

    // 如果是远程 ruleUrl（如 rules-index.json 指向的 rule.json），下载完整规则包
    if (item.ruleUrl.startsWith('http://') || item.ruleUrl.startsWith('https://')) {
      final mirrorUrls = _buildMirrorUrls(item.ruleUrl, preferFreshOrigin: true);
      final rawData = await _fetchJsonWithFallback(mirrorUrls);
      if (rawData is! Map) {
        throw Exception('无法下载规则文件，请检查网络或镜像节点');
      }

      final jsonMap = Map<String, dynamic>.from(rawData);

      // 特殊拦截：若为子接口扩展口令 (@import= 规则接口，如云简搜索引擎等)，转交子命令导入器绑定到母体，绝不作为独立规则插入 hk_rules
      final isInterface = jsonMap['type'] == 'rule_interface' ||
          jsonMap.containsKey('targetRule') ||
          (jsonMap['fullText'] != null && jsonMap['fullText'].toString().contains('@import='));
      if (isInterface) {
        final fullText = jsonMap['fullText']?.toString() ?? jsonMap['rawInput']?.toString() ?? '';
        if (fullText.isEmpty) {
          throw Exception('子规则扩展包缺少有效的 @import= 导入指令');
        }
        final outcome = await RuleSubcommandImporter.importRuleInterfaceCommand(fullText);
        if (outcome.success && outcome.affectedMother != null) {
          await _markInterfaceInstalled(item.id, item.version);
          await MarketIndexCache.markInstalledHash(item.id, item.contentHash);
          RuleImportService.changeNotifier.notifyRuleChanged();
          return outcome.affectedMother!;
        }
        throw Exception(outcome.message.isNotEmpty ? outcome.message : '子规则扩展导入失败');
      }

      await MarketIndexCache.syncDeepAppIfApplicable(rawData is Map<String, dynamic> ? rawData : jsonMap);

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

    final resolvedGroup = RuleGroupRecommender.resolveEffectiveGroupForImport(
      finalRule,
      existing: existing,
      targetGroup: targetGroup,
      useAutoGroupRecommendation: useAutoGroupRecommendation,
      availableGroups: (targetGroup != null || useAutoGroupRecommendation)
          ? await AppDatabase.instance.getAllRuleGroups()
          : const <String>[],
      existingRules: installedMap.values.toList(),
    );
    finalRule = finalRule.copyWith(group: resolvedGroup);

    await AppDatabase.instance.insertOrUpdateRule(finalRule);
    await MarketIndexCache.markInstalledHash(item.id, item.contentHash);
    if (setActive) {
      await AppDatabase.instance.setActiveRuleId(finalRule.id);
    }
    RuleImportService.changeNotifier.notifyRuleChanged();
    return finalRule;
  }

  Future<String?> getSubscriptionUrl() async {
    final active = await AppDatabase.instance.getActiveRuleSource();
    if (active != null && active.url.trim().isNotEmpty) {
      return active.url.trim();
    }
    final sources = await AppDatabase.instance.getRuleSources();
    if (sources.isEmpty) {
      await AppDatabase.instance.clearVar('market_custom_subscription_url');
    }
    return null;
  }

  Future<void> setSubscriptionUrl(String? url) async {
    if (url == null || url.trim().isEmpty) {
      await AppDatabase.instance.clearVar('market_custom_subscription_url');
      _cachedRemoteRules = null;
      _cachedSubscriptionUrl = null;
      _cachedAtMs = 0;
    } else {
      await AppDatabase.instance.putVar('market_custom_subscription_url', url.trim());
      _cachedRemoteRules = null;
      _cachedSubscriptionUrl = null;
      _cachedAtMs = 0;
    }
  }
}
