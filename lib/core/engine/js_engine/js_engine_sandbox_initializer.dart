import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../database/app_database.dart';
import '../../market/rule_key_vault_service.dart';
import '../../network/http_client.dart';
import '../../util/hiker_url_resolver.dart';
import '../bridge/engine_filesystem_bridge.dart';
import '../bridge/js_code_sanitizer.dart';
import '../builtin_meta_templates.dart';
import '../hiker_http_executor.dart';
import '../sandbox/hiker_module_loader.dart';
import '../sandbox/hiker_sandbox_kernel.dart';
import '../sandbox/hiker_shim_bridge.dart';
import '../sandbox/hiker_storage_bridge.dart';
import 'js_engine_runtime_factory.dart';
import 'js_engine_subpages.dart';
import 'js_engine_warm_reset.dart';

/// 沙箱环境初始化结果快照
class SandboxInitSnapshot {
  final String preloadedHtml;
  final String preloadedUrl;
  final Map<String, String> preloadedVars;
  final Map<String, dynamic> pageParams;

  const SandboxInitSnapshot({
    required this.preloadedHtml,
    required this.preloadedUrl,
    required this.preloadedVars,
    required this.pageParams,
  });
}

/// QuickJS 沙箱初始化器：变量预载、URL 解析与网页预取、环境脚本与垫片注入
class JsEngineSandboxInitializer {
  JsEngineSandboxInitializer._();

  static Future<SandboxInitSnapshot> initialize({
    required JavascriptRuntime jsRuntime,
    required HikerRule rule,
    required JsEngineSubpageRegistry subpageRegistry,
    required Map<String, dynamic> currentPageParams,
    required String currentUrl,
    required int page,
    required String keyword,
    required String input,
    required String myCate,
    required int? myIndex,
    required String? initialHtml,
    required Map<String, dynamic>? initialPageParams,
    required String myType,
    required Map<String, String>? initialVariables,
    required List<RuleItem>? initialItems,
    required Map<String, dynamic>? initialRuleConfig,
    required Map<String, dynamic>? engineRuleConfig,
    required Future<void> Function(String key, String? value)? persistVariable,
    required ({
      String crypto,
      String shims,
      String template,
      String cryptoJava
    })? assets,
    required void Function(Map<String, String> preloadedVars) registerChannels,
    required Future<void> Function({bool force}) executePreRule,
    bool isWarmReuse = false,
    List<String> removedVarKeys = const <String>[],
    bool prefetchUrl = true,
    Future<String> Function(String url, Map<String, dynamic> options)?
        webViewFallback,
  }) async {
    if (initialVariables == null && !isWarmReuse) {
      unawaited(RuleKeyVaultService.instance.syncVault());
    }

    if (!isWarmReuse) {
      await BuiltinMetaTemplateRegistry.instance.ensureInitialized(
        assetContent: assets?.template,
      );
    }

    try {
      if (isWarmReuse) {
        EngineFileSystemBridge.invalidateDirCache();
        for (final rk in removedVarKeys) {
          HikerStorageBridge.clearVarMemoryCache(rk, rule.title);
        }
      } else if (initialVariables != null) {
        HikerStorageBridge.clearMemoryCache();
      }
      Map<String, String> scopedStorage = initialVariables ?? const {};
      if (initialVariables == null && persistVariable == null) {
        try {
          scopedStorage = await AppDatabase.instance.getScopedVars(rule.title);
        } catch (_) {}
      }
      for (final entry in scopedStorage.entries) {
        HikerStorageBridge.updateVarMemoryCache(
          entry.key,
          entry.value,
          rule.title,
        );
      }
    } catch (_) {}

    final preloadedVars = HikerStorageBridge.scopedSnapshot(rule.title);
    final nextPageParams = isWarmReuse
        ? <String, dynamic>{}
        : Map<String, dynamic>.from(currentPageParams);
    if (initialPageParams != null) {
      nextPageParams.addAll(initialPageParams);
    }

    final resolved = await resolveAndPrefetch(
      rule: rule,
      subpageRegistry: subpageRegistry,
      currentUrl: currentUrl,
      page: page,
      myCate: myCate,
      initialHtml: initialHtml,
      prefetchUrl: prefetchUrl,
      webViewFallback: webViewFallback,
    );

    if (!isWarmReuse) {
      jsRuntime.evaluate('${HikerSandboxKernel.buildMicroKernelScript()}\nnull;');
      registerChannels(preloadedVars);
    } else {
      registerChannels(preloadedVars);
    }

    final paramsMap = <String, dynamic>{};
    try {
      final uri = Uri.tryParse(currentUrl);
      if (uri != null && uri.hasQuery) {
        paramsMap.addAll(uri.queryParameters);
      }
    } catch (_) {}
    paramsMap.addAll(nextPageParams);

    final safeRuleMap = JsEngineRuntimeFactory.buildSafeRuleMap(rule);
    final effectiveMyType = (myType.trim().isNotEmpty)
        ? myType.trim()
        : (currentUrl.contains('search') ? 'search' : 'home');

    final safeRuleJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(safeRuleMap));
    final pageListJson = JsCodeSanitizer.sanitizeJsonForJs(
        jsonEncode(jsonEncode(subpageRegistry.parsedPageList)));

    if (isWarmReuse) {
      final deltaVars = initialVariables ?? preloadedVars;
      JsEngineWarmReset.applyWarmReset(
        jsRuntime: jsRuntime,
        safeRuleJson: safeRuleJson,
        pageListJson: pageListJson,
        currentUrl: currentUrl,
        page: page,
        myCate: myCate,
        input: input,
        keyword: keyword,
        myType: effectiveMyType,
        myIndex: myIndex,
        paramsMap: paramsMap,
        preloadedHtml: resolved.preloadedHtml,
        preloadedUrl: resolved.preloadedUrl,
        deltaVars: deltaVars,
        removedVarKeys: removedVarKeys,
      );
      await _injectPersistedRuleConfig(
        jsRuntime: jsRuntime,
        rule: rule,
        initialRuleConfig: initialRuleConfig,
        engineRuleConfig: engineRuleConfig,
        persistVariable: persistVariable,
        isWarmReuse: true,
      );
      final curPreSig = '${rule.title}|${(rule.preRule ?? '').trim().hashCode}|${(rule.preRule ?? '').trim().length}';
      var sigCheck = '';
      try {
        final sigRes = jsRuntime.evaluate('try { String(globalThis.__basePreRuleSig || "") } catch(_) { "" }');
        if (!sigRes.isError) sigCheck = sigRes.stringResult;
      } catch (_) {}
      if (sigCheck != curPreSig) {
        await executePreRule(force: true);
        final safeSig = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(curPreSig));
        jsRuntime.evaluate('try { globalThis.__baseGlobalKeys = Object.keys(globalThis); globalThis.__basePreRuleSig = $safeSig; } catch(_) {} null;');
      }
      JsEngineWarmReset.injectInitialItems(jsRuntime, initialItems);
      return SandboxInitSnapshot(
        preloadedHtml: resolved.preloadedHtml,
        preloadedUrl: resolved.preloadedUrl,
        preloadedVars: preloadedVars,
        pageParams: nextPageParams,
      );
    }

    final envScript = HikerSandboxKernel.buildEnvironmentScript(
      ruleJson: safeRuleJson,
      pageListJson: pageListJson,
      currentUrlJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(currentUrl)),
      page: page,
      myCateJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(myCate)),
      inputJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(input)),
      keywordJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(keyword)),
      myTypeJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(effectiveMyType)),
      myIndex: myIndex,
      ruleUrlJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(rule.url)),
      defaultUaJson:
          JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(AppHttpClient.defaultUa)),
      myParamsJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(paramsMap)),
      htmlJson:
          JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(resolved.preloadedHtml)),
      varCacheJson:
          JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(preloadedVars)),
      preloadedUrlJson:
          JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(resolved.preloadedUrl)),
    );

    final initEvalRet = jsRuntime.evaluate('$envScript\nnull;');
    if (initEvalRet.isError) {
      debugPrint('[HikerJsEngine] envScript ERROR: ${initEvalRet.stringResult}');
    }

    await HikerShimBridge.injectUniversalShims(jsRuntime, assets: assets);
    await _injectPersistedRuleConfig(
      jsRuntime: jsRuntime,
      rule: rule,
      initialRuleConfig: initialRuleConfig,
      engineRuleConfig: engineRuleConfig,
      persistVariable: persistVariable,
    );

    HikerModuleLoader.inject(
      jsRuntime,
      subPages: subpageRegistry.subPages,
      rawPages: subpageRegistry.rawPages,
      evalPrivateKeys: RuleKeyVaultService.instance.evalPrivateKeys,
    );
    jsRuntime.evaluate('''
      try {
        globalThis.__baseCoreBindings = {
          setResult: globalThis.setResult,
          setPreResult: globalThis.setPreResult,
          setHomeResult: globalThis.setHomeResult,
          getResult: globalThis.getResult,
          clearResult: globalThis.clearResult,
          setError: globalThis.setError,
          getResCode: globalThis.getResCode,
          getCode: globalThis.getCode
        };
      } catch(_) {}
      null;
    ''');

    await executePreRule();
    final coldPreSig = JsCodeSanitizer.sanitizeJsonForJs(
      jsonEncode('${rule.title}|${(rule.preRule ?? '').trim().hashCode}|${(rule.preRule ?? '').trim().length}'),
    );
    jsRuntime.evaluate('try { globalThis.__baseGlobalKeys = Object.keys(globalThis); globalThis.__basePreRuleSig = $coldPreSig; } catch(_) {} null;');
    JsEngineWarmReset.injectInitialItems(jsRuntime, initialItems);

    return SandboxInitSnapshot(
      preloadedHtml: resolved.preloadedHtml,
      preloadedUrl: resolved.preloadedUrl,
      preloadedVars: preloadedVars,
      pageParams: nextPageParams,
    );
  }

  @visibleForTesting
  static Future<({String preloadedHtml, String preloadedUrl})>
      resolveAndPrefetch({
    required HikerRule rule,
    required JsEngineSubpageRegistry subpageRegistry,
    required String currentUrl,
    required int page,
    required String myCate,
    required String? initialHtml,
    bool prefetchUrl = true,
    Duration prefetchWallTimeout = const Duration(seconds: 15),
    Future<String> Function(String url, Map<String, String>? headers)?
        prefetchFetcher,
    Future<String> Function(String url, Map<String, dynamic> options)?
        webViewFallback,
  }) async {
    String defaultCate = '';
    if (rule.classUrl != null && rule.classUrl!.isNotEmpty) {
      final parts = rule.classUrl!.split('@@')[0].split('&');
      if (parts.isNotEmpty) defaultCate = parts[0].trim();
    }
    final effectiveCategory = myCate.isNotEmpty ? myCate : defaultCate;

    String fetchUrl = HikerUrlResolver.resolveHikerUrl(
      currentUrl,
      page: page,
      category: effectiveCategory,
      defaultCategory: defaultCate,
    );

    if (fetchUrl.startsWith('hiker://page/')) {
      final subPath = fetchUrl
          .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
          .split('?')[0]
          .split('#')[0]
          .trim();
      final subPageInfo = subpageRegistry.getSubPage(subPath);
      String inheritedUrl = (subPageInfo != null &&
              subPageInfo['url'] != null &&
              subPageInfo['url'].toString().startsWith('http'))
          ? subPageInfo['url'].toString()
          : rule.url;
      if (inheritedUrl.contains('##')) {
        for (final p in inheritedUrl.split('##')) {
          if (p.startsWith('http://') || p.startsWith('https://')) {
            inheritedUrl = p;
            break;
          }
        }
      }
      if (inheritedUrl.startsWith('http://') ||
          inheritedUrl.startsWith('https://')) {
        fetchUrl = inheritedUrl;
      }
    }

    String preloadedHtml = '';
    if (initialHtml != null && initialHtml.isNotEmpty) {
      preloadedHtml = initialHtml;
    } else if (prefetchUrl &&
        (fetchUrl.startsWith('http://') || fetchUrl.startsWith('https://')) &&
        !_shouldSkipSpeculativePrefetch(rule, fetchUrl)) {
      final headers = rule.ua != null && rule.ua!.isNotEmpty
          ? <String, String>{'User-Agent': rule.ua!}
          : null;
      try {
        final fetchFuture = prefetchFetcher != null
            ? prefetchFetcher(fetchUrl, headers)
            : HikerHttpExecutor.instance.executeFetch(
                rawUrl: fetchUrl,
                headers: headers,
                fallbackUa: rule.ua,
                ruleTitle: rule.title,
                timeoutMs: 12000,
              );
        preloadedHtml = await fetchFuture.timeout(
          prefetchWallTimeout,
          onTimeout: () {
            debugPrint(
              '[HikerJsEngine] 预取网页超时（${prefetchWallTimeout.inSeconds}s 上限已降级跳过）: $fetchUrl',
            );
            return '';
          },
        );
        // 预取阶段不做无头 WebView 兜底：预取只是优化，避免 base origin 403 触发整页 WebView 流量
      } catch (e) {
        debugPrint('[HikerJsEngine] 预取网页失败或脱网: $e');
      }
    }
    return (preloadedHtml: preloadedHtml, preloadedUrl: fetchUrl);
  }

  /// 动态 `hiker://empty##https://host/##fypage` 规则若基础 URL 只是站点根路径，
  /// 且 find_rule/preRule 不直接依赖预置 html 变量，则跳过无意义的根路径预取（如 missav 根路径 403）。
  static bool _shouldSkipSpeculativePrefetch(HikerRule rule, String fetchUrl) {
    final rawRuleUrl = rule.url.trim();
    if (!rawRuleUrl.toLowerCase().startsWith('hiker://empty##')) return false;
    final uri = Uri.tryParse(fetchUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return false;
    }
    final path = uri.path.trim();
    if ((path.isNotEmpty && path != '/') || uri.hasQuery) return false;
    final code = '${rule.findRule ?? ''}\n${rule.preRule ?? ''}';
    final usesPreloadedHtml =
        RegExp(r'(?<![A-Za-z0-9_])html(?![A-Za-z0-9_])').hasMatch(code);
    return !usesPreloadedHtml;
  }

  static Future<void> _injectPersistedRuleConfig({
    required JavascriptRuntime jsRuntime,
    required HikerRule rule,
    required Map<String, dynamic>? initialRuleConfig,
    required Map<String, dynamic>? engineRuleConfig,
    required Future<void> Function(String key, String? value)? persistVariable,
    bool isWarmReuse = false,
  }) async {
    try {
      final persistedConfig = initialRuleConfig ??
          engineRuleConfig ??
          (persistVariable == null && rule.title.isNotEmpty
              ? await AppDatabase.instance.getRuleConfig(rule.title)
              : null);
      if (persistedConfig != null && persistedConfig.isNotEmpty) {
        final cfgObj = jsonEncode(persistedConfig);
        final mergeExpr = isWarmReuse
            ? 'Object.assign({}, global.config || {}, $cfgObj)'
            : 'Object.assign({}, $cfgObj, global.config || {})';
        jsRuntime.evaluate('''
          global.config = $mergeExpr;
          window.config = global.config;
          null;
        ''');
      }
    } catch (_) {}
  }
}
