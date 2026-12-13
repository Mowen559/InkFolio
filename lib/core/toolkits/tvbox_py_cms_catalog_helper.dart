import 'dart:convert';
import 'package:dio/dio.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import '../engine/python/hiker_python_runner.dart';
import '../engine/python/tvbox_spider_adapter.dart';
import 'dsl_hiker_catalog_normalizer.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'toolkit_models.dart';

/// TVBox Python 与 CMS 站源四段式目录执行辅助器
class TvboxPyCmsCatalogHelper {
  TvboxPyCmsCatalogHelper._();

  static Future<dynamic> handlePyStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String keyword,
    required int page,
    required String itemId,
    required String title,
    required String cover,
    required Dio dio,
    CancelToken? cancelToken,
    Map<String, dynamic> step = const {},
  }) async {
    final localEntry =
        await entryWithPlaybackCredentials(entry, stage, step, itemId);
    final effectiveExt = localEntry.ext;
    if (stage == 'categories') {
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': entry.baseUrl,
        'method': 'homeContent',
        'args': [true],
        'extend': effectiveExt,
      });
      final classes = TvBoxSpiderAdapter.normalizeHomeContent(raw)['class'] as List;
      return [
        const {'label': '推荐首页', 'value': ''},
        for (final c in classes.whereType<Map>())
          {'label': '${c['type_name'] ?? ''}', 'value': '${c['type_id'] ?? ''}'},
      ];
    }
    if (stage == 'list') {
      if (category.isNotEmpty) {
        final raw = await HikerPythonRunner.dispatch({
          'action': 'invoke',
          'pyPath': entry.baseUrl,
          'method': 'categoryContent',
          'args': [category, '$page', false, {}],
          'extend': effectiveExt,
        });
        return normalizeVodRecords(
          TvBoxSpiderAdapter.normalizeCategoryContent(raw)['list'] as List,
          entry.id,
          entry.kind,
          sourceUrl: entry.baseUrl,
        );
      }
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': entry.baseUrl,
        'method': 'homeContent',
        'args': [true],
        'extend': effectiveExt,
      });
      final hasErr = raw is Map && raw['__err'] != null;
      final norm = TvBoxSpiderAdapter.normalizeHomeContent(raw);
      var list = norm['list'] as List;
      if (!hasErr && list.isEmpty) {
        final hvRaw = await HikerPythonRunner.dispatch({
          'action': 'invoke',
          'pyPath': entry.baseUrl,
          'method': 'homeVideoContent',
          'args': const [],
          'extend': effectiveExt,
        });
        if (hvRaw is! Map || hvRaw['__err'] == null) {
          final hvList = TvBoxSpiderAdapter.normalizeHomeContent(hvRaw)['list'] as List;
          if (hvList.isNotEmpty) list = hvList;
        }
      }
      if (!hasErr && list.isEmpty) {
        final classes = norm['class'] as List;
        final firstTid = classes
            .whereType<Map>()
            .map((c) => '${c['type_id'] ?? ''}'.trim())
            .firstWhere((id) => id.isNotEmpty && id != 'error', orElse: () => '');
        if (firstTid.isNotEmpty) {
          final catRaw = await HikerPythonRunner.dispatch({
            'action': 'invoke',
            'pyPath': entry.baseUrl,
            'method': 'categoryContent',
            'args': [firstTid, '$page', false, {}],
            'extend': effectiveExt,
          });
          if (catRaw is! Map || catRaw['__err'] == null) {
            final catList = TvBoxSpiderAdapter.normalizeCategoryContent(catRaw)['list'] as List;
            if (catList.isNotEmpty) list = catList;
          }
        }
      }
      return normalizeVodRecords(list, entry.id, entry.kind, sourceUrl: entry.baseUrl);
    }
    if (stage == 'search') {
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': entry.baseUrl,
        'method': 'searchContent',
        'args': [keyword, false, '$page'],
        'extend': effectiveExt,
      });
      return normalizeVodRecords(
        TvBoxSpiderAdapter.normalizeSearchContent(raw)['list'] as List,
        entry.id,
        entry.kind,
        sourceUrl: entry.baseUrl,
      );
    }
    if (stage == 'detail') {
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': entry.baseUrl,
        'method': 'detailContent',
        'args': [
          [itemId]
        ],
        'extend': effectiveExt,
      });
      final list = TvBoxSpiderAdapter.normalizeDetailContent(raw)['list'] as List;
      if (list.isEmpty || list.first is! Map) {
        return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      }
      return _buildVodDetail(
        Map<String, dynamic>.from(list.first as Map),
        fallbackId: itemId,
        fallbackTitle: title,
        fallbackCover: cover,
        sourceUrl: entry.baseUrl,
      );
    }
    if (stage == 'play') {
      final flag = '${step['flag'] ?? ''}'.trim();
      final playId = '${step['id'] ?? step['url'] ?? itemId}'.trim();
      if (playId.isEmpty) return const <String, dynamic>{};
      var raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': entry.baseUrl,
        'method': 'playerContent',
        'args': [flag, playId, const []],
        'extend': effectiveExt,
      });
      final authProvider = NetdiskAccountStore.providerFromAuthDiagnostic(
          NeutralWorkerRuntimeBridge.diagnosticText(raw));
      if (authProvider != null) {
        final retryExt = await NetdiskAccountStore.buildMergedTvboxExtend(
          entry.ext,
          providerHint: '${entry.title} ${entry.baseUrl} $authProvider',
        );
        if (retryExt != effectiveExt) {
          raw = await HikerPythonRunner.dispatch({
            'action': 'invoke',
            'pyPath': entry.baseUrl,
            'method': 'playerContent',
            'args': [flag, playId, const []],
            'extend': retryExt,
          });
        }
      }
      final norm = TvBoxSpiderAdapter.normalizePlayerContent(raw);
      var url = NetdiskShareResolver.stripPushScheme('${norm['url'] ?? ''}');
      if (url.isEmpty) {
        url = NetdiskShareResolver.stripPushScheme('${step['url'] ?? playId}');
      }
      if (NetdiskShareResolver.detectProvider(url) != null) {
        return NetdiskShareResolver.resolveSharePlay(url, dio, cancelToken: cancelToken);
      }
      url = _appendInlineHeaders(url, '${norm['header'] ?? ''}'.trim());
      return {'url': url, 'parse': norm['parse'] ?? 0};
    }
    return const [];
  }

  static Future<dynamic> handleCmsStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required String category,
    required String keyword,
    required int page,
    required String itemId,
    required String title,
    required String cover,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final base = entry.baseUrl.trim();
    if (stage == 'categories') {
      final resp = await dio.get<dynamic>('$base?ac=list',
          cancelToken: cancelToken, options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final cls = (map is Map && map['class'] is List) ? map['class'] as List : const [];
      return [
        const {'label': '全部频道', 'value': ''},
        for (final c in cls.whereType<Map>())
          {'label': '${c['type_name'] ?? ''}', 'value': '${c['type_id'] ?? ''}'},
      ];
    }
    if (stage == 'list' || stage == 'search') {
      final q = stage == 'search'
          ? {'ac': 'detail', 'wd': keyword, 'pg': page}
          : {'ac': 'detail', 'pg': page, if (category.isNotEmpty) 't': category};
      final resp = await dio.get<dynamic>(base,
          queryParameters: q,
          cancelToken: cancelToken,
          options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final list = (map is Map && map['list'] is List) ? map['list'] as List : const [];
      return normalizeVodRecords(list, entry.id, entry.kind, sourceUrl: base);
    }
    if (stage == 'detail') {
      final resp = await dio.get<dynamic>(base,
          queryParameters: {'ac': 'detail', 'ids': itemId},
          cancelToken: cancelToken,
          options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final list = (map is Map && map['list'] is List) ? map['list'] as List : const [];
      if (list.isEmpty || list.first is! Map) {
        return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      }
      return _buildVodDetail(
        Map<String, dynamic>.from(list.first as Map),
        idOverride: itemId,
        fallbackId: itemId,
        fallbackTitle: title,
        fallbackCover: cover,
        sourceUrl: base,
      );
    }
    return const [];
  }

  static Map<String, dynamic> _buildVodDetail(
    Map<String, dynamic> vod, {
    String? idOverride,
    required String fallbackId,
    required String fallbackTitle,
    required String fallbackCover,
    required String sourceUrl,
  }) {
    final parsed = DslExpressionAndExtractors.runParsePlaylists(
      {'playFrom': vod['vod_play_from'] ?? '', 'playUrl': vod['vod_play_url'] ?? ''},
      const {
        'fromField': 'playFrom',
        'urlField': 'playUrl',
        'groupDelimiter': r'$$$',
        'episodeDelimiter': '#',
        'kvDelimiter': r'$',
      },
    );
    final ref = DslHikerCatalogNormalizer.deriveSourceReferer(sourceUrl);
    return {
      'id': idOverride ?? '${vod['vod_id'] ?? fallbackId}',
      'title': '${vod['vod_name'] ?? fallbackTitle}',
      'cover': DslHikerCatalogNormalizer.cleanCoverUrl(
          '${vod['vod_pic'] ?? fallbackCover}',
          baseUrl: sourceUrl),
      if (ref.isNotEmpty) 'referer': ref,
      'description': '${vod['vod_content'] ?? ''}',
      'playlists': parsed['playlists'] ?? const [],
    };
  }

  static String _appendInlineHeaders(String url, String headerRaw) {
    if (url.isEmpty || !headerRaw.startsWith('{')) return url;
    try {
      final hdrs = jsonDecode(headerRaw);
      if (hdrs is Map) {
        final suffix = StringBuffer();
        hdrs.forEach((k, v) {
          final ks = '$k'.trim();
          final vs = '$v'.trim();
          if (ks.isNotEmpty && vs.isNotEmpty && !url.contains('@$ks=')) {
            suffix.write('@$ks=$vs');
          }
        });
        return '$url$suffix';
      }
    } catch (_) {}
    return url;
  }

  static List<Map<String, dynamic>> normalizeVodRecords(
    List list,
    String sourceId,
    String sourceType, {
    String? sourceUrl,
  }) {
    final fallbackReferer = DslHikerCatalogNormalizer.deriveSourceReferer(sourceUrl);
    return list
        .whereType<Map>()
        .map((it) {
          final actor = '${it['vod_actor'] ?? ''}'.trim();
          final remarks = '${it['vod_remarks'] ?? it['badge'] ?? ''}'.trim();
          final sub = actor.isNotEmpty
              ? actor
              : (it['vod_id'] == 'err_notice' ? remarks : '');
          final rawPic = '${it['vod_pic'] ?? it['cover'] ?? ''}'.trim();
          final cleanPic = DslHikerCatalogNormalizer.cleanCoverUrl(rawPic, baseUrl: sourceUrl);
          final itemRef = '${it['referer'] ?? ''}'.trim();
          final effectiveRef = itemRef.isNotEmpty ? itemRef : fallbackReferer;
          return {
            'id': '${it['vod_id'] ?? it['id'] ?? ''}',
            'title': '${it['vod_name'] ?? it['title'] ?? ''}'.trim(),
            'cover': cleanPic,
            'banner': cleanPic,
            if (effectiveRef.isNotEmpty) 'referer': effectiveRef,
            'badge': remarks,
            'subtitle': sub,
            'url': '${it['vod_id'] ?? it['id'] ?? ''}',
            'sourceId': sourceId,
            'sourceType': sourceType,
          };
        })
        .where((m) => (m['title'] as String).isNotEmpty)
        .toList();
  }

  static Future<ToolkitResourceEntry> entryWithPlaybackCredentials(
    ToolkitResourceEntry entry,
    String stage,
    Map<String, dynamic> step,
    String itemId, {
    String providerOverride = '',
  }) async {
    if (stage != 'play') return entry;
    final playReference = '${step['id'] ?? step['url'] ?? itemId}'.trim();
    final detectedProvider =
        playReference.isEmpty ? null : NetdiskShareResolver.detectProvider(playReference);
    final provider =
        providerOverride.trim().isNotEmpty ? providerOverride.trim() : detectedProvider;
    final ext = await NetdiskAccountStore.buildMergedTvboxExtend(
      entry.ext,
      providerHint: '${entry.title} ${entry.baseUrl} ${provider ?? ''}',
    );
    return entry.copyWith(ext: ext);
  }
}
