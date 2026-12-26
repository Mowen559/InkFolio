import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import '../dsl/dsl_capability_policy.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../engine/catvod/catvod_restricted_fallback_helper.dart';
import 'dsl_core_runtime_aliases.dart';
import 'dsl_extended_toolkit_router.dart';
import 'dsl_resource_pack_store.dart';
import 'dsl_resource_source_store.dart';
import 'dsl_widget_tmdb_router.dart';
import 'emby_jellyfin_client.dart';
import 'ios_jar_runtime_bridge.dart';
import 'lan_tvbox_relay_helper.dart';
import 'live_playlist_catalog_helper.dart';
import 'netdisk_account_store.dart';
import 'netdisk_catalog_helper.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_drpy_local_helper.dart';
import 'neutral_lan_rpc_bridge.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';
import 'tvbox_parse_resolver.dart';
import 'tvbox_py_cms_catalog_helper.dart';

/// 能力工具包与四段式媒体目录路由器
///
/// 负责将 Emby / Jellyfin / 飞牛影视 / TVBox(CMS & Python) / 直播(M3U & TXT) / 网盘
/// 统一路由为标准 `categories -> list -> search -> detail -> play` 契约，供所有小程序复用。
class DslToolkitCatalogRouter {
  DslToolkitCatalogRouter._();

  static Future<dynamic> queryToolkit(
    Map<String, dynamic> step,
    Dio dio, {
    String appId = '',
    CancelToken? cancelToken,
  }) async {
    final toolkit = '${step['toolkit'] ?? ''}'.trim();
    final action = '${step['action'] ?? step['stage'] ?? 'list'}'.trim();
    final sourceId = '${step['sourceId'] ?? ''}'.trim();

    if (toolkit == 'pythonSpider') {
      return NeutralWorkerRuntimeBridge.executePythonSpider(step);
    }
    if (toolkit == 'nodeWorker') {
      return NeutralWorkerRuntimeBridge.executeNodeWorker(step, dio,
          cancelToken: cancelToken);
    }
    if (toolkit == 'androidJarBridge') {
      return NeutralWorkerRuntimeBridge.executeAndroidJarBridge(step);
    }
    if (toolkit == 'widget') {
      return DslWidgetTmdbRouter.queryWidgetToolkit(action, step, dio,
          cancelToken: cancelToken);
    }
    if (toolkit == 'tmdb') {
      return DslWidgetTmdbRouter.queryTmdbToolkit(action, step, dio,
          cancelToken: cancelToken);
    }
    const extToolkits = {
      'catvod',
      'tracker',
      'pictureEq',
      'jarSpider',
      'envDetector',
      'magnet',
      'netdiskAccounts'
    };
    if (extToolkits.contains(toolkit)) {
      return DslExtendedToolkitRouter.queryExtendedToolkit(
          toolkit, action, step, dio,
          cancelToken: cancelToken);
    }

    if (sourceId.isNotEmpty) {
      final virtualEntry = NetdiskCatalogHelper.buildVirtualEntry(sourceId);
      if (virtualEntry != null) {
        return handleCatalogStage(
          virtualEntry,
          stage: action,
          step: step,
          dio: dio,
          appId: appId,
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
          appId: appId,
          cancelToken: cancelToken,
        );
      }
    }

    final kindFilter = toolkit == 'mediaServer'
        ? 'emby,jellyfin,fnos'
        : (toolkit == 'netdisk'
            ? 'webdav,alist,alipan,quark'
            : (toolkit == 'live' ? 'live_playlist' : null));
    if (toolkit == 'mediaServer' && action == 'upsertServer') {
      return EmbyJellyfinClient.upsertFromToolkitStep(step);
    }
    final entries =
        await DslResourceSourceStore.loadAll(kindFilter: kindFilter);
    final effectiveEntries = toolkit == 'netdisk'
        ? await NetdiskCatalogHelper.withVirtualLoggedEntries(entries)
        : entries;
    if (action == 'listSources' || action == 'listDrives') {
      return effectiveEntries.map((e) => e.toSourceCardMap()).toList();
    }
    if (effectiveEntries.isEmpty) {
      return action == 'categories'
          ? const [
              {'label': '全部', 'value': ''}
            ]
          : const [];
    }
    return handleCatalogStage(
      effectiveEntries.first,
      stage: action,
      step: step,
      dio: dio,
      appId: appId,
      cancelToken: cancelToken,
    );
  }

  static Future<dynamic> handleCatalogStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    String appId = '',
    CancelToken? cancelToken,
  }) async {
    final category = '${step['category'] ?? ''}'.trim();
    final keyword = '${step['keyword'] ?? ''}'.trim();
    final page = int.tryParse('${step['page'] ?? 1}') ?? 1;
    final itemId = '${step['id'] ?? step['detailUrl'] ?? ''}'.trim();
    final title = '${step['title'] ?? ''}'.trim();
    final cover = '${step['cover'] ?? ''}'.trim();

    if (entry.kind == 'tvbox_jar' || entry.kind == 'tvbox_js') {
      final drpyHit = await NeutralDrpyLocalHelper.tryRunCatalogStage(entry, stage: stage, step: step, dio: dio);
      if (drpyHit.handled) {
        return TvBoxParseResolver.finalizeIfPlayStage(stage, drpyHit.data, entry: entry, dio: dio, cancelToken: cancelToken, flag: '${step['flag'] ?? ''}');
      }
      final relay = await LanTvboxRelayHelper.tryRelayOnDesktop(
        entry,
        stage: stage,
        step: step,
        dio: dio,
        cancelToken: cancelToken,
      );
      if (relay.handled) {
        return TvBoxParseResolver.finalizeIfPlayStage(stage, relay.data,
            entry: entry,
            dio: dio,
            cancelToken: cancelToken,
            flag: '${step['flag'] ?? ''}');
      }
      final isRestrictedBin = LanTvboxRelayHelper.isIosOrRestricted &&
          entry.kind == 'tvbox_jar' &&
          !IosJarRuntimeBridge.isSupported;
      if (isRestrictedBin && !relay.handled) {
        return LanTvboxRelayHelper.buildDesktopGuidance(
          stage: stage,
          itemId: itemId,
          title: title,
          hasConfiguredPeer: relay.hasPeer,
          remoteError: relay.error,
          isIos: true,
        );
      }
      if (entry.kind == 'tvbox_jar' &&
          LanTvboxRelayHelper.isDesktopNonAndroid &&
          relay.hasPeer) {
        return LanTvboxRelayHelper.buildDesktopGuidance(
            stage: stage,
            itemId: itemId,
            title: title,
            hasConfiguredPeer: true,
            remoteError: relay.error);
      }
      // Apply local credentials only after LAN relay, so secrets stay on the executing device.
      final localEntry =
          await TvboxPyCmsCatalogHelper.entryWithPlaybackCredentials(
              entry, stage, step, itemId);
      var out = await _delegateToDslCatalogProvider(
        localEntry,
        stage: stage,
        step: step,
        itemId: itemId,
        title: title,
        dio: dio,
        cancelToken: cancelToken,
      );
      final authProvider = NetdiskAccountStore.providerFromAuthDiagnostic(
          NeutralWorkerRuntimeBridge.diagnosticText(out));
      if (stage == 'play' && authProvider != null) {
        final retryEntry =
            await TvboxPyCmsCatalogHelper.entryWithPlaybackCredentials(
                entry, stage, step, itemId,
                providerOverride: authProvider);
        if (retryEntry.ext != localEntry.ext) {
          out = await _delegateToDslCatalogProvider(
            retryEntry,
            stage: stage,
            step: step,
            itemId: itemId,
            title: title,
            dio: dio,
            cancelToken: cancelToken,
          );
        }
      }
      if ((entry.kind == 'tvbox_jar' &&
              (LanTvboxRelayHelper.isDesktopNonAndroid || LanTvboxRelayHelper.isIosOrRestricted)) ||
          (LanTvboxRelayHelper.isIosOrRestricted && entry.kind == 'tvbox_py')) {
        if (LanTvboxRelayHelper.isEmptyOrUnsupported(out)) {
          final fallbackRelay = await LanTvboxRelayHelper.tryRelayOnDesktop(
            entry,
            stage: stage,
            step: step,
            dio: dio,
            cancelToken: cancelToken,
            forceRelay: true,
          );
          if (fallbackRelay.handled) {
            return TvBoxParseResolver.finalizeIfPlayStage(
                stage, fallbackRelay.data,
                entry: entry,
                dio: dio,
                cancelToken: cancelToken,
                flag: '${step['flag'] ?? ''}');
          }
          if (entry.kind == 'tvbox_jar' || fallbackRelay.hasPeer) {
            return LanTvboxRelayHelper.buildDesktopGuidance(
                stage: stage,
                itemId: itemId,
                title: title,
                hasConfiguredPeer: fallbackRelay.hasPeer || relay.hasPeer,
                remoteError: fallbackRelay.error ?? relay.error,
                localError: LanTvboxRelayHelper.extractLocalDiagnostic(out),
                isIos: LanTvboxRelayHelper.isIosOrRestricted);
          }
        }
      }
      return TvBoxParseResolver.finalizeIfPlayStage(stage, out,
          entry: entry,
          dio: dio,
          cancelToken: cancelToken,
          flag: '${step['flag'] ?? ''}');
    }
    if (entry.kind == 'tvbox_cat') {
      final catRes = await CatVodRestrictedFallbackHelper.executeCatalogStageWithRelay(
        entry,
        stage: stage,
        step: step,
        dio: dio,
        cancelToken: cancelToken,
        localRunner: () => DslExtendedToolkitRouter.handleCatVodStage(
          entry,
          stage: stage,
          step: step,
          dio: dio,
          cancelToken: cancelToken,
        ),
      );
      return TvBoxParseResolver.finalizeIfPlayStage(stage, catRes,
          entry: entry,
          dio: dio,
          cancelToken: cancelToken,
          flag: '${step['flag'] ?? ''}');
    }

    if (entry.isMediaServer) {
      switch (stage) {
        case 'categories':
          return EmbyJellyfinClient.fetchCategories(entry, dio,
              cancelToken: cancelToken);
        case 'list':
        case 'browse':
          return EmbyJellyfinClient.fetchItems(entry, dio,
              parentId: category, page: page, cancelToken: cancelToken);
        case 'search':
          return EmbyJellyfinClient.search(entry, dio,
              keyword: keyword, page: page, cancelToken: cancelToken);
        case 'detail':
          return EmbyJellyfinClient.fetchDetail(entry, dio,
              itemId: itemId,
              title: title,
              cover: cover,
              cancelToken: cancelToken);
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
      if (stage == 'play') {
        final url = '${step['url'] ?? itemId}'.trim();
        final headers = step['headers'] ?? step['header'];
        final urls = step['urls'] is List ? step['urls'] as List : null;
        if (url.isEmpty && (urls == null || urls.isEmpty)) {
          return {'error': '直播频道没有可播放地址，请返回重选线路或刷新直播列表。'};
        }
        return {
          'url': url,
          if (urls != null && urls.isNotEmpty) 'urls': urls,
          if (headers is Map && headers.isNotEmpty)
            'headers': Map<String, dynamic>.from(headers),
        };
      }
      return LivePlaylistCatalogHelper.handleStage(
        entry,
        stage: stage,
        category: category,
        keyword: keyword,
        itemId: itemId,
        title: title,
        dio: dio,
        appId: appId,
        cancelToken: cancelToken,
      );
    }

    if (entry.kind == 'tvbox_py') {
      final pyOut = await TvboxPyCmsCatalogHelper.handlePyStage(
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
      if ((pyOut is List && pyOut.isNotEmpty) ||
          (pyOut is Map && pyOut.isNotEmpty)) {
        return TvBoxParseResolver.finalizeIfPlayStage(stage, pyOut,
            entry: entry,
            dio: dio,
            cancelToken: cancelToken,
            flag: '${step['flag'] ?? ''}');
      }
      final remoteOut = await NeutralLanRpcBridge.invokePeer(
        dio,
        payload: {
          'pipeline': 'resolveCatalogStage',
          'params': {'entry': entry.toJson(), 'stage': stage, 'step': step}
        },
        cancelToken: cancelToken,
      );
      return TvBoxParseResolver.finalizeIfPlayStage(stage, remoteOut ?? pyOut,
          entry: entry,
          dio: dio,
          cancelToken: cancelToken,
          flag: '${step['flag'] ?? ''}');
    }

    if (entry.kind == 'tvbox_cms') {
      if (stage == 'play') {
        return NetdiskShareResolver.resolveIfShareResult(
            {'url': '${step['url'] ?? itemId}'.trim()}, dio,
            cancelToken: cancelToken);
      }
      return TvboxPyCmsCatalogHelper.handleCmsStage(entry,
          stage: stage,
          category: category,
          keyword: keyword,
          page: page,
          itemId: itemId,
          title: title,
          cover: cover,
          dio: dio,
          cancelToken: cancelToken);
    }
    return const [];
  }

  /// 若条目 `spiderUrl` 为未展开的相对路径（如 `./jar/spider.jar`），尝试依据所属订阅包地址补全
  static Future<ToolkitResourceEntry> hydrateEntryRelativePaths(ToolkitResourceEntry entry) async {
    final rawSpider = entry.spiderUrl.trim();
    if (rawSpider.isEmpty || entry.packId.trim().isEmpty) return entry;
    final lower = rawSpider.toLowerCase();
    if (lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        rawSpider.startsWith('/') ||
        RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(rawSpider)) {
      return entry;
    }
    final pack = await DslResourcePackStore.findById(entry.packId);
    final subUrl = pack?.subscriptionUrl.trim() ?? '';
    if (subUrl.isEmpty) return entry;
    final isRemote = subUrl.startsWith('http://') || subUrl.startsWith('https://');
    final resolved = TvBoxLiveParser.resolveTvBoxResourcePath(
      rawSpider,
      sourceUrl: isRemote ? subUrl : null,
      baseDir: isRemote ? null : p.dirname(subUrl),
    );
    return resolved != rawSpider ? entry.copyWith(spiderUrl: resolved) : entry;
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
    final effectiveEntry = await hydrateEntryRelativePaths(entry);
    final exec = DslIsolateExecutor(
      dio: dio,
      appResolver: DslAppRepository.resolveAppById,
      capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
    );
    final params = {'entry': effectiveEntry.toJson(), 'stage': stage, 'step': step};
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
        DslCoreRuntimeAliases.resolvePipelineName(pkg, 'toolkit-tvbox-live-hub', 'resolveCatalogStage'),
        {'params': params, 'state': const {}, 'route': const {}},
        cancelToken: cancelToken,
        bypassCache: true,
      );
      return out.data;
    }
    if (stage == 'categories') {
      return const [
        {'label': '请先安装目录解析 DSL 工具包', 'value': ''}
      ];
    }
    if (stage == 'detail') {
      return {
        'id': itemId,
        'title': title,
        'description': '未安装目录解析 DSL 能力底座，请先从市场安装。',
        'playlists': const []
      };
    }
    return const <Map<String, dynamic>>[];
  }

  static List<Map<String, dynamic>> normalizeVodRecords(
    List list,
    String sourceId,
    String sourceType, {
    String? sourceUrl,
  }) =>
      TvboxPyCmsCatalogHelper.normalizeVodRecords(list, sourceId, sourceType,
          sourceUrl: sourceUrl);
}
