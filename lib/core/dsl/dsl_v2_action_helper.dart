import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import 'dsl_action_executor.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_role_dispatcher.dart';
import 'dsl_isolate_executor.dart';
import 'missing_capability_coordinator.dart';

/// 显式分页契约描述
class DslPaginationSpec {
  final String pipeline;
  final String assignTo;
  final String mode;
  final String paramKey;
  final String cursorPath;
  final String hasMorePath;

  const DslPaginationSpec({
    required this.pipeline,
    required this.assignTo,
    this.mode = 'page',
    this.paramKey = 'page',
    this.cursorPath = 'nextCursor',
    this.hasMorePath = 'hasMore',
  });

  static DslPaginationSpec? fromMap(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final pipe = '${raw['pipeline'] ?? ''}'.trim();
    final assign = '${raw['assignTo'] ?? ''}'.trim();
    if (pipe.isEmpty || assign.isEmpty) return null;
    final mode = '${raw['mode'] ?? 'page'}'.trim() == 'cursor' ? 'cursor' : 'page';
    return DslPaginationSpec(
      pipeline: pipe,
      assignTo: assign,
      mode: mode,
      paramKey: '${raw['paramKey'] ?? (mode == 'cursor' ? 'cursor' : 'page')}'.trim(),
      cursorPath: '${raw['cursorPath'] ?? 'nextCursor'}'.trim(),
      hasMorePath: '${raw['hasMorePath'] ?? 'hasMore'}'.trim(),
    );
  }
}

/// DSL v2 并行动作、显式错误回写与显式分页解析辅助
class DslV2ActionHelper {
  DslV2ActionHelper._();

  static Map<String, dynamic> buildErrorPayload(Object err) {
    final msg = '$err'.replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    return {
      'code': 'PIPELINE_ERROR',
      'message': msg.isNotEmpty ? msg : '请求失败',
      'retryable': true,
    };
  }

  static Future<bool> handleErrorIfConfigured({
    required Object error,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required Map<String, dynamic> workingState,
    required void Function(Map<String, dynamic> next) updateWorkingState,
    required Future<Map<String, dynamic>> Function(
      List<Map<String, dynamic>> subActs, {
      Map<String, dynamic>? baseState,
      Map<String, dynamic>? extraEvent,
    }) runSub,
  }) async {
    final errTo = act['errorTo']?.toString().trim() ?? '';
    final onError = rawAct['onError'] is List
        ? (rawAct['onError'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const <Map<String, dynamic>>[];
    if (errTo.isEmpty && onError.isEmpty) return false;
    final errPayload = buildErrorPayload(error);
    var next = workingState;
    if (errTo.isNotEmpty) {
      next = DslActionExecutor.writeStatePath(next, errTo, errPayload);
      updateWorkingState(next);
    }
    if (onError.isNotEmpty) {
      next = await runSub(onError, baseState: next, extraEvent: errPayload);
      updateWorkingState(next);
    }
    return true;
  }

  static Future<Map<String, dynamic>> executeParallel({
    required List<Map<String, dynamic>> subActs,
    required Map<String, dynamic> workingState,
    required Future<Map<String, dynamic>> Function(
      List<Map<String, dynamic>> acts, {
      Map<String, dynamic>? baseState,
    }) runSub,
    required void Function(Map<String, dynamic> nextState) onStateUpdated,
  }) async {
    final baseSnapshot = Map<String, dynamic>.from(workingState);
    var merged = Map<String, dynamic>.from(workingState);
    await Future.wait(
      subActs.map((singleAct) async {
        try {
          final outState = await runSub([singleAct], baseState: Map<String, dynamic>.from(baseSnapshot));
          var changed = false;
          outState.forEach((k, v) {
            if (!identical(baseSnapshot[k], v) && baseSnapshot[k] != v) {
              merged[k] = v;
              changed = true;
            }
          });
          if (changed) {
            onStateUpdated(Map<String, dynamic>.from(merged));
          }
        } catch (_) {}
      }),
    );
    return merged;
  }

  static Future<Map<String, dynamic>> executePipelineAction({
    required bool isSubmit,
    required Map<String, dynamic> rawAct,
    required Map<String, dynamic> act,
    required DeepAppPackage pkg,
    required Map<String, dynamic> scope,
    required Map<String, dynamic> route,
    required Map<String, dynamic> workingState,
    required bool bypassNextFetchCache,
    required DslIsolateExecutor pipelineExecutor,
    required void Function(Map<String, dynamic> next) onStateUpdated,
    required Future<Map<String, dynamic>> Function(List<Map<String, dynamic>> subActs, {Map<String, dynamic>? baseState, Map<String, dynamic>? extraEvent}) runSub,
    CancelToken? cancelToken,
    Future<bool> Function(String url, String ua)? onAuthChallenge,
    BuildContext? uiContext,
  }) async {
    final isRoleCall = act['type']?.toString() == 'callRole';
    final pipeName = act['pipeline']?.toString() ?? '';
    if (pipeName.isEmpty) return workingState;
    final assignTo = act['assignTo']?.toString();
    final isAppend = !isSubmit && act['mode'] == 'append';
    var nextState = workingState;
    void sync(Map<String, dynamic> s) {
      nextState = s;
      onStateUpdated(s);
    }

    try {
      final explicitParams = act['params'] is Map
          ? Map<String, dynamic>.from(act['params'])
          : (pkg.isV2Contract ? const <String, dynamic>{} : route);
      final formParams = (isSubmit && scope['form'] is Map)
          ? Map<String, dynamic>.from(scope['form'] as Map)
          : const <String, dynamic>{};
      final pipeParams = {...formParams, ...explicitParams};
      final bypass = isSubmit || bypassNextFetchCache || act['bypassCache'] == true;
      var out = isRoleCall
          ? DslPipelineOutcome(
              data: await DslRoleDispatcher.executeCallRole(
                {...act, 'params': pipeParams},
                pipelineExecutor,
                hostAppId: pkg.id,
                cancelToken: cancelToken,
                bypassCache: bypass,
              ),
            )
          : await pipelineExecutor.execute(
              pkg,
              pipeName,
              {...scope, 'params': pipeParams},
              cancelToken: cancelToken,
              bypassCache: bypass,
              onPartialData: (!isSubmit && !isAppend && assignTo != null && assignTo.isNotEmpty)
                  ? (partial) {
                      if (cancelToken?.isCancelled == true) return;
                      sync(DslActionExecutor.writeStatePath(nextState, assignTo, partial));
                    }
                  : null,
            );
      if (!isSubmit && out.authChallengeRequired != null && onAuthChallenge != null) {
        final ok = await onAuthChallenge(
          out.authChallengeRequired!['url']?.toString() ?? '',
          out.authChallengeRequired!['ua']?.toString() ?? '',
        );
        if (ok) {
          pipelineExecutor.evictPipelineCache(pkg.id, pipeName);
          out = await pipelineExecutor.execute(pkg, pipeName, {...scope, 'params': pipeParams}, cancelToken: cancelToken, bypassCache: true);
        }
      }
      if (act['errorTo'] != null && '${act['errorTo']}'.trim().isNotEmpty) {
        sync(DslActionExecutor.writeStatePath(nextState, '${act['errorTo']}', null));
      }
      if (assignTo != null && assignTo.isNotEmpty) {
        final cleanKey = assignTo.replaceFirst(RegExp(r'^state\.'), '');
        final nextVal = (isAppend && out.data is List)
            ? DslActionExecutor.mergeUniqueRecords(DslExpressionAndExtractors.readPath(nextState, cleanKey), out.data as List)
            : out.data;
        sync(DslActionExecutor.writeStatePath(nextState, assignTo, nextVal));
      }
      if (!isSubmit && uiContext != null && uiContext.mounted) {
        unawaited(MissingCapabilityCoordinator.instance.maybePromptMissing(
          uiContext,
          pipelineName: pipeName,
          hostAppId: pkg.id,
        ));
      }
      return nextState;
    } catch (e) {
      final handled = await handleErrorIfConfigured(
        error: e,
        rawAct: rawAct,
        act: act,
        workingState: nextState,
        updateWorkingState: sync,
        runSub: runSub,
      );
      if (!handled) rethrow;
      return nextState;
    }
  }

  static DslPaginationSpec? resolvePagePagination(
    DeepAppPackage pkg,
    DeepPageDefinition pageDef,
    Map<String, dynamic> state,
  ) {
    final fromPage = DslPaginationSpec.fromMap(pageDef.pagination);
    if (fromPage != null) return fromPage;

    DslPaginationSpec? walk(DeepNodeDefinition node) {
      if (node.pagination != null) {
        final spec = DslPaginationSpec.fromMap(node.pagination);
        if (spec != null) return spec;
      }
      if (node.type == 'ViewSwitch') {
        final active = '${DslExpressionAndExtractors.evaluate(node.bind ?? node.props['value'] ?? '', {'state': state}) ?? ''}'.trim();
        for (final c in node.children) {
          if ('${c.props['viewKey'] ?? c.id}' == active) return walk(c);
        }
        return node.children.isNotEmpty ? walk(node.children.first) : null;
      }
      for (final c in node.children) {
        final found = walk(c);
        if (found != null) return found;
      }
      return null;
    }

    final fromNode = walk(pageDef.root);
    if (fromNode != null) return fromNode;

    DslPaginationSpec? walkPager(DeepNodeDefinition node) {
      if (node.type == 'Pagination' && node.onChange.isNotEmpty) {
        final inferred = DslActionExecutor.inferFeedFromActions(node.onChange, state: state);
        if (inferred != null) {
          return DslPaginationSpec(pipeline: inferred.pipeline, assignTo: inferred.assignTo);
        }
      }
      if (node.type == 'ViewSwitch') {
        final active = '${DslExpressionAndExtractors.evaluate(node.bind ?? node.props['value'] ?? '', {'state': state}) ?? ''}'.trim();
        for (final c in node.children) {
          if ('${c.props['viewKey'] ?? c.id}' == active) return walkPager(c);
        }
        return node.children.isNotEmpty ? walkPager(node.children.first) : null;
      }
      for (final c in node.children) {
        final found = walkPager(c);
        if (found != null) return found;
      }
      return null;
    }

    final fromPager = walkPager(pageDef.root);
    if (fromPager != null) return fromPager;
    if (pkg.isV2Contract) return null;
    final legacy = DslActionExecutor.inferFeedFromActions(pageDef.onLoad, state: state);
    if (legacy == null) return null;
    return DslPaginationSpec(pipeline: legacy.pipeline, assignTo: legacy.assignTo);
  }
}
