import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../bridge/js_code_sanitizer.dart';

/// 海阔视界模块加载器与动态求值中枢 (HikerModuleLoader)
///
/// 专职负责：
/// 1. 挂载 $.require / require 通用模块加载机制（CommonJS, Proxy 弹性代理兜底）；
/// 2. 挂载 evalPrivateJS 私钥矩阵动态解密执行机制；
/// 3. 挂载 $.extend, $.setLib, $.setRoot 核心工具函数；
/// 4. 彻底防止循环依赖递归栈溢出。
class HikerModuleLoader {
  /// 注入模块加载器脚本至 QuickJS 运行时
  static void inject(
    JavascriptRuntime jsRuntime, {
    required Map<String, String> subPages,
    required Map<String, dynamic> rawPages,
    required List<String> evalPrivateKeys,
  }) {
    final sanitizedSubPages = subPages.map(
      (k, v) => MapEntry(
        k,
        JsCodeSanitizer.sanitizeCodeBeforeEval(
          JsCodeSanitizer.healDestructuringArrowFunctions(
            JsCodeSanitizer.safeNormalizeDeclarations(v),
          ),
        ),
      ),
    );
    final sanitizedRawPages = rawPages.map((k, v) {
      if (v is Map) {
        final mod = Map<String, dynamic>.from(v);
        if (mod['rule'] is String) {
          mod['rule'] = JsCodeSanitizer.sanitizeCodeBeforeEval(
            JsCodeSanitizer.healDestructuringArrowFunctions(
              JsCodeSanitizer.safeNormalizeDeclarations(mod['rule'] as String),
            ),
          );
        }
        return MapEntry(k, mod);
      }
      return MapEntry(k, v);
    });
    final subPagesJson = _sanitizeJsonForJs(jsonEncode(sanitizedSubPages));
    final rawPagesJson = _sanitizeJsonForJs(jsonEncode(sanitizedRawPages));
    final dynamicVaultKeysJson = jsonEncode(evalPrivateKeys);

    final moduleLoaderScript = '''
      var global = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
      var window = (typeof window !== 'undefined') ? window : global;
      var \$ = (global && global.\$) ? global.\$ : {};
      if (typeof global.log !== 'function') {
        global.log = function(msg) {
          if (typeof print === 'function') { print(msg); }
          else if (typeof console !== 'undefined' && console.log) { console.log(msg); }
        };
      }

      global.getSecret = global.getSecret || function(serviceName) {
        try {
          var str = sendMessage('__native_getSecret', String(serviceName || ''));
          return (str && typeof str === 'string') ? JSON.parse(str) : {};
        } catch(e) {
          return {};
        }
      };
      \$.getSecret = global.getSecret;

      global.evalPrivateJS = global.evalPrivateJS || function(encrypted) {
        if (!encrypted || typeof encrypted !== 'string') return null;

        var vaultKeys = $dynamicVaultKeysJson || [];
        var candidateKeys = [
          typeof getVar === 'function' ? getVar('PRIVATE_JS_KEY') : null,
          typeof getItem === 'function' ? getItem('PRIVATE_JS_KEY') : null,
          (typeof MY_RULE !== 'undefined' && MY_RULE) ? MY_RULE.privateKey : null,
          (typeof KEYS !== 'undefined' && KEYS) ? KEYS : (global.KEYS || null),
          global.__lastSuccessfulEvalPrivateKey
        ].concat(vaultKeys).concat([
          'hk6666666109', '1234567890kkkk', 'Juyue', 'SrcJu', 'Juying2',
          'Jujiexi', 'Jujiexi2', 'findItems', 'expandSearch', '1234567890123456',
          'fysys', 'hikerview', 'HikerView', 'daozhang', 'DaoZhang', 'haijiao',
          'yfree', 'dy2020', 'hdy', 'hiker', 'hiker666', 'hiker888',
          '1234567890', '123456', '88888888', '66666666', '0000000000000000'
        ]);

        var seenKeys = {};
        var decryptedSource = null;

        for (var i = 0; i < candidateKeys.length; i++) {
          var k = candidateKeys[i];
          if (typeof k !== 'string' || !k.trim() || seenKeys[k]) continue;
          seenKeys[k] = true;

          try {
            var source = global.aesDecode(k, encrypted);
            if (source && typeof source === 'string' && source.length > 0) {
              if (/[\\u4e00-\\u9fa5a-zA-Z0-9_\$]/.test(source) && !/[\\u0000-\\u0008\\u000b\\u000c\\u000e-\\u001f]/.test(source.slice(0, 50))) {
                decryptedSource = source;
                global.__lastSuccessfulEvalPrivateKey = k;
                break;
              }
            }
          } catch (_) {}
        }

        if (!decryptedSource) return null;

        var srcToEval = String(decryptedSource);
        var trimmedSrc = srcToEval.trim();
        if (trimmedSrc.indexOf('js:') === 0) {
          srcToEval = trimmedSrc.substring(3);
        }

        srcToEval = srcToEval.replace(/(^|[;\\r\\n])(\\s*)(?:const|let)\\s+([A-Za-z_\\\$][A-Za-z0-9_\\\$]*)\\s*=/g, function(m, p1, p2, varName) {
          return p1 + p2 + 'var ' + varName + ' = global.' + varName + ' = ';
        });

        return eval.call(global, srcToEval);
      };

      \$.evalPrivateJS = global.evalPrivateJS;
      \$.aesEncode = global.aesEncode;
      \$.aesDecode = global.aesDecode;

      global.__subPages = JSON.parse("$subPagesJson");
      global.__rawPagesMap = JSON.parse("$rawPagesJson");
      global.__moduleCache = {};

      var _requireDepth = 0;

      function propagateExportsToParent(exported, parentExports, parentModule, isInlineRequire) {
        if (!exported) return;
        if (typeof exported === 'function') {
          if (isInlineRequire && parentModule && parentModule.exports && typeof parentModule.exports === 'object' && Object.keys(parentModule.exports).length === 0) {
            parentModule.exports = exported;
          }
          return;
        }
        if (typeof exported === 'object' && Object.keys(exported).length > 0) {
          if (parentExports && typeof parentExports === 'object' && isInlineRequire) {
            Object.assign(parentExports, exported);
          }
          if (isInlineRequire && parentModule && parentModule.exports && typeof parentModule.exports === 'object' && Object.keys(parentModule.exports).length === 0) {
            parentModule.exports = exported;
          }
        }
      }

      function _requireInContext(path, options, isInlineRequire) {
        if (!path) return function() { return []; };

        var pathStr = String(path || '');
        log('[require call] ' + pathStr);
        if (pathStr === 'hiker://assets/crypto-java.js' && global.CryptoUtil) {
          return global.CryptoUtil;
        }
        var cleanPath = pathStr;
        if (cleanPath.indexOf('http://') !== 0 && cleanPath.indexOf('https://') !== 0 && cleanPath.indexOf('hiker://') !== 0 && cleanPath.indexOf('file://') !== 0) {
          var juBase = (global.config && (global.config.聚阅 || global.config.依赖)) ||
                       (typeof global.getPublicItem === 'function' ? global.getPublicItem('聚阅', '') : '') ||
                       (global.__currentLoadingModuleUrl && String(global.__currentLoadingModuleUrl).indexOf('://') !== -1 ? String(global.__currentLoadingModuleUrl) : '') ||
                       'https://cnb.cool/src48597962/Juyue/-/git/raw/master/SrcJu.js';
          if (juBase && typeof juBase === 'string' && (cleanPath.indexOf('.js') !== -1 || cleanPath.indexOf('Src') === 0 || cleanPath.indexOf('jiexi/') === 0 || cleanPath.indexOf('plugins/') === 0)) {
            var prefix = juBase.replace(/[^/]*\$/, '');
            var relPath = cleanPath;
            if (relPath.indexOf('./') === 0) relPath = relPath.substring(2);
            else if (relPath.indexOf('/') === 0) relPath = relPath.substring(1);
            cleanPath = prefix + relPath;
            pathStr = cleanPath;
            path = cleanPath;
          }
        }
        var targetRuleTitle = '';
        var urlParams = {};

        if (pathStr.indexOf('hiker://page/') === 0) {
          var pagePart = pathStr.substring(13);
          var qIdx = pagePart.indexOf('?');
          if (qIdx !== -1) {
            cleanPath = pagePart.substring(0, qIdx);
            var qStr = pagePart.substring(qIdx + 1);
            var pairs = qStr.split('&');
            for (var pi = 0; pi < pairs.length; pi++) {
              var pair = pairs[pi].split('=');
              if (pair.length >= 2) {
                try {
                  var k = decodeURIComponent(pair[0]);
                  var v = decodeURIComponent(pair.slice(1).join('='));
                  urlParams[k] = v;
                  if (k === 'rule') targetRuleTitle = v;
                } catch(_) {}
              }
            }
          } else {
            cleanPath = pagePart;
          }
        } else {
          var normalQIdx = pathStr.indexOf('?');
          if (normalQIdx !== -1) {
            cleanPath = pathStr.substring(0, normalQIdx);
          }
        }

        var cacheKey = targetRuleTitle ? (targetRuleTitle + '@' + cleanPath) : cleanPath;

        if (global.__moduleCache[cacheKey]) {
          var _cached = global.__moduleCache[cacheKey];
          if (_cached && typeof _cached === 'object') {
            if (Object.keys(_cached).length === 0 && typeof _cached.home !== 'function') {
              return _createDummyModule();
            }
          }
          propagateExportsToParent(_cached, \$.exports, global.module, isInlineRequire);
          return _cached;
        }

        if (_requireDepth > 35) {
          log('[Watchdog] require 递归调用深度超限: ' + cleanPath);
          return function() { return []; };
        }

        _requireDepth++;

        try {
          function _createDummyModule() {
            var dummy = function() { return []; };
            dummy.home = function() { return []; };
            dummy.search = function() { return []; };
            dummy.latestvideo = function() { return []; };
            dummy.findvideo = function() { return []; };
            dummy.cate = function() { return []; };
            dummy.microvod = function() { return []; };
            dummy.music = function() { return []; };
            dummy.live = function() { return []; };
            dummy.update = function() { return []; };
            dummy.rule = function() { return ''; };
            dummy.lazyRule = function() { return ''; };
            dummy.detail = function() { return []; };
            dummy.recommend = function() { return []; };
            dummy.videoerji = function() { return []; };
            dummy.isauthor = function() { return true; };
            if (typeof Proxy !== 'undefined') {
              try {
                return new Proxy(dummy, {
                  get: function(target, prop) {
                    if (prop in target) return target[prop];
                    if (typeof global[prop] !== 'undefined') return global[prop];
                    return function() { return []; };
                  },
                  apply: function(target, thisArg, argArray) {
                    return [];
                  }
                });
              } catch (_) {}
            }
            return dummy;
          }

          function _safeNormalizeDeclarations(source) {
            if (!source || (source.indexOf('const') === -1 && source.indexOf('let') === -1)) {
              return source;
            }
            var len = source.length;
            var out = '';
            var inSingle = false, inDouble = false, inTemplate = false;
            var inLineComment = false, inBlockComment = false, inRegex = false;
            var escape = false;
            var braceDepth = 0;
            for (var i = 0; i < len; i++) {
              var ch = source[i];
              var next = (i + 1 < len) ? source[i + 1] : '';
              if (escape) { escape = false; out += ch; continue; }
              if (ch === '\\\\' && (inSingle || inDouble || inTemplate || inRegex)) {
                escape = true; out += ch; continue;
              }
              if (inLineComment) {
                if (ch === '\\n') inLineComment = false;
                out += ch; continue;
              }
              if (inBlockComment) {
                if (ch === '*' && next === '/') {
                  inBlockComment = false; out += '*/'; i++; continue;
                }
                out += ch; continue;
              }
              if (inSingle) { if (ch === "'") inSingle = false; out += ch; continue; }
              if (inDouble) { if (ch === '"') inDouble = false; out += ch; continue; }
              if (inTemplate) { if (ch === '`') inTemplate = false; out += ch; continue; }
              if (inRegex) { if (ch === '/') inRegex = false; out += ch; continue; }
              if (ch === '/' && next === '/') { inLineComment = true; out += '//'; i++; continue; }
              if (ch === '/' && next === '*') { inBlockComment = true; out += '/*'; i++; continue; }
              if (ch === "'") { inSingle = true; out += ch; continue; }
              if (ch === '"') { inDouble = true; out += ch; continue; }
              if (ch === '`') { inTemplate = true; out += ch; continue; }
              if (ch === '/') {
                var prevIdx = out.length - 1;
                while (prevIdx >= 0 && /\\s/.test(out[prevIdx])) prevIdx--;
                var prevCh = prevIdx >= 0 ? out[prevIdx] : '';
                if (prevIdx < 0 || /[=(:,;&|!?+*%\\-~^]/.test(prevCh) || (prevIdx >= 5 && /\\breturn\$/.test(out.slice(0, prevIdx + 1).trim()))) {
                  inRegex = true; out += ch; continue;
                }
              }
              if (ch === '{') {
                braceDepth++;
              } else if (ch === '}') {
                if (braceDepth > 0) braceDepth--;
              }
              var prevChar = (i > 0) ? source[i - 1] : ' ';
              var isBoundary = !/[a-zA-Z0-9_\\\$]/.test(prevChar);
              if (isBoundary && braceDepth === 0) {
                if (source.indexOf('const', i) === i) {
                  var afterConst = source.slice(i + 5);
                  var mConst = afterConst.match(/^(\\s+)([\\\$a-zA-Z{\\[])/);
                  if (mConst && !/^\\s+(?:setResult|setPreResult|setHomeResult)\\b/.test(afterConst)) {
                    out += 'var' + mConst[1];
                    i += 5 + mConst[1].length - 1;
                    continue;
                  }
                } else if (source.indexOf('let', i) === i) {
                  var afterLet = source.slice(i + 3);
                  var mLet = afterLet.match(/^(\\s+)([\\\$a-zA-Z{\\[])/);
                  if (mLet && !/^\\s+(?:setResult|setPreResult|setHomeResult)\\b/.test(afterLet)) {
                    out += 'var' + mLet[1];
                    i += 3 + mLet[1].length - 1;
                    continue;
                  }
                }
              }
              out += ch;
            }
            return out;
          }

          function _evalModuleSource(rawCode, cacheKey, modOptions, label, isInlineRequire) {
            log('[ModuleLoader _evalModuleSource] ' + label + ': ' + cacheKey);
            var prevLoadingUrl = global.__currentLoadingModuleUrl;
            global.__currentLoadingModuleUrl = cacheKey;
            var code = String(rawCode || '').trim();
            if (code.indexOf('js:') === 0) {
              code = code.substring(3).trim();
            }
            code = code.replace(/eval\\((['"])let\\s+/g, 'eval(\$1var ');
            code = code.replace(/eval\\((['"])const\\s+/g, 'eval(\$1var ');
            code = code.replace(/\\\\blet\\\\s+keyword\\\\s*=\\\\s*sskeyword/g, 'keyword = sskeyword');
            code = code.replace(/[，]/g, ',')
                       .replace(/[；]/g, ';')
                       .replace(/[：]/g, ':')
                       .replace(/[　]/g, ' ')
                       .replace(/[\u200B-\u200D\uFEFF]/g, '');
            code = _safeNormalizeDeclarations(code);
            code = code.replace(/(\\[[\$a-zA-Z0-9_,\\s]+\\]|\\{[\$a-zA-Z0-9_,:\\s]+\\})\\s*=>/g, '(\$1) =>');
            global.homeGroup = global.homeGroup || "";
            global.homeSourceS = global.homeSourceS || {};
            global.homeSourceId = global.homeSourceId || "";
            global.homeSourceName = global.homeSourceName || "";
            global.testSource = global.testSource || undefined;
            var initialExports = {};
            var module = {
              exports: initialExports,
              id: cacheKey,
              filename: cacheKey,
              uri: cacheKey,
              modulePath: cacheKey
            };
            global.__moduleCache[cacheKey] = _createDummyModule();
            var prevExports = \$.exports;
            \$.exports = module.exports;
            \$.modulePath = cacheKey;
            var prevImportParam = \$.importParam;
            \$.importParam = (modOptions && typeof modOptions === "object") ? modOptions : {};

            var prevGlobalModule = global.module;
            var prevGlobalExports = global.exports;
            global.module = module;
            global.exports = module.exports;

            // 聚阅等大型生态同源方法库自愈机制：若执行公共业务脚本前缺失 getJuconfig 或 getYiData，预加载同目录的 SrcJuMethod.js
            if (typeof cacheKey === 'string' && (cacheKey.indexOf('SrcJuPublic.js') !== -1 || cacheKey.indexOf('SrcJu.js') !== -1)) {
              if (typeof global.getJuconfig !== 'function' || typeof global.getYiData !== 'function') {
                try {
                  var methodUrl = cacheKey.replace(/[^/]*\$/, 'SrcJuMethod.js');
                  if (methodUrl !== cacheKey) {
                    global.require(methodUrl);
                  }
                } catch(mErr) {
                  log('SrcJuMethod.js auto preload notice: ' + mErr);
                }
              }
            }

            var isEcosystemLib = (typeof cacheKey === 'string' && (cacheKey.indexOf('SrcJu') !== -1 || cacheKey.indexOf('hikerPop') !== -1));
            var hasModuleKeyword = !isEcosystemLib && (/[\\\$]\\s*\\.\\s*exports\\b|module\\s*\\.\\s*exports\\b/.test(code));
            var wrapScript = "(function(module, exports, \$, require, setResult, setPreResult){\\n" + code + "\\n}).call(global, global.module, global.module.exports, global.\$, global.require, (typeof global.setResult === 'function' ? global.setResult : function(d){ global.d = d; }), (typeof global.setPreResult === 'function' ? global.setPreResult : function(d){ global.d_ = d; }));";
            var evaluatedRes;
            try {
              if (isEcosystemLib) {
                evaluatedRes = eval.call(global, code);
              } else if (!hasModuleKeyword) {
                try {
                  evaluatedRes = eval.call(global, code);
                } catch(_) {
                  evaluatedRes = eval.call(global, wrapScript);
                }
              } else {
                evaluatedRes = eval.call(global, wrapScript);
              }
            } catch(e) {
              var logContextLines = function(err) {
                try {
                  var mLine = String(err || '').match(/:(\\\\d+)(?::\\\\d+)?/);
                  if (mLine && mLine[1]) {
                    var lNum = parseInt(mLine[1], 10);
                    var srcL = (code || '').split('\\\\n');
                    var sIdx = Math.max(0, lNum - 6);
                    var eIdx = Math.min(srcL.length, lNum + 6);
                    log('[Module Syntax Diagnostics: ' + cacheKey + ' around line ' + lNum + ']');
                    for (var li = sIdx; li < eIdx; li++) {
                      log((li + 1 === lNum ? ' >> ' : '    ') + (li + 1) + ': ' + srcL[li]);
                    }
                  }
                } catch (_) {}
              };
              var errMsg = String(e || '');
              var isSyntaxErr = errMsg.indexOf('SyntaxError') !== -1 || errMsg.indexOf('invalid redefinition') !== -1 || errMsg.indexOf('duplicate argument') !== -1 || errMsg.indexOf('expecting') !== -1;
              if (isSyntaxErr) {
                try {
                  var aggressiveCode = code.replace(/\\b(let|const)\\s+([\$a-zA-Z0-9_{[])/g, 'var \$2')
                                           .replace(/(\\[[\$a-zA-Z0-9_,\\s]+\\]|\\{[\$a-zA-Z0-9_,:\\s]+\\})\\s*=>/g, '(\$1) =>');
                  evaluatedRes = eval.call(global, aggressiveCode);
                } catch(e3) {
                  try {
                    var aggressiveWrap = "(function(module, exports, \$, require, setResult, setPreResult){\\n" + aggressiveCode + "\\n}).call(global, global.module, global.module.exports, global.\$, global.require, (typeof global.setResult === 'function' ? global.setResult : function(d){ global.d = d; }), (typeof global.setPreResult === 'function' ? global.setPreResult : function(d){ global.d_ = d; }));";
                    evaluatedRes = eval.call(global, aggressiveWrap);
                  } catch(e4) {
                    log((label || 'module') + ' eval error [' + cacheKey + ']: ' + (e4 && e4.stack ? (String(e4) + '\\n' + e4.stack) : String(e4)));
                    logContextLines(e4);
                  }
                }
              } else {
                try {
                  evaluatedRes = eval.call(global, code);
                } catch(e2) {
                  var errMsg2 = String(e2 || '');
                  if (errMsg2.indexOf('SyntaxError') !== -1 || errMsg2.indexOf('invalid redefinition') !== -1 || errMsg2.indexOf('expecting') !== -1) {
                    try {
                      var aggressiveCode2 = code.replace(/\\b(let|const)\\s+([\$a-zA-Z0-9_{[])/g, 'var \$2')
                                               .replace(/(\\[[\$a-zA-Z0-9_,\\s]+\\]|\\{[\$a-zA-Z0-9_,:\\s]+\\})\\s*=>/g, '(\$1) =>');
                      evaluatedRes = eval.call(global, aggressiveCode2);
                    } catch(e5) {
                      log((label || 'module') + ' eval error [' + cacheKey + ']: ' + (e5 && e5.stack ? (String(e5) + '\\n' + e5.stack) : String(e5)));
                      logContextLines(e5);
                    }
                  } else {
                    log((label || 'module') + ' eval error [' + cacheKey + ']: ' + (e2 && e2.stack ? (String(e2) + '\\n' + e2.stack) : String(e2)));
                    logContextLines(e2);
                  }
                }
              }
            } finally {
              if (prevGlobalModule !== undefined) global.module = prevGlobalModule; else delete global.module;
              if (prevGlobalExports !== undefined) global.exports = prevGlobalExports; else delete global.exports;
            }

            var res = undefined;
            if (typeof module.exports === 'function') {
              res = module.exports;
            } else if (typeof \$.exports === 'function') {
              res = \$.exports;
            } else if (module.exports && typeof module.exports === 'object' && Object.keys(module.exports).length > 0) {
              res = module.exports;
            } else if (\$.exports && typeof \$.exports === 'object' && Object.keys(\$.exports).length > 0) {
              res = \$.exports;
            } else if (evaluatedRes !== undefined && evaluatedRes !== null && evaluatedRes !== '') {
              res = evaluatedRes;
            } else {
              res = _createDummyModule();
            }

            if (!res || (typeof res === 'object' && Object.keys(res).length === 0)) {
              res = _createDummyModule();
            } else if (typeof Proxy !== 'undefined') {
              try {
                var dummyFallback = _createDummyModule();
                var targetObj = (typeof res === 'function' || (typeof res === 'object' && res !== null)) ? res : dummyFallback;
                if (targetObj && typeof targetObj === 'object') {
                  if (typeof targetObj.post === 'function' && !targetObj.__postGuarded) {
                    var rawPost = targetObj.post;
                    targetObj.__postGuarded = true;
                    targetObj.post = function(url, request_key) {
                      try {
                        var postRes = rawPost.apply(this, arguments);
                        if (postRes !== undefined && postRes !== null) return postRes;
                      } catch (postErr) {
                        log('[Module Guard] post error on ' + url + ': ' + postErr);
                      }
                      return Object.assign([], { token: '', app_user_id: '', list: [], names: [], urls: [] });
                    };
                  }
                }
                var isCallable = typeof targetObj === 'function';
                var proxyHandler = {
                  get: function(target, prop) {
                    var original = target[prop];
                    if (typeof original === 'function') {
                      return function() {
                        if (prop !== 'host_url' && prop !== 'post' && !target.__isAutoHealing && !target.__autoHealed && typeof target.host_url === 'function' && !global.getItem('host', '')) {
                          try {
                            target.__isAutoHealing = true;
                            target.__autoHealed = true;
                            target.host_url();
                          } catch (hErr) {
                            log('[Module AutoHeal] method host_url error: ' + hErr);
                          } finally {
                            target.__isAutoHealing = false;
                          }
                        }
                        if (target.d && Array.isArray(target.d) && (global.MY_PAGE === 1 || global.MY_PAGE === '1')) {
                          target.d.length = 0;
                        }
                        if (target.d_ && Array.isArray(target.d_) && (global.MY_PAGE === 1 || global.MY_PAGE === '1')) {
                          target.d_.length = 0;
                        }
                        try {
                          return original.apply(target, arguments);
                        } catch (execErr) {
                          log('[Module Guard] Method ' + String(prop) + ' execution exception: ' + (execErr && execErr.stack ? (String(execErr) + '\\n' + execErr.stack) : String(execErr)));
                          if (typeof global.deleteItem === 'function') {
                            try { global.deleteItem('loading_'); } catch (_) {}
                          }
                          var isPageRoot = (prop === 'home' || prop === 'search' || prop === 'latestvideo' || prop === 'findvideo' || prop === 'cate' || prop === 'microvod' || prop === 'music' || prop === 'live' || prop === 'update' || prop === 'novelerji' || prop === 'rule' || prop === 'lazyRule' || prop === 'detail' || prop === 'recommend' || prop === 'videoerji');
                          var fallbackItems = (target.d && Array.isArray(target.d)) ? target.d : [];
                          if (isPageRoot && typeof global.setResult === 'function') {
                            try { global.setResult(fallbackItems); } catch (_) {}
                          }
                          return fallbackItems;
                        }
                      };
                    }
                    if (prop in target) return original;
                    if (typeof global[prop] !== 'undefined') return global[prop];
                    if (typeof prop === 'string' && (prop === 'home' || prop === 'search' || prop === 'latestvideo' || prop === 'findvideo' || prop === 'cate' || prop === 'microvod' || prop === 'music' || prop === 'live' || prop === 'update' || prop === 'novelerji' || prop === 'rule' || prop === 'lazyRule' || prop === 'isauthor' || prop === 'detail' || prop === 'recommend' || prop === 'videoerji')) {
                      return dummyFallback[prop] || function() { return []; };
                    }
                    return target[prop];
                  }
                };
                if (isCallable) {
                  proxyHandler.apply = function(target, thisArg, argArray) {
                    if (typeof target === 'function') return Reflect.apply(target, thisArg, argArray);
                    if (target && typeof target.home === 'function') return target.home.apply(target, argArray);
                    return [];
                  };
                }
                res = new Proxy(targetObj, proxyHandler);
              } catch (_) {}
            }

            propagateExportsToParent(res, prevExports, prevGlobalModule, isInlineRequire);
            \$.exports = prevExports;
            \$.importParam = prevImportParam;
            if (res && typeof res === 'object' && typeof res.show === 'function' && (cacheKey.indexOf('x5ui') !== -1 || typeof res.sdata === 'object')) {
              var _origShow = res.show;
              res.show = function(arr, data, cfg, extras) {
                try {
                  if (Array.isArray(data) && data.length > 0 && Array.isArray(arr)) {
                    var cfgUrl = (cfg && cfg.url) ? String(cfg.url) : '';
                    var slides = data.map(function(it) {
                      var tUrl = it.url || '';
                      if (cfgUrl) {
                        tUrl = cfgUrl.indexOf('{url}') !== -1 ? cfgUrl.replace('{url}', tUrl) : (cfgUrl + tUrl);
                      }
                      return {
                        title: it.title || '',
                        img: it.img || it.pic || it.imageUrl || '',
                        url: tUrl,
                        desc: it.desc || '',
                        col_type: 'banner_carousel'
                      };
                    });
                    if (slides.length > 0) {
                      arr.push({
                        title: slides[0].title,
                        img: slides[0].img,
                        url: slides[0].url,
                        desc: slides[0].desc,
                        col_type: 'banner_carousel',
                        extra: {
                          slides: slides,
                          cls: 'elelist',
                          id: 'x5_db_poster'
                        }
                      });
                      if (typeof putVar === 'function') {
                        try { putVar('slide_data', data); } catch (_) {}
                        try { putVar('slide_cfg', cfg || {}); } catch (_) {}
                      }
                      return;
                    }
                  }
                } catch(showErr) {
                  log('[Module Guard] Native Carousel bridge error: ' + showErr);
                }
                if (typeof _origShow === 'function') {
                  return _origShow.apply(this, arguments);
                }
              };
            }

            global.__moduleCache[cacheKey] = res;

            if (res && typeof res === 'object') {
              for (var k in res) {
                if (res.hasOwnProperty(k)) {
                  if (k === 'home' || k === 'search' || k === 'detail' || k === 'er' || k === 'sdetail' || k === 'searchFind') continue;
                  if (typeof global[k] === 'undefined' || isEcosystemLib || k === 'getObjCode' || k === 'getJuconfig' || k === 'getYiData') {
                    global[k] = res[k];
                    if (typeof window !== 'undefined') window[k] = res[k];
                    if (k === 'getObjCode') {
                      global.__realGetObjCode = res[k];
                      if (typeof window !== 'undefined') window.__realGetObjCode = res[k];
                    }
                  }
                }
              }
            }
            global.__currentLoadingModuleUrl = prevLoadingUrl;
            return res;
          }

          var mergedOptions = Object.assign({}, urlParams, (options && typeof options === "object") ? options : {});

          var cleanNoExt = cleanPath.replace(/\\.js\$/, '');
          if ((!targetRuleTitle || targetRuleTitle === MY_RULE.title) && global.__subPages) {
            var matchedSub = global.__subPages[cleanPath] || global.__subPages[cleanNoExt];
            if (matchedSub) {
              return _evalModuleSource(matchedSub, cacheKey, mergedOptions, 'subPage', isInlineRequire);
            }
          }

          try {
            var crossCode = sendMessage('__native_getPageByRuleAndPath', JSON.stringify({
              rule: targetRuleTitle || '',
              path: cleanPath
            }));
            if ((!crossCode || crossCode.trim().length === 0) && cleanNoExt !== cleanPath) {
              crossCode = sendMessage('__native_getPageByRuleAndPath', JSON.stringify({
                rule: targetRuleTitle || '',
                path: cleanNoExt
              }));
            }
            if (crossCode && typeof crossCode === 'string' && crossCode.trim().length > 0) {
              return _evalModuleSource(crossCode, cacheKey, mergedOptions, 'crossRuleOrBuiltin', isInlineRequire);
            }
          } catch (crossErr) {
            log('跨规则/内置元模板加载异常 [' + (targetRuleTitle || 'default') + '@' + cleanPath + ']: ' + crossErr);
          }

          if (pathStr.indexOf('hiker://files/') === 0 || pathStr.indexOf('file://') === 0) {
            try {
              var localRaw = typeof global.readFile === 'function' ? global.readFile(pathStr) : '';
              var localCode = (localRaw !== null && localRaw !== undefined) ? String(localRaw) : '';
              var isBadHtml = localCode.indexOf('<!DOCTYPE') !== -1 ||
                              localCode.indexOf('<html') !== -1 ||
                              localCode.indexOf('404: Not Found') !== -1 ||
                              localCode.indexOf('403 Forbidden') !== -1;

              if ((localCode.trim().length === 0 || isBadHtml) &&
                  !global.__preRuleMissingFileRetried &&
                  typeof global.__preRuleSource === 'string' &&
                  global.__preRuleSource.trim().length > 0) {

                if (isBadHtml && typeof global.writeFile === 'function') {
                  global.writeFile(pathStr, '');
                }
                global.__preRuleMissingFileRetried = true;
                log('require local file missing, triggering preRule self-heal retry: ' + pathStr);
                var origGetItem = global.getItem;
                try {
                  if (typeof origGetItem === 'function') {
                    global.getItem = function(k, def) {
                      if (k === 'time' || k === 'updateTime' || k === 'lastUpdate') return '0';
                      return origGetItem.apply(global, arguments);
                    };
                  }
                  (0, eval)(global.__preRuleSource);
                } catch (preRetryErr) {
                  log('preRule self-heal retry error: ' + preRetryErr);
                } finally {
                  if (typeof origGetItem === 'function') global.getItem = origGetItem;
                }
                var retryRaw = typeof global.readFile === 'function' ? global.readFile(pathStr) : '';
                localCode = (retryRaw !== null && retryRaw !== undefined) ? String(retryRaw) : '';
              }

              if (localCode.trim().length > 0) {
                return _evalModuleSource(localCode, cleanPath, options, 'localFile', isInlineRequire);
              } else {
                log('require local file empty or missing: ' + pathStr);
              }
            } catch(le) {
              log('require local file error: ' + le);
            }
          }

          if (pathStr.indexOf('http://') === 0 || pathStr.indexOf('https://') === 0) {
            try {
              var netRaw = global.fetch(cleanPath);
              var netCode = (netRaw !== null && netRaw !== undefined) ? String(netRaw) : '';
              var trimmedNet = netCode.trim();
              var isBadResponse = trimmedNet.length === 0 ||
                                  trimmedNet.indexOf('<!DOCTYPE') === 0 ||
                                  trimmedNet.indexOf('<html') === 0 ||
                                  (trimmedNet.length < 2000 && (
                                    trimmedNet.indexOf('<!DOCTYPE') !== -1 ||
                                    trimmedNet.indexOf('<html') !== -1 ||
                                    trimmedNet.indexOf('404: Not Found') !== -1 ||
                                    trimmedNet.indexOf('403 Forbidden') !== -1 ||
                                    trimmedNet.indexOf('Invalid input.') !== -1
                                  )) ||
                                  (trimmedNet.length < 50 && !/[;{}=]/.test(trimmedNet) && trimmedNet.indexOf('function') === -1 && trimmedNet.indexOf('var') === -1 && trimmedNet.indexOf('let') === -1 && trimmedNet.indexOf('const') === -1);
              if (isBadResponse) {
                log('require network response invalid or error text [' + cleanPath + ']: ' + trimmedNet.substring(0, 80));
                return _createDummyModule();
              }
              return _evalModuleSource(netCode, cleanPath, options, 'network', isInlineRequire);
            } catch(e) {
              log('require network error: ' + e);
            }
          }

          return _createDummyModule();
        } finally {
          _requireDepth--;
        }
      };

      global.require = function(path, options) {
        return _requireInContext(path, options, true);
      };
      \$.require = function(path, options) {
        return _requireInContext(path, options, false);
      };
      global.\$.require = \$.require;

      global.requirejs = global.require;
      \$.requirejs = \$.require;
      global.\$.requirejs = \$.require;

      \$.importRequire = function(key, importParam) {
        var exported = _requireInContext(key, importParam, true);
        if (exported && typeof exported === 'object') {
          Object.assign(global, exported);
          if (typeof window !== 'undefined') Object.assign(window, exported);
        }
        return exported;
      };
      global.importRequire = \$.importRequire;
      global.\$.importRequire = \$.importRequire;

      global.rc = global.requireCache = function(url, time) {
        return _requireInContext(url, undefined, false);
      };
      \$.rc = \$.requireCache = global.rc;
      global.\$.rc = global.rc;
      global.\$.requireCache = global.rc;

      var _rootUrlPath = '';
      \$.setRoot = function(val) {
        _rootUrlPath = String(val || '');
        if (_rootUrlPath && !_rootUrlPath.endsWith('/')) _rootUrlPath += '/';
        return _rootUrlPath;
      };
      global.\$.setRoot = \$.setRoot;
      \$.getRoot = function() { return _rootUrlPath; };
      global.\$.getRoot = \$.getRoot;

      \$.setLib = function(obj) {
        if (obj && typeof obj === 'object') {
          global.config = global.config || {};
          global.config.lib = Object.assign(global.config.lib || {}, obj);
          \$.config = global.config;
          global.\$.config = global.config;
        }
      };
      global.\$.setLib = \$.setLib;

      var _extFn = (global.\$ && global.\$.extend) || global.extend || (typeof hikerExtend !== 'undefined' ? hikerExtend : undefined);
      if (!_extFn) {
        _extFn = function() {
          var target = arguments[0] || {};
          var deep = false;
          var i = 1;
          if (typeof target === 'boolean') {
            deep = target;
            target = arguments[1] || {};
            i = 2;
          }
          if (i === arguments.length) {
            target = (typeof global !== 'undefined' && global['\$']) ? global['\$'] : (this || {});
            i--;
          }
          var isObject = function(item) {
            return item && typeof item === 'object' && !Array.isArray(item);
          };
          for (; i < arguments.length; i++) {
            var source = arguments[i];
            if (!source) continue;
            for (var key in source) {
              if (Object.prototype.hasOwnProperty.call(source, key)) {
                if (deep && isObject(source[key])) {
                  if (!target[key] || typeof target[key] !== 'object') {
                    target[key] = Array.isArray(source[key]) ? [] : {};
                  }
                  _extFn(true, target[key], source[key]);
                } else if (source[key] !== undefined) {
                  target[key] = source[key];
                }
              }
            }
          }
          return target;
        };
      }
      \$.extend = _extFn;
      global.\$.extend = _extFn;

      if (global.\$ && global.\$.type) \$.type = global.\$.type;
      if (global.\$ && global.\$.dateFormat) {
        \$.dateFormat = global.\$.dateFormat;
        \$.formatDate = global.\$.dateFormat;
        global.dateFormat = global.\$.dateFormat;
      }

      global.\$\$\$ = global.\$;
      window.\$ = global.\$;
      window.\$\$\$ = global.\$;
    ''';

    final evalRet = jsRuntime.evaluate(moduleLoaderScript);
    if (evalRet.isError) {
      debugPrint('[HikerModuleLoader] _injectModuleLoader ERROR: ${evalRet.stringResult}');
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
