/// 模块源码求值、语法自愈与 Proxy 守卫包装脚本
class ModuleEvalGuardScript {
  ModuleEvalGuardScript._();

  static String build() {
    return '''
      // Rhino / QuickJS 通用 \$ 守卫：Rhino 侧历史注入会把 \$ 覆盖成普通对象，
      // 导致模块首行 \$('') 或 \$.exports 直接 TypeError（"\$ 不是函数，它是 object"）。
      (function() {
        var g = (typeof global !== 'undefined' && global) ? global : this;
        if (!g) return;
        var cur = g['\$'];
        if (typeof cur === 'function') return;
        var fn = function(arg) {
          return {
            lazyRule: function(f) { return '@lazyRule=.' + String(f == null ? '' : f); },
            toString: function() { return String(arg == null ? '' : arg); }
          };
        };
        if (cur && typeof cur === 'object') {
          for (var k in cur) {
            if (Object.prototype.hasOwnProperty.call(cur, k)) fn[k] = cur[k];
          }
        }
        if (typeof fn.require !== 'function') {
          fn.require = function(p, o) {
            return (typeof g.require === 'function') ? g.require(p, o) : function() { return []; };
          };
        }
        if (typeof fn.exports === 'undefined') fn.exports = (cur && cur.exports) || {};
        g['\$'] = fn;
        if (typeof window !== 'undefined') window['\$'] = fn;
      })();

      function _tryLoadLkgFallback(cleanPath) {
        try {
          if (typeof global.readFile !== 'function' || typeof global.fileExist !== 'function' || typeof global.md5 !== 'function') return '';
          var m = global.md5(cleanPath);
          var p = m ? ('hiker://files/libs_lkg/' + m + '.js') : '';
          if (p && global.fileExist(p)) {
            var c = String(global.readFile(p) || '');
            if (c.trim().length > 0 && c.indexOf('<!DOCTYPE') !== 0 && c.indexOf('<html') !== 0) return c;
          }
        } catch (_) {}
        return '';
      }
      function _saveLkgCopy(cleanPath, code) {
        try {
          if (typeof global.writeFile !== 'function' || typeof global.md5 !== 'function') return;
          var m = global.md5(cleanPath);
          if (m) global.writeFile('hiker://files/libs_lkg/' + m + '.js', code);
        } catch (_) {}
      }
      function _evalModuleSource(rawCode, cacheKey, modOptions, label, isInlineRequire, isPreSanitized) {
        if (typeof cacheKey === 'string') {
          cacheKey = cacheKey.replace(/^[^/]+@(?=https?:\\/\\/|hiker:\\/\\/|file:\\/\\/)/, '');
        }
        log('[ModuleLoader _evalModuleSource] ' + label + ': ' + cacheKey);
        var prevLoadingUrl = global.__currentLoadingModuleUrl;
        global.__currentLoadingModuleUrl = cacheKey;
        var code = String(rawCode || '').trim();
        if (code.indexOf('js:') === 0) {
          code = code.substring(3).trim();
        }
        if (!isPreSanitized) {
          global.__sanitizedModuleCache = global.__sanitizedModuleCache || {};
          var _len = code.length;
          var _sig = cacheKey + ':' + _len + ':' + (_len > 0 ? code.charCodeAt(0) : 0) + ':' + (_len > 2 ? code.charCodeAt(_len >> 1) : 0) + ':' + (_len > 1 ? code.charCodeAt(_len - 1) : 0);
          var _cachedSanitized = global.__sanitizedModuleCache[_sig];
          if (typeof _cachedSanitized === 'string') {
            code = _cachedSanitized;
          } else {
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
            global.__sanitizedModuleCache[_sig] = code;
          }
        }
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
        var active\$ = (global && global.\$) ? global.\$ : \$;
        var prevExports = active\$.exports;
        active\$.exports = module.exports;
        active\$.modulePath = cacheKey;
        var prevImportParam = active\$.importParam;
        active\$.importParam = (modOptions && typeof modOptions === "object") ? modOptions : {};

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
                if (typeof _requireInContext === 'function') {
                  _requireInContext(methodUrl, undefined, false);
                } else {
                  global.require(methodUrl);
                }
              }
            } catch(mErr) {
              log('SrcJuMethod.js auto preload notice: ' + mErr);
            }
          }
        }

        var isEcosystemLib = (typeof cacheKey === 'string' && (cacheKey.indexOf('SrcJu') !== -1 || cacheKey.indexOf('hikerPop') !== -1));
        var codeNoComments = code.replace(/\\/\\*[\\s\\S]*?\\*\\/|([^\\\\:]|^)\\/\\/.*\$/gm, '\$1');
        var hasModuleKeyword = !isInlineRequire && !isEcosystemLib && (/[\\\$]\\s*\\.\\s*exports\\b|module\\s*\\.\\s*exports\\b/.test(codeNoComments));
        var _extractTopLexicals = function(src) {
          var names = [];
          var depth = 0, pDepth = 0;
          var cleaned = String(src || '').replace(/\\/\\*[\\s\\S]*?\\*\\/|\\/\\/[^\\n]*|(['"])(?:\\\\.|(?!\\1).)*\\1/g, ' ');
          var re = /([{}()])|\\b(let|const|class)\\s+([A-Za-z_\\x24][A-Za-z0-9_\\x24]*)/g;
          var m;
          while ((m = re.exec(cleaned)) !== null) {
            if (m[1]) {
              if (m[1] === '{') depth++;
              else if (m[1] === '}') depth = Math.max(0, depth - 1);
              else if (m[1] === '(') pDepth++;
              else if (m[1] === ')') pDepth = Math.max(0, pDepth - 1);
            } else if (depth === 0 && pDepth === 0 && m[3]) {
              if (names.indexOf(m[3]) === -1 && m[3] !== '__proto__' && m[3] !== 'constructor' && m[3] !== 'prototype') {
                names.push(m[3]);
              }
            }
          }
          return names;
        };
        var _topLexicals = _extractTopLexicals(code);
        var _lexicalExposeSuffix = '';
        if (_topLexicals.length > 0 && code.indexOf('__hkExposeLexicals') === -1) {
          var _entries = [];
          for (var _li = 0; _li < _topLexicals.length; _li++) {
            var _ln = _topLexicals[_li];
            _entries.push('[' + JSON.stringify(_ln) + ',function(){return ' + _ln + ';},function(v){try{' + _ln + '=v;}catch(_){}}]');
          }
          _lexicalExposeSuffix = '\\n;(function(e){var __hkExposeLexicals=1;for(var i=0;i<e.length;i++){var n=e[i][0];if(!(n in global)){try{Object.defineProperty(global,n,{get:e[i][1],set:e[i][2],configurable:true});}catch(_){}}}})(' + '[' + _entries.join(',') + ']);';
        }
        var wrapScript = "(function(module, exports, \$, require, setResult, setPreResult){\\n" + code + _lexicalExposeSuffix + "\\n}).call(global, global.module, global.module.exports, global.\$, global.require, (typeof global.setResult === 'function' ? global.setResult : function(d){ global.d = d; }), (typeof global.setPreResult === 'function' ? global.setPreResult : function(d){ global.d_ = d; }));";
        var evaluatedRes;
        var evalSucceeded = false;
        var evalErrorMsg = '';
        var safeSysLog = function(m) {
          try {
            if (typeof global.__nativeLog === 'function') global.__nativeLog(m);
            else if (typeof log === 'function') log(m);
          } catch (_) {}
        };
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
          evalSucceeded = true;
        } catch(e) {
          var logContextLines = function(err) {
            try {
              var mLine = String(err || '').match(/:(\\\\d+)(?::\\\\d+)?/);
              if (mLine && mLine[1]) {
                var lNum = parseInt(mLine[1], 10);
                var srcL = (code || '').split('\\\\n');
                var sIdx = Math.max(0, lNum - 6);
                var eIdx = Math.min(srcL.length, lNum + 6);
                safeSysLog('[Module Syntax Diagnostics: ' + cacheKey + ' around line ' + lNum + ']');
                for (var li = sIdx; li < eIdx; li++) {
                  safeSysLog((li + 1 === lNum ? ' >> ' : '    ') + (li + 1) + ': ' + srcL[li]);
                }
              }
            } catch (_) {}
          };
          var errMsg = String(e || '');
          var isCancelErr = errMsg.indexOf('session cancelled') !== -1 || errMsg.indexOf('已取消') !== -1;
          if (isCancelErr) {
            delete global.__moduleCache[cacheKey];
            throw e;
          }
          var isSyntaxErr = errMsg.indexOf('SyntaxError') !== -1 || errMsg.indexOf('invalid redefinition') !== -1 || errMsg.indexOf('duplicate argument') !== -1 || errMsg.indexOf('expecting') !== -1 || errMsg.indexOf('invalid property name') !== -1;
          if (isSyntaxErr) {
            try {
              var aggressiveCode = (typeof global._healQuickJsSyntax === 'function')
                  ? global._healQuickJsSyntax(code, true)
                  : code.replace(/\\b(let|const)\\s+([\$a-zA-Z0-9_{[])/g, 'var \$2')
                        .replace(/(\\[[\$a-zA-Z0-9_,\\s]+\\]|\\{[\$a-zA-Z0-9_,:\\s]+\\})\\s*=>/g, '(\$1) =>');
              evaluatedRes = eval.call(global, aggressiveCode);
              evalSucceeded = true;
            } catch(e3) {
              try {
                var aggressiveWrap = "(function(module, exports, \$, require, setResult, setPreResult){\\n" + aggressiveCode + "\\n}).call(global, global.module, global.module.exports, global.\$, global.require, (typeof global.setResult === 'function' ? global.setResult : function(d){ global.d = d; }), (typeof global.setPreResult === 'function' ? global.setPreResult : function(d){ global.d_ = d; }));";
                evaluatedRes = eval.call(global, aggressiveWrap);
                evalSucceeded = true;
              } catch(e4) {
                evalErrorMsg = e4 && e4.stack ? (String(e4) + '\\n' + e4.stack) : String(e4);
                safeSysLog((label || 'module') + ' eval error [' + cacheKey + ']: ' + evalErrorMsg);
                logContextLines(e4);
              }
            }
          } else {
            try {
              evaluatedRes = eval.call(global, code);
              evalSucceeded = true;
            } catch(e2) {
              var errMsg2 = String(e2 || '');
              if (errMsg2.indexOf('session cancelled') !== -1 || errMsg2.indexOf('已取消') !== -1) {
                delete global.__moduleCache[cacheKey];
                throw e2;
              }
              if (errMsg2.indexOf('SyntaxError') !== -1 || errMsg2.indexOf('invalid redefinition') !== -1 || errMsg2.indexOf('expecting') !== -1) {
                try {
                  var aggressiveCode2 = code.replace(/\\b(let|const)\\s+([\$a-zA-Z0-9_{[])/g, 'var \$2')
                                           .replace(/(\\[[\$a-zA-Z0-9_,\\s]+\\]|\\{[\$a-zA-Z0-9_,:\\s]+\\})\\s*=>/g, '(\$1) =>');
                  evaluatedRes = eval.call(global, aggressiveCode2);
                  evalSucceeded = true;
                } catch(e5) {
                  evalErrorMsg = e5 && e5.stack ? (String(e5) + '\\n' + e5.stack) : String(e5);
                  safeSysLog((label || 'module') + ' eval error [' + cacheKey + ']: ' + evalErrorMsg);
                  logContextLines(e5);
                }
              } else {
                evalErrorMsg = e2 && e2.stack ? (String(e2) + '\\n' + e2.stack) : String(e2);
                safeSysLog((label || 'module') + ' eval error [' + cacheKey + ']: ' + evalErrorMsg);
                logContextLines(e2);
              }
            }
          }
        } finally {
          if (prevGlobalModule !== undefined) global.module = prevGlobalModule; else delete global.module;
          if (prevGlobalExports !== undefined) global.exports = prevGlobalExports; else delete global.exports;
          if (!evalSucceeded) delete global.__moduleCache[cacheKey];
        }

        var res = undefined;
        var postActive\$ = (global && global.\$) ? global.\$ : active\$;
        var explicitActiveExports = (active\$.exports !== initialExports)
            ? active\$.exports
            : ((postActive\$ && postActive\$.exports !== initialExports) ? postActive\$.exports : undefined);
        var hasExplicitActiveExports = typeof explicitActiveExports === 'function' ||
            (explicitActiveExports && typeof explicitActiveExports === 'object' && Object.keys(explicitActiveExports).length > 0);
        var modOnlyFromChild = module.__propagatedExports !== undefined && module.exports === module.__propagatedExports;
        var modNotReassigned = module.exports === initialExports;
        if ((modOnlyFromChild || modNotReassigned) && hasExplicitActiveExports) {
          res = explicitActiveExports;
        } else if (typeof module.exports === 'function') {
          res = module.exports;
        } else if (typeof active\$.exports === 'function') {
          res = active\$.exports;
        } else if (postActive\$ && typeof postActive\$.exports === 'function') {
          res = postActive\$.exports;
        } else if (typeof \$.exports === 'function') {
          res = \$.exports;
        } else if (module.exports && typeof module.exports === 'object' && Object.keys(module.exports).length > 0) {
          res = module.exports;
        } else if (active\$.exports && typeof active\$.exports === 'object' && Object.keys(active\$.exports).length > 0) {
          res = active\$.exports;
        } else if (postActive\$ && postActive\$.exports && typeof postActive\$.exports === 'object' && Object.keys(postActive\$.exports).length > 0) {
          res = postActive\$.exports;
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
                  var wrappedFn = function() {
                    if (typeof new.target !== 'undefined') {
                      return Reflect.construct(original, arguments);
                    }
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
                  try {
                    if (original.prototype) wrappedFn.prototype = original.prototype;
                  } catch (_) {}
                  // 静态成员拷贝：Data.parseUTF8 / AES.decrypt 挂在导出函数自身上，
                  // 只包一层新函数会丢掉这些属性（探针表现为 C.Data.parseUTF8 is not a function）。
                  try {
                    var _staticKeys = Object.getOwnPropertyNames(original);
                    for (var _sk = 0; _sk < _staticKeys.length; _sk++) {
                      var _key = _staticKeys[_sk];
                      if (_key === 'length' || _key === 'name' || _key === 'prototype' || _key === 'arguments' || _key === 'caller') continue;
                      try { wrappedFn[_key] = original[_key]; } catch (_) {}
                    }
                  } catch (_) {}
                  return wrappedFn;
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
              proxyHandler.construct = function(target, argArray) {
                return Reflect.construct(target, argArray);
              };
            }
            res = new Proxy(targetObj, proxyHandler);
          } catch (_) {}
        }

        propagateExportsToParent(res, prevExports, prevGlobalModule, isInlineRequire);
        active\$.exports = prevExports;
        active\$.importParam = prevImportParam;
        if (postActive\$ && postActive\$ !== active\$) {
          postActive\$.exports = prevExports;
          postActive\$.importParam = prevImportParam;
        }
        if (res && typeof res === 'object' && typeof res.show === 'function' && (cacheKey.indexOf('x5ui') !== -1 || typeof res.sdata === 'object')) {
          var _origShow = res.show;
          res.show = function(arr, data, cfg, extras) {
            try {
              if (Array.isArray(data) && data.length > 0 && Array.isArray(arr)) {
                var cfgUrl = (cfg && cfg.url) ? String(cfg.url) : '';
                var cfgMark = (cfg && cfg.mark) ? String(cfg.mark) : '';
                var slides = data.map(function(it) {
                  var tUrl = it.url || '';
                  if (cfgUrl) {
                    tUrl = cfgUrl.indexOf('{url}') !== -1 ? cfgUrl.replace('{url}', tUrl) : (cfgUrl + tUrl);
                  }
                  if (cfgMark && tUrl && tUrl.indexOf('#') === -1) {
                    tUrl = tUrl + cfgMark;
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

        if (evalSucceeded) {
          global.__moduleCache[cacheKey] = res;
          if (global.__moduleEvalErrors && typeof cacheKey === 'string') {
            delete global.__moduleEvalErrors[cacheKey];
          }
          if (isInlineRequire && typeof cacheKey === 'string' && typeof global.__recordRuleTopRequire === 'function') {
            global.__recordRuleTopRequire(cacheKey);
          }
        } else {
          delete global.__moduleCache[cacheKey];
          if (evalErrorMsg && typeof cacheKey === 'string') {
            global.__moduleEvalErrors = global.__moduleEvalErrors || {};
            global.__moduleEvalErrors[cacheKey] = String(evalErrorMsg).slice(0, 420);
          }
        }

        if (res && typeof res === 'object') {
          for (var k in res) {
            if (res.hasOwnProperty(k)) {
              if (k === 'home' || k === 'search' || k === 'detail' || k === 'er' || k === 'sdetail' || k === 'searchFind') continue;
              if (typeof global[k] === 'undefined' || isEcosystemLib || isInlineRequire) {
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
    ''';
  }
}
