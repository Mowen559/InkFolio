import 'dart:async';
import 'dart:isolate';
import 'package:dio/dio.dart';
import '../toolkits/app_source_manifest_prober.dart';
import '../toolkits/audio_search_normalizer.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_role_dispatcher.dart';
import 'dsl_http_failover.dart';

/// 多源流式渐进首包聚合引擎（委托 DslHttpFailover 处理多域名并发对冲与死源熔断）
class DslFederationEngine {
  static final RegExp _unsafeGenreRegex = RegExp(r'伦理|福利|三级|理论|写真|情色|擦边');

  static void resetMemoryForTest() => DslHttpFailover.resetMemoryForTest();

  static List<String> collectCandidateUrls(Map<String, dynamic> step) =>
      DslHttpFailover.collectCandidateUrls(step);

  static Future<DslDetailedHttpResult> executeHttpDetailed({
    required Dio dio,
    required Map<String, dynamic> step,
    required String appId,
    CancelToken? cancelToken,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) =>
      DslHttpFailover.executeDetailed(
        dio: dio,
        step: step,
        appId: appId,
        cancelToken: cancelToken,
        customHttpAdapter: customHttpAdapter,
      );

  static Future<({int status, String body, String finalUrl})> executeHttpWithFailover({
    required Dio dio,
    required Map<String, dynamic> step,
    required String appId,
    CancelToken? cancelToken,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
    void Function(String diagnostic)? onDiagnostic,
  }) =>
      DslHttpFailover.execute(
        dio: dio,
        step: step,
        appId: appId,
        cancelToken: cancelToken,
        customHttpAdapter: customHttpAdapter,
        onDiagnostic: onDiagnostic,
      );

  static String normalizeMediaTitle(String rawTitle) {
    return rawTitle
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'''[\s·:：,，.。!！?？()（）【】\[\]《》<>'"“”‘’\-_/]+'''), '');
  }

  static String cleanQueryKeyword(String rawKw) {
    final trimmed = rawKw.trim();
    if (trimmed.isEmpty) return '';
    final primary = trimmed.split(RegExp(r'[\s·:：,，/（(【\[]+')).first.trim();
    return primary.length >= 2 ? primary : trimmed;
  }

  static int _scoreSearchRelevance(Map<String, dynamic> item, String normKw) {
    if (normKw.isEmpty) return 0;
    final normTitle = normalizeMediaTitle('${item['title'] ?? item['name'] ?? ''}');
    final normSub = normalizeMediaTitle('${item['subtitle'] ?? item['description'] ?? ''}');
    var score = 0;
    if (normTitle == normKw) {
      score += 1000;
    } else if (normTitle.startsWith(normKw)) {
      score += 650;
    } else if (normTitle.contains(normKw)) {
      score += 380;
    } else if (normSub.contains(normKw)) {
      score += 120;
    } else {
      return -1;
    }

    var streamCount = 0;
    final pls = item['playlists'];
    if (pls is List && pls.isNotEmpty && pls.first is Map) {
      final eps = (pls.first as Map)['episodes'];
      if (eps is List && eps.isNotEmpty && eps.first is Map) {
        final urls = (eps.first as Map)['urls'];
        streamCount = urls is List ? urls.length : 1;
      }
    }
    final rating = double.tryParse('${item['rating'] ?? 0}') ?? 0;
    return score + streamCount * 30 + (rating * 5).round();
  }

  static Future<dynamic> _mergePayloadsInIsolate({
    required List<({String sourceId, String body, String usedUrl})> payloads,
    required bool isHtml,
    required Map<String, dynamic> extractCfg,
    required Map<String, dynamic> rawStep,
    required String mode,
    required String keyword,
    required List<Map<String, dynamic>> seedPlaylists,
    Map<String, Map<String, String>> sourceMeta = const {},
    Map<String, Map<String, dynamic>> sourceExtracts = const {},
  }) {
    return Isolate.run(() {
      if (mode == 'discovery') {
        final bySource = <String, List<Map<String, dynamic>>>{};
        final safeFilter = rawStep['safeFilter'] != false;
        for (final p in payloads) {
          final effExtract = sourceExtracts[p.sourceId] ?? extractCfg;
          final effIsHtml = (effExtract['type']?.toString() ?? (isHtml ? 'html' : 'json')) == 'html';
          final extracted = effIsHtml
              ? DslExpressionAndExtractors.runHtmlExtract(p.body, effExtract, baseUrl: p.usedUrl)
              : DslExpressionAndExtractors.runJsonExtract(p.body, effExtract, baseUrl: p.usedUrl);
          final list = extracted is List ? extracted : (extracted is Map ? [extracted] : const []);
          final bucket = bySource.putIfAbsent(p.sourceId, () => <Map<String, dynamic>>[]);
          for (final raw in list) {
            if (raw is! Map) continue;
            final rec = Map<String, dynamic>.from(raw);
            if (safeFilter) {
              final genreHint = '${rec['typeName'] ?? rec['type_name'] ?? rec['tag'] ?? rec['badge'] ?? ''}';
              if (_unsafeGenreRegex.hasMatch(genreHint)) continue;
            }
            final title = '${rec['title'] ?? rec['name'] ?? ''}'.trim();
            if (title.isEmpty) continue;
            bucket.add({...rec, 'title': title});
          }
        }
        final orderedKeys = sourceMeta.keys.where((k) => (bySource[k]?.isNotEmpty ?? false)).toList();
        for (final k in bySource.keys) {
          if (!orderedKeys.contains(k) && bySource[k]!.isNotEmpty) orderedKeys.add(k);
        }
        final categories = <Map<String, dynamic>>[];
        final keywords = <String>[];
        final seenKw = <String>{};
        for (final k in orderedKeys) {
          final meta = sourceMeta[k] ?? const {};
          final items = bySource[k]!;
          categories.add({
            'id': k,
            'title': meta['label']?.isNotEmpty == true ? meta['label'] : k,
            'icon': meta['icon'] ?? '',
            'color': meta['color'] ?? '',
            'items': items,
          });
          for (final it in items.take(8)) {
            final t = '${it['title'] ?? ''}'.trim();
            if (t.isNotEmpty && seenKw.add(t)) keywords.add(t);
          }
        }
        return <String, dynamic>{'categories': categories, 'keywords': keywords};
      }

      final mergedMap = <String, ({Map<String, dynamic> item, List<Map<String, dynamic>> rawPlaylists})>{};
      final mergedOrder = <String>[];
      final onlyDirect = rawStep['onlyDirectStream'] != false;
      final safeFilter = rawStep['safeFilter'] != false;

      for (final p in payloads) {
        final effExtract = sourceExtracts[p.sourceId] ?? extractCfg;
        final effIsHtml = (effExtract['type']?.toString() ?? (isHtml ? 'html' : 'json')) == 'html';
        final extracted = effIsHtml
            ? DslExpressionAndExtractors.runHtmlExtract(p.body, effExtract, baseUrl: p.usedUrl)
            : DslExpressionAndExtractors.runJsonExtract(p.body, effExtract, baseUrl: p.usedUrl);
        final list = extracted is List ? extracted : (extracted is Map ? [extracted] : const []);

        for (final raw in list) {
          if (raw is! Map) continue;
          final rec = Map<String, dynamic>.from(raw);
          if (safeFilter) {
            final genreHint = '${rec['typeName'] ?? rec['type_name'] ?? rec['badge'] ?? ''}';
            if (_unsafeGenreRegex.hasMatch(genreHint)) continue;
          }
          final title = '${rec['title'] ?? rec['name'] ?? ''}'.trim();
          final key = normalizeMediaTitle(title).isNotEmpty
              ? normalizeMediaTitle(title)
              : '${rec['id'] ?? mergedOrder.length}';

          var parsedPlaylists = <Map<String, dynamic>>[];
          final playUrl = '${rec['playUrl'] ?? rec['vod_play_url'] ?? ''}'.trim();
          if (playUrl.isNotEmpty) {
            final parsed = DslExpressionAndExtractors.runParsePlaylists(
              {'playFrom': rec['playFrom'] ?? rec['vod_play_from'] ?? '', 'playUrl': playUrl},
              {'preferDirectStream': true, 'onlyDirectStream': onlyDirect},
            );
            if (parsed['playlists'] is List) {
              parsedPlaylists = (parsed['playlists'] as List)
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
            }
          } else if (rec['playlists'] is List) {
            parsedPlaylists = (rec['playlists'] as List)
                .whereType<Map>()
                .map((e) => Map<String, dynamic>.from(e))
                .toList();
          }

          if (!mergedMap.containsKey(key)) {
            final clean = {...rec, 'title': title}
              ..remove('playFrom')
              ..remove('playUrl')
              ..remove('typeName');
            mergedMap[key] = (item: clean, rawPlaylists: [...parsedPlaylists]);
            mergedOrder.add(key);
          } else {
            final existing = mergedMap[key]!;
            for (final entry in rec.entries) {
              final field = entry.key.toString();
              if (field == 'playlists' || field == 'playFrom' || field == 'playUrl' || field == 'typeName') continue;
              final val = entry.value;
              if (val == null || val is List || val is Map) continue;
              if ('${existing.item[field] ?? ''}'.trim().isEmpty && '$val'.trim().isNotEmpty) {
                existing.item[field] = val;
              }
            }
            final newRating = double.tryParse('${rec['rating'] ?? 0}') ?? 0;
            final oldRating = double.tryParse('${existing.item['rating'] ?? 0}') ?? 0;
            if (newRating > oldRating) existing.item['rating'] = newRating;
            existing.rawPlaylists.addAll(parsedPlaylists);
          }
        }
      }

      var unifiedList = <Map<String, dynamic>>[
        for (final k in mergedOrder)
          () {
            final entry = mergedMap[k]!;
            final playlists = DslExpressionAndExtractors.mergePlaylistsToUnified(entry.rawPlaylists);
            return playlists.isNotEmpty ? {...entry.item, 'playlists': playlists} : entry.item;
          }(),
      ];

      if (rawStep['requirePlayable'] == true) {
        unifiedList = unifiedList.where((it) => it['playlists'] is List && (it['playlists'] as List).isNotEmpty).toList();
      }

      if ((mode == 'search' || mode == 'detail') && keyword.isNotEmpty) {
        final normKw = normalizeMediaTitle(keyword);
        final scored = <({Map<String, dynamic> it, int score})>[
          for (final it in unifiedList) (it: it, score: _scoreSearchRelevance(it, normKw)),
        ].where((x) => rawStep['strictMatch'] == false ? true : x.score >= 0).toList()
          ..sort((a, b) => b.score.compareTo(a.score));
        unifiedList = scored.map((e) => e.it).toList();
      }

      if (rawStep['single'] == true || mode == 'detail') {
        if (unifiedList.isNotEmpty) {
          final top = Map<String, dynamic>.from(unifiedList.first);
          if (seedPlaylists.isNotEmpty) {
            final curPls = top['playlists'] is List
                ? (top['playlists'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
                : const <Map<String, dynamic>>[];
            top['playlists'] = DslExpressionAndExtractors.mergePlaylistsToUnified([...seedPlaylists, ...curPls]);
          }
          return top;
        }
        if (seedPlaylists.isNotEmpty) {
          return <String, dynamic>{'playlists': DslExpressionAndExtractors.mergePlaylistsToUnified(seedPlaylists)};
        }
        return <String, dynamic>{};
      }
      return unifiedList;
    });
  }

  /// 通用将宿主覆写层应用到任意 DeepApp `federate` 源列表（委托 AppSourceManifestProber）
  static List<Map> applyHostPolicyToSources(
    List<Map> rawSources, {
    required Set<String> disabledSubIds,
    required List<String> orderedSubIds,
    Map<String, ({String overriddenUrl, List<String> backupUrls, bool proxyEnabled})> overrides = const {},
  }) => AppSourceManifestProber.applyHostPolicyToSources(
    rawSources, disabledSubIds: disabledSubIds, orderedSubIds: orderedSubIds, overrides: overrides,
  );

  static Future<List<Map>> _applyHostGovernance(String appId, List<Map> rawSources) async {
    if (appId.trim().isEmpty || rawSources.isEmpty) return rawSources;
    final policy = await AppSourceManifestProber.resolveRuntimePolicy(appId);
    if (policy.disabledSubIds.isEmpty && policy.orderedSubIds.isEmpty && policy.overrides.isEmpty) return rawSources;
    return AppSourceManifestProber.applyHostPolicyToSources(
      rawSources, disabledSubIds: policy.disabledSubIds, orderedSubIds: policy.orderedSubIds, overrides: policy.overrides,
    );
  }

  static Future<dynamic> runFederateStep({
    required Dio dio,
    required Map<String, dynamic> rawStep,
    required Map<String, dynamic> stepCtx,
    required String appId,
    CancelToken? cancelToken,
    void Function(dynamic partialData)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
    void Function(String diagnostic)? onDiagnostic,
  }) async {
    final mode = DslExpressionAndExtractors.evaluate(rawStep['mode'] ?? 'list', stepCtx)?.toString() ?? 'list';
    final keyword = (DslExpressionAndExtractors.evaluate(rawStep['keyword'] ?? '', stepCtx)?.toString() ?? '').trim();
    final queryKeyword = mode == 'detail' ? cleanQueryKeyword(keyword) : keyword;
    final rawSeedPlaylists = rawStep['seedPlaylists'] != null
        ? DslExpressionAndExtractors.evaluate(rawStep['seedPlaylists'], stepCtx)
        : null;
    final seedPlaylists = rawSeedPlaylists is List
        ? rawSeedPlaylists.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];
    final category =
        (DslExpressionAndExtractors.evaluate(rawStep['category'] ?? r'${state.category}', stepCtx)?.toString() ?? '').trim();
    final concurrency = (int.tryParse('${rawStep['concurrency'] ?? 8}') ?? 8).clamp(1, 14);
    final timeoutMs = int.tryParse('${rawStep['timeoutMs'] ?? 2800}') ?? 2800;
    final defaultHeaders = rawStep['headers'] is Map
        ? Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(rawStep['headers'], stepCtx) as Map)
        : const <String, dynamic>{};
    final extractCfg = rawStep['extract'] is Map
        ? Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(rawStep['extract'], stepCtx) as Map)
        : const <String, dynamic>{};
    final isHtml = extractCfg['type']?.toString() == 'html';
    final rawSources = rawStep['sources'] is List ? (rawStep['sources'] as List).whereType<Map>().toList() : const <Map>[];
    final governedSources = await _applyHostGovernance(appId, rawSources);

    final tasks = <({String id, Map<String, dynamic> evalSrc})>[];
    final sourceMeta = <String, Map<String, String>>{};
    final sourceExtracts = <String, Map<String, dynamic>>{};
    for (var i = 0; i < governedSources.length; i++) {
      final rawSrc = Map<String, dynamic>.from(governedSources[i]);
      var mappedCat = category;
      if (mode == 'list' && rawSrc['categoryMap'] is Map) {
        final cmap = rawSrc['categoryMap'] as Map;
        if (!cmap.containsKey(category)) continue;
        mappedCat = '${cmap[category] ?? ''}';
      }
      final srcId = rawSrc['id']?.toString() ?? 'src_$i';
      sourceMeta[srcId] = {
        'label': rawSrc['label']?.toString() ?? srcId,
        'icon': rawSrc['icon']?.toString() ?? '',
        'color': rawSrc['color']?.toString() ?? '',
      };
      final srcCtx = {
        ...stepCtx,
        'source': {'id': srcId, 'category': mappedCat, 'keyword': queryKeyword},
      };
      final evalSrc = Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(rawSrc, srcCtx) as Map);
      if (evalSrc['extract'] is Map) {
        sourceExtracts[srcId] = Map<String, dynamic>.from(evalSrc['extract'] as Map);
      }
      tasks.add((id: srcId, evalSrc: evalSrc));
    }

    final rawPayloads = <({String sourceId, String body, String usedUrl})>[];
    final failureReasons = <String>[];
    var hadHealthyResponse = false;
    var cursor = 0;
    var finishedAll = false;
    var isEmittingPartial = false;
    var lastPartialMs = 0;
    final startedAtMs = DateTime.now().millisecondsSinceEpoch;
    final stepCancel = CancelToken();
    cancelToken?.whenCancel.then((_) {
      if (!stepCancel.isCancelled) stepCancel.cancel();
    });

    Future<void> maybeEmitWaveSnapshot() async {
      if (onPartialData == null || finishedAll || isEmittingPartial || cancelToken?.isCancelled == true) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      final hasWave1Quorum = rawPayloads.length >= 2 || (rawPayloads.isNotEmpty && now - startedAtMs >= 420);
      if (!hasWave1Quorum || (lastPartialMs > 0 && now - lastPartialMs < 550)) return;
      isEmittingPartial = true;
      lastPartialMs = now;
      try {
        final snap = List<({String sourceId, String body, String usedUrl})>.from(rawPayloads);
        final partial = await _mergePayloadsInIsolate(
          payloads: snap,
          isHtml: isHtml,
          extractCfg: extractCfg,
          rawStep: rawStep,
          mode: mode,
          keyword: keyword,
          seedPlaylists: seedPlaylists,
          sourceMeta: sourceMeta,
          sourceExtracts: sourceExtracts,
        );
        if (!finishedAll && cancelToken?.isCancelled != true) {
          final hasContent = (partial is List && partial.isNotEmpty) || (partial is Map && partial.isNotEmpty);
          if (hasContent) onPartialData(partial);
        }
      } catch (_) {
      } finally {
        isEmittingPartial = false;
      }
    }

    final workersFuture = Future.wait(
      List.generate(tasks.length < concurrency ? tasks.length : concurrency, (_) async {
        while (cursor < tasks.length && !stepCancel.isCancelled) {
          final current = tasks[cursor++];
          try {
            final srcHeaders = current.evalSrc['headers'] is Map
                ? Map<String, dynamic>.from(current.evalSrc['headers'])
                : const <String, dynamic>{};
            final srcExtract = sourceExtracts[current.id] ?? extractCfg;
            final srcIsHtml = (srcExtract['type']?.toString() ?? (isHtml ? 'html' : 'json')) == 'html';
            String? srcDiag;
            final res = await executeHttpWithFailover(
              dio: dio,
              step: {
                ...current.evalSrc,
                'headers': {...defaultHeaders, ...srcHeaders},
                'timeoutMs': current.evalSrc['timeoutMs'] ?? timeoutMs,
                'expectJson': !srcIsHtml,
                'poolKey': current.id,
              },
              appId: appId,
              cancelToken: stepCancel,
              customHttpAdapter: customHttpAdapter,
              onDiagnostic: (d) => srcDiag = d,
            );
            final isValidPayload = res.status >= 200 &&
                res.status < 400 &&
                res.body.trim().isNotEmpty &&
                (srcIsHtml || DslHttpFailover.looksLikeValidJsonBody(res.body));
            if (isValidPayload) {
              hadHealthyResponse = true;
            } else {
              failureReasons.add(srcDiag ?? DslHttpFailover.describeFailure(status: res.status, invalidJson: !srcIsHtml && res.body.trim().isNotEmpty));
            }
            if (res.body.trim().isNotEmpty) {
              rawPayloads.add((sourceId: current.id, body: res.body, usedUrl: res.finalUrl));
              unawaited(maybeEmitWaveSnapshot());
            }
          } catch (e) {
            if (cancelToken?.isCancelled == true) rethrow;
            failureReasons.add(DslHttpFailover.describeFailure(error: e));
          }
        }
      }),
    );

    // 全局总墙钟软熔断：若已有快源成功返回，单次联邦等待最多不超过 timeoutMs + 950ms，彻底杜绝慢源拖尾
    await Future.any([
      workersFuture,
      Future<void>.delayed(Duration(milliseconds: timeoutMs + 950)).then((_) async {
        if (rawPayloads.isEmpty) await workersFuture;
      }),
    ]);
    finishedAll = true;
    if (!stepCancel.isCancelled) stepCancel.cancel();
    if (tasks.isNotEmpty && !hadHealthyResponse && failureReasons.isNotEmpty) {
      onDiagnostic?.call('ALL_SOURCES_FAILED: ${failureReasons.toSet().take(2).join('；')}');
    }

    final baseResult = await _mergePayloadsInIsolate(
      payloads: List<({String sourceId, String body, String usedUrl})>.from(rawPayloads),
      isHtml: isHtml,
      extractCfg: extractCfg,
      rawStep: rawStep,
      mode: mode,
      keyword: keyword,
      seedPlaylists: seedPlaylists,
      sourceMeta: sourceMeta,
      sourceExtracts: sourceExtracts,
    );
    final augmentRole = '${rawStep['augmentRole'] ?? ''}'.trim();
    if (augmentRole.isEmpty || baseResult is! List) return baseResult;
    try {
      final extra = await DslRoleDispatcher.executeCallRole(
        {
          'op': 'callRole',
          'role': augmentRole,
          'pipeline': 'searchMusic',
          'mode': 'aggregate',
          'params': {'keyword': queryKeyword, 'category': category},
          'fallback': const [],
          'silentIfMissing': true,
        },
        DslIsolateExecutor(),
        hostAppId: appId,
        cancelToken: cancelToken,
        customHttpAdapter: customHttpAdapter,
      );
      if (extra is List && extra.isNotEmpty) {
        final normalized = augmentRole == 'audio-search'
            ? AudioSearchNormalizer.normalizeList(extra)
            : extra;
        if (normalized.isNotEmpty) {
          return <dynamic>[...baseResult, ...normalized];
        }
      }
    } catch (_) {}
    return baseResult;
  }
}
