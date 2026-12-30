import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/dsl/dsl_isolate_executor.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/network/http_client.dart';
import '../../../domain/dsl/deep_page_models.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import 'search_scope.dart';

/// 多源并发聚合搜索调度引擎与联想词获取服务
///
/// 专职负责搜索范围筛选、3 并发限流 QuickJS Isolate 调度、流式结果聚合与热搜联想词请求。
typedef SearchRuleExecutor = Future<List<RuleItem>> Function(
  HikerRule rule,
  String keyword,
);

class SearchEngineController {
  SearchEngineController({this.searchExecutorOverride});

  final SearchRuleExecutor? searchExecutorOverride;
  final Set<HikerIsolateRunner> _activeSearches = {};
  int _searchEpoch = 0;

  final Map<String, List<RuleItem>> ruleResultsMap = {};
  final Map<RuleItem, HikerRule> itemRuleMap =
      HashMap<RuleItem, HikerRule>.identity();
  final Map<String, Object> ruleErrors = {};

  int get currentEpoch => _searchEpoch;

  /// 清空当前结果集
  void clearResults() {
    ruleResultsMap.clear();
    itemRuleMap.clear();
    ruleErrors.clear();
    ruleResultsMap['aggregate'] = [];
  }

  void cancelSearches() {
    _searchEpoch++;
    for (final engine in _activeSearches) {
      engine.dispose();
    }
    _activeSearches.clear();
  }

  void dispose() => cancelSearches();

  /// 获取当前指定范围下的规则列表
  List<HikerRule> getScopeRules(
      SearchScope scope, List<HikerRule> availableRules) {
    switch (scope.type) {
      case SearchScopeType.single:
        return scope.rule != null ? [scope.rule!] : [];
      case SearchScopeType.group:
        final g = scope.groupName ?? '默认';
        return availableRules.where((r) {
          final ruleGroup = (r.group ?? '').trim();
          final effectiveGroup = ruleGroup.isEmpty ? '默认' : ruleGroup;
          return effectiveGroup == g;
        }).toList();
      case SearchScopeType.all:
        return availableRules;
      case SearchScopeType.custom:
        return scope.customRules ?? const [];
    }
  }

  /// 判定规则是否属于全网聚合应隔离的工具/弹幕辅助插件（单源、工具分组或自定义聚合仍可用）
  static bool isUtilityOrDanmakuPlugin(HikerRule rule) {
    final type = (rule.type ?? '').trim().toLowerCase();
    if (type == 'danmaku' || type == 'dm' || type == 'utility') return true;
    final meta = '${rule.title} ${rule.group ?? ''}'.toLowerCase();
    if (meta.contains('dm盒子') ||
        meta.contains('弹幕') ||
        meta.contains('danmaku')) {
      return true;
    }
    if (type == 'tool' && !rule.isDeepApp) {
      final sf = (rule.searchFind ?? '').trim();
      // 纯重定向型工具规则（如 hiker://search?s=）不应在全网内容聚合中占坑误导
      if (sf.contains('hiker://search')) return true;
    }
    return false;
  }

  /// 过滤出具备搜索能力（拥有 search_url、search_find 或原生 DeepApp 搜索管道）的规则
  List<HikerRule> getSearchableRules(
    List<HikerRule> rules, {
    SearchScope? scope,
  }) {
    final excludeUtility = scope?.type == SearchScopeType.all;
    final filtered = rules.where((r) {
      if (excludeUtility && isUtilityOrDanmakuPlugin(r)) {
        return false;
      }
      return r.isDeepApp ||
          (r.searchUrl != null && r.searchUrl!.trim().isNotEmpty) ||
          (r.searchFind != null && r.searchFind!.trim().isNotEmpty);
    }).toList();
    if (filtered.isNotEmpty) return filtered;
    return (!excludeUtility && rules.isNotEmpty) ? rules : const [];
  }

  /// 获取搜索输入框的动态占位提示
  String getSearchHint(SearchScope scope, List<HikerRule> availableRules) {
    switch (scope.type) {
      case SearchScopeType.single:
        return '在「${scope.rule?.title ?? '单小程序'}」中搜索...';
      case SearchScopeType.group:
        final count = getScopeRules(scope, availableRules).length;
        return '在「${scope.groupName}」分组中搜索 ($count 个小程序)...';
      case SearchScopeType.all:
        return '全网多源聚合深度检索 (电影/剧集/小说/漫画)...';
      case SearchScopeType.custom:
        final count = scope.customRules?.length ?? 0;
        return '在「${scope.label}」中聚合搜索 ($count 个接口)...';
    }
  }

  /// 并发限流（最多 6 路 QuickJS Isolate 温热池复用）流式聚合执行多源搜索
  Future<void> executeConcurrentSearch({
    required List<HikerRule> targetRules,
    required String keyword,
    required int epoch,
    required bool Function() isMounted,
    required VoidCallback onResultsUpdated,
  }) async {
    var nextRule = 0;
    await Future.wait(targetRules.take(6).map((_) async {
      while (isMounted() &&
          epoch == _searchEpoch &&
          nextRule < targetRules.length) {
        await _searchSingleRule(
          rule: targetRules[nextRule++],
          keyword: keyword,
          epoch: epoch,
          isMounted: isMounted,
          onResultsUpdated: onResultsUpdated,
        );
      }
    }));
  }

  /// 解析并生成符合海阔视界规范的 searchUrl
  ///
  /// 契约说明：
  /// 1. 若为 `hiker://` 虚拟协议（如 `hiker://empty##**##fypage`）或规则定义了 `search_find` 代码：
  ///    海阔规则通过 `MY_URL.split('##')` 提取关键词，必须保留原始文本 `keyword` 替换 `**`，绝不提前调用 Uri.encodeComponent。
  /// 2. 若普通 HTTP 规则且包含分号编码声明（如 `;get;gbk` 或 `;get;utf-8`）：按海阔 HttpParser 规范解析编码。
  /// 3. 若为普通 HTTP 且无 search_find 代码的常规网页爬虫规则：执行 Uri.encodeComponent(keyword)。
  static String resolveSearchUrl({
    required String rawSearchUrl,
    required String fallbackUrl,
    required String keyword,
    bool hasSearchFind = false,
    int page = 1,
  }) {
    String searchUrl = rawSearchUrl.trim();
    if (searchUrl.isEmpty) {
      searchUrl = fallbackUrl.trim();
    }
    if (searchUrl.isEmpty) return '';

    final isVirtualProtocol = searchUrl.startsWith('hiker://');
    final preserveRawKeyword = isVirtualProtocol || hasSearchFind;

    final String effectiveKeyword;
    if (preserveRawKeyword) {
      effectiveKeyword = keyword;
    } else {
      effectiveKeyword = Uri.encodeComponent(keyword);
    }

    if (searchUrl.contains('**')) {
      searchUrl = searchUrl.replaceAll('**', effectiveKeyword);
    } else if (searchUrl.contains('%%')) {
      searchUrl = searchUrl.replaceAll('%%', effectiveKeyword);
    }

    final firstPageMatch =
        RegExp(r'\[firstPage=([\s\S]*?)\]').firstMatch(searchUrl);
    if (firstPageMatch != null) {
      searchUrl = page == 1
          ? firstPageMatch.group(1)!
          : searchUrl.replaceFirst(firstPageMatch.group(0)!, '');
    }

    searchUrl = searchUrl.replaceAllMapped(
      RegExp(r'fypage(?:@(-?\d+)@)?(?:\*(\d+)@)?'),
      (m) {
        final offset = int.tryParse(m.group(1) ?? '') ?? 0;
        final step = int.tryParse(m.group(2) ?? '') ?? 1;
        return '${(page + offset) * step}';
      },
    );

    final origin = _extractHttpOrigin(fallbackUrl);
    if (origin.isNotEmpty) {
      if (searchUrl.startsWith('/') && !searchUrl.startsWith('//')) {
        searchUrl = '$origin$searchUrl';
      } else if (searchUrl.startsWith('hiker://empty##/')) {
        searchUrl =
            'hiker://empty##$origin${searchUrl.substring('hiker://empty##'.length)}';
      }
    }

    return searchUrl;
  }

  static String _extractHttpOrigin(String rawUrl) {
    final clean = rawUrl
        .trim()
        .replaceFirst(RegExp(r'^hiker://empty##', caseSensitive: false), '')
        .split(';')[0]
        .split('#')[0]
        .trim();
    final match =
        RegExp(r'^(https?://[^/?#]+)', caseSensitive: false).firstMatch(clean);
    return match?.group(1) ?? '';
  }

  Future<void> _searchSingleRule({
    required HikerRule rule,
    required String keyword,
    required int epoch,
    required bool Function() isMounted,
    required VoidCallback onResultsUpdated,
  }) async {
    final override = searchExecutorOverride;
    if (override != null) {
      try {
        final items = await override(rule, keyword);
        if (!isMounted() || epoch != _searchEpoch) return;
        _mergeRuleResults(rule, items, onResultsUpdated);
      } catch (error) {
        _recordRuleError(rule, error, epoch, isMounted, onResultsUpdated);
      }
      return;
    }

    if (rule.isDeepApp && rule.sourceJson != null) {
      try {
        final pkg = DeepAppPackage.fromJson(
            jsonDecode(rule.sourceJson!) as Map<String, dynamic>);
        final pipeName = pkg.pipelines.containsKey('search')
            ? 'search'
            : (pkg.pipelines.containsKey('searchInSource')
                ? 'searchInSource'
                : '');
        if (pipeName.isEmpty) return;
        final entryState =
            pkg.mobilePages[pkg.entryPage]?.state ?? const <String, dynamic>{};
        final out = await DslIsolateExecutor().execute(pkg, pipeName, {
          'params': {'keyword': keyword, 'page': 1},
          'state': {...entryState, 'keyword': keyword, 'page': 1},
          'route': const {},
        });
        if (!isMounted() || epoch != _searchEpoch || out.data is! List) return;
        final items = (out.data as List)
            .whereType<Map>()
            .map((raw) {
              final m = Map<String, dynamic>.from(raw);
              return RuleItem(
                title: '${m['title'] ?? m['name'] ?? ''}'.trim(),
                img: '${m['cover'] ?? m['pic'] ?? ''}'.trim(),
                desc: '${m['badge'] ?? m['subtitle'] ?? ''}'.trim(),
                url: 'deepdsl://detail',
                colType: ArticleColType.movie3Marquee,
                extra: {'deepAppItem': m},
              );
            })
            .where((it) => it.title.isNotEmpty)
            .toList();
        _mergeRuleResults(rule, items, onResultsUpdated);
      } catch (e) {
        debugPrint(
            '[SearchEngineController] DeepApp search "${rule.title}" error: $e');
        _recordRuleError(rule, e, epoch, isMounted, onResultsUpdated);
      }
      return;
    }

    final engine = HikerIsolateRunner.acquire(
      rule: rule,
      timeout: const Duration(seconds: 20),
      poolScope: 'search',
    );
    _activeSearches.add(engine);
    try {
      final hasSearchFind =
          rule.searchFind != null && rule.searchFind!.trim().isNotEmpty;
      final searchUrl = resolveSearchUrl(
        rawSearchUrl: rule.searchUrl ?? '',
        fallbackUrl: rule.url,
        keyword: keyword,
        hasSearchFind: hasSearchFind,
        page: 1,
      );

      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        keyword: keyword,
        input: keyword,
        myType: 'search',
      );

      String searchCode = rule.searchFind ?? '';
      if (searchCode.isEmpty) {
        searchCode = "\$.require('search').searchOne(MY_RULE, MY_KEYWORD, 1)";
      }

      final items = await engine.executeCode(searchCode);
      if (isMounted() && epoch == _searchEpoch && items.isNotEmpty) {
        _mergeRuleResults(rule, items, onResultsUpdated);
      }
    } catch (e) {
      debugPrint(
          '[SearchEngineController] search rule "${rule.title}" error: $e');
      _recordRuleError(rule, e, epoch, isMounted, onResultsUpdated);
    } finally {
      _activeSearches.remove(engine);
      engine.recycleOrDispose();
    }
  }

  static final DslIsolateExecutor _sharedDslExecutor = DslIsolateExecutor();

  /// 拉取单规则搜索的下一页（单规则分页无限滚动）
  Future<List<RuleItem>> fetchRulePage({
    required HikerRule rule,
    required String keyword,
    required int page,
  }) async {
    if (page <= 1 || searchExecutorOverride != null) return const [];
    if (rule.isDeepApp && rule.sourceJson != null) {
      try {
        final pkg = DeepAppPackage.fromJson(
            jsonDecode(rule.sourceJson!) as Map<String, dynamic>);
        final pipeName = pkg.pipelines.containsKey('search')
            ? 'search'
            : (pkg.pipelines.containsKey('searchInSource')
                ? 'searchInSource'
                : '');
        if (pipeName.isEmpty) return const [];
        final entryState =
            pkg.mobilePages[pkg.entryPage]?.state ?? const <String, dynamic>{};
        final out = await _sharedDslExecutor.execute(pkg, pipeName, {
          'params': {'keyword': keyword, 'page': page},
          'state': {...entryState, 'keyword': keyword, 'page': page},
          'route': const {},
        });
        if (out.data is! List) return const [];
        return (out.data as List).whereType<Map>().map((raw) {
          final m = Map<String, dynamic>.from(raw);
          return RuleItem(
            title: '${m['title'] ?? m['name'] ?? ''}'.trim(),
            img: '${m['cover'] ?? m['pic'] ?? ''}'.trim(),
            desc: '${m['badge'] ?? m['subtitle'] ?? ''}'.trim(),
            url: 'deepdsl://detail',
            colType: ArticleColType.movie3,
            extra: {'deepAppItem': m},
          );
        }).where((it) => it.title.isNotEmpty).toList();
      } catch (_) {
        return const [];
      }
    }
    final engine = HikerIsolateRunner.acquire(
      rule: rule,
      timeout: const Duration(seconds: 20),
      poolScope: 'search',
    );
    _activeSearches.add(engine);
    try {
      final hasSearchFind =
          rule.searchFind != null && rule.searchFind!.trim().isNotEmpty;
      final searchUrl = resolveSearchUrl(
        rawSearchUrl: rule.searchUrl ?? '',
        fallbackUrl: rule.url,
        keyword: keyword,
        hasSearchFind: hasSearchFind,
        page: page,
      );
      await engine.initSandbox(
        currentUrl: searchUrl,
        page: page,
        keyword: keyword,
        input: keyword,
        myType: 'search',
      );
      String searchCode = rule.searchFind ?? '';
      if (searchCode.isEmpty) {
        searchCode =
            "\$.require('search').searchOne(MY_RULE, MY_KEYWORD, $page)";
      }
      return await engine.executeCode(searchCode);
    } catch (e) {
      debugPrint(
          '[SearchEngineController] load more "${rule.title}" page=$page error: $e');
      return const [];
    } finally {
      _activeSearches.remove(engine);
      engine.recycleOrDispose();
    }
  }

  String _resultDedupeKey(RuleItem it) {
    final deep = it.extra['deepAppItem'];
    final deepId = deep is Map ? '${deep['id'] ?? deep['url'] ?? deep['vod_id'] ?? ''}' : '';
    return '${it.title}|${it.url ?? ''}|${it.img ?? ''}|$deepId';
  }

  /// 追加单规则分页结果（按规则去重并同步 itemRuleMap）
  void appendRuleResults(HikerRule rule, List<RuleItem> items) {
    if (items.isEmpty) return;
    final existing = ruleResultsMap[rule.id] ?? const <RuleItem>[];
    final existingUrls = <String>{for (final it in existing) _resultDedupeKey(it)};
    final fresh = <RuleItem>[];
    for (final item in items) {
      if (!existingUrls.add(_resultDedupeKey(item))) continue;
      itemRuleMap[item] = rule;
      fresh.add(item);
    }
    if (fresh.isEmpty) return;
    ruleResultsMap[rule.id] = <RuleItem>[...existing, ...fresh];
  }

  void _mergeRuleResults(
    HikerRule rule,
    List<RuleItem> items,
    VoidCallback onResultsUpdated,
  ) {
    if (items.isEmpty) return;
    ruleErrors.remove(rule.id);
    for (final item in items) {
      itemRuleMap[item] = rule;
    }
    ruleResultsMap[rule.id] = items;
    ruleResultsMap['aggregate'] = [
      ...?ruleResultsMap['aggregate'],
      ...items,
    ];
    onResultsUpdated();
  }

  void _recordRuleError(
    HikerRule rule,
    Object error,
    int epoch,
    bool Function() isMounted,
    VoidCallback onResultsUpdated,
  ) {
    if (!isMounted() || epoch != _searchEpoch) return;
    ruleErrors[rule.id] = error;
    onResultsUpdated();
  }

  /// 获取百度搜索实时热词联想建议
  static Future<List<String>> fetchBaiduSuggestions(String kw) async {
    final uri =
        'https://suggestion.baidu.com/su?wd=${Uri.encodeComponent(kw)}&action=opensearch&ie=utf-8';
    final response = await AppHttpClient.instance.fetchText(uri, silent: true);
    if (response.startsWith('[')) {
      final raw = jsonDecode(response) as List;
      if (raw.length >= 2 && raw[1] is List) {
        return (raw[1] as List).map((e) => e.toString()).take(8).toList();
      }
    }
    return const [];
  }
}
