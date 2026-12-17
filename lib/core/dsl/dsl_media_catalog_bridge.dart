import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../toolkits/dsl_hiker_catalog_normalizer.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/dsl_source_projection_service.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';
import '../toolkits/dsl_widget_tmdb_router.dart';
import '../toolkits/netdisk_share_resolver.dart';
import '../util/hiker_url_resolver.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_history_favorite_bridge.dart';
import 'dsl_home_sections_loader.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_media_catalog_detail_helper.dart';

typedef _ResolvedCatalogSource = ({
  String kind,
  String id,
  String apiUrl,
  HikerRule? rule,
  DeepAppPackage? pkg,
});

class _CatalogSourceCacheEntry {
  const _CatalogSourceCacheEntry(this.epoch, this.source);

  final int epoch;
  final _ResolvedCatalogSource source;
}

/// DeepCloud 统一四段式内容目录桥接器（categories -> list/search -> detail -> play）
/// 零侵入原版海阔引擎，把 DeepApp（如影视仓多源矩阵）、存量 HikerRule 小程序与 CMS/VOD JSON 接口统一清洗为同构模型。
class DslMediaCatalogBridge {
  static final Map<String, _CatalogSourceCacheEntry> _sourceContextCache = {};
  static const int _maxCachedSourceContexts = 12;

  static Future<dynamic> queryCatalog(
    Map<String, dynamic> step, {
    required String hostAppId,
    required Dio dio,
    CancelToken? cancelToken,
    void Function(dynamic)? onPartialData,
  }) async {
    final stage = '${step['stage'] ?? 'list'}'.trim();
    if (stage == 'homeSections') {
      return DslHomeSectionsLoader.load(
        step,
        hostAppId: hostAppId,
        dio: dio,
        queryStage: queryCatalog,
        cancelToken: cancelToken,
        onPartial: onPartialData,
      );
    }
    final effectiveStep = (stage == 'detail' || stage == 'play')
        ? {...step, ...DslHistoryFavoriteBridge.unwrapRouteParams(step)}
        : step;
    final rawSourceId = '${effectiveStep['sourceId'] ?? ''}'.trim();
    final rawApiBase =
        '${effectiveStep['apiBaseUrl'] ?? effectiveStep['apiBase'] ?? ''}'
            .trim();
    var effectiveSourceId = rawSourceId;
    if (effectiveSourceId.isEmpty || effectiveSourceId == 'auto') {
      final prefs = await DslHostBridge.loadAppPrefs(hostAppId);
      final savedSourceId = '${prefs['activeSourceId'] ?? ''}'.trim();
      if (savedSourceId.isNotEmpty && savedSourceId != 'whitebox-empty') {
        effectiveSourceId = savedSourceId;
      }
    }

    if (effectiveSourceId.startsWith('custom_page:') ||
        effectiveSourceId.startsWith('widget:') ||
        effectiveSourceId == 'toolkit-tmdb-scraper') {
      final virtualOut = await DslWidgetTmdbRouter.handleVirtualSourceStage(
        effectiveSourceId,
        stage: stage,
        step: effectiveStep,
        dio: dio,
        cancelToken: cancelToken,
      );
      if (virtualOut != null) return virtualOut;
    }

    Future<dynamic> routeTk(dynamic entry) => DslToolkitCatalogRouter.handleCatalogStage(
          entry,
          stage: stage,
          step: effectiveStep,
          dio: dio,
          appId: hostAppId,
          cancelToken: cancelToken,
        );

    if (effectiveSourceId.isNotEmpty && effectiveSourceId != 'auto' && effectiveSourceId != 'custom-cms') {
      final tkEntry = await DslResourceSourceStore.findById(effectiveSourceId);
      if (tkEntry != null) return routeTk(tkEntry);
    }

    final resolved =
        await _resolveSource(hostAppId, effectiveSourceId, rawApiBase) ??
            (effectiveSourceId.isNotEmpty && effectiveSourceId != 'auto' ? await _resolveSource(hostAppId, '', rawApiBase) : null);
    if (resolved == null) {
      if (effectiveSourceId.isEmpty || effectiveSourceId == 'auto') {
        final tkAll = await DslResourceSourceStore.loadAll();
        if (tkAll.isNotEmpty) return routeTk(tkAll.first);
      }
      if (stage == 'categories') return const [{'label': '全部频道', 'value': ''}];
      if (stage == 'detail') return const <String, dynamic>{'playlists': []};
      if (stage == 'play') return {'url': '${step['url'] ?? step['id'] ?? ''}'};
      return const <Map<String, dynamic>>[];
    }

    switch (stage) {
      case 'categories':
        return _fetchCategories(resolved, dio, cancelToken: cancelToken);
      case 'list':
        return _fetchList(
          resolved,
          dio,
          category: '${step['category'] ?? ''}',
          page: int.tryParse('${step['page'] ?? 1}') ?? 1,
          cancelToken: cancelToken,
        );
      case 'search':
        return _fetchSearch(
          resolved,
          dio,
          keyword: '${step['keyword'] ?? ''}'.trim(),
          page: int.tryParse('${step['page'] ?? 1}') ?? 1,
          cancelToken: cancelToken,
        );
      case 'detail':
        return _fetchDetail(resolved, effectiveStep, dio,
            cancelToken: cancelToken);
      case 'play':
        return NetdiskShareResolver.resolveCatalogPlay(
            kind: resolved.kind,
            pkg: resolved.pkg,
            step: effectiveStep,
            dio: dio,
            cancelToken: cancelToken);
      default:
        return const [];
    }
  }

  static Future<_ResolvedCatalogSource?> _resolveSource(
    String hostAppId,
    String sourceId,
    String explicitApiUrl,
  ) async {
    if (sourceId == 'custom-cms' && explicitApiUrl.startsWith('http')) {
      return (
        kind: 'cms-json',
        id: 'custom-cms',
        apiUrl: explicitApiUrl,
        rule: null,
        pkg: null
      );
    }

    final isAuto = sourceId.isEmpty || sourceId == 'auto';
    if (!isAuto && sourceId != 'whitebox-empty') {
      final cached = _readCachedSource(hostAppId, sourceId);
      if (cached != null) return cached;
      final picked = await _loadExplicitRule(sourceId);
      if (_isUsableSource(picked, hostAppId)) {
        final resolved = await _resolveRule(picked!);
        if (resolved != null) {
          _cacheSource(hostAppId, sourceId, resolved);
          return resolved;
        }
      }
    }
    if (explicitApiUrl.startsWith('http')) {
      return (
        kind: 'cms-json',
        id: 'custom-cms',
        apiUrl: explicitApiUrl,
        rule: null,
        pkg: null
      );
    }

    if (isAuto) {
      final prefs = await DslHostBridge.loadAppPrefs(hostAppId);
      final savedUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
      if (savedUrl.startsWith('http')) {
        return (
          kind: 'cms-json',
          id: 'custom-cms',
          apiUrl: savedUrl,
          rule: null,
          pkg: null
        );
      }
      final scope = await DslSourceProjectionService.loadScopeConfig(hostAppId);
      List<HikerRule> candidates;
      try {
        candidates =
            (await DslSourceProjectionService.loadRuleMetadataSnapshot())
                .where((rule) => _isUsableSource(rule, hostAppId))
                .toList(growable: false);
      } catch (_) {
        return null;
      }

      // 优先选择内容型 DeepApp，其次优先使用原生工具包源，最后按壳级源策略选择已挂载或兼容的海阔小程序
      HikerRule? picked;
      for (final r in candidates) {
        if (DslSourceProjectionService.isCatalogDeepApp(r, hostAppId)) {
          picked = r;
          break;
        }
      }
      if (picked == null) {
        final tkAll = await DslResourceSourceStore.loadAll();
        if (tkAll.isNotEmpty) return null;
        for (final r in candidates) {
          final isMounted = scope.mountedRuleIds.contains(r.id);
          final tier = DslSourceProjectionService.evaluateHikerCompatibility(r);
          if (isMounted ||
              (scope.policy == ShellSourceScopePolicy.compatible &&
                  tier == HikerCompatTier.compatible) ||
              (scope.policy == ShellSourceScopePolicy.all &&
                  tier != HikerCompatTier.excluded)) {
            picked = r;
            break;
          }
        }
      }
      if (picked != null) {
        final fullRule = await _loadExplicitRule(picked.id);
        if (!_isUsableSource(fullRule, hostAppId)) return null;
        return _resolveRule(fullRule!);
      }
    }

    return null;
  }

  static Future<HikerRule?> _loadExplicitRule(String id) async {
    try {
      return await AppDatabase.instance.getRuleById(id) ??
          await AppDatabase.instance.getRuleByTitle(id);
    } catch (_) {
      return null;
    }
  }

  static bool _isUsableSource(HikerRule? rule, String hostAppId) {
    if (rule == null || rule.id == hostAppId) return false;
    if (rule.type == 'rule_interface' || rule.type == 'sub_rule') return false;
    return !rule.isDeepApp ||
        !DeepAppPackage.isAppShellSourceJson(rule.sourceJson);
  }

  static Future<_ResolvedCatalogSource?> _resolveRule(HikerRule rule) async {
    final cached = _readCachedSource('', rule.id);
    if (cached != null) return cached;
    _ResolvedCatalogSource resolved = (
      kind: 'hiker-rule',
      id: rule.id,
      apiUrl: rule.url,
      rule: rule,
      pkg: null,
    );
    if (rule.isDeepApp && (rule.sourceJson?.isNotEmpty ?? false)) {
      try {
        final pkg = DeepAppPackage.fromJson(
            jsonDecode(rule.sourceJson!) as Map<String, dynamic>);
        resolved =
            (kind: 'deep-app', id: rule.id, apiUrl: '', rule: rule, pkg: pkg);
      } catch (_) {}
    }
    _cacheSource('', rule.id, resolved);
    return resolved;
  }

  static _ResolvedCatalogSource? _readCachedSource(
    String hostAppId,
    String sourceId,
  ) {
    final key = '$hostAppId::$sourceId';
    final entry = _sourceContextCache[key];
    if (entry == null) return null;
    if (entry.epoch != AppDatabase.ruleCacheEpoch) {
      _sourceContextCache.remove(key);
      return null;
    }
    return entry.source;
  }

  static void _cacheSource(
    String hostAppId,
    String sourceId,
    _ResolvedCatalogSource source,
  ) {
    if (_sourceContextCache.length >= _maxCachedSourceContexts) {
      _sourceContextCache.remove(_sourceContextCache.keys.first);
    }
    _sourceContextCache['$hostAppId::$sourceId'] =
        _CatalogSourceCacheEntry(AppDatabase.ruleCacheEpoch, source);
  }

  static Future<List<Map<String, dynamic>>> _fetchCategories(
    ({
      String kind,
      String id,
      String apiUrl,
      HikerRule? rule,
      DeepAppPackage? pkg
    }) src,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    if (src.kind == 'deep-app' && src.pkg != null) {
      final opts =
          _extractFilterOptions(src.pkg!.mobilePages[src.pkg!.entryPage]?.root);
      if (opts.isNotEmpty) return opts;
    } else if (src.kind == 'hiker-rule' && src.rule != null) {
      return HikerToDeepAdapter.extractCategories(src.rule!)
          .map((e) => e.toJson())
          .toList();
    } else if (src.kind == 'cms-json') {
      try {
        final sep = src.apiUrl.contains('?') ? '&' : '?';
        final res = await dio.get<String>(
          '${src.apiUrl}${sep}ac=list',
          options: Options(connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 8)),
          cancelToken: cancelToken,
        );
        final decoded = jsonDecode(res.data ?? '{}');
        if (decoded is Map && decoded['class'] is List) {
          return [
            {'label': '全部频道', 'value': ''},
            ...(decoded['class'] as List).whereType<Map>().map((c) => {
                  'label': '${c['type_name'] ?? ''}',
                  'value': '${c['type_id'] ?? ''}',
                }),
          ];
        }
      } catch (_) {}
    }
    return const [
      {'label': '全部频道', 'value': ''},
      {'label': '电影', 'value': '1'},
      {'label': '剧集', 'value': '2'},
      {'label': '综艺', 'value': '3'},
      {'label': '动漫', 'value': '4'},
    ];
  }

  static List<Map<String, dynamic>> _extractFilterOptions(
      DeepNodeDefinition? node) {
    if (node == null) return const [];
    if (node.type == 'FilterBar' && node.props['options'] is List) {
      return (node.props['options'] as List)
          .whereType<Map>()
          .map((e) =>
              {'label': '${e['label'] ?? ''}', 'value': '${e['value'] ?? ''}'})
          .toList();
    }
    for (final c in node.children) {
      final found = _extractFilterOptions(c);
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  static Future<List<Map<String, dynamic>>> _fetchList(
    ({
      String kind,
      String id,
      String apiUrl,
      HikerRule? rule,
      DeepAppPackage? pkg
    }) src,
    Dio dio, {
    required String category,
    required int page,
    CancelToken? cancelToken,
  }) async {
    if (src.kind == 'deep-app' && src.pkg != null) {
      final baseState = src.pkg!.mobilePages[src.pkg!.entryPage]?.state ??
          const <String, dynamic>{};
      final out = await DslIsolateExecutor(dio: dio).execute(
        src.pkg!,
        'fetchHome',
        {
          'state': {...baseState, 'category': category, 'page': page},
          'route': const {}
        },
        cancelToken: cancelToken,
      );
      return DslHikerCatalogNormalizer.tagRecords(out.data, src.id, 'deep-app');
    }

    if (src.kind == 'hiker-rule' && src.rule != null) {
      final rule = src.rule!;
      final defaultCat =
          DslHikerCatalogNormalizer.extractDefaultHikerCategory(rule);
      final effectiveCate =
          category.trim().isNotEmpty ? category.trim() : defaultCat;
      final rawUrl = HikerUrlResolver.resolveHikerUrl(
        rule.url,
        page: page,
        category: effectiveCate,
        defaultCategory: defaultCat,
      );
      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: rawUrl,
        page: page,
        myCate: effectiveCate,
        myType: 'home',
        initialPageParams: {
          if (effectiveCate.isNotEmpty) 'fyAll': effectiveCate,
          if (effectiveCate.isNotEmpty) 'fyclass': effectiveCate,
        },
        timeout: const Duration(seconds: 15),
      );
      return DslHikerCatalogNormalizer.normalizeHikerItems(items, rule.id,
          sourceUrl: rawUrl);
    }

    if (src.kind == 'cms-json') {
      final sep = src.apiUrl.contains('?') ? '&' : '?';
      final res = await dio.get<String>(
        '${src.apiUrl}${sep}ac=detail&pg=$page&t=$category',
        options: Options(connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 8)),
        cancelToken: cancelToken,
      );
      final extracted = DslExpressionAndExtractors.runJsonExtract(
        res.data ?? '{}',
        const {
          'root': r'$.list[*]',
          'fields': {
            'id': 'vod_id || id',
            'title': 'vod_name || title | trim',
            'cover': 'vod_pic || cover | resolveUrl',
            'banner': 'vod_pic_slide || vod_pic || cover | resolveUrl',
            'badge': 'vod_remarks || badge | trim',
            'subtitle': 'type_name || vod_actor | trim',
            'description': 'vod_blurb || vod_content | trim',
            'year': 'vod_year',
            'region': 'vod_area',
            'rating': 'vod_score | toNumber',
          },
        },
        baseUrl: src.apiUrl,
      );
      return DslHikerCatalogNormalizer.tagRecords(
          extracted, src.id, 'cms-json');
    }
    return const [];
  }

  static Future<List<Map<String, dynamic>>> _fetchSearch(
    ({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg}) src,
    Dio dio, {required String keyword, required int page, CancelToken? cancelToken,}
  ) =>
      DslMediaCatalogDetailHelper.fetchSearch(src, dio, keyword: keyword, page: page, cancelToken: cancelToken);

  static Future<Map<String, dynamic>> _fetchDetail(
    ({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg}) src,
    Map<String, dynamic> step,
    Dio dio, {CancelToken? cancelToken,}
  ) =>
      DslMediaCatalogDetailHelper.fetchDetail(src, step, dio, cancelToken: cancelToken);

  @visibleForTesting
  static String debugExtractDefaultCategory(HikerRule rule) =>
      DslHikerCatalogNormalizer.extractDefaultHikerCategory(rule);

  @visibleForTesting
  static List<Map<String, dynamic>> debugNormalizeHikerItems(
          List<RuleItem> raw, String ruleId) =>
      DslHikerCatalogNormalizer.normalizeHikerItems(raw, ruleId);
}
