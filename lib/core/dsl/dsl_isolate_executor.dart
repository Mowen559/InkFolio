import 'dsl_credential_broker.dart';
export 'dsl_app_repository.dart';
export 'dsl_isolate_compute_and_cache.dart' show DslPipelineOutcome, DslCacheEntry;
import 'dsl_capability_policy.dart';
import 'dsl_contract_guard.dart';
import 'dsl_isolated_script.dart';
import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../network/http_client.dart';
import 'dsl_action_condition_helper.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_federation_engine.dart';
import 'dsl_function_runner.dart';
import 'dsl_hiker_interop_helper.dart';
import 'dsl_host_bridge.dart';
import 'dsl_http_failover.dart';
import 'dsl_isolate_compute_and_cache.dart';
import 'dsl_role_dispatcher.dart';
import 'dsl_unified_control_flow.dart';
import 'missing_capability_coordinator.dart';
import '../toolkits/app_source_manifest_prober.dart';
import '../toolkits/dsl_app_capability_binding_store.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';

class DslIsolateExecutor {
  static final Map<String, DslCacheEntry> _sharedCache = {};
  static String principalFor(DeepAppPackage pkg) =>
      '${pkg.id}@${sha256.convert(utf8.encode(jsonEncode([
            pkg.version,
            pkg.pipelineMeta,
            pkg.functions,
            pkg.contributes
          ])))}';
  final DslCapabilityPolicy capabilityPolicy;
  final Dio _dio;
  Dio get dio => _dio;
  final Future<DeepAppPackage?> Function(String appId)? appResolver;
  final Future<List<DeepAppPackage>> Function(String role, String mode)?
      roleResolver;
  final Future<dynamic> Function(Map<String, dynamic> req)? legacyHikerBridge;
  final DslCustomFunctionRunner? customFunctionRunner;
  String? lastFailureDiagnostic;

  void clearDiagnostic() {
    lastFailureDiagnostic = null;
  }

  static bool _isEmptyOutput(dynamic data) => DslIsolateComputeAndCache.isEmptyOutput(data);

  DslIsolateExecutor({
    Dio? dio,
    this.appResolver,
    this.roleResolver,
    this.legacyHikerBridge,
    this.customFunctionRunner,
    DslCapabilityPolicy? capabilityPolicy,
  })  : capabilityPolicy = capabilityPolicy ?? DslCapabilityPolicy(),
        _dio = dio ?? AppHttpClient.instance.directDio;

  static void evictAllForTest() {
    _sharedCache.clear();
    DslFederationEngine.resetMemoryForTest();
  }

  int evictPipelineCache(String appId, [String? pipelineName]) {
    final prefix =
        pipelineName != null ? '$appId::$pipelineName::' : '$appId::';
    final keys = _sharedCache.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in keys) {
      _sharedCache.remove(k);
    }
    return keys.length;
  }

  Future<DslPipelineOutcome> execute(
    DeepAppPackage pkg,
    String pipelineName,
    Map<String, dynamic> context, {
    CancelToken? cancelToken,
    bool bypassCache = false,
    int callDepth = 0,
    void Function(dynamic)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(
            Map<String, dynamic>)?
        customHttpAdapter,
  }) =>
      capabilityPolicy.run(
          principalFor(pkg),
          () => _execute(pkg, pipelineName, context,
              cancelToken: DslCapabilityPolicy.currentToken,
              bypassCache: bypassCache,
              callDepth: callDepth,
              onPartialData: onPartialData,
              customHttpAdapter: customHttpAdapter),
          token: cancelToken);

  Future<DslPipelineOutcome> _execute(
    DeepAppPackage pkg,
    String pipelineName,
    Map<String, dynamic> context, {
    CancelToken? cancelToken,
    bool bypassCache = false,
    int callDepth = 0,
    void Function(dynamic partialData)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(
            Map<String, dynamic> req)?
        customHttpAdapter,
  }) async {
    if (callDepth > 3) {
      throw StateError('CALL_PROVIDER_DEPTH_EXCEEDED: 跨应用调用深度超过上限 3');
    }
    if (pkg.dslContract != null && !const {'v1', 'v2', 'v3', 'v4'}.contains(pkg.dslContract))
      throw StateError('CONTRACT_VERSION_UNSUPPORTED');
    final steps = pkg.pipelines[pipelineName];
    if (steps == null || steps.isEmpty)
      throw ArgumentError('未找到数据管道: $pipelineName');
    final meta = pkg.pipelineMeta[pipelineName] ?? const <String, dynamic>{};
    if (meta['paramsSchema'] != null) {
      DslContractGuard.requireValid(
          DslContractGuard.shape(context['params'] ?? {}, meta['paramsSchema']),
          'PIPELINE_INPUT_INVALID');
    }
    await DslAppCapabilityBindingStore.ensureLoaded(pkg.id);

    final cachePolicy = pkg.pipelineCachePolicy(pipelineName);
    final configuredTtl = pkg.pipelineCacheTtlMs(pipelineName);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    const uncachedTargets = {
      'favorites', 'history', 'tracking', 'appPrefs', 'installedRules', 'localVault',
      'listProviders', 'capabilityStatus', 'nodeWorker', 'pythonSpider', 'androidJarBridge',
      'bytecodeReflect', 'jsEval', 'lanRpc', 'resourceStore',
    };
    const uncachedToolkits = {
      'tracker', 'netdiskAccounts', 'tmdb', 'mediaServer', 'pictureEq', 'envDetector', 'magnet', 'widget',
    };
    final skipLocalStateCache = bypassCache ||
        cachePolicy == 'network-only' ||
        (customHttpAdapter != null && cachePolicy == null) ||
        (configuredTtl == null && cachePolicy == null && steps.any((s) => s['op']?.toString() == 'callHikerRule')) ||
        steps.any((s) =>
            uncachedTargets.contains(s['target']?.toString() ?? '') ||
            uncachedToolkits.contains(s['toolkit']?.toString() ?? '') ||
            s['op']?.toString() == 'callRole' ||
            s['app'] == 'toolkit-netdisk-accounts');

    var cacheKey = '';
    if (!skipLocalStateCache) {
      final evaluatedSteps = steps.map((s) {
        final inputMap = s['op'] == 'mapFields'
            ? (Map<String, dynamic>.from(s)..remove('fields'))
            : s;
        return Map<String, dynamic>.from(
            DslExpressionAndExtractors.evaluate(inputMap, context) as Map);
      }).toList();
      final usesCtx = steps.any((s) => const {'callFunction', 'eval', 'script'}.contains(s['op']));
      final keyPayload = usesCtx
          ? [pkg.version, pkg.pipelineMeta, pkg.functions, context, evaluatedSteps, DslCapabilityPolicy.revision]
          : [pkg.version, evaluatedSteps, context['params'] ?? const {}, DslCapabilityPolicy.revision];
      cacheKey = '${pkg.id}::$pipelineName::${sha256.convert(utf8.encode(jsonEncode(keyPayload)))}';
      final hit = _sharedCache[cacheKey];
      final effectiveTtlMs = configuredTtl ??
          (pkg.isV2Contract && cachePolicy == null ? 0 : 90000);
      final allowSwr = cachePolicy == 'swr-disk' ||
          (!pkg.isV2Contract && cachePolicy == null);
      if (hit != null && effectiveTtlMs > 0) {
        if (nowMs - hit.timestampMs < effectiveTtlMs) {
          DslContractGuard.requireValid(
              DslContractGuard.output(hit.data, meta['outputContract']),
              'PIPELINE_OUTPUT_INVALID');
          if (callDepth == 0 && !_isEmptyOutput(hit.data))
            lastFailureDiagnostic = null;
          return DslPipelineOutcome(data: hit.data, fromCache: true);
        }
        if (allowSwr && onPartialData != null) onPartialData(hit.data);
      } else if (allowSwr &&
          onPartialData != null &&
          customHttpAdapter == null) {
        unawaited(DslIsolateComputeAndCache.readSwrDiskSnapshot(cacheKey).then((snap) {
          if (snap != null &&
              cancelToken?.isCancelled != true &&
              !_sharedCache.containsKey(cacheKey)) {
            onPartialData(snap);
          }
        }));
      }
    }

    final vars = <String, dynamic>{};
    final isSingleFederatePipeline = steps.length == 1 && steps.first['op'] == 'federate';
    String? stepDiagnostic;
    var hadExternalNetworkStep = false;
    final runRes = await _runStepList(
      pkg: pkg, steps: steps, initialData: context['input'],
      initialBaseUrl: (context['env'] is Map ? context['env']['baseUrl']?.toString() : null) ?? '',
      context: context, vars: vars, cancelToken: cancelToken, bypassCache: bypassCache, callDepth: callDepth,
      onPartialData: onPartialData, customHttpAdapter: customHttpAdapter,
      allowPartialFederate: isSingleFederatePipeline,
      onDiag: (d) => stepDiagnostic = d,
      onExternalNet: () => hadExternalNetworkStep = true,
    );
    if (runRes.authChallenge != null) return DslPipelineOutcome(data: const [], authChallengeRequired: runRes.authChallenge);
    dynamic currentData = runRes.data;
    if (meta['outputEnvelope'] is Map) currentData = {'data': currentData, ...Map<String, dynamic>.from(meta['outputEnvelope'] as Map)};
    if (cancelToken?.isCancelled == true) throw StateError('ABORT_ERR');
    DslContractGuard.requireValid(DslContractGuard.output(currentData, meta['outputContract']), 'PIPELINE_OUTPUT_INVALID');
    final hasNonEmptyResult = (currentData is List && currentData.isNotEmpty) || (currentData is Map && currentData.isNotEmpty) || (currentData is String && currentData.isNotEmpty);
    if (hasNonEmptyResult && !skipLocalStateCache) {
      _sharedCache[cacheKey] = DslCacheEntry(currentData, DateTime.now().millisecondsSinceEpoch);
      final persistSwr = cachePolicy == 'swr-disk' || (!pkg.isV2Contract && cachePolicy == null && pipelineName == 'fetchHome');
      if (customHttpAdapter == null && persistSwr) unawaited(DslIsolateComputeAndCache.writeSwrDiskSnapshot(cacheKey, currentData));
    }
    final isEmptyOut = _isEmptyOutput(currentData);
    if (!isEmptyOut && hadExternalNetworkStep && callDepth == 0) {
      lastFailureDiagnostic = null;
    } else if (isEmptyOut && stepDiagnostic != null && callDepth == 0) {
      lastFailureDiagnostic = stepDiagnostic;
    }
    return DslPipelineOutcome(data: currentData, failureDiagnostic: isEmptyOut ? stepDiagnostic : null);
  }

  Future<({dynamic data, Map<String, dynamic>? authChallenge})> _runStepList({
    required DeepAppPackage pkg, required List<Map<String, dynamic>> steps,
    required dynamic initialData, required String initialBaseUrl,
    required Map<String, dynamic> context, required Map<String, dynamic> vars,
    CancelToken? cancelToken, bool bypassCache = false, int callDepth = 0,
    void Function(dynamic)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic>)? customHttpAdapter,
    bool allowPartialFederate = false, void Function(String)? onDiag, void Function()? onExternalNet,
  }) async {
    dynamic currentData = initialData;
    var lastBaseUrl = initialBaseUrl;
    final pendingComputeBatch = <Map<String, dynamic>>[];

    Future<void> flushComputeBatch() async {
      if (pendingComputeBatch.isEmpty) return;
      final batch = List<Map<String, dynamic>>.from(pendingComputeBatch);
      pendingComputeBatch.clear();
      currentData = await DslIsolateComputeAndCache.evaluateComputeStepsInIsolate({
        'initialData': currentData, 'baseUrl': lastBaseUrl,
        'stepCtx': {...context, 'vars': vars}, 'steps': batch,
      });
    }

    for (final rawStep in steps) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(requestOptions: RequestOptions(), reason: 'cancelled');
      }
      final stepCtx = {...context, 'vars': vars, 'input': currentData, 'response': {'data': currentData, 'url': lastBaseUrl}};
      final rawOp = rawStep['op']?.toString() ?? '';
      if (rawOp != 'branch' && rawStep['when'] != null && !DslActionConditionHelper.matches(rawStep['when'], stepCtx)) continue;
      final stepSource = rawOp == 'mapFields'
          ? (Map<String, dynamic>.from(rawStep)..remove('fields'))
          : DslUnifiedControlFlow.controlFlowOps.contains(rawOp)
              ? (Map<String, dynamic>.from(rawStep)..remove('when')..remove('thenSteps')..remove('elseSteps')..remove('trySteps')..remove('catchSteps')..remove('steps'))
              : rawStep;
      final step = Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(stepSource, stepCtx) as Map);
      if (rawOp == 'mapFields' && rawStep['fields'] is Map) step['fields'] = Map<String, dynamic>.from(rawStep['fields'] as Map);
      final op = step['op']?.toString() ?? '';
      await DslCapabilityPolicy.requireStep(step);
      final saveAs = rawStep['saveAs']?.toString().trim() ?? '';

      if (op == 'http') {
        await flushComputeBatch();
        final sid = '${step['sourceId'] ?? ''}'.trim();
        if (sid.isNotEmpty && !(await AppSourceManifestProber.isSubSourceEnabled(pkg.id, sid))) { currentData = const <String, dynamic>{}; continue; }
        final cands = DslHttpFailover.collectCandidateUrls(step);
        if (!cands.any((u) => u.startsWith('http://') || u.startsWith('https://'))) { onDiag?.call('无效或未解析出有效请求地址'); currentData = const <dynamic>[]; continue; }
        onExternalNet?.call();
        if (step['collectCookies'] == true || step['includeHeaders'] == true) {
          final detailed = await DslFederationEngine.executeHttpDetailed(dio: _dio, step: step, appId: pkg.id, cancelToken: cancelToken, customHttpAdapter: customHttpAdapter);
          if (detailed.status >= 400) onDiag?.call(DslHttpFailover.describeFailure(status: detailed.status));
          lastBaseUrl = detailed.finalUrl;
          if (step['onAuthChallenge'] != null && (detailed.status == 401 || detailed.status == 403)) {
            final headers = step['headers'] is Map ? Map<String, dynamic>.from(step['headers']) : const {};
            return (data: const [], authChallenge: {'url': lastBaseUrl, 'ua': headers['User-Agent']?.toString() ?? '', 'status': detailed.status});
          }
          currentData = {'data': detailed.body, 'body': detailed.body, 'status': detailed.status, 'url': detailed.finalUrl, 'headers': detailed.headers, 'cookies': detailed.cookies, 'cookie': detailed.cookie};
          if (saveAs.isNotEmpty) vars[saveAs] = currentData;
          continue;
        }
        final res = await DslFederationEngine.executeHttpWithFailover(dio: _dio, step: step, appId: pkg.id, cancelToken: cancelToken, customHttpAdapter: customHttpAdapter, onDiagnostic: (d) => onDiag?.call(d));
        if (res.status >= 400) onDiag?.call(DslHttpFailover.describeFailure(status: res.status));
        lastBaseUrl = res.finalUrl;
        if (step['onAuthChallenge'] != null && (res.status == 401 || res.status == 403)) {
          final headers = step['headers'] is Map ? Map<String, dynamic>.from(step['headers']) : const {};
          return (data: const [], authChallenge: {'url': lastBaseUrl, 'ua': headers['User-Agent']?.toString() ?? '', 'status': res.status});
        }
        currentData = res.body;
      } else if (op == 'hostQuery') {
        await flushComputeBatch();
        currentData = step['target']?.toString() == 'toolkit'
            ? await DslToolkitCatalogRouter.queryToolkit(step, _dio, appId: pkg.id, cancelToken: cancelToken)
            : await DslHostBridge.executeHostQuery(step, stepCtx, appId: pkg.id, appName: pkg.name, dio: _dio, cancelToken: cancelToken, onPartialData: onPartialData);
        if (!(step['target'] == 'localVault' && step['action'] == 'get')) currentData = DslCredentialBroker.protect(currentData, DslCapabilityPolicy.currentOwners);
        if (step['target'] == 'localVault' && {'clear', 'logout', 'save'}.contains(step['action'])) DslCapabilityPolicy.invalidateCredentials();
      } else if (op == 'federate') {
        await flushComputeBatch();
        onExternalNet?.call();
        currentData = await DslFederationEngine.runFederateStep(
          dio: _dio, rawStep: rawStep, stepCtx: stepCtx, appId: pkg.id, cancelToken: cancelToken,
          onPartialData: allowPartialFederate ? onPartialData : null, customHttpAdapter: customHttpAdapter, onDiagnostic: (d) => onDiag?.call(d),
        );
      } else if (DslUnifiedControlFlow.controlFlowOps.contains(op)) {
        await flushComputeBatch();
        Future<dynamic> runSub(List<Map<String, dynamic>> subSteps, dynamic subIn, Map<String, dynamic> subCtx) async {
          final subVars = subCtx['vars'] is Map<String, dynamic> ? subCtx['vars'] as Map<String, dynamic> : vars;
          final r = await _runStepList(
            pkg: pkg, steps: subSteps, initialData: subIn, initialBaseUrl: lastBaseUrl,
            context: subCtx, vars: subVars, cancelToken: cancelToken, bypassCache: bypassCache,
            callDepth: callDepth, customHttpAdapter: customHttpAdapter, onDiag: onDiag, onExternalNet: onExternalNet,
          );
          return r.data;
        }
        if (op == 'branch') {
          currentData = await DslUnifiedControlFlow.runBranchStep(rawStep, currentData, stepCtx, runSub);
        } else if (op == 'tryCatch') {
          currentData = await DslUnifiedControlFlow.runTryCatchStep(rawStep, step, currentData, stepCtx, runSub, cancelToken);
        } else {
          currentData = await DslUnifiedControlFlow.runForEachStep(rawStep, step, currentData, stepCtx, runSub, cancelToken);
        }
      } else if (op == 'callProvider') {
        await flushComputeBatch();
        if (step['legacyHikerBridge'] is Map) {
          currentData = legacyHikerBridge != null ? await legacyHikerBridge!(Map<String, dynamic>.from(step['legacyHikerBridge'])) : step['fallback'];
        } else {
          final targetAppId = step['app']?.toString() ?? '';
          final targetPipe = step['pipeline']?.toString() ?? '';
          final isDepDisabled = DslAppCapabilityBindingStore.isDisabledSync(pkg.id, targetAppId);
          final targetPkg = (!isDepDisabled && appResolver != null) ? await appResolver!(targetAppId) : null;
          if (targetPkg == null) {
            MissingCapabilityCoordinator.instance.reportMissingApp(targetAppId, callerAppId: pkg.id, disabled: isDepDisabled);
            currentData = step['fallback'];
          } else {
            final sub = await execute(targetPkg, targetPipe, {'params': step['params'] ?? const {}, 'state': const {}, 'route': const {}},
                cancelToken: cancelToken, bypassCache: bypassCache, callDepth: callDepth + 1, customHttpAdapter: customHttpAdapter);
            currentData = sub.data;
          }
        }
      } else if (op == 'optionalScript') {
        await flushComputeBatch();
        currentData = await DslIsolatedScript.execute('${step['code'] ?? ''}', Map<String, dynamic>.from(context['params'] as Map? ?? {}), currentData, cancelToken: cancelToken);
      } else if (op == 'callFunction') {
        await flushComputeBatch();
        currentData = await DslFunctionRunner.execute(pkg: pkg, step: step, stepCtx: stepCtx, inputData: currentData, customRunner: customFunctionRunner, cancelToken: cancelToken);
      } else if (op == 'callHikerRule') {
        await flushComputeBatch();
        currentData = await DslHikerInteropHelper.executeCallHikerRule(step: step, executor: this, inputData: currentData, hostPkg: pkg, onPartialData: onPartialData);
      } else if (op == 'callRole') {
        await flushComputeBatch();
        currentData = await DslRoleDispatcher.executeCallRole(step, this, hostAppId: pkg.id, appResolver: appResolver, roleResolver: roleResolver,
            cancelToken: cancelToken, bypassCache: bypassCache, callDepth: callDepth, customHttpAdapter: customHttpAdapter);
      } else {
        pendingComputeBatch.add(step);
      }
      if (saveAs.isNotEmpty) {
        await flushComputeBatch();
        vars[saveAs] = currentData;
      }
    }
    await flushComputeBatch();
    return (data: currentData, authChallenge: null);
  }
}
