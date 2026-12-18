import 'dart:async';
import 'dart:io';
import 'package:dio/dio.dart';
import '../dsl/dsl_isolate_executor.dart';
import 'package:flutter/foundation.dart';
import '../dsl/dsl_expression_and_extractors.dart';
import '../engine/catvod/catvod_node_host_client.dart';
import '../engine/catvod/catvod_restricted_fallback_helper.dart';
import '../player/player_picture_config_service.dart';
import 'dsl_resource_source_store.dart';
import 'dsl_toolkit_catalog_router.dart';
import 'magnet_toolkit_router.dart';
import 'netdisk_account_store.dart';
import 'netdisk_qr_login_service.dart';
import 'netdisk_share_browser_helper.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_worker_runtime_bridge.dart';
import 'runtime_env_detector_service.dart';
import 'runtime_env_installer_service.dart';
import 'series_tracker_service.dart';
import 'toolkit_models.dart';
import 'tvbox_parse_resolver.dart';

/// 扩展能力工具包路由器（CatVod 猫源 / 追更服务 / 画面均衡 / 运行环境探测）
class DslExtendedToolkitRouter {
  DslExtendedToolkitRouter._();

  static Future<dynamic> queryExtendedToolkit(
    String toolkit,
    String action,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    switch (toolkit) {
      case 'catvod':
        return _queryCatVodToolkit(action, step, dio, cancelToken: cancelToken);
      case 'tracker':
        return _queryTrackerToolkit(action, step, dio, cancelToken: cancelToken);
      case 'pictureEq':
        return _queryPictureEqToolkit(action, step);
      case 'jarSpider':
        return checkJarRuntimeSupport();
      case 'envDetector':
        return _queryEnvDetectorToolkit(action, step, dio);
      case 'magnet':
        return MagnetToolkitRouter.query(action, step);
      case 'netdiskAccounts':
        return _queryNetdiskAccountsToolkit(action, step, dio, cancelToken: cancelToken);
      default:
        return null;
    }
  }

  static Future<dynamic> _queryNetdiskAccountsToolkit(
    String action,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final provider = '${step['provider'] ?? 'quark'}'.trim();
    switch (action) {
      case 'list':
        return NetdiskAccountStore.listAccountRows();
      case 'getCredential':
        return {
          'provider': NetdiskAccountStore.normalizeProvider(provider),
          'cookie': await NetdiskAccountStore.getCredential(provider),
        };
      case 'save':
        return NetdiskAccountStore.saveAccount(
          provider,
          '${step['cookie'] ?? ''}',
          accountName: '${step['accountName'] ?? ''}',
        );
      case 'logout':
        return NetdiskAccountStore.clearAccount(provider);
      case 'resolveShare':
        return NetdiskShareResolver.resolveSharePlay(
          '${step['url'] ?? ''}',
          dio,
          passcode: '${step['passcode'] ?? step['pwd'] ?? ''}',
          fid: '${step['fid'] ?? ''}',
          shareFidToken: '${step['shareFidToken'] ?? ''}',
          stoken: '${step['stoken'] ?? ''}',
          pdirFid: '${step['pdirFid'] ?? ''}',
          cancelToken: cancelToken,
        );
      case 'listShareDir':
        return NetdiskShareBrowserHelper.listShareDir(
          '${step['url'] ?? ''}',
          dio,
          passcode: '${step['passcode'] ?? step['pwd'] ?? ''}',
          folderId: '${step['folderId'] ?? '0'}',
          stoken: '${step['stoken'] ?? ''}',
          sort: '${step['sort'] ?? 'file_type:asc,file_name:asc'}',
          cancelToken: cancelToken,
        );
      case 'flattenEpisodes':
        return NetdiskShareBrowserHelper.flattenEpisodes(
          '${step['url'] ?? ''}',
          dio,
          passcode: '${step['passcode'] ?? step['pwd'] ?? ''}',
          title: '${step['title'] ?? ''}',
          cancelToken: cancelToken,
        );
      case 'resolveFilePlay':
        return NetdiskShareBrowserHelper.resolveFilePlay(
          '${step['url'] ?? ''}',
          dio,
          fid: '${step['fid'] ?? ''}',
          shareFidToken: '${step['shareFidToken'] ?? ''}',
          stoken: '${step['stoken'] ?? ''}',
          pdirFid: '${step['pdirFid'] ?? ''}',
          passcode: '${step['passcode'] ?? step['pwd'] ?? ''}',
          cancelToken: cancelToken,
        );
      case 'qrStart':
        final session = await NetdiskQrLoginService.createSession(
          NetdiskAccountStore.normalizeProvider(provider),
          dio: dio,
          cancelToken: cancelToken,
        );
        return {
          'provider': session.provider,
          'token': session.token,
          'qrText': session.qrText.isNotEmpty ? session.qrText : session.qrImageUrl,
          'qrImageUrl': session.qrImageUrl,
          'reqId': session.reqId,
          'extra': session.extra,
        };
      case 'qrPoll':
        final sessMap = step['session'] is Map ? Map<String, dynamic>.from(step['session'] as Map) : step;
        final pollSess = NetdiskQrSession(
          provider: NetdiskAccountStore.normalizeProvider('${sessMap['provider'] ?? provider}'),
          token: '${sessMap['token'] ?? ''}',
          qrText: '${sessMap['qrText'] ?? ''}',
          qrImageUrl: '${sessMap['qrImageUrl'] ?? ''}',
          reqId: '${sessMap['reqId'] ?? ''}',
          extra: sessMap['extra'] is Map ? Map<String, dynamic>.from(sessMap['extra'] as Map) : const {},
        );
        final res = await NetdiskQrLoginService.pollSession(pollSess, dio: dio, cancelToken: cancelToken);
        if (res.state == NetdiskQrState.confirmed && res.credential.isNotEmpty) {
          await NetdiskAccountStore.saveAccount(
            pollSess.provider,
            res.credential,
            accountName: res.accountName,
          );
        }
        return {
          'state': res.state.name,
          'message': res.message,
          'credential': res.credential,
          'accountName': res.accountName,
        };
      case 'statuses':
      default:
        return NetdiskAccountStore.getStatusesMap();
    }
  }

  static Future<dynamic> _queryEnvDetectorToolkit(
    String action,
    Map<String, dynamic> step,
    Dio dio,
  ) async {
    final runtimeId = '${step['runtimeId'] ?? step['id'] ?? ''}'.trim();
    switch (action) {
      case 'probePython':
        return (await RuntimeEnvDetectorService.probePython()).toJson();
      case 'probeNode':
        return (await RuntimeEnvDetectorService.probeNode()).toJson();
      case 'probeJava':
        return (await RuntimeEnvDetectorService.probeJava()).toJson();
      case 'probeJar':
        return checkJarRuntimeSupport();
      case 'probeMagnet':
        return (await RuntimeEnvDetectorService.probeMagnet()).toJson();
      case 'probeRuntime':
        return (await RuntimeEnvDetectorService.probeRuntime(runtimeId.isEmpty ? 'python' : runtimeId)).toJson();
      case 'downloadAndInstall':
        final primaryUrl = '${step['url'] ?? ''}'.trim();
        final fallbackUrl = '${step['fallbackUrl'] ?? ''}'.trim();
        final resolvedUrl = primaryUrl.isNotEmpty ? primaryUrl : fallbackUrl;
        if ((runtimeId == 'java' || runtimeId == 'tvbox') &&
            (resolvedUrl.isEmpty || resolvedUrl.contains('tvbox-runtime-manifest.json'))) {
          return RuntimeEnvInstallerService.installTvboxManagedBundle(
            manifestUrl: resolvedUrl.isNotEmpty ? resolvedUrl : null,
          );
        }
        return RuntimeEnvInstallerService.downloadAndInstall(
          runtimeId: runtimeId,
          url: resolvedUrl,
        );
      case 'installTvboxBundle':
      case 'installFromManifest':
        return RuntimeEnvInstallerService.installTvboxManagedBundle(
          manifestUrl: step['manifestUrl']?.toString(),
        );
      case 'installManifestOfflineZip':
        final zipPath = '${step['zipPath'] ?? ''}'.trim();
        final comp = step['component'] is Map ? Map<String, dynamic>.from(step['component'] as Map) : <String, dynamic>{};
        return RuntimeEnvInstallerService.installManifestOfflineZip(zipFile: File(zipPath), component: comp);
      case 'installFromFile':
        return RuntimeEnvInstallerService.installFromFile(runtimeId: runtimeId);
      case 'uninstall':
        return RuntimeEnvInstallerService.uninstall(runtimeId: runtimeId);
      case 'installDeps':
        final rawPkgs = step['packages'];
        final pkgs = rawPkgs is List ? rawPkgs.map((e) => '$e').toList() : null;
        return RuntimeEnvInstallerService.installPythonDeps(
          packages: pkgs,
          indexUrl: step['indexUrl']?.toString(),
        );
      case 'setConfig':
        return RuntimeEnvInstallerService.setConfig(
          runtimeId: runtimeId,
          path: step['path']?.toString(),
          endpoint: step['endpoint']?.toString(),
        );
      case 'getTrackers':
        return RuntimeEnvInstallerService.getTrackers();
      case 'saveTrackers':
        final rawText = '${step['text'] ?? ''}'.trim();
        final fbText = '${step['fallbackText'] ?? ''}'.trim();
        return RuntimeEnvInstallerService.saveTrackers(rawText: rawText.isNotEmpty ? rawText : fbText);
      case 'seedTrackers':
        final rawTrk = step['trackers'];
        final list = rawTrk is List ? rawTrk.map((e) => '$e').toList() : const <String>[];
        return RuntimeEnvInstallerService.seedTrackers(trackers: list);
      case 'updateTrackers':
        final primaryUrl = '${step['url'] ?? ''}'.trim();
        final fallbackUrl = '${step['fallbackUrl'] ?? ''}'.trim();
        return RuntimeEnvInstallerService.updateTrackers(
          url: primaryUrl.isNotEmpty ? primaryUrl : fallbackUrl,
        );
      case 'copyText':
        final primaryText = '${step['text'] ?? ''}'.trim();
        final fallbackText = '${step['fallbackText'] ?? ''}'.trim();
        return RuntimeEnvInstallerService.copyText(primaryText.isNotEmpty ? primaryText : fallbackText);
      case 'probeAll':
      default:
        return (await RuntimeEnvDetectorService.probeAll()).toJson();
    }
  }

  static Future<dynamic> _queryCatVodToolkit(
    String action,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final sourceId = '${step['sourceId'] ?? ''}'.trim();
    if (action == 'probe') {
      final dirPath = '${step['dirPath'] ?? step['baseUrl'] ?? ''}'.trim();
      final entry = sourceId.isNotEmpty ? await DslResourceSourceStore.findById(sourceId) : null;
      final resolvedDir = dirPath.isNotEmpty ? dirPath : (entry?.baseUrl ?? '');
      return CatVodRestrictedFallbackHelper.probeWithRelay(
        sourceId.isNotEmpty ? sourceId : 'catvod_probe',
        resolvedDir,
        dio,
      );
    }
    if (action == 'listSources') {
      final list = await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_cat');
      return list.map((e) => e.toSourceCardMap()).toList();
    }
    final entry = sourceId.isNotEmpty
        ? await DslResourceSourceStore.findById(sourceId)
        : (await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_cat')).firstOrNull;
    if (entry == null) {
      return action == 'categories' ? const [{'label': '全部', 'value': ''}] : const [];
    }
    return CatVodRestrictedFallbackHelper.executeCatalogStageWithRelay(
      entry,
      stage: action,
      step: step,
      dio: dio,
      cancelToken: cancelToken,
      localRunner: () => handleCatVodStage(
        entry,
        stage: action,
        step: step,
        dio: dio,
        cancelToken: cancelToken,
      ),
    );
  }

  static Future<dynamic> handleCatVodStage(
    ToolkitResourceEntry entry, {
    required String stage,
    required Map<String, dynamic> step,
    required Dio dio,
    CancelToken? cancelToken,
  }) async {
    final pkg = await DslAppRepository.resolveAppById('toolkit-catvod-host');
    final effStep = {
      ...step,
      if ('${step['workerBaseUrl'] ?? ''}'.trim().isEmpty)
        'workerBaseUrl': CatVodNodeHostClient.instance.workerBaseUrl(entry.baseUrl) ?? '',
    };
    if (pkg != null && pkg.pipelines.containsKey('resolveCatalogStage')) {
      final exec = DslIsolateExecutor(dio: dio, appResolver: DslAppRepository.resolveAppById);
      final out = (await exec.execute(
        pkg,
        'resolveCatalogStage',
        {'params': {'entry': entry.toJson(), 'stage': stage, 'step': effStep}, 'state': const {}, 'route': const {}},
        cancelToken: cancelToken,
        bypassCache: true,
      )).data;
      if (out != null) return out;
    }
    final category = '${step['category'] ?? ''}'.trim();
    final keyword = '${step['keyword'] ?? ''}'.trim();
    final page = int.tryParse('${step['page'] ?? 1}') ?? 1;
    final itemId = '${step['id'] ?? step['detailUrl'] ?? ''}'.trim();
    final title = '${step['title'] ?? ''}'.trim();
    final cover = '${step['cover'] ?? ''}'.trim();
    final flag = '${step['flag'] ?? ''}'.trim();
    final filters = step['filters'] is Map ? Map<String, dynamic>.from(step['filters'] as Map) : const <String, dynamic>{};

    final raw = await CatVodNodeHostClient.instance.callStage(
      entry.id,
      entry.baseUrl,
      stage: stage,
      category: category,
      keyword: keyword,
      page: page,
      id: stage == 'play' ? '${step['id'] ?? step['url'] ?? itemId}'.trim() : itemId,
      flag: flag,
      filters: filters,
      dio: dio,
      cancelToken: cancelToken,
    );

    if (Zone.current[#dcPreserveCatVodErr] == true && raw is Map && raw['__err'] != null) {
      return raw;
    }

    if (stage == 'categories') {
      final cls = (raw is Map && raw['class'] is List) ? raw['class'] as List : const [];
      final filterMap = (raw is Map && raw['filters'] is Map) ? Map<String, dynamic>.from(raw['filters'] as Map) : const <String, dynamic>{};
      return [
        const {'label': '推荐首页', 'value': ''},
        for (final c in cls.whereType<Map>())
          {
            'label': '${c['type_name'] ?? ''}',
            'value': '${c['type_id'] ?? ''}',
            if (filterMap['${c['type_id'] ?? ''}'] != null) 'filters': filterMap['${c['type_id'] ?? ''}'],
          },
      ];
    }
    if (stage == 'list' || stage == 'search') {
      final list = (raw is Map && raw['list'] is List) ? raw['list'] as List : const [];
      return DslToolkitCatalogRouter.normalizeVodRecords(list, entry.id, entry.kind);
    }
    if (stage == 'detail') {
      final list = (raw is Map && raw['list'] is List) ? raw['list'] as List : const [];
      if (list.isEmpty || list.first is! Map) {
        return {'id': itemId, 'title': title, 'cover': cover, 'playlists': const []};
      }
      final vod = Map<String, dynamic>.from(list.first as Map);
      final parsed = DslExpressionAndExtractors.runParsePlaylists(
        {'playFrom': vod['vod_play_from'] ?? '', 'playUrl': vod['vod_play_url'] ?? ''},
        const {'fromField': 'playFrom', 'urlField': 'playUrl', 'groupDelimiter': r'$$$', 'episodeDelimiter': '#', 'kvDelimiter': r'$'},
      );
      return {
        'id': '${vod['vod_id'] ?? itemId}',
        'title': '${vod['vod_name'] ?? title}',
        'cover': '${vod['vod_pic'] ?? cover}',
        'description': '${vod['vod_content'] ?? ''}',
        'playlists': parsed['playlists'] ?? const [],
      };
    }
    if (stage == 'play') {
      final map = raw is Map ? raw : const {};
      final workerBase = CatVodNodeHostClient.instance.workerBaseUrl(entry.baseUrl);
      final url = CatVodNodeHostClient.normalizePlayUrl('${map['url'] ?? step['url'] ?? itemId}', workerBaseUrl: workerBase);
      final out = {'url': url, 'parse': map['parse'] ?? 0, if (map['header'] != null) 'header': map['header']};
      return TvBoxParseResolver.finalizePlayOutput(out, entry: entry, dio: dio, cancelToken: cancelToken, flag: flag);
    }
    return const [];
  }

  static Future<dynamic> _queryTrackerToolkit(
    String action,
    Map<String, dynamic> step,
    Dio dio, {
    CancelToken? cancelToken,
  }) async {
    final sourceId = '${step['sourceId'] ?? ''}'.trim();
    final itemId = '${step['itemId'] ?? step['id'] ?? ''}'.trim();
    switch (action) {
      case 'isTracked':
        final tracked = await SeriesTrackerService.isTracked(sourceId: sourceId, itemId: itemId);
        return {'tracked': tracked, 'label': tracked ? '已追更 · 点击取消' : '加入追更'};
      case 'toggle':
        return SeriesTrackerService.toggleTrack(
          sourceId: sourceId,
          sourceType: '${step['sourceType'] ?? ''}',
          apiBase: '${step['apiBase'] ?? ''}',
          detailUrl: '${step['detailUrl'] ?? ''}',
          itemId: itemId,
          title: '${step['title'] ?? ''}',
          cover: '${step['cover'] ?? ''}',
          badge: '${step['badge'] ?? ''}',
          episodeCount: int.tryParse('${step['episodeCount'] ?? 0}') ?? 0,
        );
      case 'remove':
        await SeriesTrackerService.removeTracked('${step['entryId'] ?? itemId}');
        if (step['returnList'] == true) {
          final items = await SeriesTrackerService.loadTracked();
          return items.map((e) => e.toCardMap()).toList();
        }
        return const {'removed': true};
      case 'clear':
        await SeriesTrackerService.clearAll();
        return const <Map<String, dynamic>>[];
      case 'checkUpdates':
        return SeriesTrackerService.checkUpdates(dio, cancelToken: cancelToken);
      case 'list':
      case 'tracked':
      default:
        final items = await SeriesTrackerService.loadTracked();
        return items.map((e) => e.toCardMap()).toList();
    }
  }

  static Future<Map<String, dynamic>> _queryPictureEqToolkit(
    String action,
    Map<String, dynamic> step,
  ) async {
    if (action == 'reset') {
      return (await PlayerPictureConfigService.resetConfig()).toJson();
    }
    if (action == 'set') {
      final cur = await PlayerPictureConfigService.loadConfig();
      final next = cur.copyWith(
        brightness: int.tryParse('${step['brightness'] ?? ''}'),
        contrast: int.tryParse('${step['contrast'] ?? ''}'),
        saturation: int.tryParse('${step['saturation'] ?? ''}'),
        hue: int.tryParse('${step['hue'] ?? ''}'),
        gamma: int.tryParse('${step['gamma'] ?? ''}'),
      );
      return (await PlayerPictureConfigService.saveConfig(next)).toJson();
    }
    return (await PlayerPictureConfigService.loadConfig()).toJson();
  }

  static Future<Map<String, dynamic>> checkJarRuntimeSupport() async {
    final res = await NeutralWorkerRuntimeBridge.executeAndroidJarBridge(const {'action': 'checkSupport'});
    return res is Map ? Map<String, dynamic>.from(res) : {'supported': false, 'platform': kIsWeb ? 'web' : Platform.operatingSystem};
  }
}
