import 'dsl_credential_broker.dart';
export 'dsl_app_repository.dart';
import 'dsl_capability_policy.dart';
import 'dsl_contract_guard.dart';
import 'dsl_declarative_transforms.dart';
import 'dsl_isolated_script.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'dsl_action_condition_helper.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_federation_engine.dart';
import 'dsl_function_runner.dart';
import 'dsl_hiker_interop_helper.dart';
import 'dsl_host_bridge.dart';
import 'dsl_http_failover.dart';
import 'dsl_role_dispatcher.dart';
import '../toolkits/dsl_app_capability_binding_store.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';

class DslPipelineOutcome {
  final dynamic data;
  final bool fromCache;
  final Map<String, dynamic>? authChallengeRequired;
  final String? failureDiagnostic;

  const DslPipelineOutcome({
    required this.data,
    this.fromCache = false,
    this.authChallengeRequired,
    this.failureDiagnostic,
  });
}

/// 纯数据计算步骤在后台 Worker Isolate 中执行，严禁直接访问 AppDatabase SQLite（遵守 Isolate 解耦铁律）
Future<dynamic> _evaluateComputeStepsInIsolate(Map<String, dynamic> payload) async {
  return Isolate.run(() {
    AppDatabase.markWorkerIsolate();
    dynamic current = payload['initialData'];
    final baseUrl = payload['baseUrl']?.toString() ?? '';
    final stepCtx = payload['stepCtx'] is Map ? Map<String, dynamic>.from(payload['stepCtx'] as Map) : const <String, dynamic>{};
    final steps = (payload['steps'] as List).cast<Map<String, dynamic>>();

    for (final step in steps) {
      final op = step['op']?.toString() ?? '';
      if (op == 'jsonExtract') {
        current = DslExpressionAndExtractors.runJsonExtract(current, step, baseUrl: baseUrl);
      } else if (op == 'htmlExtract') {
        current = DslExpressionAndExtractors.runHtmlExtract(current?.toString() ?? '', step, baseUrl: baseUrl);
      } else if (op == 'parsePlaylists' && current is Map) {
        current = DslExpressionAndExtractors.runParsePlaylists(Map<String, dynamic>.from(current), step);
      } else if (const {'md5', 'sha256', 'hmac', 'base64', 'aesEncrypt', 'aesDecrypt'}.contains(op)) {
        current = DslExpressionAndExtractors.runCryptoStep(current, step);
      } else if (DslDeclarativeTransforms.isTransformOp(op)) {
        current = DslDeclarativeTransforms.runStep(current, step, stepCtx);
      }
    }
    return current;
  });
}

class DslCacheEntry {
  final dynamic data;
  final int timestampMs;
  const DslCacheEntry(this.data, this.timestampMs);
}

class DslIsolateExecutor {
  static final Map<String, DslCacheEntry> _sharedCache = {};
  static String principalFor(DeepAppPackage pkg) => '${pkg.id}@${sha256.convert(utf8.encode(jsonEncode([pkg.version, pkg.pipelineMeta, pkg.functions, pkg.contributes])))}';
  final DslCapabilityPolicy capabilityPolicy;
  final Dio _dio;
  Dio get dio => _dio;
  final Future<DeepAppPackage?> Function(String appId)? appResolver;
  final Future<List<DeepAppPackage>> Function(String role, String mode)? roleResolver;
  final Future<dynamic> Function(Map<String, dynamic> req)? legacyHikerBridge;
  final DslCustomFunctionRunner? customFunctionRunner;
  String? lastFailureDiagnostic;

  void clearDiagnostic() {
    lastFailureDiagnostic = null;
  }

  static bool _hasMeaningfulContent(dynamic val) {
    if (val == null || val is bool || val is num) return false;
    if (val is String) return val.trim().isNotEmpty;
    if (val is List) return val.isNotEmpty;
    if (val is Map) return val.values.any(_hasMeaningfulContent);
    return true;
  }

  static bool _isEmptyOutput(dynamic data) {
    if (data == null) return true;
    if (data is Map &&
        data['status'] is int &&
        (data['status'] as int) >= 400 &&
        '${data['body'] ?? data['data'] ?? ''}'.trim().isEmpty) {
      return true;
    }
    return !_hasMeaningfulContent(data);
  }

  DslIsolateExecutor({
    Dio? dio,
    this.appResolver,
    this.roleResolver,
    this.legacyHikerBridge,
    this.customFunctionRunner,
    DslCapabilityPolicy? capabilityPolicy,
  }) : capabilityPolicy = capabilityPolicy ?? DslCapabilityPolicy(), _dio = dio ?? AppHttpClient.instance.directDio;

  static void evictAllForTest() {
    _sharedCache.clear();
    DslFederationEngine.resetMemoryForTest();
  }

  int evictPipelineCache(String appId, [String? pipelineName]) {
    final prefix = pipelineName != null ? '$appId::$pipelineName::' : '$appId::';
    final keys = _sharedCache.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in keys) {
      _sharedCache.remove(k);
    }
    return keys.length;
  }

  static String _buildSwrStorageKey(String cacheKey) {
    final digest = md5.convert(utf8.encode(cacheKey)).toString().substring(0, 16);
    return 'dsl_swr_v1_$digest';
  }

  Future<dynamic> _readSwrDiskSnapshot(String cacheKey) async {
    try {
      final raw = await AppDatabase.instance.getVar(_buildSwrStorageKey(cacheKey));
      if (raw == null || raw.isEmpty) return null;
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeSwrDiskSnapshot(String cacheKey, dynamic data) async {
    try {
      if (data is List && data.isNotEmpty) {
        final trimmed = data.take(24).toList();
        await AppDatabase.instance.putVar(_buildSwrStorageKey(cacheKey), jsonEncode(trimmed));
      }
    } catch (_) {}
  }

  Future<DslPipelineOutcome> execute(DeepAppPackage pkg, String pipelineName, Map<String, dynamic> context, {
    CancelToken? cancelToken, bool bypassCache = false, int callDepth = 0,
    void Function(dynamic)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic>)? customHttpAdapter,
  }) => capabilityPolicy.run(principalFor(pkg), () => _execute(pkg, pipelineName, context,
      cancelToken: DslCapabilityPolicy.currentToken, bypassCache: bypassCache, callDepth: callDepth,
      onPartialData: onPartialData, customHttpAdapter: customHttpAdapter), token: cancelToken);

  Future<DslPipelineOutcome> _execute(
    DeepAppPackage pkg,
    String pipelineName,
    Map<String, dynamic> context, {
    CancelToken? cancelToken,
    bool bypassCache = false,
    int callDepth = 0,
    void Function(dynamic partialData)? onPartialData,
    Future<({int status, String body, String finalUrl})> Function(Map<String, dynamic> req)? customHttpAdapter,
  }) async {
    if (callDepth > 3) {
      throw StateError('CALL_PROVIDER_DEPTH_EXCEEDED: 跨应用调用深度超过上限 3');
    }
    if (pkg.dslContract != null && pkg.dslContract != 'v2' && pkg.dslContract != 'v3') throw StateError('CONTRACT_VERSION_UNSUPPORTED');
    final steps = pkg.pipelines[pipelineName];
    if (steps == null || steps.isEmpty) throw ArgumentError('未找到数据管道: $pipelineName');
    final meta = pkg.pipelineMeta[pipelineName] ?? const <String, dynamic>{};
    if (meta['paramsSchema'] != null) {
      DslContractGuard.requireValid(DslContractGuard.shape(context['params'] ?? {}, meta['paramsSchema']), 'PIPELINE_INPUT_INVALID');
    }
    await DslAppCapabilityBindingStore.ensureLoaded(pkg.id);

    final evaluatedSteps = steps
        .map((s) {
          final inputMap = s['op'] == 'mapFields' ? (Map<String, dynamic>.from(s)..remove('fields')) : s;
          return Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(inputMap, context) as Map);
        })
        .toList();
    final cacheKey = '${pkg.id}::$pipelineName::${sha256.convert(utf8.encode(jsonEncode([pkg.version, pkg.pipelineMeta, pkg.functions, context, evaluatedSteps, DslCapabilityPolicy.revision])))}';
    final cachePolicy = pkg.pipelineCachePolicy(pipelineName);
    final configuredTtl = pkg.pipelineCacheTtlMs(pipelineName);
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final skipLocalStateCache = bypassCache ||
        cachePolicy == 'network-only' ||
        (customHttpAdapter != null && cachePolicy == null) ||
        steps.any((s) {
          final target = s['target']?.toString() ?? '';
          final toolkit = s['toolkit']?.toString() ?? '';
          final op = s['op']?.toString() ?? '';
          return target == 'favorites' ||
              target == 'history' ||
              target == 'tracking' ||
              target == 'appPrefs' ||
              target == 'installedRules' ||
              target == 'localVault' ||
              target == 'listProviders' ||
              target == 'capabilityStatus' ||
              target == 'nodeWorker' ||
              target == 'pythonSpider' ||
              target == 'androidJarBridge' ||
              target == 'bytecodeReflect' ||
              target == 'jsEval' ||
              target == 'lanRpc' ||
              target == 'resourceStore' ||
              toolkit == 'tracker' ||
              toolkit == 'netdiskAccounts' ||
              toolkit == 'tmdb' ||
              toolkit == 'mediaServer' ||
              toolkit == 'pictureEq' ||
              toolkit == 'envDetector' ||
              toolkit == 'magnet' ||
              toolkit == 'widget' ||
              op == 'callRole' ||
              s['app'] == 'toolkit-netdisk-accounts';
        });

    if (!skipLocalStateCache) {
      final hit = _sharedCache[cacheKey];
      final effectiveTtlMs = configuredTtl ?? (pkg.isV2Contract && cachePolicy == null ? 0 : 90000);
      final allowSwr = cachePolicy == 'swr-disk' || (!pkg.isV2Contract && cachePolicy == null);
      if (hit != null && effectiveTtlMs > 0) {
        if (nowMs - hit.timestampMs < effectiveTtlMs) {
          DslContractGuard.requireValid(DslContractGuard.output(hit.data, meta['outputContract']), 'PIPELINE_OUTPUT_INVALID');
          if (callDepth == 0 && !_isEmptyOutput(hit.data)) lastFailureDiagnostic = null;
          return DslPipelineOutcome(data: hit.data, fromCache: true);
        }
        if (allowSwr && onPartialData != null) onPartialData(hit.data);
      } else if (allowSwr && onPartialData != null && customHttpAdapter == null) {
        unawaited(_readSwrDiskSnapshot(cacheKey).then((snap) {
          if (snap != null && cancelToken?.isCancelled != true && !_sharedCache.containsKey(cacheKey)) {
            onPartialData(snap);
          }
        }));
      }
    }

    dynamic currentData = context['input'];
    var lastBaseUrl = (context['env'] is Map ? context['env']['baseUrl']?.toString() : null) ?? '';
    final vars = <String, dynamic>{};
    final pendingComputeBatch = <Map<String, dynamic>>[];
    final isSingleFederatePipeline = steps.length == 1 && steps.first['op'] == 'federate';
    String? stepDiagnostic;
    var hadExternalNetworkStep = false;

    Future<void> flushComputeBatch() async {
      if (pendingComputeBatch.isEmpty) return;
      final batch = List<Map<String, dynamic>>.from(pendingComputeBatch);
      pendingComputeBatch.clear();
      currentData = await _evaluateComputeStepsInIsolate({
        'initialData': currentData,
        'baseUrl': lastBaseUrl,
        'stepCtx': {...context, 'vars': vars},
        'steps': batch,
      });
    }

    for (final rawStep in steps) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(requestOptions: RequestOptions(), reason: 'cancelled');
      }
      final stepCtx = {...context, 'vars': vars, 'input': currentData, 'response': {'data': currentData, 'url': lastBaseUrl}};
      if (rawStep['when'] != null && !DslActionConditionHelper.matches(rawStep['when'], stepCtx)) {
        continue;
      }
      final stepSource = rawStep['op'] == 'mapFields' ? (Map<String, dynamic>.from(rawStep)..remove('fields')) : rawStep;
      final step = Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(stepSource, stepCtx) as Map);
      if (rawStep['op'] == 'mapFields' && rawStep['fields'] is Map) {
        step['fields'] = Map<String, dynamic>.from(rawStep['fields'] as Map);
      }
      final op = step['op']?.toString() ?? '';
      await DslCapabilityPolicy.requireStep(step);
      final saveAs = rawStep['saveAs']?.toString().trim() ?? '';

      if (op == 'http') {
        await flushComputeBatch();
        final cands = DslHttpFailover.collectCandidateUrls(step);
        final hasHttpScheme = cands.any((u) => u.startsWith('http://') || u.startsWith('https://'));
        if (!hasHttpScheme) {
          stepDiagnostic ??= '无效或未解析出有效请求地址';
          currentData = const <dynamic>[];
          continue;
        }
        hadExternalNetworkStep = true;
        final wantsHeaders = step['collectCookies'] == true || step['includeHeaders'] == true;
        if (wantsHeaders) {
          final detailed = await DslFederationEngine.executeHttpDetailed(
            dio: _dio,
            step: step,
            appId: pkg.id,
            cancelToken: cancelToken,
            customHttpAdapter: customHttpAdapter,
          );
          if (detailed.status >= 400) {
            stepDiagnostic = DslHttpFailover.describeFailure(status: detailed.status);
          }
          lastBaseUrl = detailed.finalUrl;
          if (step['onAuthChallenge'] != null && (detailed.status == 401 || detailed.status == 403)) {
            final headers = step['headers'] is Map ? Map<String, dynamic>.from(step['headers']) : const {};
            return DslPipelineOutcome(
              data: const [],
              authChallengeRequired: {
                'url': lastBaseUrl,
                'ua': headers['User-Agent']?.toString() ?? '',
                'status': detailed.status,
              },
            );
          }
          currentData = {
            'data': detailed.body,
            'body': detailed.body,
            'status': detailed.status,
            'url': detailed.finalUrl,
            'headers': detailed.headers,
            'cookies': detailed.cookies,
            'cookie': detailed.cookie,
          };
          if (saveAs.isNotEmpty) vars[saveAs] = currentData;
          continue;
        }
        final res = await DslFederationEngine.executeHttpWithFailover(
          dio: _dio,
          step: step,
          appId: pkg.id,
          cancelToken: cancelToken,
          customHttpAdapter: customHttpAdapter,
          onDiagnostic: (d) => stepDiagnostic = d,
        );
        final status = res.status;
        final body = res.body;
        if (status >= 400) {
          stepDiagnostic ??= DslHttpFailover.describeFailure(status: status);
        }
        lastBaseUrl = res.finalUrl;
        if (step['onAuthChallenge'] != null && (status == 401 || status == 403)) {
          final headers = step['headers'] is Map ? Map<String, dynamic>.from(step['headers']) : const {};
          return DslPipelineOutcome(
            data: const [],
            authChallengeRequired: {
              'url': lastBaseUrl,
              'ua': headers['User-Agent']?.toString() ?? '',
              'status': status,
            },
          );
        }
        currentData = body;
      } else if (op == 'hostQuery') {
        await flushComputeBatch();
        if (step['target']?.toString() == 'toolkit') {
          currentData = await DslToolkitCatalogRouter.queryToolkit(
            step,
            _dio,
            cancelToken: cancelToken,
          );
        } else {
          currentData = await DslHostBridge.executeHostQuery(
            step,
            stepCtx,
            appId: pkg.id,
            appName: pkg.name,
            dio: _dio,
            cancelToken: cancelToken,
          );
        }
        if (!(step['target'] == 'localVault' && step['action'] == 'get')) currentData = DslCredentialBroker.protect(currentData, DslCapabilityPolicy.currentOwners);
        if (step['target'] == 'localVault' && {'clear', 'logout', 'save'}.contains(step['action'])) DslCapabilityPolicy.invalidateCredentials();
      } else if (op == 'federate') {
        await flushComputeBatch();
        hadExternalNetworkStep = true;
        currentData = await DslFederationEngine.runFederateStep(
          dio: _dio,
          rawStep: rawStep,
          stepCtx: stepCtx,
          appId: pkg.id,
          cancelToken: cancelToken,
          onPartialData: isSingleFederatePipeline ? onPartialData : null,
          customHttpAdapter: customHttpAdapter,
          onDiagnostic: (d) => stepDiagnostic = d,
        );
      } else if (op == 'callProvider') {
        await flushComputeBatch();
        if (step['legacyHikerBridge'] is Map) {
          if (legacyHikerBridge != null) {
            currentData = await legacyHikerBridge!(Map<String, dynamic>.from(step['legacyHikerBridge']));
          } else {
            currentData = step['fallback'];
          }
        } else {
          final targetAppId = step['app']?.toString() ?? '';
          final targetPipe = step['pipeline']?.toString() ?? '';
          final isDepDisabled = DslAppCapabilityBindingStore.isDisabledSync(pkg.id, targetAppId);
          final targetPkg = (!isDepDisabled && appResolver != null) ? await appResolver!(targetAppId) : null;
          if (targetPkg == null) {
            currentData = step['fallback'];
          } else {
            final sub = await execute(
              targetPkg,
              targetPipe,
              {'params': step['params'] ?? const {}, 'state': const {}, 'route': const {}},
              cancelToken: cancelToken,
              bypassCache: bypassCache,
              callDepth: callDepth + 1,
              customHttpAdapter: customHttpAdapter,
            );
            currentData = sub.data;
          }
        }
      } else if (op == 'optionalScript') {
        await flushComputeBatch();
        currentData = await DslIsolatedScript.execute('${step['code'] ?? ''}',
            Map<String, dynamic>.from(context['params'] as Map? ?? {}), currentData, cancelToken: cancelToken);
      } else if (op == 'callFunction') {
        await flushComputeBatch();
        currentData = await DslFunctionRunner.execute(
          pkg: pkg,
          step: step,
          stepCtx: stepCtx,
          inputData: currentData,
          customRunner: customFunctionRunner,
          cancelToken: cancelToken,
        );
      } else if (op == 'callHikerRule') {
        await flushComputeBatch();
        currentData = await DslHikerInteropHelper.executeCallHikerRule(
          step: step,
          executor: this,
          inputData: currentData,
          hostPkg: pkg,
          onPartialData: onPartialData,
        );
      } else if (op == 'callRole') {
        await flushComputeBatch();
        currentData = await DslRoleDispatcher.executeCallRole(
          step,
          this,
          hostAppId: pkg.id,
          appResolver: appResolver,
          roleResolver: roleResolver,
          cancelToken: cancelToken,
          bypassCache: bypassCache,
          callDepth: callDepth,
          customHttpAdapter: customHttpAdapter,
        );
      } else {
        pendingComputeBatch.add(step);
      }
      if (saveAs.isNotEmpty) {
        await flushComputeBatch();
        vars[saveAs] = currentData;
      }
    }

    await flushComputeBatch();
    if (meta['outputEnvelope'] is Map) currentData = {'data': currentData, ...Map<String, dynamic>.from(meta['outputEnvelope'] as Map)};
    if (cancelToken?.isCancelled == true) throw StateError('ABORT_ERR');
    DslContractGuard.requireValid(DslContractGuard.output(currentData, meta['outputContract']), 'PIPELINE_OUTPUT_INVALID');
    final hasNonEmptyResult =
        (currentData is List && currentData.isNotEmpty) || (currentData is Map && currentData.isNotEmpty) || (currentData is String && currentData.isNotEmpty);
    if (hasNonEmptyResult && !skipLocalStateCache) {
      _sharedCache[cacheKey] = DslCacheEntry(currentData, DateTime.now().millisecondsSinceEpoch);
      final persistSwr = cachePolicy == 'swr-disk' || (!pkg.isV2Contract && cachePolicy == null && pipelineName == 'fetchHome');
      if (customHttpAdapter == null && persistSwr) {
        unawaited(_writeSwrDiskSnapshot(cacheKey, currentData));
      }
    }
    final isEmptyOut = _isEmptyOutput(currentData);
    if (!isEmptyOut && hadExternalNetworkStep && callDepth == 0) {
      lastFailureDiagnostic = null;
    } else if (isEmptyOut && stepDiagnostic != null && callDepth == 0) {
      lastFailureDiagnostic = stepDiagnostic;
    }
    return DslPipelineOutcome(
      data: currentData,
      failureDiagnostic: isEmptyOut ? stepDiagnostic : null,
    );
  }
}

