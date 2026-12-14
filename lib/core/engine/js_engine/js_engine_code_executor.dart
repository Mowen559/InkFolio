import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../bridge/js_code_sanitizer.dart';
import '../sandbox/hiker_selector_executor.dart';
import 'js_engine_runtime_factory.dart';

/// QuickJS 规则脚本与 preRule 执行调度器
class JsEngineCodeExecutor {
  JsEngineCodeExecutor._();

  static Future<bool> executePreRule({
    required JavascriptRuntime jsRuntime,
    required HikerRule rule,
    required bool preRuleExecuted,
    bool force = false,
  }) async {
    if (preRuleExecuted && !force) return true;
    if (rule.preRule == null || rule.preRule!.trim().isEmpty) return true;

    final preCode = JsCodeSanitizer.cleanJsCodePrefix(rule.preRule!);
    if (preCode.isEmpty) return true;

    try {
      final sanitized = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(preCode));
      jsRuntime.evaluate('''
        global.__preRuleSource = $sanitized;
        try {
          (0, eval)($sanitized);
        } catch(e) {
          try {
            var errMsg = (e && (e.stack || e.message)) ? (e.stack || e.message) : String(e);
            sendMessage('__native_log', 'preRule 执行异常: ' + errMsg);
          } catch(_) {}
        }
        null;
      ''');
      return true;
    } catch (e) {
      debugPrint('[HikerJsEngine] preRule 执行异常: $e');
      return preRuleExecuted;
    }
  }

  static Future<List<RuleItem>> executeCode({
    required JavascriptRuntime jsRuntime,
    required HikerRule rule,
    required String rawCode,
    required String preloadedHtml,
    required String preloadedUrl,
    required List<Map<String, String>> parsedPageList,
    required List<RuleItem> resultItems,
    required Completer<List<RuleItem>> Function() resetResultCompleter,
    required void Function() clearCollectedUiActions,
    required bool Function()? isCancelled,
    bool fromAction = false,
  }) async {
    final codeStr = rawCode.trim();
    if (HikerSelectorExecutor.isSelectorRule(codeStr)) {
      return await HikerSelectorExecutor(
        rule: rule,
        preloadedHtml: preloadedHtml,
        preloadedUrl: preloadedUrl,
        jsRuntime: jsRuntime,
      ).execute(codeStr);
    }

    var code = JsCodeSanitizer.cleanJsCodePrefix(codeStr);
    if (code.isEmpty) return [];

    resultItems.clear();
    clearCollectedUiActions();
    final completer = resetResultCompleter();

    JsEngineRuntimeFactory.clearModuleCaches(jsRuntime);
    code = JsCodeSanitizer.healParameterRedefinitions(code);
    code = JsCodeSanitizer.sanitizeCodeBeforeEval(code);
    if (code.isEmpty) return [];

    final encodedCode = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(code));
    final bool hasTopReturn = JsCodeSanitizer.hasTopLevelReturn(code);
    final String evalExpr = hasTopReturn
        ? '(function() {\n$code\n})()'
        : 'eval.call(global, __hkSrc)';

    final fallbackPageListJson =
        JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(jsonEncode(parsedPageList)));

    try {
      final evalRet = jsRuntime.evaluate(_buildEvalWrapper(
        evalExpr: evalExpr,
        encodedSource: hasTopReturn ? 'null' : encodedCode,
        fallbackPageListJson: fallbackPageListJson,
        fromAction: fromAction,
      ));

      if (evalRet.isError) {
        final rawErr = evalRet.stringResult.trim().isNotEmpty
            ? evalRet.stringResult.trim()
            : '脚本编译或执行异常';
        final lineCtx = formatSourceLineContext(code, stackOrError: rawErr);
        final errText = lineCtx.isNotEmpty ? '$rawErr\n$lineCtx' : rawErr;
        debugPrint('[HikerJsEngine][${rule.title}] EVAL ERROR: $errText');
        if (resultItems.isEmpty) {
          resultItems.add(RuleItem(
            title: '⚠️ 规则执行异常',
            colType: ArticleColType.longText,
            desc: errText.length > 600
                ? '${errText.substring(0, 600)}...'
                : errText,
            url: 'hiker://empty',
          ));
        }
        if (!completer.isCompleted) {
          completer.complete(resultItems);
        }
      }

      if (isCancelled?.call() ?? false) return [];
      final alreadyCompleted = completer.isCompleted;
      await completer.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => resultItems,
      );

      if (resultItems.any((it) => it.title.startsWith('⚠️'))) {
        debugPrint('[HikerJsEngine][${rule.title}] 异常脚本摘要: ${_safeCodePreview(code)}');
        final lines = code.split('\n');
        if (lines.length >= 15) {
          final slice = [for (int i = 18; i < lines.length && i < 36; i++) 'L${i + 1}: ${lines[i].trim()}'].join(' | ');
          debugPrint('[HikerJsEngine][${rule.title}] 异常行上下文: $slice');
        }
      }

      if (!alreadyCompleted) {
        await Future.delayed(const Duration(milliseconds: 10));
      }
      return List<RuleItem>.from(resultItems);
    } catch (e) {
      debugPrint('[HikerJsEngine][${rule.title}] executeCode 捕获顶层异常: $e');
      return resultItems;
    }
  }

  static String _safeCodePreview(String code) {
    final singleLine = code.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.contains('evalPrivate') ||
        RegExp(r'(?:PRIVATE_JS_KEY|getSecret|CryptoJS|aesDecode)', caseSensitive: false)
            .hasMatch(singleLine)) {
      return '[sanitized-sensitive-script]';
    }
    final masked = singleLine
        .replaceAll(RegExp(r'[A-Za-z0-9+/]{28,}={0,2}'), '***')
        .replaceAll(RegExp(r'\b[0-9a-fA-F]{16,64}\b'), '***');
    return masked.length > 100 ? '${masked.substring(0, 100)}...' : masked;
  }

  /// 提取异常行前后源码上下文切片（仅在异常发生时按需调用，正常执行零开销）
  @visibleForTesting
  static String formatSourceLineContext(
    String source, {
    int? lineNumber,
    String? stackOrError,
    int radius = 2,
  }) {
    if (source.isEmpty) return '';
    int? targetLine = (lineNumber != null && lineNumber > 0) ? lineNumber : null;
    if (targetLine == null && stackOrError != null && stackOrError.isNotEmpty) {
      final match = RegExp(r':(\d+)(?::\d+)?').firstMatch(stackOrError);
      if (match != null) {
        targetLine = int.tryParse(match.group(1) ?? '');
      }
    }
    if (targetLine == null || targetLine <= 0) return '';

    final lines = source.split('\n');
    if (targetLine > lines.length) return '';

    final start = (targetLine - 1 - radius).clamp(0, lines.length - 1);
    final end = (targetLine - 1 + radius).clamp(0, lines.length - 1);
    final buf = StringBuffer('[异常行上下文 L$targetLine]');
    for (int i = start; i <= end; i++) {
      final lineNo = i + 1;
      final marker = lineNo == targetLine ? '>>' : '  ';
      final raw = lines[i].replaceAll('\r', '');
      final clipped = raw.length > 160 ? '${raw.substring(0, 160)}...' : raw;
      buf.write('\n$marker $lineNo | $clipped');
    }
    return buf.toString();
  }

  static String _buildEvalWrapper({
    required String evalExpr,
    required String encodedSource,
    required String fallbackPageListJson,
    required bool fromAction,
  }) {
    return '''
      (function(global) {
        if (typeof global.setResult !== 'function') {
          global.setResult = function(data) {
            global.__hasSetResult = true;
            global.d = Array.isArray(data) ? data : [data];
            sendMessage('__postResult', JSON.stringify(global.__hasPreResult ? { __afterPreResult: true, items: global.d } : global.d));
          };
        }
        if (typeof global.setPreResult !== 'function') {
          global.setPreResult = function(data) {
            global.__hasPreResult = true;
            global.d_ = Array.isArray(data) ? data : [data];
            sendMessage('__postResult', JSON.stringify({ __preResult: true, items: global.d_ }));
          };
        }
        if (typeof global.setHomeResult !== 'function') global.setHomeResult = global.setResult;
        var setResult = global.setResult;
        var setPreResult = global.setPreResult;
        var setHomeResult = global.setHomeResult;
        if (typeof window !== 'undefined') {
          window.setResult = global.setResult;
          window.setPreResult = global.setPreResult;
          window.setHomeResult = global.setHomeResult;
        }
        var setPageParams = global.setPageParams || function() {};
        var getPageParams = global.getPageParams || function(k, d) { return d; };
        var setPageTitle = global.setPageTitle || function() {};
        var setPagePicUrl = global.setPagePicUrl || function() {};
        var back = global.back || function(refresh) {
          sendMessage('__native_back', JSON.stringify({ refresh: !!refresh }));
        };
        var refreshPage = global.refreshPage || function(isEmpty) {
          sendMessage('__native_refreshPage', JSON.stringify({ isEmpty: !!isEmpty }));
        };

        try {
          var g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
          if (!g.MY_RULE || typeof g.MY_RULE !== 'object') g.MY_RULE = {};
          if (!Array.isArray(g.MY_RULE.pageList) || g.MY_RULE.pageList.length === 0) {
            try {
              var __fbList = JSON.parse($fallbackPageListJson);
              g.MY_RULE.pageList = Array.isArray(__fbList) ? __fbList : [];
            } catch (_) {
              if (!Array.isArray(g.MY_RULE.pageList)) g.MY_RULE.pageList = [];
            }
          }
          if (!Array.isArray(g.MY_RULE.pages)) g.MY_RULE.pages = g.MY_RULE.pageList;
          global.MY_RULE = g.MY_RULE;

          if (!g.MY_TYPE) g.MY_TYPE = 'home';
          if (typeof g.KEY === 'undefined') {
            g.KEY = (typeof g.input !== 'undefined') ? g.input : '';
          }
          if (typeof g.MY_URL === 'undefined') g.MY_URL = '';
          if (typeof g.MY_PAGE === 'undefined') g.MY_PAGE = 1;
          if (typeof g.MY_HOME === 'undefined') g.MY_HOME = '';
          if (typeof g.input === 'undefined') g.input = '';
          g.params = (typeof g.MY_PARAMS !== 'undefined') ? g.MY_PARAMS : {};

          global.__hasSetResult = false;
          global.__hasPreResult = false;
          global.__depRecoveryAttempted = false;
          global.d_ = [];
          global.__uiActions = [];
          d = [];

          var __hkSrc = $encodedSource;
          var __runEval = function() {
            var r = $evalExpr;
            if (typeof r === 'function') {
              try { r = r(); } catch (_) {}
            }
            return r;
          };
          var __ret;
          try {
            __ret = __runEval();
          } catch (__firstErr) {
            var __errStr = (__firstErr && __firstErr.message) ? String(__firstErr.message) : String(__firstErr || '');
            var __refM = __errStr.match(/['"]?([A-Za-z_\x24][A-Za-z0-9_\x24]*)['"]?\\s+is not defined/);
            if (__refM && __refM[1] && !global.__depRecoveryAttempted &&
                typeof global.__getRuleTopRequires === 'function' && typeof global.require === 'function') {
              var __missId = __refM[1];
              var __hasLocalDecl = new RegExp('\\\\b(?:function|var|let|const|class)\\\\s+' + __missId + '\\\\b').test(__hkSrc);
              var __isFnCall = new RegExp('\\\\b' + __missId + '\\\\s*\\\\(').test(__hkSrc);
              var __deps = (!__hasLocalDecl && __isFnCall) ? global.__getRuleTopRequires() : [];
              if (Array.isArray(__deps) && __deps.length > 0) {
                global.__depRecoveryAttempted = true;
                for (var __di = 0; __di < __deps.length; __di++) {
                  try {
                    if (global.__moduleCache) delete global.__moduleCache[__deps[__di]];
                    global.require(__deps[__di]);
                  } catch (_) {}
                }
                global.__hasSetResult = false;
                global.__hasPreResult = false;
                global.d_ = [];
                global.__uiActions = [];
                d = [];
                __ret = __runEval();
              } else {
                throw __firstErr;
              }
            } else {
              throw __firstErr;
            }
          }
          sendMessage('__native_log', '__ret 求值完成: 类型=' + typeof __ret + ', 值=' + String(__ret));

          if (global.__hasSetResult) {
            return;
          }

          // 核心对齐：如果 __ret 为 HikerUrlBuilder（具有 __hikerUrl 或 actions 链），自动解包为其 DSL 序列化字符串
          if (__ret && typeof __ret === 'object' && (__ret.__hikerUrl || (Array.isArray(__ret.actions) && typeof __ret.url === 'string')) && typeof __ret.toString === 'function') {
            try {
              __ret = String(__ret.toString());
            } catch (_) {}
          }

          var usePageItems = !$fromAction || global.__uiActions.length === 0;
          if (Array.isArray(__ret) && __ret.length > 0) {
            setResult(__ret);
          } else if (usePageItems && Array.isArray(d) && d.length > 0) {
            setResult(d);
          } else if (usePageItems && Array.isArray(global.d) && global.d.length > 0) {
            setResult(global.d);
          } else if (__ret && typeof __ret === 'object' && ((Array.isArray(__ret.urls) && __ret.urls.length > 0) ||
              ($fromAction && typeof __ret.url === 'string' && __ret.headers))) {
            var __payloadStr = JSON.stringify(__ret);
            setResult([{ title: __payloadStr, url: __payloadStr, col_type: 'text_1' }]);
          } else if (__ret && typeof __ret === 'object' && (Array.isArray(__ret.data) || Array.isArray(__ret.list) || __ret.title || __ret.url)) {
            setResult(__ret);
          } else if (typeof __ret === 'string' && __ret.length > 0 && __ret.trim() !== 'hiker://empty') {
            setResult([{ title: __ret, url: __ret, col_type: 'text_1' }]);
          } else {
            sendMessage('__postResult', '[]');
          }
        } catch(e) {
          try {
            var errMsg = (e && (e.message || (typeof e === 'string' ? e : ''))) || String(e || '脚本执行异常');
            var errStack = (e && e.stack) ? ('\\n' + String(e.stack).slice(0, 600)) : '';
            var lineNum = (e && e.lineNumber) ? Number(e.lineNumber) : 0;
            if (!lineNum && errStack) {
              var m = errStack.match(/:(\\d+)(?::\\d+)?/);
              if (m) lineNum = Number(m[1]) || 0;
            }
            var lineCtx = '';
            if (typeof __hkSrc === 'string' && lineNum > 0) {
              var srcLines = __hkSrc.split('\\n');
              if (lineNum <= srcLines.length) {
                var sIdx = Math.max(0, lineNum - 3);
                var eIdx = Math.min(srcLines.length - 1, lineNum + 1);
                var out = ['[异常行上下文 L' + lineNum + ']'];
                for (var li = sIdx; li <= eIdx; li++) {
                  var ln = li + 1;
                  var rawLine = String(srcLines[li] || '').replace(/\\r/g, '');
                  if (rawLine.length > 160) rawLine = rawLine.slice(0, 160) + '...';
                  out.push((ln === lineNum ? '>> ' : '   ') + ln + ' | ' + rawLine);
                }
                lineCtx = '\\n' + out.join('\\n');
              }
            }
            var errDesc = lineNum > 0 ? ('位置: 第 ' + lineNum + ' 行') : '请检查网络连接或规则脚本';
            var modDiag = '';
            if (global.__moduleEvalErrors && typeof global.__moduleEvalErrors === 'object') {
              var mk = Object.keys(global.__moduleEvalErrors);
              if (mk.length > 0) {
                var items = [];
                for (var mi = 0; mi < Math.min(3, mk.length); mi++) {
                  items.push(mk[mi] + ' => ' + String(global.__moduleEvalErrors[mk[mi]] || ''));
                }
                modDiag = '\\n[模块初始化异常摘要]\\n' + items.join('\\n');
              }
            }
            sendMessage('__native_log', '执行报错: ' + errMsg + errStack + lineCtx + modDiag);
            setResult([{
              title: '⚠️ 规则执行异常: ' + errMsg,
              col_type: 'long_text',
              desc: errDesc + errStack + lineCtx + modDiag
            }]);
          } catch(_) {}
        }
      })(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this));
    ''';
  }
}
