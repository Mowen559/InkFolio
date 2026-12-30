import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../presentation/dsl/dsl_web_credential_modal.dart';
import '../toolkits/dsl_detail_enrichment_service.dart';
import '../toolkits/dsl_toolkit_host_actions.dart';
import 'dsl_action_executor.dart';
import 'dsl_browser_host_helper.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_extra_actions_helper.dart';
import 'dsl_host_bridge.dart';
import 'dsl_isolate_executor.dart';

typedef DslNestedActionsRunner = Future<Map<String, dynamic>> Function(
  List<Map<String, dynamic>> actions,
  Map<String, dynamic> nextState, {
  Map<String, dynamic>? extraEvent,
});

/// `pollPipeline` 条件轮询与 `captureWebCredential` 网页拾取动作执行辅助
class DslActionPrimitivesHelper {
  DslActionPrimitivesHelper._();

  static bool supports(String actionType) =>
      actionType == 'pollPipeline' ||
      actionType == 'captureWebCredential' ||
      DslExtraActionsHelper.supports(actionType);

  static Future<Map<String, dynamic>> dispatchAction({
    required String actionType,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required DeepAppPackage pkg,
    required Map<String, dynamic> workingState,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    required DslIsolateExecutor pipelineExecutor,
    required void Function(Map<String, dynamic>) onStateUpdated,
    required DslNestedActionsRunner runNestedActions,
    Future<bool> Function(String url, String ua)? onAuthChallenge,
    CancelToken? cancelToken,
    BuildContext? uiContext,
  }) {
    if (DslExtraActionsHelper.supports(actionType)) {
      return DslExtraActionsHelper.dispatch(
        actionType: actionType,
        rawAct: rawAct,
        act: evaluatedAct,
        pkg: pkg,
        workingState: workingState,
        route: route,
        form: form,
        pipelineExecutor: pipelineExecutor,
        onStateUpdated: onStateUpdated,
        runNestedActions: runNestedActions,
        onAuthChallenge: onAuthChallenge,
        cancelToken: cancelToken,
        uiContext: uiContext,
      );
    }
    if (actionType == 'pollPipeline') {
      return executePollPipeline(
        rawAct: rawAct,
        evaluatedAct: evaluatedAct,
        pkg: pkg,
        workingState: workingState,
        route: route,
        form: form,
        pipelineExecutor: pipelineExecutor,
        onStateUpdated: onStateUpdated,
        runNestedActions: runNestedActions,
        cancelToken: cancelToken,
        uiContext: uiContext,
      );
    }
    return executeCaptureWebCredential(
      rawAct: rawAct,
      act: evaluatedAct,
      workingState: workingState,
      onStateUpdated: onStateUpdated,
      runNestedActions: runNestedActions,
      uiContext: uiContext,
    );
  }

  static bool _isPredicateMet(dynamic evaluatedUntil, dynamic untilEquals, dynamic data) {
    if (untilEquals != null) {
      return '$evaluatedUntil'.trim() == '$untilEquals'.trim();
    }
    if (evaluatedUntil == null) return false;
    if (evaluatedUntil is bool) return evaluatedUntil;
    if (evaluatedUntil is num) return evaluatedUntil != 0;
    final str = '$evaluatedUntil'.trim().toLowerCase();
    const waitTokens = {'', 'false', '0', 'null', 'undefined', 'waiting', 'scanned', 'new', 'expired', 'error', 'canceled', 'cancelled'};
    if (waitTokens.contains(str)) return false;
    if (str == 'true' || str == '1' || str == 'confirmed') return true;
    if (data is Map && (data['confirmed'] == true || data['loggedIn'] == true)) return true;
    return str.isNotEmpty;
  }

  static Future<Map<String, dynamic>> executePollPipeline({
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> evaluatedAct,
    required DeepAppPackage pkg,
    required Map<String, dynamic> workingState,
    required Map<String, dynamic> route,
    required Map<String, dynamic> form,
    required DslIsolateExecutor pipelineExecutor,
    required void Function(Map<String, dynamic>) onStateUpdated,
    required DslNestedActionsRunner runNestedActions,
    CancelToken? cancelToken,
    BuildContext? uiContext,
  }) async {
    final pipeName = '${evaluatedAct['pipeline'] ?? ''}'.trim();
    if (pipeName.isEmpty) return workingState;
    final assignTo = evaluatedAct['assignTo']?.toString();
    final intervalMs = (int.tryParse('${evaluatedAct['intervalMs'] ?? 1500}') ?? 1500).clamp(10, 15000);
    final maxAttempts = (int.tryParse('${evaluatedAct['maxAttempts'] ?? 90}') ?? 90).clamp(1, 300);
    final rawUntil = rawAct['until'];
    final untilEquals = evaluatedAct['untilEquals'];
    var state = workingState;

    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      if (cancelToken?.isCancelled == true) break;
      if (uiContext != null && !uiContext.mounted) break;

      final outcome = await pipelineExecutor.execute(
        pkg,
        pipeName,
        {
          'state': state,
          'route': route,
          'form': form,
          'params': evaluatedAct['params'] is Map ? evaluatedAct['params'] : const {},
        },
        cancelToken: cancelToken,
        bypassCache: true,
      );
      if (assignTo != null && assignTo.isNotEmpty) {
        state = DslActionExecutor.writeStatePath(state, assignTo, outcome.data);
        onStateUpdated(state);
      }

      if (rawUntil == null) {
        break;
      }
      final checkScope = {
        'state': state,
        'route': route,
        'form': form,
        'response': {'data': outcome.data},
      };
      final untilVal = DslExpressionAndExtractors.evaluate(rawUntil, checkScope);
      if (_isPredicateMet(untilVal, untilEquals, outcome.data)) {
        if (rawAct['onComplete'] is List) {
          final completeActs = (rawAct['onComplete'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          if (completeActs.isNotEmpty) {
            state = await runNestedActions(
              completeActs,
              state,
              extraEvent: outcome.data is Map ? Map<String, dynamic>.from(outcome.data as Map) : {'data': outcome.data},
            );
          }
        }
        break;
      }

      if (attempt + 1 < maxAttempts) {
        await Future<void>.delayed(Duration(milliseconds: intervalMs));
      }
    }
    return state;
  }

  static Future<Map<String, dynamic>> executeCaptureWebCredential({
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required Map<String, dynamic> workingState,
    required void Function(Map<String, dynamic>) onStateUpdated,
    required DslNestedActionsRunner runNestedActions,
    required BuildContext? uiContext,
  }) async {
    final targetUrl = '${act['url'] ?? act['loginUrl'] ?? ''}'.trim();
    if (targetUrl.isEmpty) return workingState;
    final keys = act['matchCookieKeys'] is List
        ? (act['matchCookieKeys'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
        : const <String>[];
    final storageJs = '${act['storageExtractJs'] ?? ''}'.trim();

    final captured = await DslWebCredentialModal.capture(
      uiContext,
      url: targetUrl,
      title: '${act['title'] ?? '网页授权登录'}',
      matchCookieKeys: keys,
      storageExtractJs: storageJs,
      requireMatch: act['requireMatch'] != false,
    );
    if (captured == null) return workingState;

    var next = workingState;
    final assignTo = act['assignTo']?.toString();
    if (assignTo != null && assignTo.isNotEmpty) {
      next = DslActionExecutor.writeStatePath(next, assignTo, captured);
      onStateUpdated(next);
    }
    if (rawAct['onCaptured'] is List) {
      final capturedActs = (rawAct['onCaptured'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      if (capturedActs.isNotEmpty) {
        next = await runNestedActions(capturedActs, next, extraEvent: captured);
      }
    }
    return next;
  }

  static Future<({Map<String, dynamic> state, bool changed})> executeOpenHost({
    required BuildContext uiContext,
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    required Map<String, dynamic> workingState,
    required Map<String, dynamic> route,
    VoidCallback? onOpenRuleDrawer,
  }) async {
    final target = '${act['target'] ?? ''}'.trim();
    var changed = false;
    var nextState = workingState;
    if (target == 'browserTabs') {
      nextState = DslBrowserHostHelper.executeBrowserTabs(workingState, act);
      changed = false;
    } else if (target == 'browserStore') {
      changed = await DslBrowserHostHelper.executeBrowserStore(act);
    } else if (target == 'toolkitTmdbMatch') {
      final detailMap = workingState['detail'] is Map ? Map<String, dynamic>.from(workingState['detail'] as Map) : <String, dynamic>{};
      final matched = await DslToolkitHostActions.pickAndBindTmdbMatch(uiContext, {
        ...route,
        ...detailMap,
        ...act,
        'appId': act['appId'] ?? pkg.id,
      });
      if (matched != null) {
        final baseDetail = detailMap.isNotEmpty
            ? detailMap
            : <String, dynamic>{
                'id': route['id'] ?? '',
                'title': route['title'] ?? '',
                'cover': route['cover'] ?? '',
                'detailUrl': route['detailUrl'] ?? '',
                'sourceId': route['sourceId'] ?? '',
              };
        final merged = DslDetailEnrichmentService.mergeTmdbIntoDetail(baseDetail, matched, preferTmdbCover: true);
        nextState = DslActionExecutor.writeStatePath(nextState, '${act['assignTo'] ?? 'state.detail'}', merged);
        changed = true;
      }
    } else {
      final detailMap = workingState['detail'] is Map ? workingState['detail'] as Map : const {};
      changed = await DslHostBridge.handleOpenHost(
        uiContext,
        target,
        params: {
          ...act,
          'appId': act['appId'] ?? pkg.id,
          if (target == 'batchDownload') ...{
            'playlists': act['playlists'] ?? detailMap['playlists'] ?? detailMap['rawPlaylists'] ?? const [],
            'title': act['title'] ?? detailMap['title'] ?? route['title'] ?? pkg.name,
            'ruleTitle': act['ruleTitle'] ?? pkg.name,
          },
        },
        onOpenRuleDrawer: onOpenRuleDrawer,
      );
    }
    return (state: nextState, changed: changed);
  }

  static ({String pipeline, String assignTo})? inferFeedFromActions(
    List<Map<String, dynamic>> actions, {
    Map<String, dynamic>? state,
  }) {
    ({String pipeline, String assignTo})? first;
    ({String pipeline, String assignTo})? listFeed;
    for (final act in actions) {
      if (act['type'] == 'fetchPipeline' && act['pipeline'] != null && act['assignTo'] != null) {
        final candidate = (pipeline: act['pipeline'].toString(), assignTo: act['assignTo'].toString());
        first ??= candidate;
        if (state != null) {
          final cleanKey = candidate.assignTo.replaceFirst(RegExp(r'^state\.'), '');
          if (state[cleanKey] is List) listFeed = candidate;
        }
      }
    }
    return listFeed ?? first;
  }
}
