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
import '../sandbox/hiker_module_loader.dart';
import '../sandbox/hiker_sandbox_kernel.dart';
import '../sandbox/hiker_shim_bridge.dart';
import '../sandbox/hiker_storage_bridge.dart';
import 'js_engine_runtime_factory.dart';
import 'js_engine_subpages.dart';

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
    required ({String crypto, String shims, String template})? assets,
    required void Function(Map<String, String> preloadedVars) registerChannels,
    required Future<void> Function() executePreRule,
    bool isWarmReuse = false,
    List<String> removedVarKeys = const <String>[],
    bool prefetchUrl = true,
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

    final resolved = await _resolveAndPrefetch(
      rule: rule,
      subpageRegistry: subpageRegistry,
      currentUrl: currentUrl,
      page: page,
      myCate: myCate,
      initialHtml: initialHtml,
      prefetchUrl: prefetchUrl,
    );

    if (!isWarmReuse) {
      jsRuntime.evaluate(HikerSandboxKernel.buildMicroKernelScript());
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

    if (isWarmReuse) {
      final deltaVars = initialVariables ?? preloadedVars;
      _applyWarmReset(
        jsRuntime: jsRuntime,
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
      _injectInitialItems(jsRuntime, initialItems);
      return SandboxInitSnapshot(
        preloadedHtml: resolved.preloadedHtml,
        preloadedUrl: resolved.preloadedUrl,
        preloadedVars: preloadedVars,
        pageParams: nextPageParams,
      );
    }

    final envScript = HikerSandboxKernel.buildEnvironmentScript(
      ruleJson: JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(safeRuleMap)),
      pageListJson: JsCodeSanitizer.sanitizeJsonForJs(
          jsonEncode(jsonEncode(subpageRegistry.parsedPageList))),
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

    final initEvalRet = jsRuntime.evaluate(envScript);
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
    jsRuntime.evaluate('try { globalThis.__baseGlobalKeys = Object.keys(globalThis); } catch(_) {}');

    await executePreRule();
    _injectInitialItems(jsRuntime, initialItems);

    return SandboxInitSnapshot(
      preloadedHtml: resolved.preloadedHtml,
      preloadedUrl: resolved.preloadedUrl,
      preloadedVars: preloadedVars,
      pageParams: nextPageParams,
    );
  }

  static Future<({String preloadedHtml, String preloadedUrl})>
      _resolveAndPrefetch({
    required HikerRule rule,
    required JsEngineSubpageRegistry subpageRegistry,
    required String currentUrl,
    required int page,
    required String myCate,
    required String? initialHtml,
    bool prefetchUrl = true,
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
        (fetchUrl.startsWith('http://') || fetchUrl.startsWith('https://'))) {
      try {
        preloadedHtml = await AppHttpClient.instance.fetchText(
          fetchUrl,
          headers: rule.ua != null && rule.ua!.isNotEmpty
              ? {'User-Agent': rule.ua!}
              : null,
          timeoutMs: 12000,
        );
      } catch (e) {
        debugPrint('[HikerJsEngine] 预取网页失败或脱网: $e');
      }
    }
    return (preloadedHtml: preloadedHtml, preloadedUrl: fetchUrl);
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
        ''');
      }
    } catch (_) {}
  }

  static void _applyWarmReset({
    required JavascriptRuntime jsRuntime,
    required String currentUrl,
    required int page,
    required String myCate,
    required String input,
    required String keyword,
    required String myType,
    required int? myIndex,
    required Map<String, dynamic> paramsMap,
    required String preloadedHtml,
    required String preloadedUrl,
    required Map<String, String> deltaVars,
    required List<String> removedVarKeys,
  }) {
    final varsJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(deltaVars));
    final removedJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(removedVarKeys));
    final urlJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(currentUrl));
    final cateJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(myCate));
    final inputJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(input));
    final kwJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(keyword));
    final typeJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(myType));
    final paramsJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(paramsMap));
    final htmlJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(preloadedHtml));
    final preUrlJson = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(preloadedUrl));
    final res = jsRuntime.evaluate('''
      (function(g) {
        g.__varCache = g.__varCache || {};
        var delta = $varsJson;
        for (var k in delta) {
          if (Object.prototype.hasOwnProperty.call(delta, k)) g.__varCache[k] = delta[k];
        }
        var rm = $removedJson;
        var rPrefix = (g.MY_RULE && g.MY_RULE.title) ? (g.MY_RULE.title + '@') : '';
        for (var i = 0; i < rm.length; i++) {
          var rk = rm[i];
          delete g.__varCache[rk];
          if (rPrefix && rk.indexOf(rPrefix) === 0) {
            delete g.__varCache[rk.substring(rPrefix.length)];
          } else if (rPrefix && rk.indexOf('@') === -1) {
            delete g.__varCache[rPrefix + rk];
          }
        }
        g.MY_URL = $urlJson;
        g.MY_PAGE = $page;
        g.MY_CATE = $cateJson;
        g.MY_INDEX = ${myIndex ?? 'null'};
        g.MY_TYPE = $typeJson;
        g.input = $inputJson;
        g.KEY = (g.MY_TYPE === 'search') ? $kwJson : g.input;
        g.MY_PARAMS = $paramsJson;
        g.html = $htmlJson;
        g.__preloadedUrl = $preUrlJson;
        g.d = [];
        g.__hasSetResult = false;
        g.__uiActions = [];
        g.__moduleCache = {};
        delete g.__HK_ITEMS__;
        if ($typeJson === 'search' && Array.isArray(g.__baseGlobalKeys)) {
          var baseSet = Object.create(null);
          for (var bi = 0; bi < g.__baseGlobalKeys.length; bi++) baseSet[g.__baseGlobalKeys[bi]] = true;
          var curKeys = Object.keys(g);
          for (var ci = 0; ci < curKeys.length; ci++) {
            var ck = curKeys[ci];
            if (!baseSet[ck]) { try { delete g[ck]; } catch (_) {} }
          }
        }
        MY_URL = g.MY_URL;
        MY_PAGE = g.MY_PAGE;
        MY_CATE = g.MY_CATE;
        MY_INDEX = g.MY_INDEX;
        MY_TYPE = g.MY_TYPE;
        input = g.input;
        KEY = g.KEY;
        MY_PARAMS = g.MY_PARAMS;
        html = g.html;
      })(typeof globalThis !== 'undefined' ? globalThis : this);
    ''');
    if (res.isError) {
      debugPrint('[HikerJsEngine] warmReset ERROR: ${res.stringResult}');
    }
  }

  static void _injectInitialItems(
    JavascriptRuntime jsRuntime,
    List<RuleItem>? initialItems,
  ) {
    if (initialItems == null || initialItems.isEmpty) return;
    try {
      final itemsJson = JsCodeSanitizer.sanitizeJsonForJs(
        jsonEncode(initialItems.map((e) => e.toJson()).toList()),
      );
      jsRuntime.evaluate('''
        try {
          var __injectedItems = $itemsJson;
          global.__HK_ITEMS__ = __injectedItems;
          if (!Array.isArray(global.d) || global.d.length === 0) {
            global.d = __injectedItems.slice();
          }
        } catch (_) {}
      ''');
    } catch (e) {
      debugPrint('[HikerJsEngine] 注入初始条目上下文失败: $e');
    }
  }
}
