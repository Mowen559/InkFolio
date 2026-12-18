import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../engine/isolate/isolate_warm_pool.dart';
import '../toolkits/capability_base_registry.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import 'market_index_cache.dart';
import 'market_mirror_fetcher.dart';
import 'market_rule_item.dart';
import 'rule_import_service.dart';
import 'rule_subcommand_importer.dart';

export 'market_rule_item.dart';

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
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 10),
      responseType: ResponseType.plain,
    ),
  );

  @visibleForTesting
  void setDioForTesting(Dio? dio) {
    _dio = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 10),
            responseType: ResponseType.plain,
          ),
        );
  }

  /// 内存缓存最近一次拉取的仓库规则列表（按激活源隔离 + 30 秒短效 TTL）
  List<MarketRuleItem>? _cachedRemoteRules;
  String? _cachedSubscriptionUrl;
  int _cachedAtMs = 0;
  static const int _cacheTtlMs = 30000;

  void invalidateCache() {
    _cachedRemoteRules = null;
    _cachedSubscriptionUrl = null;
    _cachedAtMs = 0;
  }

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

  Future<dynamic> _fetchJsonWithFallback(List<String> urls) =>
      MarketMirrorFetcher.fetchJsonWithHedge(_dio, urls);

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

  Future<void> _markInterfacesBatch(Map<String, String> updates) async {
    if (updates.isEmpty) return;
    final current = await getInstalledInterfaceVersions();
    var changed = false;
    updates.forEach((k, v) {
      if (k.trim().isNotEmpty && current[k] != v) {
        current[k] = v;
        changed = true;
      }
    });
    if (changed) {
      await AppDatabase.instance.putVar(_installedInterfacesVarKey, jsonEncode(current));
    }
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

  /// 批量并发限流升级所有可更新规则（滑动并发下载 + 单事务批入库 + 单次增量贡献同步）
  Future<({int updated, int failed})> batchUpdateRules(
    List<MarketRuleItem> items, {
    int concurrency = 5,
    void Function(int done, int total)? onProgress,
  }) async {
    if (items.isEmpty) return (updated: 0, failed: 0);
    final installedMap = await getInstalledRuleMap();
    final availableGroups = await AppDatabase.instance.getAllRuleGroups();
    var nextIndex = 0;
    var done = 0;
    var updated = 0;
    var failed = 0;

    final preparedRules = <HikerRule>[];
    final capabilityItems = <(MarketRuleItem item, HikerRule rule)>[];
    final deepAppPayloads = <Map<String, dynamic>>[];
    final hashUpdates = <String, String>{};
    final interfaceUpdates = <String, String>{};

    final workerCount = concurrency < 1 ? 1 : (items.length < concurrency ? items.length : concurrency);
    Future<void> runWorker() async {
      while (true) {
        if (nextIndex >= items.length) return;
        final item = items[nextIndex++];
        try {
          final outcome = await _prepareRuleForInstall(
            item,
            installedMap: installedMap,
            availableGroups: availableGroups,
          );
          if (outcome.isInterface) {
            interfaceUpdates[item.id] = item.version;
            if (item.contentHash.isNotEmpty) hashUpdates[item.id] = item.contentHash;
          } else {
            preparedRules.add(outcome.rule!);
            if (outcome.deepAppPayload != null) deepAppPayloads.add(outcome.deepAppPayload!);
            if (item.isCapabilityBase) capabilityItems.add((item, outcome.rule!));
            if (item.contentHash.isNotEmpty) hashUpdates[item.id] = item.contentHash;
          }
          updated++;
        } catch (_) {
          failed++;
        } finally {
          done++;
          onProgress?.call(done, items.length);
        }
      }
    }

    await Future.wait(List.generate(workerCount, (_) => runWorker()));

    if (deepAppPayloads.isNotEmpty) {
      await MarketIndexCache.syncDeepAppsBatchIfApplicable(deepAppPayloads);
    }
    if (preparedRules.isNotEmpty) {
      await AppDatabase.instance.insertOrUpdateRulesBatch(preparedRules);
      for (final (item, rule) in capabilityItems) {
        await CapabilityBaseRegistry.instance.registerRule(
          rule,
          extraRoles: item.roles,
          description: item.description,
          source: 'market',
        );
      }
      for (final rule in preparedRules) {
        HikerIsolateWarmPool.instance.invalidateRule(rule.title);
        if (rule.isDeepApp) DslIsolateExecutor().evictPipelineCache(rule.id);
      }
    }
    await _markInterfacesBatch(interfaceUpdates);
    await MarketIndexCache.markInstalledHashes(hashUpdates);
    if (preparedRules.isNotEmpty) {
      await DslAppRepository.syncContributions(
        changedRules: preparedRules,
        syncAllRuleSources: false,
      );
    }
    if (updated > 0) {
      invalidateCache();
      RuleImportService.changeNotifier.notifyRuleChanged();
    }
    return (updated: updated, failed: failed);
  }

  Future<({bool isInterface, HikerRule? rule, Map<String, dynamic>? deepAppPayload})> _prepareRuleForInstall(
    MarketRuleItem item, {
    required Map<String, HikerRule> installedMap,
    required List<String> availableGroups,
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
  }) async {
    final existing = findInstalledRule(item, installedMap);
    HikerRule finalRule;
    Map<String, dynamic>? deepAppPayload;

    if (item.ruleUrl.startsWith('http://') || item.ruleUrl.startsWith('https://')) {
      final mirrorUrls = _buildMirrorUrls(item.ruleUrl, preferFreshOrigin: true);
      final rawData = await _fetchJsonWithFallback(mirrorUrls);
      if (rawData is! Map) {
        throw Exception('无法下载规则文件，请检查网络或镜像节点');
      }

      final jsonMap = Map<String, dynamic>.from(rawData);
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
          return (isInterface: true, rule: outcome.affectedMother!, deepAppPayload: null);
        }
        throw Exception(outcome.message.isNotEmpty ? outcome.message : '子规则扩展导入失败');
      }

      final candidateDeep = rawData is Map<String, dynamic> ? rawData : jsonMap;
      if (DeepAppPackage.isValidJson(candidateDeep)) {
        deepAppPayload = candidateDeep;
      }

      jsonMap['title'] ??= item.title;
      jsonMap['author'] ??= item.author;
      jsonMap['version'] ??= item.version;
      if ((jsonMap['type'] == null || jsonMap['type'].toString().isEmpty) && item.rawCategory.isNotEmpty) {
        jsonMap['type'] = item.rawCategory;
      }
      if ((jsonMap['icon'] == null || jsonMap['icon'].toString().isEmpty) && item.icon.isNotEmpty) {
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
      availableGroups: availableGroups,
      existingRules: installedMap.values.toList(),
    );
    finalRule = finalRule.copyWith(group: resolvedGroup);
    return (isInterface: false, rule: finalRule, deepAppPayload: deepAppPayload);
  }

  /// 一键下载并安装/升级规则至本地 SQLite（默认不自动切换激活规则）
  Future<HikerRule> installOrUpdateRule(
    MarketRuleItem item, {
    bool setActive = false,
    String? targetGroup,
    bool useAutoGroupRecommendation = false,
  }) async {
    final installedMap = await getInstalledRuleMap();
    final availableGroups = (targetGroup != null || useAutoGroupRecommendation)
        ? await AppDatabase.instance.getAllRuleGroups()
        : const <String>[];
    final outcome = await _prepareRuleForInstall(
      item,
      installedMap: installedMap,
      availableGroups: availableGroups,
      targetGroup: targetGroup,
      useAutoGroupRecommendation: useAutoGroupRecommendation,
    );
    if (outcome.isInterface) {
      await _markInterfacesBatch({item.id: item.version});
      await MarketIndexCache.markInstalledHash(item.id, item.contentHash);
      RuleImportService.changeNotifier.notifyRuleChanged();
      return outcome.rule!;
    }
    final finalRule = outcome.rule!;
    if (outcome.deepAppPayload != null) {
      await MarketIndexCache.syncDeepAppIfApplicable(outcome.deepAppPayload!);
    }
    await AppDatabase.instance.insertOrUpdateRule(finalRule);
    if (item.isCapabilityBase) {
      await CapabilityBaseRegistry.instance.registerRule(
        finalRule,
        extraRoles: item.roles,
        description: item.description,
        source: 'market',
      );
    }
    HikerIsolateWarmPool.instance.invalidateRule(finalRule.title);
    if (finalRule.isDeepApp) {
      DslIsolateExecutor().evictPipelineCache(finalRule.id);
    }
    await DslAppRepository.syncContributions(
      changedRules: [finalRule],
      syncAllRuleSources: false,
    );
    invalidateCache();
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
