import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../database/app_database.dart';
import '../kernel/contribution_registry.dart';
import '../network/http_client.dart';
import 'dsl_action_condition_helper.dart';
import 'dsl_expression_and_extractors.dart';
import 'dsl_federation_engine.dart';
import 'dsl_function_runner.dart';
import 'dsl_hiker_interop_helper.dart';
import 'dsl_host_bridge.dart';
import 'dsl_http_failover.dart';
import 'dsl_role_dispatcher.dart';
import '../toolkits/builtin_toolkit_registry.dart';
import '../toolkits/dsl_app_capability_binding_store.dart';
import '../toolkits/dsl_toolkit_catalog_router.dart';

class DslPipelineOutcome {
  final dynamic data;
  final bool fromCache;
  final Map<String, dynamic>? authChallengeRequired;

  const DslPipelineOutcome({
    required this.data,
    this.fromCache = false,
    this.authChallengeRequired,
  });
}

/// 纯数据计算步骤在后台 Worker Isolate 中执行，严禁直接访问 AppDatabase SQLite（遵守 Isolate 解耦铁律）
Future<dynamic> _evaluateComputeStepsInIsolate(Map<String, dynamic> payload) async {
  return Isolate.run(() {
    dynamic current = payload['initialData'];
    final baseUrl = payload['baseUrl']?.toString() ?? '';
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
  final Dio _dio;
  Dio get dio => _dio;
  final Future<DeepAppPackage?> Function(String appId)? appResolver;
  final Future<List<DeepAppPackage>> Function(String role, String mode)? roleResolver;
  final Future<dynamic> Function(Map<String, dynamic> req)? legacyHikerBridge;
  final DslCustomFunctionRunner? customFunctionRunner;

  DslIsolateExecutor({
    Dio? dio,
    this.appResolver,
    this.roleResolver,
    this.legacyHikerBridge,
    this.customFunctionRunner,
  }) : _dio = dio ?? AppHttpClient.instance.directDio;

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

  Future<DslPipelineOutcome> execute(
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
    final steps = pkg.pipelines[pipelineName];
    if (steps == null || steps.isEmpty) throw ArgumentError('未找到数据管道: $pipelineName');
    await DslAppCapabilityBindingStore.ensureLoaded(pkg.id);

    final evaluatedSteps = steps
        .map((s) => Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(s, context) as Map))
        .toList();
    final cacheKey = '${pkg.id}::$pipelineName::${jsonEncode(evaluatedSteps)}';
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

    Future<void> flushComputeBatch() async {
      if (pendingComputeBatch.isEmpty) return;
      final batch = List<Map<String, dynamic>>.from(pendingComputeBatch);
      pendingComputeBatch.clear();
      currentData = await _evaluateComputeStepsInIsolate({
        'initialData': currentData,
        'baseUrl': lastBaseUrl,
        'steps': batch,
      });
    }

    for (final rawStep in steps) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(requestOptions: RequestOptions(), reason: 'cancelled');
      }
      final stepCtx = {...context, 'vars': vars, 'response': {'data': currentData, 'url': lastBaseUrl}};
      if (rawStep['when'] != null && !DslActionConditionHelper.matches(rawStep['when'], stepCtx)) {
        continue;
      }
      final step = Map<String, dynamic>.from(DslExpressionAndExtractors.evaluate(rawStep, stepCtx) as Map);
      final op = step['op']?.toString() ?? '';
      final saveAs = rawStep['saveAs']?.toString().trim() ?? '';

      if (op == 'http') {
        await flushComputeBatch();
        final cands = DslHttpFailover.collectCandidateUrls(step);
        final hasHttpScheme = cands.any((u) => u.startsWith('http://') || u.startsWith('https://'));
        if (!hasHttpScheme) {
          currentData = const <dynamic>[];
          continue;
        }
        final wantsHeaders = step['collectCookies'] == true || step['includeHeaders'] == true;
        if (wantsHeaders) {
          final detailed = await DslFederationEngine.executeHttpDetailed(
            dio: _dio,
            step: step,
            appId: pkg.id,
            cancelToken: cancelToken,
            customHttpAdapter: customHttpAdapter,
          );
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
        );
        final status = res.status;
        final body = res.body;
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
      } else if (op == 'federate') {
        await flushComputeBatch();
        currentData = await DslFederationEngine.runFederateStep(
          dio: _dio,
          rawStep: rawStep,
          stepCtx: stepCtx,
          appId: pkg.id,
          cancelToken: cancelToken,
          onPartialData: isSingleFederatePipeline ? onPartialData : null,
          customHttpAdapter: customHttpAdapter,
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
      } else if (op == 'callFunction') {
        await flushComputeBatch();
        currentData = await DslFunctionRunner.execute(
          pkg: pkg,
          step: step,
          stepCtx: stepCtx,
          inputData: currentData,
          customRunner: customFunctionRunner,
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
    final hasNonEmptyResult =
        (currentData is List && currentData.isNotEmpty) || (currentData is Map && currentData.isNotEmpty) || (currentData is String && currentData.isNotEmpty);
    if (hasNonEmptyResult && !skipLocalStateCache) {
      _sharedCache[cacheKey] = DslCacheEntry(currentData, DateTime.now().millisecondsSinceEpoch);
      final persistSwr = cachePolicy == 'swr-disk' || (!pkg.isV2Contract && cachePolicy == null && pipelineName == 'fetchHome');
      if (customHttpAdapter == null && persistSwr) {
        unawaited(_writeSwrDiskSnapshot(cacheKey, currentData));
      }
    }
    return DslPipelineOutcome(data: currentData);
  }
}

/// 主 Isolate 应用存储仓库（统一接入 AppDatabase KV 以自动纳入 SyncManager WebDAV 备份同步）
class DslAppRepository {
  static const String _storageKey = 'sys_deep_dsl_apps_v1';

  static Future<List<DeepAppPackage>> loadInstalledApps() async {
    final raw = await AppDatabase.instance.getVar(_storageKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where(DeepAppPackage.isValidJson)
          .map(DeepAppPackage.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 按 appId 解析小程序（优先读取用户已安装应用与 hk_rules 中的 DeepApp，缺失时回落内置纯白盒工具包）
  static Future<DeepAppPackage?> resolveAppById(String appId) async {
    final cleanId = appId.trim();
    if (cleanId.isEmpty) return null;
    final installed = await loadInstalledApps();
    for (final a in installed) {
      if (a.id == cleanId) return BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(a);
    }
    try {
      final rules = await AppDatabase.instance.getAllRules();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        final rawUrl = r.url.trim();
        final directMatch = r.id == cleanId ||
            r.title == cleanId ||
            rawUrl == 'deepapp://$cleanId' ||
            r.id.endsWith(':$cleanId');
        try {
          final decoded = jsonDecode(r.sourceJson!);
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            final pkgAppId = (map['app'] is Map ? map['app']['id']?.toString().trim() : '') ?? '';
            if ((directMatch || pkgAppId == cleanId) && DeepAppPackage.isValidJson(map)) {
              return BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(
                DeepAppPackage.fromJson(map),
              );
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
    return BuiltinToolkitRegistry.findById(cleanId);
  }

  static Future<void> saveRawPackageJson(Map<String, dynamic> rawPkg) async {
    if (!DeepAppPackage.isValidJson(rawPkg)) {
      throw const FormatException('不合法的 DeepPage DSL v1 应用包');
    }
    final raw = await AppDatabase.instance.getVar(_storageKey);
    final list = (raw != null && raw.isNotEmpty)
        ? (jsonDecode(raw) as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    final appId = (rawPkg['app'] as Map)['id']?.toString() ?? '';
    list.removeWhere((item) => (item['app'] is Map ? item['app']['id'] : null) == appId);
    list.insert(0, rawPkg);
    await AppDatabase.instance.putVar(_storageKey, jsonEncode(list));
    try {
      ContributionRegistry.instance.registerDeepApp(
        BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(DeepAppPackage.fromJson(rawPkg)),
      );
    } catch (_) {}
  }

  /// 将已安装的 DeepApp 与内置能力工具包同步至微内核 ProviderRegistry
  static Future<void> syncContributions() async {
    final syncedIds = <String>{};
    try {
      final installed = await loadInstalledApps();
      for (final pkg in installed) {
        final eff = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(pkg);
        ContributionRegistry.instance.registerDeepApp(eff);
        syncedIds.add(eff.id);
      }
      final rules = await AppDatabase.instance.getAllRules();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        try {
          final decoded = jsonDecode(r.sourceJson!);
          if (decoded is Map && DeepAppPackage.isValidJson(Map<String, dynamic>.from(decoded))) {
            final eff = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(
              DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded)),
            );
            ContributionRegistry.instance.registerDeepApp(eff);
            syncedIds.add(eff.id);
          }
        } catch (_) {}
      }
    } catch (_) {}
  }
}
