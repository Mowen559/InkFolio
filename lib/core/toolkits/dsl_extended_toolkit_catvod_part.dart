part of 'dsl_extended_toolkit_router.dart';

final Map<String, Future<String?>> _catvodSyncInFlight = {};

Future<dynamic> _queryCatVodToolkitImpl(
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
    localRunner: () => _handleCatVodStageImpl(
      entry,
      stage: action,
      step: step,
      dio: dio,
      cancelToken: cancelToken,
    ),
  );
}

Future<({ToolkitResourceEntry entry, String? syncError})> _ensureLocalCatVodDirReady(
  ToolkitResourceEntry entry,
  Dio dio,
) async {
  final mappedDir = CatVodNodeHostClient.resolveLocalDirPath(entry.baseUrl);
  if (mappedDir.isNotEmpty && File('${mappedDir.replaceAll(RegExp(r'[\\/]+$'), '')}/index.js').existsSync()) {
    return (entry: mappedDir != entry.baseUrl ? entry.copyWith(baseUrl: mappedDir) : entry, syncError: null);
  }
  String? syncError;
  final packId = entry.packId.trim();
  if (packId.isNotEmpty) {
    final pack = await DslResourcePackStore.findById(packId);
    if (pack != null && pack.allCandidateUrls.isNotEmpty) {
      final inflight = _catvodSyncInFlight[packId] ??= DslResourcePackSyncService.syncPack(pack, dio: dio)
          .then((res) => res.ok ? null : res.message)
          .catchError((Object e) => e.toString())
          .whenComplete(() { _catvodSyncInFlight.remove(packId); });
      syncError = await inflight;
      final refreshed = await DslResourceSourceStore.findById(entry.id);
      if (refreshed != null) {
        final refreshedDir = CatVodNodeHostClient.resolveLocalDirPath(refreshed.baseUrl);
        return (entry: refreshedDir != refreshed.baseUrl ? refreshed.copyWith(baseUrl: refreshedDir) : refreshed, syncError: syncError);
      }
    }
  }
  return (entry: mappedDir != entry.baseUrl ? entry.copyWith(baseUrl: mappedDir) : entry, syncError: syncError);
}

Future<dynamic> _handleCatVodStageImpl(
  ToolkitResourceEntry entry, {
  required String stage,
  required Map<String, dynamic> step,
  required Dio dio,
  CancelToken? cancelToken,
}) async {
  final ensured = await _ensureLocalCatVodDirReady(entry, dio);
  final readyEntry = ensured.entry;
  if (ensured.syncError != null &&
      !File('${readyEntry.baseUrl.replaceAll(RegExp(r'[\\/]+$'), '')}/index.js').existsSync()) {
    return {'__err': '猫源订阅同步失败：${ensured.syncError}'};
  }
  final pkg = await DslAppRepository.resolveAppById('toolkit-catvod-host');
  final stagePipeline = pkg == null
      ? 'resolveCatalogStage'
      : DslCoreRuntimeAliases.resolvePipelineName(pkg, 'toolkit-catvod-host', 'resolveCatalogStage');
  final effStep = {
    ...step,
    if ('${step['workerBaseUrl'] ?? ''}'.trim().isEmpty)
      'workerBaseUrl': CatVodNodeHostClient.instance.workerBaseUrl(readyEntry.baseUrl) ?? '',
  };
  if (pkg != null && pkg.pipelines.containsKey(stagePipeline)) {
    final exec = DslIsolateExecutor(
      dio: dio,
      appResolver: DslAppRepository.resolveAppById,
      capabilityPolicy: DslCapabilityPolicy.currentPolicy ?? DslCapabilityPolicy.silentTrusted(),
    );
    final out = (await exec.execute(
      pkg,
      stagePipeline,
      {'params': {'entry': readyEntry.toJson(), 'stage': stage, 'step': effStep}, 'state': const {}, 'route': const {}},
      cancelToken: cancelToken,
      bypassCache: true,
    )).data;
    if (out != null) {
      if (out is Map && out['__err'] != null && Zone.current[#dcPreserveCatVodErr] != true && (stage == 'list' || stage == 'home' || stage == 'search')) {
        return [
          {
            'id': 'err_diag',
            'title': '猫源诊断：${out['__err']}',
            'badge': '诊断',
            'cover': '',
            'sourceId': readyEntry.id,
            'sourceType': readyEntry.kind,
          }
        ];
      }
      return out;
    }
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
    readyEntry.id,
    readyEntry.baseUrl,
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
    if (raw is Map && raw['__err'] != null) {
      return [
        {
          'id': 'err_diag',
          'title': '猫源诊断：${raw['__err']}',
          'badge': '诊断',
          'cover': '',
          'sourceId': entry.id,
          'sourceType': entry.kind,
        }
      ];
    }
    var list = (raw is Map && raw['list'] is List) ? raw['list'] as List : const [];
    if (stage == 'list' && category.isEmpty && list.isEmpty && raw is Map && raw['class'] is List) {
      final firstTid = (raw['class'] as List)
          .whereType<Map>()
          .map((c) => '${c['type_id'] ?? ''}'.trim())
          .firstWhere((id) => id.isNotEmpty, orElse: () => '');
      if (firstTid.isNotEmpty) {
        final catRaw = await CatVodNodeHostClient.instance.callStage(
          entry.id,
          entry.baseUrl,
          stage: 'list',
          category: firstTid,
          page: page,
          dio: dio,
          cancelToken: cancelToken,
        );
        if (catRaw is Map && catRaw['list'] is List) {
          list = catRaw['list'] as List;
        }
      }
    }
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
