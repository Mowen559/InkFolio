import 'package:dio/dio.dart';
import 'dsl_detail_enrichment_service.dart';
import 'tmdb_cache_store.dart';
import 'tmdb_toolkit_service.dart';
import 'widget_models.dart';
import 'widget_repository_store.dart';
import 'widget_sandbox_runner.dart';

/// 组件仓库、自定义页面与 TMDB 工具包统一目录路由适配器
class DslWidgetTmdbRouter {
  DslWidgetTmdbRouter._();

  static Future<dynamic> queryWidgetToolkit(
    String action,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    if (action == 'listWidgets') {
      final list = await WidgetRepositoryStore.loadWidgets();
      return [
        for (final w in list)
          {
            'id': w.id,
            'title': w.title,
            'badge': '组件 · v${w.version}',
            'statusText': '${w.modules.length} 个模块 · ${w.author.isNotEmpty ? w.author : '外部脚本'}',
            'url': w.sourceUrl,
            'metricLeft': '全端组件',
            'metricRight': '${w.modules.length} 模块',
          },
      ];
    }
    if (action == 'listCustomPages') {
      final pages = await WidgetRepositoryStore.loadCustomPages();
      return [
        for (final p in pages)
          {
            'id': p.sourceKey,
            'pageId': p.id,
            'title': p.title,
            'badge': '自定义组件',
            'statusText': p.summaryText,
            'metricLeft': '${p.sections.length} 区块',
            'metricRight': '可切换',
          },
      ];
    }
    if (action == 'runWidget') {
      final widgetId = '${step['widgetId'] ?? ''}'.trim();
      final fn = '${step['functionName'] ?? step['module'] ?? ''}'.trim();
      final params = step['params'] is Map ? Map<String, dynamic>.from(step['params']) : const <String, dynamic>{};
      final w = await WidgetRepositoryStore.findWidget(widgetId);
      if (w == null) return const [];
      final targetFn = fn.isNotEmpty ? fn : (w.modules.isNotEmpty ? w.modules.first.functionName : '');
      if (targetFn.isEmpty) return const [];
      return WidgetSandboxRunner.runModule(w, targetFn, params: params, dio: dio, cancelToken: cancelToken);
    }
    if (action == 'renderCustomPage') {
      final pageId = '${step['pageId'] ?? step['sourceId'] ?? ''}'.trim();
      return loadCustomPageSections(pageId, dio: dio, cancelToken: cancelToken);
    }
    return const [];
  }

  static Future<dynamic> queryTmdbToolkit(
    String action,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    switch (action) {
      case 'getConfig':
        final cfg = await TmdbToolkitService.loadConfig();
        return {
          ...cfg.toMap(),
          'configured': cfg.isConfigured,
          'apiKeyMasked': cfg.apiKey.length > 8 ? '${cfg.apiKey.substring(0, 4)}****${cfg.apiKey.substring(cfg.apiKey.length - 4)}' : (cfg.isConfigured ? '已配置' : ''),
        };
      case 'saveConfig':
        final cfg = TmdbConfig.fromMap(step);
        await TmdbToolkitService.saveConfig(cfg);
        return {'ok': true, 'configured': cfg.isConfigured};
      case 'categories':
        return const [
          {'label': '今日趋势', 'value': 'trending_all'},
          {'label': '热门电影', 'value': 'trending_movie'},
          {'label': '热门剧集', 'value': 'trending_tv'},
          {'label': '高分电影', 'value': 'discover_movie'},
          {'label': '高分剧集', 'value': 'discover_tv'},
        ];
      case 'trending':
      case 'list':
        final cat = '${step['category'] ?? step['endpoint'] ?? 'trending_all'}';
        final page = int.tryParse('${step['page'] ?? 1}') ?? 1;
        return _dispatchTmdbPreset(cat, page: page, dio: dio, cancelToken: cancelToken);
      case 'discover':
        final mediaType = '${step['mediaType'] ?? 'movie'}';
        final page = int.tryParse('${step['page'] ?? 1}') ?? 1;
        return TmdbToolkitService.discover(
          dio,
          mediaType: mediaType,
          sortBy: '${step['sortBy'] ?? 'popularity.desc'}',
          genre: '${step['genre'] ?? ''}',
          page: page,
          cancelToken: cancelToken,
        );
      case 'search':
        return TmdbToolkitService.search(
          dio,
          '${step['keyword'] ?? step['query'] ?? ''}',
          mediaType: '${step['mediaType'] ?? 'multi'}',
          page: int.tryParse('${step['page'] ?? 1}') ?? 1,
          year: int.tryParse('${step['year'] ?? ''}'),
          cancelToken: cancelToken,
        );
      case 'getHistory':
      case 'history':
        return TmdbCacheStore.loadHistory();
      case 'clearHistory':
        await TmdbCacheStore.clearHistory();
        return const <Map<String, dynamic>>[];
      case 'scrape':
      case 'scrapeFilename':
      case 'matchTitle':
        return TmdbToolkitService.scrapeFilename(
          dio,
          '${step['filename'] ?? step['title'] ?? step['keyword'] ?? step['query'] ?? ''}',
          overrideYear: int.tryParse('${step['year'] ?? ''}'),
          overrideMediaType: '${step['mediaType'] ?? ''}'.isEmpty ? null : '${step['mediaType']}',
          cancelToken: cancelToken,
        );
      case 'detail':
      case 'fetchDetail':
        return TmdbToolkitService.fetchDetail(
          dio,
          tmdbId: '${step['id'] ?? step['tmdbId'] ?? step['detailUrl'] ?? ''}',
          mediaType: '${step['mediaType'] ?? 'movie'}',
          cancelToken: cancelToken,
        );
      case 'enrichDetail':
        final baseMap = step['detail'] is Map
            ? Map<String, dynamic>.from(step['detail'] as Map)
            : Map<String, dynamic>.from(step);
        if ('${baseMap['title'] ?? ''}'.trim().isEmpty) {
          final fallbackName = '${step['filename'] ?? step['query'] ?? step['keyword'] ?? ''}'.trim();
          if (fallbackName.isNotEmpty) baseMap['title'] = fallbackName;
        }
        for (final k in const ['id', 'title', 'cover', 'backdrop', 'referer', 'sourceId', 'sourceType', 'detailUrl', 'year', 'rating', 'description', 'actor', 'director', 'cast']) {
          final v = '${step[k] ?? ''}'.trim();
          if ('${baseMap[k] ?? ''}'.trim().isEmpty && v.isNotEmpty) {
            baseMap[k] = v;
          }
        }
        final converged = DslDetailEnrichmentService.convergeDetailPlaylists(
          baseMap,
          enable: step['unifyPlaylists'] != false,
        );
        return DslDetailEnrichmentService.enrichDetailWithTmdb(
          dio,
          converged,
          sourceType: '${step['sourceType'] ?? ''}',
          badge: '${step['badge'] ?? ''}',
          cancelToken: cancelToken,
        );
      default:
        return const [];
    }
  }

  static Future<List<Map<String, dynamic>>> _dispatchTmdbPreset(
    String preset, {
    int page = 1,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    switch (preset) {
      case 'trending_movie':
        return TmdbToolkitService.fetchTrending(dio, mediaType: 'movie', page: page, cancelToken: cancelToken);
      case 'trending_tv':
        return TmdbToolkitService.fetchTrending(dio, mediaType: 'tv', page: page, cancelToken: cancelToken);
      case 'discover_movie':
        return TmdbToolkitService.discover(dio, mediaType: 'movie', sortBy: 'vote_average.desc', page: page, cancelToken: cancelToken);
      case 'discover_tv':
        return TmdbToolkitService.discover(dio, mediaType: 'tv', sortBy: 'vote_average.desc', page: page, cancelToken: cancelToken);
      case 'trending_all':
      default:
        return TmdbToolkitService.fetchTrending(dio, mediaType: 'all', page: page, cancelToken: cancelToken);
    }
  }

  /// 执行单个自定义页面的所有区块数据绑定，返回区块明细与扁平推荐列表
  static Future<List<Map<String, dynamic>>> loadCustomPageSections(
    String pageId, {
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final page = await WidgetRepositoryStore.findCustomPage(pageId);
    if (page == null) return const [];
    final results = <Map<String, dynamic>>[];
    for (final sec in page.sections) {
      var items = const <Map<String, dynamic>>[];
      try {
        if (sec.sourceKind == 'tmdb') {
          items = await _dispatchTmdbPreset(sec.tmdbEndpoint, dio: dio, cancelToken: cancelToken);
        } else if (sec.sourceKind == 'widget' && sec.widgetId.isNotEmpty) {
          final w = await WidgetRepositoryStore.findWidget(sec.widgetId);
          if (w != null) {
            final fn = sec.moduleFunction.isNotEmpty ? sec.moduleFunction : (w.modules.isNotEmpty ? w.modules.first.functionName : '');
            if (fn.isNotEmpty) {
              items = await WidgetSandboxRunner.runModule(w, fn, params: sec.params, dio: dio, cancelToken: cancelToken);
            }
          }
        }
      } catch (e) {
        items = [
          {
            'id': 'sec_err_${sec.id}',
            'title': '${sec.title} · 加载失败',
            'badge': '异常',
            'description': '$e',
            'url': 'hiker://empty',
          },
        ];
      }
      if (sec.maxItems > 0 && items.length > sec.maxItems) {
        items = items.take(sec.maxItems).toList();
      }
      results.add({
        'section': sec.toMap(),
        'styleLabel': CustomSectionStyles.labelOf(sec.style),
        'items': items,
      });
    }
    return results;
  }

  /// 将「自定义页面 / 组件模块 / TMDB」接入 `DslMediaCatalogBridge` 四段式统一目录契约
  static Future<dynamic> handleVirtualSourceStage(
    String sourceId, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    if (sourceId.startsWith('custom_page:')) {
      final page = await WidgetRepositoryStore.findCustomPage(sourceId);
      if (page == null) return stage == 'categories' ? const [{'label': '全部', 'value': ''}] : const [];
      if (stage == 'categories') {
        return [
          const {'label': '全部区块', 'value': ''},
          for (final s in page.sections) {'label': '${s.title} (${CustomSectionStyles.labelOf(s.style)})', 'value': s.id},
        ];
      }
      if (stage == 'detail') {
        return _resolveMetaDetail(step, dio, cancelToken: cancelToken);
      }
      final catFilter = '${step['category'] ?? ''}'.trim();
      final sections = await loadCustomPageSections(sourceId, dio: dio, cancelToken: cancelToken);
      final merged = <Map<String, dynamic>>[];
      for (final secMap in sections) {
        final secInfo = secMap['section'] is Map ? secMap['section'] as Map : const {};
        if (catFilter.isNotEmpty && '${secInfo['id'] ?? ''}' != catFilter) continue;
        final secTitle = '${secInfo['title'] ?? ''}';
        final list = secMap['items'] is List ? secMap['items'] as List : const [];
        for (final it in list) {
          if (it is Map) {
            final row = Map<String, dynamic>.from(it);
            if ('${row['subtitle'] ?? ''}'.isEmpty && secTitle.isNotEmpty) {
              row['subtitle'] = '$secTitle · ${secMap['styleLabel'] ?? ''}';
            }
            merged.add(row);
          }
        }
      }
      return merged;
    }

    if (sourceId.startsWith('widget:')) {
      final parts = sourceId.split(':');
      final widgetId = parts.length >= 2 ? parts[1] : '';
      final fnOverride = parts.length >= 3 ? parts[2] : '';
      final w = await WidgetRepositoryStore.findWidget(widgetId);
      if (w == null) return stage == 'categories' ? const [{'label': '全部', 'value': ''}] : const [];
      if (stage == 'categories') {
        return [
          for (final m in w.modules) {'label': m.title, 'value': m.functionName},
        ];
      }
      if (stage == 'detail') {
        return _resolveMetaDetail(step, dio, cancelToken: cancelToken);
      }
      final catFn = '${step['category'] ?? ''}'.trim();
      final fn = catFn.isNotEmpty ? catFn : (fnOverride.isNotEmpty ? fnOverride : (w.modules.isNotEmpty ? w.modules.first.functionName : ''));
      if (fn.isEmpty) return const [];
      final keyword = '${step['keyword'] ?? ''}'.trim();
      final page = int.tryParse('${step['page'] ?? 1}') ?? 1;
      return WidgetSandboxRunner.runModule(
        w,
        fn,
        params: {'page': page, if (keyword.isNotEmpty) 'keyword': keyword},
        dio: dio,
        cancelToken: cancelToken,
      );
    }

    if (sourceId == 'toolkit-tmdb-scraper') {
      return queryTmdbToolkit(stage, step, dio, cancelToken: cancelToken);
    }
    return null;
  }

  static Future<Map<String, dynamic>> _resolveMetaDetail(
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final detailUrl = '${step['detailUrl'] ?? step['url'] ?? ''}'.trim();
    final tmdbId = '${step['tmdbId'] ?? ''}'.trim();
    if (detailUrl.startsWith('tmdb://') || tmdbId.isNotEmpty) {
      final segments = detailUrl.replaceFirst('tmdb://', '').split('/');
      final mediaType = segments.length >= 2 ? segments[0] : '${step['mediaType'] ?? 'movie'}';
      final idStr = tmdbId.isNotEmpty ? tmdbId : (segments.isNotEmpty ? segments.last : '${step['id'] ?? ''}');
      return TmdbToolkitService.fetchDetail(dio, tmdbId: idStr, mediaType: mediaType, cancelToken: cancelToken);
    }
    final title = '${step['title'] ?? ''}'.trim();
    return {
      'id': '${step['id'] ?? ''}',
      'title': title,
      'cover': '${step['cover'] ?? ''}',
      'description': '${step['description'] ?? '当前条目来自外部组件/自定义页，可点击下方或右上角搜索已在接入影视源中匹配播放线路。'}',
      'playlists': const [],
    };
  }
}
