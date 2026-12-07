import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'dsl_action_executor.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';
import 'dsl_v2_action_helper.dart';

/// 共享页面生命周期辅助（状态种子、page/cursor 显式分页、v2 返回钩子与旧版收藏/足迹平滑兼容）
class DslPageLifecycleHelper {
  DslPageLifecycleHelper._();

  static Future<Map<String, dynamic>> seedInitialStateWithPrefs(
    DeepAppPackage pkg,
    Map<String, dynamic> state,
  ) async {
    final prefs = await DslHostBridge.loadAppPrefs(pkg.id);
    if (pkg.isV2Contract) {
      return {...state, 'prefs': prefs};
    }
    final savedUrl = '${prefs['custom_vod_url'] ?? ''}'.trim();
    final savedSourceId = '${prefs['activeSourceId'] ?? ''}'.trim();
    final savedCat = '${prefs['category'] ?? prefs['activeCategory'] ?? ''}'.trim();
    final curSourceId = '${state['activeSourceId'] ?? ''}'.trim();
    final curCat = '${state['category'] ?? ''}'.trim();
    return {
      ...state,
      'prefs': prefs,
      if (savedUrl.isNotEmpty && '${state['apiBaseUrl'] ?? ''}'.isEmpty) 'apiBaseUrl': savedUrl,
      if (savedSourceId.isNotEmpty && (curSourceId.isEmpty || curSourceId == 'auto')) 'activeSourceId': savedSourceId,
      if (savedCat.isNotEmpty && curCat.isEmpty) 'category': savedCat,
    };
  }

  static Future<Map<String, dynamic>?> runPullToRefresh({
    required DeepAppPackage pkg,
    required DslPaginationSpec spec,
    required DslIsolateExecutor executor,
    required Map<String, dynamic> state,
    required Map<String, dynamic> appState,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    CancelToken? cancelToken,
  }) async {
    executor.evictPipelineCache(pkg.id, spec.pipeline);
    final resetState = spec.mode == 'cursor'
        ? {...state, spec.paramKey: ''}
        : {...state, if (state.containsKey(spec.paramKey)) spec.paramKey: 1};
    final out = await executor.execute(
      pkg,
      spec.pipeline,
      {
        'state': resetState,
        'appState': appState,
        'route': route,
        'form': form,
        'params': {spec.paramKey: resetState[spec.paramKey] ?? (spec.mode == 'cursor' ? '' : 1)},
      },
      bypassCache: true,
      cancelToken: cancelToken,
    );
    return _applyPagePayload(resetState, spec, out.data, append: false).nextState;
  }

  static Future<({Map<String, dynamic> nextState, bool hasMore})> runLoadMore({
    required DeepAppPackage pkg,
    required DslPaginationSpec spec,
    required DslIsolateExecutor executor,
    required Map<String, dynamic> state,
    required Map<String, dynamic> appState,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    CancelToken? cancelToken,
  }) async {
    final nextParam = spec.mode == 'cursor'
        ? '${state[spec.paramKey] ?? ''}'
        : ((int.tryParse('${state[spec.paramKey] ?? 1}') ?? 1) + 1);
    final nextState = {...state, spec.paramKey: nextParam};
    final out = await executor.execute(
      pkg,
      spec.pipeline,
      {
        'state': nextState,
        'appState': appState,
        'route': route,
        'form': form,
        'params': {spec.paramKey: nextParam},
      },
      bypassCache: true,
      cancelToken: cancelToken,
    );
    return _applyPagePayload(nextState, spec, out.data, append: true);
  }

  static ({Map<String, dynamic> nextState, bool hasMore}) _applyPagePayload(
    Map<String, dynamic> baseState,
    DslPaginationSpec spec,
    dynamic rawData, {
    required bool append,
  }) {
    List<dynamic> incoming = const [];
    var hasMore = true;
    var state = Map<String, dynamic>.from(baseState);
    if (rawData is List) {
      incoming = rawData;
      hasMore = incoming.isNotEmpty;
    } else if (rawData is Map) {
      final listCandidate = rawData['items'] ?? rawData['list'] ?? rawData['data'];
      if (listCandidate is List) incoming = listCandidate;
      if (spec.mode == 'cursor') {
        final nextCursor = '${rawData[spec.cursorPath] ?? ''}'.trim();
        state[spec.paramKey] = nextCursor;
        if (nextCursor.isEmpty) hasMore = false;
      }
      if (rawData[spec.hasMorePath] is bool) {
        hasMore = rawData[spec.hasMorePath] == true;
      } else if (incoming.isEmpty) {
        hasMore = false;
      }
    } else {
      hasMore = false;
    }
    final cleanKey = spec.assignTo.replaceFirst(RegExp(r'^state\.'), '');
    final prevList = state[cleanKey] is List ? (state[cleanKey] as List) : const [];
    final merged = append ? DslActionExecutor.mergeUniqueRecords(prevList, incoming) : incoming;
    if (append && merged.length == prevList.length) hasMore = false;
    return (nextState: DslActionExecutor.writeStatePath(state, spec.assignTo, merged), hasMore: hasMore);
  }
}
