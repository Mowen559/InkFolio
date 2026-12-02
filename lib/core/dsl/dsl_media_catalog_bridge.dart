import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/deepcloud_spec.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../presentation/pages/search/search_engine_controller.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../toolkits/dsl_hiker_catalog_normalizer.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/dsl_source_projection_service.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';
import '../toolkits/dsl_widget_tmdb_router.dart';
import '../util/hiker_url_resolver.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_history_favorite_bridge.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';

/// DeepCloud 统一四段式内容目录桥接器（categories -> list/search -> detail -> play）
/// 零侵入原版海阔引擎，把 DeepApp（如影视仓多源矩阵）、存量 HikerRule 小程序与 CMS/VOD JSON 接口统一清洗为同构模型。
class DslMediaCatalogBridge {
  static Future<dynamic> queryCatalog(
    Map<String, dynamic> step, {
    required String hostAppId,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final stage = '${step['stage'] ?? 'list'}'.trim();
    final effectiveStep = (stage == 'detail' || stage == 'play')
        ? {...step, ...DslHistoryFavoriteBridge.unwrapRouteParams(step)}
        : step;
    final rawSourceId = '${effectiveStep['sourceId'] ?? ''}'.trim();
    final rawApiBase = '${effectiveStep['apiBaseUrl'] ?? effectiveStep['apiBase'] ?? ''}'.trim();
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

    if (effectiveSourceId.isNotEmpty && effectiveSourceId != 'auto' && effectiveSourceId != 'custom-cms') {
      final tkEntry = await DslResourceSourceStore.findById(effectiveSourceId);
      if (tkEntry != null) {
        return DslToolkitCatalogRouter.handleCatalogStage(
          tkEntry,
          stage: stage,
          step: effectiveStep,
          dio: dio,
          cancelToken: cancelToken,
        );
      }
    }

    final resolved = await _resolveSource(hostAppId, effectiveSourceId, rawApiBase) ??
        (effectiveSourceId.isNotEmpty && effectiveSourceId != 'auto'
            ? await _resolveSource(hostAppId, '', rawApiBase)
            : null);
    if (resolved == null) {
      if (effectiveSourceId.isEmpty || effectiveSourceId == 'auto') {
        final tkAll = await DslResourceSourceStore.loadAll();
        if (tkAll.isNotEmpty) {
          return DslToolkitCatalogRouter.handleCatalogStage(
            tkAll.first,
            stage: stage,
            step: effectiveStep,
            dio: dio,
            cancelToken: cancelToken,
          );
        }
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
        return _fetchDetail(resolved, effectiveStep, dio, cancelToken: cancelToken);
      case 'play':
        return {'url': '${effectiveStep['url'] ?? effectiveStep['id'] ?? ''}'};
      default:
        return const [];
    }
  }

  static Future<({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg})?> _resolveSource(
    String hostAppId,
    String sourceId,
    String explicitApiUrl,
  ) async {
    if (sourceId == 'custom-cms' && explicitApiUrl.startsWith('http')) {
      return (kind: 'cms-json', id: 'custom-cms', apiUrl: explicitApiUrl, rule: null, pkg: null);
    }

    List<HikerRule> allRules = const [];
    try {
      allRules = await AppDatabase.instance.getAllRules();
    } catch (_) {}

    final candidates = allRules.where((r) {
      if (r.type == 'rule_interface' || r.type == 'sub_rule') return false;
      if (r.id == hostAppId) return false;
      if (r.isDeepApp && DeepAppPackage.isAppShellSourceJson(r.sourceJson)) return false;
      return true;
    }).toList();

    HikerRule? picked;
    if (sourceId.isNotEmpty && sourceId != 'auto' && sourceId != 'whitebox-empty') {
      for (final r in candidates) {
        if (r.id == sourceId || r.title == sourceId) {
          picked = r;
          break;
        }
      }
    }

    if (picked == null && explicitApiUrl.startsWith('http')) {
      return (kind: 'cms-json', id: 'custom-cms', apiUrl: explicitApiUrl, rule: null, pkg: null);
    }

    if (picked == null && (sourceId.isEmpty || sourceId == 'auto')) {
      final prefs = await DslHostBridge.loadAppPrefs(hostAppId);
      final savedUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
      if (savedUrl.startsWith('http')) {
        return (kind: 'cms-json', id: 'custom-cms', apiUrl: savedUrl, rule: null, pkg: null);
      }
      final scope = await DslSourceProjectionService.loadScopeConfig(hostAppId);
      // 优先选择内容型 DeepApp，其次优先使用原生工具包源，最后按壳级源策略选择已挂载或兼容的海阔小程序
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
              (scope.policy == ShellSourceScopePolicy.compatible && tier == HikerCompatTier.compatible) ||
              (scope.policy == ShellSourceScopePolicy.all && tier != HikerCompatTier.excluded)) {
            picked = r;
            break;
          }
        }
      }
    }

    if (picked == null) return null;
    if (picked.isDeepApp && (picked.sourceJson?.isNotEmpty ?? false)) {
      try {
        final pkg = DeepAppPackage.fromJson(jsonDecode(picked.sourceJson!) as Map<String, dynamic>);
        return (kind: 'deep-app', id: picked.id, apiUrl: '', rule: picked, pkg: pkg);
      } catch (_) {}
    }
    return (kind: 'hiker-rule', id: picked.id, apiUrl: picked.url, rule: picked, pkg: null);
  }

  static Future<List<Map<String, dynamic>>> _fetchCategories(
    ({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg}) src,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    if (src.kind == 'deep-app' && src.pkg != null) {
      final opts = _extractFilterOptions(src.pkg!.mobilePages[src.pkg!.entryPage]?.root);
      if (opts.isNotEmpty) return opts;
    } else if (src.kind == 'hiker-rule' && src.rule != null) {
      return HikerToDeepAdapter.extractCategories(src.rule!).map((e) => e.toJson()).toList();
    } else if (src.kind == 'cms-json') {
      try {
        final sep = src.apiUrl.contains('?') ? '&' : '?';
        final res = await dio.get<String>('${src.apiUrl}${sep}ac=list', cancelToken: cancelToken);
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

  static List<Map<String, dynamic>> _extractFilterOptions(DeepNodeDefinition? node) {
    if (node == null) return const [];
    if (node.type == 'FilterBar' && node.props['options'] is List) {
      return (node.props['options'] as List)
          .whereType<Map>()
          .map((e) => {'label': '${e['label'] ?? ''}', 'value': '${e['value'] ?? ''}'})
          .toList();
    }
    for (final c in node.children) {
      final found = _extractFilterOptions(c);
      if (found.isNotEmpty) return found;
    }
    return const [];
  }

  static Future<List<Map<String, dynamic>>> _fetchList(
    ({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg}) src,
    Dio dio, {
    required String category,
    required int page,
    CancelToken? cancelToken,
  }) async {
    if (src.kind == 'deep-app' && src.pkg != null) {
      final baseState = src.pkg!.mobilePages[src.pkg!.entryPage]?.state ?? const <String, dynamic>{};
      final out = await DslIsolateExecutor(dio: dio).execute(
        src.pkg!,
        'fetchHome',
        {'state': {...baseState, 'category': category, 'page': page}, 'route': const {}},
        cancelToken: cancelToken,
      );
      return _tagRecords(out.data, src.id, 'deep-app');
    }

    if (src.kind == 'hiker-rule' && src.rule != null) {
      final rule = src.rule!;
      final defaultCat = _extractDefaultHikerCategory(rule);
      final effectiveCate = category.trim().isNotEmpty ? category.trim() : defaultCat;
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
      return _normalizeHikerItems(items, rule.id, sourceUrl: rawUrl);
    }

    if (src.kind == 'cms-json') {
      final sep = src.apiUrl.contains('?') ? '&' : '?';
      final res = await dio.get<String>(
        '${src.apiUrl}${sep}ac=detail&pg=$page&t=$category',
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
      return _tagRecords(extracted, src.id, 'cms-json');
    }
    return const [];
  }

  static Future<List<Map<String, dynamic>>> _fetchSearch(
    ({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg}) src,
    Dio dio, {
    required String keyword,
    required int page,
    CancelToken? cancelToken,
  }) async {
    if (keyword.isEmpty) return const [];
    if (src.kind == 'deep-app' && src.pkg != null) {
      final pipe = src.pkg!.pipelines.containsKey('search') ? 'search' : 'searchMedia';
      if (!src.pkg!.pipelines.containsKey(pipe)) return const [];
      final baseState = src.pkg!.mobilePages[src.pkg!.entryPage]?.state ?? const <String, dynamic>{};
      final out = await DslIsolateExecutor(dio: dio).execute(
        src.pkg!,
        pipe,
        {
          'params': {'keyword': keyword, 'page': page},
          'state': {...baseState, 'keyword': keyword, 'page': page},
          'route': const {},
        },
        cancelToken: cancelToken,
      );
      return _tagRecords(out.data, src.id, 'deep-app');
    }

    if (src.kind == 'hiker-rule' && src.rule != null) {
      final rule = src.rule!;
      final hasSearchFind = (rule.searchFind ?? '').trim().isNotEmpty;
      final searchUrl = SearchEngineController.resolveSearchUrl(
        rawSearchUrl: rule.searchUrl ?? '',
        fallbackUrl: rule.url,
        keyword: keyword,
        hasSearchFind: hasSearchFind,
        page: page,
      );
      final code = hasSearchFind ? rule.searchFind! : r"$.require('search').searchOne(MY_RULE, MY_KEYWORD, 1)";
      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: searchUrl,
        page: page,
        keyword: keyword,
        input: keyword,
        codeToExecute: code,
        myType: 'search',
        timeout: const Duration(seconds: 15),
      );
      return _normalizeHikerItems(items, rule.id, sourceUrl: searchUrl);
    }

    if (src.kind == 'cms-json') {
      final sep = src.apiUrl.contains('?') ? '&' : '?';
      final res = await dio.get<String>(
        '${src.apiUrl}${sep}ac=detail&wd=${Uri.encodeComponent(keyword)}&pg=$page',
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
            'badge': 'vod_remarks || badge | trim',
            'subtitle': 'type_name | trim',
          },
        },
        baseUrl: src.apiUrl,
      );
      return _tagRecords(extracted, src.id, 'cms-json');
    }
    return const [];
  }

  static Future<Map<String, dynamic>> _fetchDetail(
    ({String kind, String id, String apiUrl, HikerRule? rule, DeepAppPackage? pkg}) src,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final id = '${step['id'] ?? ''}';
    final title = '${step['title'] ?? ''}';
    final cover = '${step['cover'] ?? ''}';
    final detailUrl = '${step['detailUrl'] ?? id}';

    if (src.kind == 'deep-app' && src.pkg != null && src.pkg!.pipelines.containsKey('fetchDetail')) {
      final out = await DslIsolateExecutor(dio: dio).execute(
        src.pkg!,
        'fetchDetail',
        {'route': {'id': id, 'title': title, 'cover': cover, 'playlists': const []}, 'state': const {}},
        cancelToken: cancelToken,
      );
      if (out.data is Map) return Map<String, dynamic>.from(out.data as Map);
    }

    if (src.kind == 'hiker-rule' && src.rule != null && detailUrl.isNotEmpty) {
      final rule = src.rule!;
      final cleanUrl = detailUrl.split(';').first;
      final items = await HikerIsolateRunner.execute(
        rule: rule,
        currentUrl: cleanUrl,
        codeToExecute: rule.detailFindRule ?? '',
        timeout: const Duration(seconds: 15),
      );
      final eps = <Map<String, dynamic>>[];
      var desc = '';
      for (final it in items) {
        if ((it.colType == ArticleColType.longText || it.colType == ArticleColType.richText) && desc.isEmpty) {
          desc = it.title.trim();
        }
        final u = (it.url ?? '').trim();
        if (u.isNotEmpty && !u.startsWith('toast://') && it.title.trim().isNotEmpty) {
          eps.add({'name': it.title.trim(), 'url': u});
        }
      }
      return {
        'id': id,
        'title': title,
        'cover': cover,
        'description': desc,
        'playlists': eps.isEmpty ? const [] : [{'name': rule.title, 'episodes': eps}],
      };
    }

    if (src.kind == 'cms-json' && id.isNotEmpty) {
      final sep = src.apiUrl.contains('?') ? '&' : '?';
      final res = await dio.get<String>('${src.apiUrl}${sep}ac=detail&ids=$id', cancelToken: cancelToken);
      final single = DslExpressionAndExtractors.runJsonExtract(
        res.data ?? '{}',
        const {
          'single': true,
          'root': r'$.list[0]',
          'fields': {
            'id': 'vod_id || id',
            'title': 'vod_name || title | trim',
            'cover': 'vod_pic || cover | resolveUrl',
            'description': 'vod_blurb || vod_content | trim',
            'year': 'vod_year',
            'region': 'vod_area',
            'rating': 'vod_score | toNumber',
            'playFrom': 'vod_play_from',
            'playUrl': 'vod_play_url',
          },
        },
        baseUrl: src.apiUrl,
      );
      if (single is Map) {
        return DslExpressionAndExtractors.runParsePlaylists(Map<String, dynamic>.from(single), const {
          'fromField': 'playFrom',
          'urlField': 'playUrl',
          'groupDelimiter': r'$$$',
          'episodeDelimiter': '#',
          'kvDelimiter': r'$',
        });
      }
    }
    return {'id': id, 'title': title, 'cover': cover, 'playlists': const []};
  }

  @visibleForTesting
  static String debugExtractDefaultCategory(HikerRule rule) =>
      DslHikerCatalogNormalizer.extractDefaultHikerCategory(rule);

  @visibleForTesting
  static List<Map<String, dynamic>> debugNormalizeHikerItems(List<RuleItem> raw, String ruleId) =>
      DslHikerCatalogNormalizer.normalizeHikerItems(raw, ruleId);

  static String _extractDefaultHikerCategory(HikerRule rule) =>
      DslHikerCatalogNormalizer.extractDefaultHikerCategory(rule);

  static List<Map<String, dynamic>> _normalizeHikerItems(List<RuleItem> raw, String ruleId, {String? sourceUrl}) =>
      DslHikerCatalogNormalizer.normalizeHikerItems(raw, ruleId, sourceUrl: sourceUrl);

  static List<Map<String, dynamic>> _tagRecords(dynamic data, String sourceId, String sourceType) =>
      DslHikerCatalogNormalizer.tagRecords(data, sourceId, sourceType);
}
