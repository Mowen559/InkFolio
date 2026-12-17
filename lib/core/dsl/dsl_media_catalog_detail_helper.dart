import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../presentation/pages/search/search_engine_controller.dart';
import '../engine/hiker_isolate_runner.dart';
import '../toolkits/dsl_hiker_catalog_normalizer.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_isolate_executor.dart';

/// 目录桥接的 Search 与 Detail stage 解析执行辅助（从 DslMediaCatalogBridge 拆出）
class DslMediaCatalogDetailHelper {
  DslMediaCatalogDetailHelper._();

  static Future<List<Map<String, dynamic>>> fetchSearch(
    ({
      String kind,
      String id,
      String apiUrl,
      HikerRule? rule,
      DeepAppPackage? pkg
    }) src,
    Dio dio, {
    required String keyword,
    required int page,
    CancelToken? cancelToken,
  }) async {
    if (keyword.isEmpty) return const [];
    if (src.kind == 'deep-app' && src.pkg != null) {
      final pipe =
          src.pkg!.pipelines.containsKey('search') ? 'search' : 'searchMedia';
      if (!src.pkg!.pipelines.containsKey(pipe)) return const [];
      final baseState = src.pkg!.mobilePages[src.pkg!.entryPage]?.state ??
          const <String, dynamic>{};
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
      return DslHikerCatalogNormalizer.tagRecords(out.data, src.id, 'deep-app');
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
      final code = hasSearchFind
          ? rule.searchFind!
          : r"$.require('search').searchOne(MY_RULE, MY_KEYWORD, 1)";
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
      return DslHikerCatalogNormalizer.normalizeHikerItems(items, rule.id,
          sourceUrl: searchUrl);
    }

    if (src.kind == 'cms-json') {
      final sep = src.apiUrl.contains('?') ? '&' : '?';
      final res = await dio.get<String>(
        '${src.apiUrl}${sep}ac=detail&wd=${Uri.encodeComponent(keyword)}&pg=$page',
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
            'badge': 'vod_remarks || badge | trim',
            'subtitle': 'type_name | trim',
          },
        },
        baseUrl: src.apiUrl,
      );
      return DslHikerCatalogNormalizer.tagRecords(
          extracted, src.id, 'cms-json');
    }
    return const [];
  }

  static Future<Map<String, dynamic>> fetchDetail(
    ({
      String kind,
      String id,
      String apiUrl,
      HikerRule? rule,
      DeepAppPackage? pkg
    }) src,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final id = '${step['id'] ?? ''}';
    final title = '${step['title'] ?? ''}';
    final cover = '${step['cover'] ?? ''}';
    final detailUrl = '${step['detailUrl'] ?? id}';

    if (src.kind == 'deep-app' &&
        src.pkg != null &&
        src.pkg!.pipelines.containsKey('fetchDetail')) {
      final out = await DslIsolateExecutor(dio: dio).execute(
        src.pkg!,
        'fetchDetail',
        {
          'route': {'id': id, 'title': title, 'cover': cover, 'playlists': const []},
          'state': const {},
        },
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
        if ((it.colType == ArticleColType.longText ||
                it.colType == ArticleColType.richText) &&
            desc.isEmpty) {
          desc = it.title.trim();
        }
        final u = (it.url ?? '').trim();
        if (u.isNotEmpty &&
            !u.startsWith('toast://') &&
            it.title.trim().isNotEmpty) {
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
      final res = await dio.get<String>(
        '${src.apiUrl}${sep}ac=detail&ids=$id',
        options: Options(connectTimeout: const Duration(seconds: 5), receiveTimeout: const Duration(seconds: 8)),
        cancelToken: cancelToken,
      );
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
        return DslExpressionAndExtractors.runParsePlaylists(
          Map<String, dynamic>.from(single),
          const {
            'fromField': 'playFrom',
            'urlField': 'playUrl',
            'groupDelimiter': r'$$$',
            'episodeDelimiter': '#',
            'kvDelimiter': r'$',
          },
        );
      }
    }
    return {'id': id, 'title': title, 'cover': cover, 'playlists': const []};
  }
}
