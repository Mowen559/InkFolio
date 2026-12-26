/// 模块路径解析、远端/本地加载与 require/$.extend/$.setLib API 脚本
class ModuleResolverApiScript {
  ModuleResolverApiScript._();

  static String build() {
    return '''
      // 沙盒侧 `\$` 命名空间守卫：模块加载器可能在 hiker_shim_bridge 之前求值，
      // 此时裸 `\$` 会 ReferenceError（"\$ 未定义"），或被 shim 覆盖成普通对象（"\$ 非可调用"）。
      // 这里统一取 global.\$，缺失就建一个可调用载体，保证 `\$.require` 与 `\$('')` 两种形态都成立。
      var \$ = (typeof global !== 'undefined' && global && global['\$'])
        ? global['\$']
        : (function() {
            var _fn = function(arg) {
              return { lazyRule: function(fn) { return '@lazyRule=.' + String(fn == null ? '' : fn); }, toString: function() { return String(arg == null ? '' : arg); } };
            };
            if (typeof global !== 'undefined' && global) global['\$'] = _fn;
            return _fn;
          })();

      function _isOfflineJsValid(raw) {
        if (raw === null || raw === undefined) return false;
        var s = String(raw).trim();
        if (s.length === 0) return false;
        if (s.indexOf('<!DOCTYPE') === 0 || s.indexOf('<html') === 0) return false;
        if (s.length < 2000 && (s.indexOf('404: Not Found') !== -1 || s.indexOf('403 Forbidden') !== -1)) return false;
        return true;
      }

      function _buildOfflineRequireMap() {
        var map = {};
        var prefixes = {};
        if (typeof global.readFile !== 'function' || typeof global.fileExist !== 'function') {
          global.__offlineRequirePrefixes = prefixes;
          return map;
        }
        var mergeRequireJson = function(path) {
          try {
            if (!global.fileExist(path)) return;
            var text = String(global.readFile(path) || '').trim();
            if (!text) return;
            var parsed = JSON.parse(text);
            if (Array.isArray(parsed)) {
              for (var i = 0; i < parsed.length; i++) {
                var item = parsed[i];
                if (!item || !item.url) continue;
                var u = String(item.url).trim();
                var f = item.file ? String(item.file).replace(/\\\\/g, '/') : '';
                if (f) {
                  var base = f.split('/').pop();
                  if (base) map[u] = 'hiker://files/libs/' + base;
                }
              }
            } else if (parsed && typeof parsed === 'object') {
              if (parsed.__prefixes && typeof parsed.__prefixes === 'object') {
                for (var pk in parsed.__prefixes) {
                  if (parsed.__prefixes.hasOwnProperty(pk) && parsed.__prefixes[pk]) {
                    prefixes[pk] = String(parsed.__prefixes[pk]);
                  }
                }
              }
              for (var k in parsed) {
                if (k === '__prefixes') continue;
                if (parsed.hasOwnProperty(k) && parsed[k]) {
                  if (k.slice(-1) === '/') prefixes[k] = String(parsed[k]);
                  else map[k] = String(parsed[k]);
                }
              }
            }
          } catch (_) {}
        };
        mergeRequireJson('hiker://files/libs/require_map.json');
        var rTitle = (typeof MY_RULE === 'object' && MY_RULE && MY_RULE.title) ? String(MY_RULE.title).trim() : '';
        if (rTitle) {
          mergeRequireJson('hiker://files/rules/' + rTitle + '/require.json');
          mergeRequireJson('hiker://files/rules/files/' + rTitle + '/require.json');
          mergeRequireJson('hiker://files/data/' + rTitle + '/require.json');
        }
        global.__offlineRequirePrefixes = prefixes;
        return map;
      }

      function _tryLoadOfflineLib(pathStr, cleanPath) {
        if (typeof global.fileExist !== 'function' || typeof global.readFile !== 'function') return '';
        var candidates = [];
        if (typeof global.md5 === 'function') {
          var cleanMd5 = global.md5(cleanPath);
          if (cleanMd5) candidates.push('hiker://files/libs/' + cleanMd5 + '.js');
          if (cleanPath !== pathStr) {
            var rawMd5 = global.md5(pathStr);
            if (rawMd5) candidates.push('hiker://files/libs/' + rawMd5 + '.js');
          }
        }
        if (!global.__offlineRequireMap) {
          global.__offlineRequireMap = _buildOfflineRequireMap();
        }
        var mapped = global.__offlineRequireMap[pathStr] || global.__offlineRequireMap[cleanPath];
        if (mapped) candidates.push(mapped);
        var prefixes = global.__offlineRequirePrefixes || {};
        for (var pfx in prefixes) {
          if (prefixes.hasOwnProperty(pfx) && cleanPath.indexOf(pfx) === 0) {
            var rewritten = prefixes[pfx] + cleanPath.substring(pfx.length);
            if (rewritten.indexOf('hiker://') === 0 || rewritten.indexOf('file://') === 0) {
              candidates.push(rewritten);
            } else if (typeof global.md5 === 'function') {
              var rwMd5 = global.md5(rewritten);
              if (rwMd5) candidates.push('hiker://files/libs/' + rwMd5 + '.js');
            }
          }
        }
        for (var i = 0; i < candidates.length; i++) {
          var cand = candidates[i];
          try {
            if (global.fileExist(cand)) {
              var code = global.readFile(cand);
              if (_isOfflineJsValid(code)) {
                log('[require offline libs hit] ' + cleanPath + ' -> ' + cand);
                return String(code);
              }
            }
          } catch (_) {}
        }
        return '';
      }

      function _findLocalSubpageCode(key, targetRuleTitle) {
        if (targetRuleTitle && (!(typeof MY_RULE === 'object' && MY_RULE && targetRuleTitle === MY_RULE.title))) return '';
        var noExt = String(key || '').replace(/\\.js\$/, '');
        if (typeof MY_RULE === 'object' && MY_RULE && (MY_RULE.pageList || MY_RULE.pages)) {
          var dynPages = Array.isArray(MY_RULE.pageList) ? MY_RULE.pageList : (Array.isArray(MY_RULE.pages) ? MY_RULE.pages : null);
          if (!dynPages && typeof MY_RULE.pages === 'string' && MY_RULE.pages.trim()) {
            try { dynPages = JSON.parse(MY_RULE.pages); } catch (_) { dynPages = null; }
          }
          if (Array.isArray(dynPages)) {
            for (var dpi = 0; dpi < dynPages.length; dpi++) {
              var dp = dynPages[dpi];
              if (dp && dp.rule && (dp.path === key || dp.path === noExt || dp.name === key || dp.name === noExt)) return dp.rule;
            }
          }
        }
        return (global.__subPages && (global.__subPages[key] || global.__subPages[noExt])) || '';
      }

      function _isCacheExpired(cleanPath, cacheHours) {
        if (typeof cacheHours !== 'number' || !(cacheHours > 0) || typeof global.md5 !== 'function' || typeof global.readFile !== 'function') return false;
        try {
          var metaPath = 'hiker://files/libs/' + global.md5(cleanPath) + '.json';
          var rawMeta = global.fileExist && global.fileExist(metaPath) ? String(global.readFile(metaPath) || '') : '';
          if (!rawMeta) return true;
          var fetchedAt = Number((JSON.parse(rawMeta) || {}).fetchedAt) || 0;
          return !fetchedAt || (Date.now() - fetchedAt) >= (cacheHours * 3600000);
        } catch (_) { return true; }
      }

      function _stripRuleSchemePrefix(v) {
        var s = String(v || '');
        var m = s.match(/^[^/]+@(https?:\\/\\/|hiker:\\/\\/|file:\\/\\/)/);
        return m ? s.substring(s.indexOf('@') + 1) : s;
      }

      function _requireInContext(path, options, isInlineRequire, cacheHours) {
        if (!path) return function() { return []; };

        var pathStr = _stripRuleSchemePrefix(path);
        path = pathStr;
        log('[require call] ' + pathStr);
        // 历史特判直接返回 bundle 里的 global.CryptoUtil 桩实现，
        // 导致 hiker://assets/crypto-java.js 换成官方 8.5KB 真实现后依然被这条短路吃掉
        // （实测：sameAsGlobal=true、AES.decrypt 返回 bytes=-1）。这里移除短路，交给资产解析链。
        var cleanPath = pathStr;
        if (cleanPath.indexOf('http://') !== 0 && cleanPath.indexOf('https://') !== 0 && cleanPath.indexOf('hiker://') !== 0 && cleanPath.indexOf('file://') !== 0) {
          if (!_findLocalSubpageCode(cleanPath.split('?')[0], '')) {
            var curLoading = _stripRuleSchemePrefix(global.__currentLoadingModuleUrl || '');
            var juBase = (global.config && (global.config.聚阅 || global.config.依赖)) ||
                         (typeof global.getPublicItem === 'function' ? global.getPublicItem('聚阅', '') : '') ||
                         (curLoading.indexOf('://') !== -1 ? curLoading : '') ||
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
        }
        var targetRuleTitle = '';
        var urlParams = {};

        var qTarget = pathStr.indexOf('hiker://page/') === 0 ? pathStr.substring(13) : pathStr;
        var qIdx = qTarget.indexOf('?');
        if (qIdx !== -1) {
          cleanPath = qTarget.substring(0, qIdx);
          var pairs = qTarget.substring(qIdx + 1).split('&');
          for (var pi = 0; pi < pairs.length; pi++) {
            var pair = pairs[pi].split('=');
            if (pair.length >= 2) {
              try {
                var k = decodeURIComponent(pair[0]);
                var v = decodeURIComponent(pair.slice(1).join('='));
                urlParams[k] = v;
                if (k === 'rule') targetRuleTitle = v;
              } catch (_) {}
            }
          }
        } else if (pathStr.indexOf('hiker://page/') === 0) {
          cleanPath = qTarget;
        }

        var isBuiltinAsset = pathStr.indexOf('hiker://assets/') === 0;
        var isExternalOrFile = isBuiltinAsset ||
                               pathStr.indexOf('http://') === 0 || pathStr.indexOf('https://') === 0 ||
                               pathStr.indexOf('hiker://files/') === 0 || pathStr.indexOf('file://') === 0;
        var effOwner = targetRuleTitle || (typeof MY_RULE === 'object' && MY_RULE && MY_RULE.title ? String(MY_RULE.title) : '');
        var cacheKey = isExternalOrFile ? cleanPath : (effOwner ? (effOwner + '@' + cleanPath) : cleanPath);

        if (global.__moduleCache[cacheKey]) {
          var _cached = global.__moduleCache[cacheKey];
          if (_cached && typeof _cached === 'object') {
            if (Object.keys(_cached).length === 0 && typeof _cached.home !== 'function') {
              return _createDummyModule();
            }
          }
          propagateExportsToParent(_cached, \$.exports, global.module, isInlineRequire);
          if (typeof global.__reattachCachedExports === 'function') global.__reattachCachedExports(_cached, isInlineRequire);
          return _cached;
        }

        if (_requireDepth > 35) {
          log('[Watchdog] require 递归调用深度超限: ' + cleanPath);
          return function() { return []; };
        }

        _requireDepth++;

        try {
          var mergedOptions = Object.assign({}, urlParams, (options && typeof options === "object") ? options : {});
          var cleanNoExt = cleanPath.replace(/\\.js\$/, '');
          if (!isExternalOrFile) {
            var localSubCode = _findLocalSubpageCode(cleanPath, targetRuleTitle);
            if (localSubCode) {
              return _evalModuleSource(localSubCode, cacheKey, mergedOptions, 'subPage', isInlineRequire, true);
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
            if (pathStr.indexOf('hiker://page/') === 0) throw new Error('Subpage not found: ' + pathStr);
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

          if (isBuiltinAsset) {
            try {
              var assetCode = sendMessage('__native_getPageByRuleAndPath', JSON.stringify({
                rule: '',
                path: pathStr
              }));
              if (assetCode && typeof assetCode === 'string' && assetCode.trim().length > 0) {
                var assetRes = _evalModuleSource(assetCode, cleanPath, mergedOptions, 'builtinAsset', isInlineRequire);
                if (pathStr.indexOf('crypto-java.js') !== -1) {
                  var hasData = !!(assetRes && assetRes.Data && typeof assetRes.Data.parseUTF8 === 'function');
                  var hasAes = !!(assetRes && assetRes.AES && typeof assetRes.AES.decrypt === 'function');
                  var keyList = assetRes ? Object.keys(assetRes).join(',') : '(null)';
                  if (!hasData || !hasAes) {
                    var evalDetail = (global.__moduleEvalErrors && global.__moduleEvalErrors[cleanPath])
                        ? String(global.__moduleEvalErrors[cleanPath]).slice(0, 220)
                        : '';
                    var checkMsg = '[Crypto] module self-check failed: keys=' + keyList
                        + ' Data=' + (assetRes && assetRes.Data ? typeof assetRes.Data : 'missing')
                        + ' Data.parseUTF8=' + (assetRes && assetRes.Data ? typeof assetRes.Data.parseUTF8 : 'missing')
                        + ' AES=' + (assetRes && assetRes.AES ? typeof assetRes.AES : 'missing')
                        + ' AES.decrypt=' + (assetRes && assetRes.AES ? typeof assetRes.AES.decrypt : 'missing')
                        + (evalDetail ? ' evalErr=' + evalDetail : '');
                    try { sendMessage('__native_log', checkMsg); } catch (_) {}
                    throw new Error(checkMsg);
                  }
                  try {
                    sendMessage('__native_log', '[Crypto] module self-check ok: keys=' + keyList
                        + ' Data.parseUTF8=function AES.decrypt=function');
                  } catch (_) {}
                }
                return assetRes;
              }
              log('[require] builtin asset empty: ' + pathStr);
            } catch (assetErr) {
              if (String(assetErr).indexOf('[Crypto] module self-check failed') !== -1) throw assetErr;
              log('[require] builtin asset error: ' + assetErr);
            }
          }

          if (pathStr.indexOf('http://') === 0 || pathStr.indexOf('https://') === 0) {
            var offlineCode = _tryLoadOfflineLib(pathStr, cleanPath);
            var hasValidOffline = !!(offlineCode && offlineCode.trim().length > 0);
            var needCacheRefresh = hasValidOffline && typeof cacheHours === 'number' && cacheHours > 0 && _isCacheExpired(cleanPath, cacheHours);
            if (hasValidOffline && !needCacheRefresh) {
              return _evalModuleSource(offlineCode, cacheKey, mergedOptions, 'localLib', isInlineRequire);
            }
            try {
              var netRaw = global.fetch(cleanPath);
              var netCode = (netRaw !== null && netRaw !== undefined) ? String(netRaw) : '';
              var trimmedNet = netCode.trim();
              var isBadResponse = !_isOfflineJsValid(netCode) ||
                                  (trimmedNet.length < 2000 && trimmedNet.indexOf('Invalid input.') !== -1) ||
                                  (trimmedNet.length < 50 && !/[;{}=]/.test(trimmedNet) && !/\\b(function|var|let|const)\\b/.test(trimmedNet));
              if (isBadResponse) {
                log('require network response invalid or error text [' + cleanPath + ']: ' + trimmedNet.substring(0, 80));
                if (hasValidOffline) {
                  return _evalModuleSource(offlineCode, cacheKey, mergedOptions, 'localLibStale', isInlineRequire);
                }
                var lkgCode = typeof _tryLoadLkgFallback === 'function' ? _tryLoadLkgFallback(cleanPath) : '';
                if (lkgCode) {
                  log('[LKG fallback] ' + cleanPath);
                  return _evalModuleSource(lkgCode, cacheKey, mergedOptions, 'lkgFallback', isInlineRequire);
                }
                return _createDummyModule();
              }
              if (typeof global.writeFile === 'function' && typeof global.md5 === 'function') {
                try {
                  var cacheMd5 = global.md5(cleanPath);
                  if (cacheMd5) {
                    global.writeFile('hiker://files/libs/' + cacheMd5 + '.js', netCode);
                    global.writeFile('hiker://files/libs/' + cacheMd5 + '.json', JSON.stringify({ url: cleanPath, version: 1, fetchedAt: Date.now() }));
                    if (typeof _saveLkgCopy === 'function') _saveLkgCopy(cleanPath, netCode);
                  }
                } catch (_) {}
              }
              return _evalModuleSource(netCode, cleanPath, mergedOptions, 'network', isInlineRequire);
            } catch(e) {
              log('require network error: ' + e);
              if (hasValidOffline) {
                return _evalModuleSource(offlineCode, cacheKey, mergedOptions, 'localLibStale', isInlineRequire);
              }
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
        var hours = (typeof time === 'number' && !isNaN(time)) ? time : (Number(time) || 0);
        return _requireInContext(url, undefined, false, hours);
      };
      global.__nativeHostApi = global.__nativeHostApi || {};
      global.__nativeHostApi.require = global.require;
      global.__nativeHostApi.requireCache = global.requireCache;
      \$.rc = \$.requireCache = global.rc;
      global.\$.rc = global.rc;
      global.\$.requireCache = global.rc;

      var _rootUrlPath = '';
      \$.setRoot = function(val) {
        var nextRoot = String(val || '');
        if (nextRoot && !nextRoot.endsWith('/')) nextRoot += '/';
        _rootUrlPath = nextRoot || _rootUrlPath;
        global.config = global.config || {};
        if (typeof global.initConfig === 'function') {
          global.initConfig({ _rootUrl: _rootUrlPath });
        } else {
          global.config._rootUrl = _rootUrlPath;
        }
        \$.config = global.config;
        global.\$.config = global.config;
        return _rootUrlPath;
      };
      global.\$.setRoot = \$.setRoot;
      \$.getRoot = function() {
        return (global.config && global.config._rootUrl) ? String(global.config._rootUrl) : _rootUrlPath;
      };
      global.\$.getRoot = \$.getRoot;
      \$.url = function(val) {
        var s = String(val || '');
        if (!s || /^(?:https?|hiker|file):\\/\\//i.test(s)) return s;
        var r = \$.getRoot();
        return r ? (r + s.replace(/^\\/+/, '')) : s;
      };
      global.\$.url = \$.url;

      \$.setLib = function(obj) {
        if (obj && typeof obj === 'object') {
          var root = \$.getRoot();
          var normalized = {};
          for (var k in obj) {
            if (Object.prototype.hasOwnProperty.call(obj, k)) {
              var v = String(obj[k] || '');
              normalized[k] = (root && v && !/^(?:https?|hiker|file):\\/\\//i.test(v))
                  ? (root + v.replace(/^\\/+/, ''))
                  : v;
            }
          }
          global.config = global.config || {};
          var mergedLib = Object.assign(global.config.lib || {}, normalized);
          if (typeof global.initConfig === 'function') {
            global.initConfig({ lib: mergedLib });
          } else {
            global.config.lib = mergedLib;
          }
          \$.config = global.config;
          global.\$.config = global.config;
        }
      };
      global.\$.setLib = \$.setLib;
      \$.getLib = function() {
        return (global.config && global.config.lib) ? global.config.lib : {};
      };
      global.\$.getLib = \$.getLib;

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
  }
}
