import 'dart:collection';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../bridge/js_code_sanitizer.dart';
import 'module_loader/module_eval_guard_script.dart';
import 'module_loader/module_loader_prelude_script.dart';
import 'module_loader/module_resolver_api_script.dart';
import 'module_loader/rule_dependency_history_script.dart';

/// 海阔视界模块加载器与动态求值中枢 (HikerModuleLoader)
///
/// 专职负责：
/// 1. 挂载 $.require / require 通用模块加载机制（CommonJS, Proxy 弹性代理兜底）；
/// 2. 挂载 evalPrivateJS 私钥矩阵动态解密执行机制；
/// 3. 挂载 $.extend, $.setLib, $.setRoot 核心工具函数；
/// 4. 通过已清洗代码 LRU 缓存避免重复全量正则扫描。
class HikerModuleLoader {
  static const int _maxSanitizeCache = 128;
  static final LinkedHashMap<String, String> _sanitizedCache =
      LinkedHashMap<String, String>();

  static String _sanitizePageCode(String code) {
    final cached = _sanitizedCache.remove(code);
    if (cached != null) {
      _sanitizedCache[code] = cached;
      return cached;
    }
    final sanitized = JsCodeSanitizer.sanitizeCodeBeforeEval(
      JsCodeSanitizer.healDestructuringArrowFunctions(
        JsCodeSanitizer.safeNormalizeDeclarations(code),
      ),
    );
    if (_sanitizedCache.length >= _maxSanitizeCache) {
      _sanitizedCache.remove(_sanitizedCache.keys.first);
    }
    _sanitizedCache[code] = sanitized;
    return sanitized;
  }

  /// 注入模块加载器脚本至 QuickJS 运行时
  static void inject(
    JavascriptRuntime jsRuntime, {
    required Map<String, String> subPages,
    required Map<String, dynamic> rawPages,
    required List<String> evalPrivateKeys,
  }) {
    final sanitizedSubPages = subPages.map(
      (k, v) => MapEntry(k, _sanitizePageCode(v)),
    );
    final sanitizedRawPages = rawPages.map((k, v) {
      if (v is Map) {
        final mod = Map<String, dynamic>.from(v);
        if (mod['rule'] is String) {
          mod['rule'] = _sanitizePageCode(mod['rule'] as String);
        }
        return MapEntry(k, mod);
      }
      return MapEntry(k, v);
    });

    final subPagesJson = _sanitizeJsonForJs(jsonEncode(sanitizedSubPages));
    final rawPagesJson = _sanitizeJsonForJs(jsonEncode(sanitizedRawPages));
    final dynamicVaultKeysJson = jsonEncode(evalPrivateKeys);

    final moduleLoaderScript = [
      ModuleLoaderPreludeScript.build(
        subPagesJson: subPagesJson,
        rawPagesJson: rawPagesJson,
        dynamicVaultKeysJson: dynamicVaultKeysJson,
      ),
      RuleDependencyHistoryScript.build(),
      ModuleEvalGuardScript.build(),
      ModuleResolverApiScript.build(),
      'null;',
    ].join('\n');

    final evalRet = jsRuntime.evaluate(moduleLoaderScript);
    if (evalRet.isError) {
      debugPrint(
          '[HikerModuleLoader] _injectModuleLoader ERROR: ${evalRet.stringResult}');
    }
  }

  static String _sanitizeJsonForJs(String jsonStr) {
    return jsonStr
        .replaceAll(r'\', r'\\')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029')
        .replaceAll('"', r'\"');
  }
}
