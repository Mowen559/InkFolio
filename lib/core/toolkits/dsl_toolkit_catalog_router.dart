import 'dart:convert';
import 'package:dio/dio.dart';
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../engine/python/hiker_python_runner.dart';
import '../engine/python/tvbox_spider_adapter.dart';
import 'dsl_extended_toolkit_router.dart';
import 'dsl_hiker_catalog_normalizer.dart';
import 'dsl_resource_source_store.dart';
import 'dsl_widget_tmdb_router.dart';
import 'emby_jellyfin_client.dart';
import 'lan_tvbox_relay_helper.dart';
import 'live_playlist_catalog_helper.dart';
import 'netdisk_account_store.dart';
import 'netdisk_catalog_helper.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_lan_rpc_bridge.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'toolkit_models.dart';
import 'tvbox_parse_resolver.dart';

/// 能力工具包与四段式媒体目录路由器
///
/// 负责将 Emby / Jellyfin / 飞牛影视 / TVBox(CMS & Python) / 直播(M3U & TXT) / 网盘
/// 统一路由为标准 `categories -> list -> search -> detail -> play` 契约，供所有小程序复用。
class DslToolkitCatalogRouter {
  DslToolkitCatalogRouter._();

  static Future<dynamic> queryToolkit(
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final toolkit = '${step['toolkit'] ?? ''}'.trim();
    final action = '${step['action'] ?? step['stage'] ?? 'list'}'.trim();
    final sourceId = '${step['sourceId'] ?? ''}'.trim();

    if (toolkit == 'pythonSpider') {
      return NeutralWorkerRuntimeBridge.executePythonSpider(step);
    }
    if (toolkit == 'nodeWorker') {
      return NeutralWorkerRuntimeBridge.executeNodeWorker(step, dio, cancelToken: cancelToken);
    }
    if (toolkit == 'androidJarBridge') {
      return NeutralWorkerRuntimeBridge.executeAndroidJarBridge(step);
    }
    if (toolkit == 'widget') {
      return DslWidgetTmdbRouter.queryWidgetToolkit(action, step, dio, cancelToken: cancelToken);
    }
    if (toolkit == 'tmdb') {
      return DslWidgetTmdbRouter.queryTmdbToolkit(action, step, dio, cancelToken: cancelToken);
    }
    const extToolkits = {'catvod', 'tracker', 'pictureEq', 'jarSpider', 'envDetector', 'magnet', 'netdiskAccounts'};
    if (extToolkits.contains(toolkit)) {
      return DslExtendedToolkitRouter.queryExtendedToolkit(toolkit, action, step, dio, cancelToken: cancelToken);
    }

    if (sourceId.isNotEmpty) {
      final virtualEntry = NetdiskCatalogHelper.buildVirtualEntry(sourceId);
      if (virtualEntry != null) {
        return handleCatalogStage(
          virtualEntry,
          stage: action,
          step: step,
          dio: dio,
          cancelToken: cancelToken,
        );
      }
      final entry = await DslResourceSourceStore.findById(sourceId);
      if (entry != null) {
        return handleCatalogStage(
          entry,
          stage: action,
          step: step,
          dio: dio,
          cancelToken: cancelToken,
        );
      }
    }

    final kindFilter = toolkit == 'mediaServer'
        ? 'emby,jellyfin,fnos'
        : (toolkit == 'netdisk' ? 'webdav,alist,alipan,quark' : null);
    if (toolkit == 'mediaServer' && action == 'upsertServer') {
      return EmbyJellyfinClient.upsertFromToolkitStep(step);
    }
    final entries = await DslResourceSourceStore.loadAll(kindFilter: kindFilter);
    final effectiveEntries = toolkit == 'netdisk'
        ? await NetdiskCatalogHelper.withVirtualLoggedEntries(entries)
        : entries;
    if (action == 'listSources' || action == 'listDrives') {
      return effectiveEntries.map((e) => e.toSourceCardMap()).toList();
    }
    if (effectiveEntries.isEmpty) {
      return action == 'categories' ? const [{'label': '全部', 'value': ''}] : const [];
    }
    return handleCatalogStage(
      effectiveEntries.first,
      stage: action,
      step: step,
      dio: dio,
      cancelToken: cancelToken,
    );
  }

  static Future<dynamic> handleCatalogStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final category = '${step['category'] ?? ''}'.trim();
    final keyword = '${step['keyword'] ?? ''}'.trim();
    final page = int.tryParse('${step['page'] ?? 1}') ?? 1;
    final itemId = '${step['id'] ?? step['detailUrl'] ?? ''}'.trim();
    final title = '${step['title'] ?? ''}'.trim();
    final cover = '${step['cover'] ?? ''}'.trim();

    if (entry.kind == 'tvbox_jar' || entry.kind == 'tvbox_js') {
      final relay = await LanTvboxRelayHelper.tryRelayOnDesktop(
        entry, stage: stage, step: step, dio: dio, cancelToken: cancelToken,
      );
      if (relay.handled) {
        return TvBoxParseResolver.finalizeIfPlayStage(stage, relay.data, entry: entry, dio: dio, cancelToken: cancelToken, flag: '${step['flag'] ?? ''}');
      }
      if (entry.kind == 'tvbox_jar' && LanTvboxRelayHelper.isDesktopNonAndroid && relay.hasPeer) {
        return LanTvboxRelayHelper.buildDesktopGuidance(stage: stage, itemId: itemId, title: title, hasConfiguredPeer: true, remoteError: relay.error);
      }
      final out = await _delegateToDslCatalogProvider(
        entry, stage: stage, step: step, itemId: itemId, title: title, dio: dio, cancelToken: cancelToken,
      );
      if (entry.kind == 'tvbox_jar' && LanTvboxRelayHelper.isDesktopNonAndroid && LanTvboxRelayHelper.isEmptyOrUnsupported(out)) {
        return LanTvboxRelayHelper.buildDesktopGuidance(stage: stage, itemId: itemId, title: title, hasConfiguredPeer: relay.hasPeer, remoteError: relay.error);
      }
      return TvBoxParseResolver.finalizeIfPlayStage(stage, out, entry: entry, dio: dio, cancelToken: cancelToken, flag: '${step['flag'] ?? ''}');
    }
    if (entry.kind == 'tvbox_cat') {
      final catRes = await DslExtendedToolkitRouter.handleCatVodStage(entry, stage: stage, step: step, dio: dio, cancelToken: cancelToken);
      return TvBoxParseResolver.finalizeIfPlayStage(stage, catRes, entry: entry, dio: dio, cancelToken: cancelToken, flag: '${step['flag'] ?? ''}');
    }

    if (entry.isMediaServer) {
      switch (stage) {
        case 'categories':
          return EmbyJellyfinClient.fetchCategories(entry, dio, cancelToken: cancelToken);
        case 'list':
        case 'browse':
          return EmbyJellyfinClient.fetchItems(entry, dio, parentId: category, page: page, cancelToken: cancelToken);
        case 'search':
          return EmbyJellyfinClient.search(entry, dio, keyword: keyword, page: page, cancelToken: cancelToken);
        case 'detail':
          return EmbyJellyfinClient.fetchDetail(entry, dio, itemId: itemId, title: title, cover: cover, cancelToken: cancelToken);
        case 'play':
          return {'url': '${step['url'] ?? itemId}'};
      }
    }

    if (entry.isNetdisk) {
      return NetdiskCatalogHelper.handleStage(
        entry,
        stage: stage,
        category: category,
        itemId: itemId,
        title: title,
        step: step,
        dio: dio,
        cancelToken: cancelToken,
      );
    }

    if (entry.kind == 'live_playlist') {
      if (stage == 'play') return {'url': '${step['url'] ?? itemId}'};
      return LivePlaylistCatalogHelper.handleStage(
        entry,
        stage: stage,
        category: category,
        keyword: keyword,
        itemId: itemId,
        title: title,
        dio: dio,
        cancelToken: cancelToken,
      );
    }

    if (entry.kind == 'tvbox_py') {
      final pyOut = await _handleTvBoxPyStage(
        entry,
        stage: stage,
        category: category,
        keyword: keyword,
        page: page,
        itemId: itemId,
        title: title,
        cover: cover,
        step: step,
        dio: dio,
        cancelToken: cancelToken,
      );
      if ((pyOut is List && pyOut.isNotEmpty) || (pyOut is Map && pyOut.isNotEmpty)) {
        return TvBoxParseResolver.finalizeIfPlayStage(stage, pyOut, entry: entry, dio: dio, cancelToken: cancelToken, flag: '${step['flag'] ?? ''}');
      }
      final remoteOut = await NeutralLanRpcBridge.invokePeer(
        dio,
        payload: {'pipeline': 'resolveCatalogStage', 'params': {'entry': entry.toJson(), 'stage': stage, 'step': step}},
        cancelToken: cancelToken,
      );
      return TvBoxParseResolver.finalizeIfPlayStage(stage, remoteOut ?? pyOut, entry: entry, dio: dio, cancelToken: cancelToken, flag: '${step['flag'] ?? ''}');
    }

    if (entry.kind == 'tvbox_cms') {
      if (stage == 'play') {
        return NetdiskShareResolver.resolveIfShareResult({'url': '${step['url'] ?? itemId}'.trim()}, dio, cancelToken: cancelToken);
      }
      return _handleTvBoxCmsStage(entry, stage: stage, category: category, keyword: keyword, page: page, itemId: itemId, title: title, cover: cover, dio: dio, cancelToken: cancelToken);
    }
    return const [];
  }

  static Future<dynamic> _delegateToDslCatalogProvider(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required String itemId,
    required String title,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final exec = DslIsolateExecutor(
      dio: dio,
      appResolver: DslAppRepository.resolveAppById,
      capabilityPolicy: DslCapabilityPolicy.currentPolicy,
    );
    final params = {'entry': entry.toJson(), 'stage': stage, 'step': step};
    dynamic roleOut;
    try {
      roleOut = await DslRoleDispatcher.executeCallRole(
        {
          'op': 'callRole',
          'role': 'catalog-provider',
          'pipeline': 'resolveCatalogStage',
          'params': params,
          'mode': 'first-success',
        },
        exec,
        appResolver: DslAppRepository.resolveAppById,
        cancelToken: cancelToken,
        bypassCache: true,
      );
    } catch (_) {
      roleOut = null;
    }
    if (roleOut != null) return roleOut;
    final pkg = await DslAppRepository.resolveAppById('toolkit-tvbox-live-hub');
    if (pkg != null && pkg.pipelines.containsKey('resolveCatalogStage')) {
      final out = await exec.execute(
        pkg,
        'resolveCatalogStage',
        {'params': params, 'state': const {}, 'route': const {}},
        cancelToken: cancelToken,
        bypassCache: true,
      );
      return out.data;
    }
    if (stage == 'categories') return const [{'label': '请先安装目录解析 DSL 工具包', 'value': ''}];
    if (stage == 'detail') return {'id': itemId, 'title': title, 'description': '未安装目录解析 DSL 工具包（如 toolkit-tvbox-live-hub），请先从市场安装。', 'playlists': const []};
    return const <Map<String, dynamic>>[];
  }

  static Future<dynamic> _handleTvBoxPyStage(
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
    final effectiveExt = await NetdiskAccountStore.buildMergedTvboxExtend(entry.ext);
    if (stage == 'categories') {
      final raw = await HikerPythonRunner.dispatch({'action': 'invoke', 'pyPath': entry.baseUrl, 'method': 'homeContent', 'args': [true], 'extend': effectiveExt});
      final norm = TvBoxSpiderAdapter.normalizeHomeContent(raw);
      final classes = norm['class'] as List;
      return [
        const {'label': '推荐首页', 'value': ''},
        for (final c in classes.whereType<Map>()) {'label': '${c['type_name'] ?? ''}', 'value': '${c['type_id'] ?? ''}'},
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
        return normalizeVodRecords(TvBoxSpiderAdapter.normalizeCategoryContent(raw)['list'] as List, entry.id, entry.kind, sourceUrl: entry.baseUrl);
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
      final raw = await HikerPythonRunner.dispatch({'action': 'invoke', 'pyPath': entry.baseUrl, 'method': 'searchContent', 'args': [keyword, false, '$page'], 'extend': effectiveExt});
      return normalizeVodRecords(TvBoxSpiderAdapter.normalizeSearchContent(raw)['list'] as List, entry.id, entry.kind, sourceUrl: entry.baseUrl);
    }
    if (stage == 'detail') {
      final raw = await HikerPythonRunner.dispatch({'action': 'invoke', 'pyPath': entry.baseUrl, 'method': 'detailContent', 'args': [[itemId]], 'extend': effectiveExt});
      final list = TvBoxSpiderAdapter.normalizeDetailContent(raw)['list'] as List;
      if (list.isEmpty || list.first is! Map) return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      final vod = Map<String, dynamic>.from(list.first as Map);
      final parsed = DslExpressionAndExtractors.runParsePlaylists(
        {'playFrom': vod['vod_play_from'] ?? '', 'playUrl': vod['vod_play_url'] ?? ''},
        const {'fromField': 'playFrom', 'urlField': 'playUrl', 'groupDelimiter': r'$$$', 'episodeDelimiter': '#', 'kvDelimiter': r'$'},
      );
      final ref = DslHikerCatalogNormalizer.deriveSourceReferer(entry.baseUrl);
      return {
        'id': '${vod['vod_id'] ?? itemId}',
        'title': '${vod['vod_name'] ?? title}',
        'cover': DslHikerCatalogNormalizer.cleanCoverUrl('${vod['vod_pic'] ?? cover}', baseUrl: entry.baseUrl),
        if (ref.isNotEmpty) 'referer': ref,
        'description': '${vod['vod_content'] ?? ''}',
        'playlists': parsed['playlists'] ?? const [],
      };
    }
    if (stage == 'play') {
      final flag = '${step['flag'] ?? ''}'.trim();
      final playId = '${step['id'] ?? step['url'] ?? itemId}'.trim();
      if (playId.isEmpty) return const <String, dynamic>{};
      final raw = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': entry.baseUrl,
        'method': 'playerContent',
        'args': [flag, playId, const []],
        'extend': effectiveExt,
      });
      final norm = TvBoxSpiderAdapter.normalizePlayerContent(raw);
      var url = NetdiskShareResolver.stripPushScheme('${norm['url'] ?? ''}');
      if (url.isEmpty) url = NetdiskShareResolver.stripPushScheme('${step['url'] ?? playId}');
      if (NetdiskShareResolver.detectProvider(url) != null) {
        return NetdiskShareResolver.resolveSharePlay(url, dio, cancelToken: cancelToken);
      }
      final headerRaw = '${norm['header'] ?? ''}'.trim();
      if (url.isNotEmpty && headerRaw.startsWith('{')) {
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
            url = '$url$suffix';
          }
        } catch (_) {}
      }
      return {'url': url, 'parse': norm['parse'] ?? 0};
    }
    return const [];
  }

  static Future<dynamic> _handleTvBoxCmsStage(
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
      final resp = await dio.get<dynamic>('$base?ac=list', cancelToken: cancelToken, options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final cls = (map is Map && map['class'] is List) ? map['class'] as List : const [];
      return [const {'label': '全部频道', 'value': ''}, for (final c in cls.whereType<Map>()) {'label': '${c['type_name'] ?? ''}', 'value': '${c['type_id'] ?? ''}'}];
    }
    if (stage == 'list' || stage == 'search') {
      final q = stage == 'search'
          ? {'ac': 'detail', 'wd': keyword, 'pg': page}
          : {'ac': 'detail', 'pg': page, if (category.isNotEmpty) 't': category};
      final resp = await dio.get<dynamic>(base, queryParameters: q, cancelToken: cancelToken, options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final list = (map is Map && map['list'] is List) ? map['list'] as List : const [];
      return normalizeVodRecords(list, entry.id, entry.kind, sourceUrl: base);
    }
    if (stage == 'detail') {
      final resp = await dio.get<dynamic>(base, queryParameters: {'ac': 'detail', 'ids': itemId}, cancelToken: cancelToken, options: Options(validateStatus: (_) => true));
      final map = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      final list = (map is Map && map['list'] is List) ? map['list'] as List : const [];
      if (list.isEmpty || list.first is! Map) return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      final vod = Map<String, dynamic>.from(list.first as Map);
      final parsed = DslExpressionAndExtractors.runParsePlaylists(
        {'playFrom': vod['vod_play_from'] ?? '', 'playUrl': vod['vod_play_url'] ?? ''},
        const {'fromField': 'playFrom', 'urlField': 'playUrl', 'groupDelimiter': r'$$$', 'episodeDelimiter': '#', 'kvDelimiter': r'$'},
      );
      final ref = DslHikerCatalogNormalizer.deriveSourceReferer(base);
      return {
        'id': itemId,
        'title': '${vod['vod_name'] ?? title}',
        'cover': DslHikerCatalogNormalizer.cleanCoverUrl('${vod['vod_pic'] ?? cover}', baseUrl: base),
        if (ref.isNotEmpty) 'referer': ref,
        'description': '${vod['vod_content'] ?? ''}',
        'playlists': parsed['playlists'] ?? const [],
      };
    }
    return const [];
  }

  static List<Map<String, dynamic>> normalizeVodRecords(
    List list,
    String sourceId,
    String sourceType, {
    String? sourceUrl,
  }) {
    final fallbackReferer = DslHikerCatalogNormalizer.deriveSourceReferer(sourceUrl);
    return list.whereType<Map>().map((it) {
      final actor = '${it['vod_actor'] ?? ''}'.trim();
      final remarks = '${it['vod_remarks'] ?? it['badge'] ?? ''}'.trim();
      final sub = actor.isNotEmpty ? actor : (it['vod_id'] == 'err_notice' ? remarks : '');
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
    }).where((m) => (m['title'] as String).isNotEmpty).toList();
  }
}
