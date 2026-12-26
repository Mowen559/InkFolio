import 'dart:async';
import 'package:dio/dio.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';
import '../toolkits/toolkit_models.dart';

typedef SingleSourceCatalogSearcher = Future<dynamic> Function(
  ToolkitResourceEntry entry,
  Map<String, dynamic> step,
  CancelToken? cancelToken,
);

/// 统一目录桥接器的资源包 / 全库有界并发聚合搜索辅助器
class DslCatalogAggregateSearchHelper {
  const DslCatalogAggregateSearchHelper._();

  static const int defaultMaxConcurrency = 4;
  static const int defaultMaxSources = 16;
  static const Duration defaultPerSourceTimeout = Duration(seconds: 6);

  static const Set<String> _excludedKinds = {
    'tvbox_env_deps',
    'tvbox_repo_bookmarks',
    'tvbox_parses',
    'live_playlist',
    'live',
    'webdav',
    'alist',
    'alipan',
    'quark',
    'audio_custom_script',
    'audio_api',
    'audio_discover',
    'audiobook_source',
  };

  static const Set<String> _excludedIds = {
    'tvbox_env_deps',
    'tvbox_multi_repos',
  };

  static const Set<String> _excludedBaseUrls = {
    'csp_PanConfigGuard',
    'csp_MyPanGuard',
    'csp_PushGuard',
  };

  static final Map<String, int> _latestSearchEpoch = {};

  /// 判定资源条目是否为可用于聚合影视检索的非直播数据源
  static bool isSearchableVodSource(ToolkitResourceEntry entry) {
    if (!entry.enabled || entry.id.trim().isEmpty) return false;
    final kind = entry.kind.trim().toLowerCase();
    final id = entry.id.trim().toLowerCase();
    final url = entry.baseUrl.trim();
    if (_excludedKinds.contains(kind)) return false;
    if (_excludedIds.contains(id) || id.startsWith('tvbox_parses_') || id.startsWith('live_playlist_')) {
      return false;
    }
    if (_excludedBaseUrls.contains(url)) return false;
    if (entry.roles.any((r) => r.trim().toLowerCase() == 'live')) return false;
    final dom = entry.domain.trim().toLowerCase();
    if (dom.isNotEmpty && dom != 'video' && dom != 'all') return false;
    return true;
  }

  /// 按 `scope`（`pack` | `all`）与 `packId` 解析目标候选影视源
  static List<ToolkitResourceEntry> selectCandidateSources({
    required List<ToolkitResourceEntry> allEntries,
    required String scope,
    required String activeSourceId,
    String explicitPackId = '',
    int maxSources = defaultMaxSources,
  }) {
    final normalizedScope = scope.trim().toLowerCase();
    final vodSources = allEntries.where(isSearchableVodSource).toList();
    if (normalizedScope == 'all') {
      final cap = maxSources > 0 ? maxSources : vodSources.length;
      return vodSources.length > cap ? vodSources.sublist(0, cap) : vodSources;
    }

    var targetPackId = explicitPackId.trim();
    if (targetPackId.isEmpty && activeSourceId.trim().isNotEmpty) {
      for (final e in allEntries) {
        if (e.id.trim() == activeSourceId.trim()) {
          targetPackId = e.packId.trim();
          break;
        }
      }
    }

    if (targetPackId.isEmpty) {
      return vodSources
          .where((e) => e.id.trim() == activeSourceId.trim())
          .toList();
    }

    final samePack = vodSources
        .where((e) => e.packId.trim() == targetPackId)
        .toList();
    final cap = maxSources > 0 ? maxSources : samePack.length;
    return samePack.length > cap ? samePack.sublist(0, cap) : samePack;
  }

  /// 为命中的检索结果统一补齐来源归属信息，确保跨源进入详情页时使用条目自身 `sourceId`
  static List<Map<String, dynamic>> tagSourceAttribution(
    dynamic rawResult,
    ToolkitResourceEntry entry,
  ) {
    if (rawResult is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final raw in rawResult) {
      if (raw is! Map) continue;
      final item = Map<String, dynamic>.from(raw);
      final title = '${item['title'] ?? item['name'] ?? ''}'.trim();
      if (title.isEmpty) continue;
      if ('${item['id'] ?? ''}'.trim() == 'err_diag') continue;
      item['sourceId'] = '${item['sourceId'] ?? ''}'.trim().isNotEmpty
          ? '${item['sourceId']}'.trim()
          : entry.id;
      item['sourceType'] = '${item['sourceType'] ?? ''}'.trim().isNotEmpty
          ? '${item['sourceType']}'.trim()
          : entry.kind;
      item['sourceTitle'] = '${item['sourceTitle'] ?? ''}'.trim().isNotEmpty
          ? '${item['sourceTitle']}'.trim()
          : entry.title;
      if (entry.packId.trim().isNotEmpty) {
        item['packId'] = entry.packId.trim();
      }
      out.add(item);
    }
    return out;
  }

  /// 执行有界并发聚合检索（单源超时/失败静默跳过，旧世代请求自动丢弃）
  static Future<List<Map<String, dynamic>>> executeAggregateSearch({
    required Map<String, dynamic> step,
    required String hostAppId,
    required String activeSourceId,
    required Dio dio,
    CancelToken? cancelToken,
    Future<List<ToolkitResourceEntry>> Function()? sourceLoader,
    SingleSourceCatalogSearcher? singleSearcher,
    int maxConcurrency = defaultMaxConcurrency,
    int maxSources = defaultMaxSources,
    Duration perSourceTimeout = defaultPerSourceTimeout,
  }) async {
    final keyword = '${step['keyword'] ?? ''}'.trim();
    if (keyword.isEmpty) return const [];
    final scope = '${step['scope'] ?? 'source'}'.trim().toLowerCase();
    if (scope != 'pack' && scope != 'all') return const [];

    final epochKey = hostAppId.isEmpty ? '__default__' : hostAppId;
    final epoch = (_latestSearchEpoch[epochKey] ?? 0) + 1;
    _latestSearchEpoch[epochKey] = epoch;
    bool isStale() =>
        (_latestSearchEpoch[epochKey] ?? 0) != epoch ||
        (cancelToken?.isCancelled ?? false);

    final allEntries = await (sourceLoader?.call() ?? DslResourceSourceStore.loadAll());
    if (isStale()) return const [];

    final targets = selectCandidateSources(
      allEntries: allEntries,
      scope: scope,
      activeSourceId: activeSourceId,
      explicitPackId: '${step['packId'] ?? ''}',
      maxSources: maxSources,
    );
    if (targets.isEmpty) return const [];

    final runner = singleSearcher ??
        (ToolkitResourceEntry entry, Map<String, dynamic> perStep, CancelToken? token) =>
            DslToolkitCatalogRouter.handleCatalogStage(
              entry,
              stage: 'search',
              step: perStep,
              dio: dio,
              appId: hostAppId,
              cancelToken: token,
            );

    final resultsByIndex = List<List<Map<String, dynamic>>>.filled(targets.length, const []);
    var cursor = 0;
    final workerCount = targets.length < maxConcurrency ? targets.length : maxConcurrency;

    await Future.wait(
      List.generate(workerCount, (_) async {
        while (!isStale() && cursor < targets.length) {
          final idx = cursor++;
          final entry = targets[idx];
          final perStep = <String, dynamic>{
            ...step,
            'stage': 'search',
            'sourceId': entry.id,
            'keyword': keyword,
          };
          final perToken = CancelToken();
          try {
            // 经 .then<dynamic> 消除具体泛型 Future 的运行时类型约束，避免 onTimeout 触发 TypeError
            final dynamic raw = await Future<dynamic>.sync(
              () => runner(entry, perStep, perToken),
            ).then<dynamic>((v) => v).timeout(
              perSourceTimeout,
              onTimeout: () {
                if (!perToken.isCancelled) perToken.cancel('source-search-timeout');
                return const <dynamic>[];
              },
            );
            if (isStale()) return;
            resultsByIndex[idx] = tagSourceAttribution(raw, entry);
          } catch (_) {
            if (!perToken.isCancelled) perToken.cancel('source-search-error');
          }
        }
      }),
    );

    if (isStale()) return const [];
    final merged = <Map<String, dynamic>>[];
    for (final batch in resultsByIndex) {
      merged.addAll(batch);
    }
    return merged;
  }
}
