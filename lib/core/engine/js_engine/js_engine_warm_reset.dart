import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule_item.dart';
import '../../market/rule_key_vault_service.dart';
import '../bridge/js_code_sanitizer.dart';

/// QuickJS 温启动沙箱重置与初始列表条目注入助手
class JsEngineWarmReset {
  JsEngineWarmReset._();

  static void applyWarmReset({
    required JavascriptRuntime jsRuntime,
    required String safeRuleJson,
    required String pageListJson,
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
    final vaultKeysJson = jsonEncode(RuleKeyVaultService.instance.evalPrivateKeys);
    final res = jsRuntime.evaluate('''
      (function(g) {
        g.__dynamicEvalPrivateKeys = $vaultKeysJson;
        if (Array.isArray(g.__baseGlobalKeys)) {
          var baseSet = Object.create(null);
          for (var bi = 0; bi < g.__baseGlobalKeys.length; bi++) baseSet[g.__baseGlobalKeys[bi]] = true;
          var curKeys = Object.keys(g);
          for (var ci = 0; ci < curKeys.length; ci++) {
            var ck = curKeys[ci];
            if (!baseSet[ck] && ck !== '__baseGlobalKeys' && ck !== '__baseCoreBindings') {
              try { delete g[ck]; } catch (_) {}
            }
          }
        }
        g.MY_RULE = $safeRuleJson;
        try { g.MY_RULE.pageList = JSON.parse($pageListJson); } catch (_) { g.MY_RULE.pageList = []; }
        g.MY_RULE.pages = g.MY_RULE.pageList;
        MY_RULE = g.MY_RULE;
        if (typeof g.__syncRuleDynamicBindings === 'function') g.__syncRuleDynamicBindings(g.MY_RULE);
        if (g.__baseCoreBindings && typeof g.__baseCoreBindings === 'object') {
          for (var bk in g.__baseCoreBindings) {
            if (Object.prototype.hasOwnProperty.call(g.__baseCoreBindings, bk) &&
                typeof g.__baseCoreBindings[bk] === 'function') {
              g[bk] = g.__baseCoreBindings[bk];
              if (typeof window !== 'undefined') window[bk] = g.__baseCoreBindings[bk];
            }
          }
          if (typeof g.setResult === 'function') setResult = g.setResult;
          if (typeof g.setPreResult === 'function') setPreResult = g.setPreResult;
          if (typeof g.setHomeResult === 'function') setHomeResult = g.setHomeResult;
          if (typeof g.getResult === 'function') getResult = g.getResult;
          if (typeof g.clearResult === 'function') clearResult = g.clearResult;
          if (typeof g.setError === 'function') setError = g.setError;
          if (typeof g.getResCode === 'function') getResCode = g.getResCode;
          if (typeof g.getCode === 'function') getCode = g.getCode;
        }
        try {
          if (g.__hikerJavaEnhanced && typeof HikerCoreShim !== 'undefined') {
            if (g.__nativeNsResolver && typeof g.__nativeNsResolver.invalidate === 'function') {
              g.__nativeNsResolver.invalidate();
            }
            HikerCoreShim.attachJavaCapabilityBridge(g);
          }
        } catch (_) {}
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
        g.MY_KEYWORD = $kwJson; g.KEYWORD = g.MY_KEYWORD;
        g.KEY = (g.MY_TYPE === 'search') ? $kwJson : g.input;
        g.MY_PARAMS = $paramsJson;
        g.html = $htmlJson;
        g.__preloadedUrl = $preUrlJson;
        g.d = []; g.d_ = [];
        g.__lazyResCache = {};
        g.__hasSetResult = false;
        g.__hasPreResult = false;
        g.__uiActions = [];
        g.__moduleCache = {};
        delete g.__HK_ITEMS__;
        MY_URL = g.MY_URL;
        MY_PAGE = g.MY_PAGE;
        MY_CATE = g.MY_CATE;
        MY_INDEX = g.MY_INDEX;
        MY_TYPE = g.MY_TYPE;
        input = g.input;
        MY_KEYWORD = g.MY_KEYWORD; KEYWORD = g.KEYWORD;
        KEY = g.KEY;
        MY_PARAMS = g.MY_PARAMS;
        html = g.html;
      })(typeof globalThis !== 'undefined' ? globalThis : this);
      null;
    ''');
    if (res.isError) {
      debugPrint('[HikerJsEngine] warmReset ERROR: ${res.stringResult}');
    }
  }

  static void injectInitialItems(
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
        null;
      ''');
    } catch (e) {
      debugPrint('[HikerJsEngine] 注入初始条目上下文失败: $e');
    }
  }
}
