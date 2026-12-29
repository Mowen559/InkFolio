import 'binary_fetch_body_shim.dart';

/// 海阔视界 JS 垫片：基础原型保护、CookieJar 会话管理与同步信封 fetch 核心拦截器
class HikerCookieFetchShim {
  HikerCookieFetchShim._();

  static String build() {
    return BinaryFetchBodyShim.jsHelper + r'''
      var window = (typeof global.window !== 'undefined') ? global.window : (global.window = global);
      // 0. 基础原型链防崩垫片与容错增强
      ['keys', 'entries', 'values'].forEach(function(m) {
        var orig = Object[m];
        if (orig) {
          Object[m] = function(o) { return (o === null || o === undefined) ? [] : orig.call(Object, o); };
        }
      });
      if (!String.prototype.then) {
        String.prototype.then = function(onResolve) {
          return typeof onResolve === 'function' ? onResolve(this.toString()) : this;
        };
      }
      if (!String.prototype.catch) {
        String.prototype.catch = function() { return this; };
      }

      // 全局 config 与 initConfig 核心配置规范 (海阔视界核心规范对齐)
      global.config = global.config || {};
      global.initConfig = function(cfg) {
        if (cfg && typeof cfg === 'object') {
          global.config = Object.assign(global.config || {}, cfg);
          try {
            sendMessage('__native_initConfig', JSON.stringify(global.config));
          } catch (_) {}
        }
        return global.config;
      };
      window.config = global.config;
      window.initConfig = global.initConfig;

      // 1. 全局 CookieJar 容器 (以域名 host 为主键隔离)
      global._cookieJar = global._cookieJar || {};

      function _extractDomain(url) {
        if (!url) return '';
        try {
          var str = String(url).trim();
          var m = str.match(/^https?:\/\/([^\/:]+)/i);
          if (m) return m[1].toLowerCase();
          var m2 = str.match(/^([a-zA-Z0-9.\-]+)(?:\/|$)/);
          return m2 ? m2[1].toLowerCase() : '';
        } catch(e) {
          return '';
        }
      }

      // 剥离海阔 URL 修饰符（##1 / ##fypage / #flag# 等），用于比较预取 URL 与动态 MY_URL
      function _stripHikerUrlModifiers(u, stripOptions) {
        var s = String(u || '').trim().replace(/^hiker:\/\/empty##/i, '').trim();
        if (stripOptions) {
          var semi = s.indexOf(';');
          if (semi >= 0) s = s.substring(0, semi).trim();
        }
        var hash = s.indexOf('#');
        if (hash >= 0) s = s.substring(0, hash).trim();
        return s;
      }

      function _mergeCookies(oldCk, newCk) {
        var map = {};
        function parseIntoMap(s) {
          if (!s) return;
          var parts = String(s).split(';');
          for (var i = 0; i < parts.length; i++) {
            var seg = parts[i].trim();
            if (!seg) continue;
            var eq = seg.indexOf('=');
            if (eq > 0) {
              var k = seg.substring(0, eq).trim();
              var v = seg.substring(eq + 1).trim();
              var kLower = k.toLowerCase();
              if (k && kLower !== 'path' && kLower !== 'domain' && kLower !== 'expires' &&
                  kLower !== 'max-age' && kLower !== 'samesite' && kLower !== 'secure' && kLower !== 'httponly') {
                map[k] = v;
              }
            }
          }
        }
        parseIntoMap(oldCk);
        parseIntoMap(newCk);
        var res = [];
        for (var key in map) {
          res.push(key + '=' + map[key]);
        }
        return res.join('; ');
      }

      // 海阔官方标准 API: getCookie(url) — 双向融合本地内存与宿主 HybridCookieBridge（含 WebView HttpOnly Cookie）
      global.getCookie = function(url) {
        var u = String(url || '');
        var domain = _extractDomain(u);
        var localCk = (domain && global._cookieJar[domain]) ? global._cookieJar[domain] : '';
        var hostCk = '';
        try {
          var raw = sendMessage('__native_getCookie', JSON.stringify({ url: u }));
          if (typeof raw === 'string' && raw.length > 0) hostCk = raw;
        } catch (_) {}
        if (!hostCk) return localCk;
        // 原生 CookieBridge 保存的是最新 Set-Cookie，必须覆盖 JS 本地旧值，避免旧会话反向覆盖新凭证
        var merged = _mergeCookies(localCk, hostCk);
        if (domain && merged) global._cookieJar[domain] = merged;
        return merged;
      };
      window.getCookie = global.getCookie;

      // 海阔官方标准 API: setCookie(url, cookieStr)
      global.setCookie = function(url, cookieStr) {
        var u = String(url || '');
        var domain = _extractDomain(u);
        if (!domain || !cookieStr) return;
        var cur = global._cookieJar[domain] || '';
        var merged = _mergeCookies(cur, cookieStr);
        global._cookieJar[domain] = merged;
        try {
          sendMessage('__native_setCookie', JSON.stringify({ url: u, cookie: String(cookieStr) }));
        } catch (_) {}
      };
      window.setCookie = global.setCookie;

      // 海阔官方标准 API: fetchCookie(url, options) -> 返回 JSON 字符串数组，兼容 JSON.parse(fetchCookie(...))[0]
      global.fetchCookie = function(url, options) {
        var opt = (options && typeof options === 'object') ? Object.assign({}, options) : {};
        opt.withHeaders = true;
        global.fetch(url, opt);
        var ck = String(global.getCookie(url) || '').trim();
        return JSON.stringify(ck ? [ck] : []);
      };

      function _cleanRuleHttpOrigin(raw) {
        if (!raw) return '';
        var s = String(raw).trim().replace(/^hiker:\/\/empty##/i, '').split(';')[0].split('#')[0].trim();
        var m = s.match(/^(https?:\/\/[^\/?#]+)/i);
        return m ? m[1] : '';
      }

      function _expandHttpFypage(rawUrl, pageNum) {
        var u = String(rawUrl || '');
        if (!/^https?:\/\//i.test(u) || (u.indexOf('fypage') === -1 && u.indexOf('[firstPage=') === -1)) return u;
        var p = parseInt(pageNum, 10);
        if (isNaN(p) || p < 1) p = 1;
        var fp = /\[firstPage=([\s\S]*?)\]/.exec(u);
        if (fp) {
          u = (p === 1) ? fp[1] : u.replace(fp[0], '');
        }
        return u.replace(/fypage(?:@(-?\d+)@)?(?:\*(\d+)@)?/g, function(_, offset, step) {
          var off = parseInt(offset || '0', 10);
          var st = parseInt(step || '1', 10);
          return String((p + off) * st);
        });
      }

      function _resolveRuleRelativeUrl(rawUrl) {
        var u = String(rawUrl || '').trim();
        if (!u) return u;
        var isRootRelative = u.charAt(0) === '/' && u.charAt(1) !== '/' &&
          u.indexOf('/storage/') !== 0 && u.indexOf('/data/') !== 0;
        if (isRootRelative) {
          var origin = _cleanRuleHttpOrigin(global.MY_RULE && global.MY_RULE.url) ||
            _cleanRuleHttpOrigin(global.MY_HOME) ||
            _cleanRuleHttpOrigin(global.__lastFetchedHttpUrl) ||
            _cleanRuleHttpOrigin(global.MY_URL);
          if (origin) u = origin + u;
        }
        return _expandHttpFypage(u, global.MY_PAGE || 1);
      }

      function _syncRuleDynamicBindings(ruleObj) {
        if (!ruleObj || typeof ruleObj !== 'object' || ruleObj.__hkDynamicHooked) return;
        try {
          var _rawPages = ruleObj.pages !== undefined ? ruleObj.pages : (ruleObj.pageList || []);
          var _parsePages = function(val) {
            if (Array.isArray(val)) return val;
            if (typeof val === 'string' && val.trim()) {
              try {
                var parsed = JSON.parse(val);
                return Array.isArray(parsed) ? parsed : [];
              } catch (_) {}
            }
            return [];
          };
          var _rawUrl = ruleObj.url;
          Object.defineProperty(ruleObj, 'pages', {
            configurable: true,
            enumerable: true,
            get: function() { return _rawPages; },
            set: function(v) {
              _rawPages = v;
              ruleObj.pageList = _parsePages(v);
            }
          });
          Object.defineProperty(ruleObj, 'url', {
            configurable: true,
            enumerable: true,
            get: function() { return _rawUrl; },
            set: function(v) {
              _rawUrl = v;
              var orig = _cleanRuleHttpOrigin(v);
              if (orig) {
                global.MY_HOME = orig;
                window.MY_HOME = orig;
              }
            }
          });
          ruleObj.__hkDynamicHooked = true;
        } catch (_) {}
      }

      if (global.MY_RULE && typeof global.MY_RULE === 'object') {
        _syncRuleDynamicBindings(global.MY_RULE);
        var _initHome = _cleanRuleHttpOrigin(global.MY_HOME) || _cleanRuleHttpOrigin(global.MY_RULE.url);
        if (_initHome) {
          global.MY_HOME = _initHome;
          window.MY_HOME = _initHome;
        }
      }

      // 2. 增强型 fetch / request 核心拦截器 (完美支持 withHeaders: true 信封协议与自动 Session 会话保持)
      global.fetch = function(url, options) {
        url = _resolveRuleRelativeUrl(String(url || ''));
        var cleanHttpTrack = url.trim().replace(/^hiker:\/\/empty##/i, '').split(';')[0].split('#')[0].trim();
        if (/^https?:\/\/[^\/?#]+/i.test(cleanHttpTrack)) {
          global.__lastFetchedHttpUrl = cleanHttpTrack;
        }

        // 核心同步拦截 1: hiker://page/xxx 返回该子页面的原始完整对象 (包含 rule, path, name，支持动态 MY_RULE.pages 与跨规则)
        if (url.indexOf('hiker://page/') === 0) {
          var pathAndQuery = url.substring(13).replace(/(?:\?\?|？？)/g, '?').replace(/＆＆/g, '&');
          var qIdx = pathAndQuery.indexOf('?');
          var p = (qIdx !== -1 ? pathAndQuery.substring(0, qIdx) : pathAndQuery).split('#')[0].trim();
          var targetRule = '';
          if (qIdx !== -1) {
            var qStr = pathAndQuery.substring(qIdx + 1).split('#')[0];
            var mRule = qStr.match(/(?:^|&)rule=([^&]+)/);
            if (mRule) {
              try { targetRule = decodeURIComponent(mRule[1]); } catch(e) { targetRule = mRule[1]; }
            }
          }

          var findInDynamicPages = function(pageKey) {
            if (typeof MY_RULE === 'undefined' || !MY_RULE) return null;
            var rawPages = MY_RULE.pageList || MY_RULE.pages;
            var arr = Array.isArray(rawPages) ? rawPages : null;
            if (!arr && typeof rawPages === 'string' && rawPages.trim()) {
              try { arr = JSON.parse(rawPages); } catch (_) { arr = null; }
            }
            if (!Array.isArray(arr)) return null;
            var pLow = String(pageKey || '').replace(/\.js$/i, '').toLowerCase();
            for (var pi = 0; pi < arr.length; pi++) {
              var item = arr[pi];
              if (!item || typeof item !== 'object') continue;
              if (item.path === pageKey || item.name === pageKey || item.title === pageKey) return item;
            }
            for (var pj = 0; pj < arr.length; pj++) {
              var item2 = arr[pj];
              if (!item2 || typeof item2 !== 'object') continue;
              var ip = String(item2.path || '').replace(/\.js$/i, '').toLowerCase();
              var iname = String(item2.name || '').replace(/\.js$/i, '').toLowerCase();
              if ((ip && ip === pLow) || (iname && iname === pLow)) return item2;
            }
            return null;
          };

          var _cloneNormalizedPage = function(obj) {
            if (!obj || typeof obj !== 'object') return obj;
            var out = {};
            for (var pk in obj) {
              if (Object.prototype.hasOwnProperty.call(obj, pk)) out[pk] = obj[pk];
            }
            if (typeof out.rule === 'string' && out.rule.length > 0) {
              var cleanedRule = out.rule
                .replace(/^[\uFEFF\u200B-\u200D]+/, '')
                .replace(/^\s*(?:\.js:|js:)\s*/, '');
              if (typeof global.__safeNormalizeDeclarations === 'function') {
                cleanedRule = global.__safeNormalizeDeclarations(cleanedRule);
              }
              out.rule = cleanedRule;
            }
            return out;
          };

          // 1. 若为当前规则（含合集动态切换后的 MY_RULE.pages）且存在该 page
          if (!targetRule || (typeof MY_RULE !== 'undefined' && MY_RULE && targetRule === MY_RULE.title)) {
            var dynObj = findInDynamicPages(p);
            if (dynObj && dynObj.rule) {
              return JSON.stringify(_cloneNormalizedPage(dynObj));
            }
            var rawObj = (global.__rawPagesMap && global.__rawPagesMap[p]);
            if (rawObj && rawObj.rule) {
              return JSON.stringify(_cloneNormalizedPage(rawObj));
            }
          }

          // 2. 跨规则或内置元模板查找
          try {
            var pageObjStr = sendMessage('__native_getPageObjectByRuleAndPath', JSON.stringify({ rule: targetRule, path: p }));
            if (pageObjStr && typeof pageObjStr === 'string' && pageObjStr.length > 0) {
              try {
                var parsedPage = JSON.parse(pageObjStr);
                if (parsedPage && typeof parsedPage === 'object') {
                  return JSON.stringify(_cloneNormalizedPage(parsedPage));
                }
              } catch (_) {}
              return pageObjStr;
            }
          } catch(e) {}

          var fallbackObj = (global.__rawPagesMap && global.__rawPagesMap[p]) || { path: p, rule: '' };
          return JSON.stringify(_cloneNormalizedPage(fallbackObj));
        }

        // 核心同步拦截 2: hiker://home@xxx / rule://xxx 返回规则信息 (未命中时继续回落宿主 DB 探测，缺失则最终返回空串防假阳性)
        var wantsEnvelope = options && typeof options === 'object' && (options.withHeaders || options.withStatusCode || options.onlyHeaders);
        if (!wantsEnvelope && (url.indexOf('hiker://home@') === 0 || url.indexOf('rule://') === 0)) {
          var prefixLen = url.indexOf('rule://') === 0 ? 7 : 13;
          var homeTitle = '';
          try { homeTitle = decodeURIComponent(url.substring(prefixLen).split('?')[0].split('#')[0]); } catch(_) { homeTitle = url.substring(prefixLen).split('?')[0].split('#')[0]; }
          if (typeof MY_RULE !== 'undefined' && homeTitle && homeTitle === MY_RULE.title) {
            return JSON.stringify(MY_RULE);
          }
          var ruleInfo = '';
          try {
            ruleInfo = sendMessage('__native_getRuleByTitle', homeTitle);
          } catch(e) {}
          if (typeof ruleInfo === 'string' && ruleInfo.length > 0) {
            return ruleInfo;
          }
        }

        // 核心同步拦截 3: hiker://files/ 与 file:// 本地沙箱文件读取 (对齐原生 fetch('hiker://files/...') 与 fetch('file:///...'))
        if ((url.indexOf('hiker://files/') === 0 || url.indexOf('file://') === 0) &&
            (!options || (typeof options === 'object' && !options.withHeaders && !options.withStatusCode && !options.onlyHeaders && !options.toHex))) {
          if (typeof global.readFile === 'function') {
            try { return String(global.readFile(url) || ''); } catch (_) {}
          }
          return '';
        }

        // 核心同步拦截 4: 仅当请求 URL 与宿主预取的 __preloadedUrl 完全一致、且未携带自定义请求头/选项时才复用 global.html。
        // 规则显式传入 headers（如 PoW 站点 bgFetch 的 User-Agent 或 Cookie）时必须走真实网络请求，
        // 否则会复用预取阶段用默认 UA 得到的 Challenge 页，导致 /__bg/verify 校验失败（403）。
        var hasCustomFetchHeaders = !!(options && typeof options === 'object' && options.headers && typeof options.headers === 'object' && Object.keys(options.headers).length > 0);
        var isPlainGet = !options || (typeof options === 'object' && !hasCustomFetchHeaders && !options.withHeaders && !options.withStatusCode && !options.onlyHeaders && options.redirect !== false && !options.toHex && !options.body && !options.data && (!options.method || String(options.method).toUpperCase() === 'GET'));
        var hasPreloadedUrl = (typeof global.__preloadedUrl === 'string' && global.__preloadedUrl.length > 0);
        var matchesPreloadedHtml = hasPreloadedUrl
          ? (_stripHikerUrlModifiers(url) === _stripHikerUrlModifiers(global.__preloadedUrl))
          : (_stripHikerUrlModifiers(url) === _stripHikerUrlModifiers(global.MY_URL));
        if (isPlainGet && matchesPreloadedHtml && global.html && String(global.html).length > 0) {
          return global.html;
        }

        options = options || {};
        var method = 'GET';
        var headers = {};
        var body = '';
        var timeout = 12000;
        var withHeaders = false;
        var withStatusCode = false;
        var onlyHeaders = false;
        var redirect = true;
        var toHex = false;

        if (typeof options === 'string') {
          body = options;
          method = 'POST';
        } else if (typeof options === 'object') {
          method = (options.method || (options.onlyHeaders ? 'HEAD' : (options.body || options.data ? 'POST' : 'GET'))).toUpperCase();
          headers = options.headers ? Object.assign({}, options.headers) : {};
          body = options.body !== undefined ? options.body : (options.data !== undefined ? options.data : '');
          timeout = options.timeout || 12000;
          withHeaders = !!options.withHeaders;
          withStatusCode = !!options.withStatusCode;
          onlyHeaders = !!options.onlyHeaders;
          redirect = options.redirect !== false;
          toHex = !!options.toHex;
        }
        // 兼容旧规则把 JSON 字符串 body 发给要求 application/json 的接口（如含羞草），
        // 却错误标注 Content-Type: application/x-www-form-urlencoded 的情况。
        if (method !== 'GET' && method !== 'HEAD' && typeof body === 'string') {
          var trimmedJsonBody = body.trim();
          if (trimmedJsonBody.indexOf('{') === 0 || trimmedJsonBody.indexOf('[') === 0) {
            var ctKey = null;
            for (var hkJson in headers) {
              if (hkJson.toLowerCase() === 'content-type') { ctKey = hkJson; break; }
            }
            if (ctKey && String(headers[ctKey] || '').toLowerCase().indexOf('application/x-www-form-urlencoded') >= 0) {
              try {
                JSON.parse(trimmedJsonBody);
                headers[ctKey] = 'application/json;charset=utf-8';
              } catch (_) {}
            }
          }
        }

        var wantEnvelope = withHeaders || withStatusCode || onlyHeaders;

        // 自动注入当前域名的 Session Cookie：
        // 规则显式传入的 Cookie 只作为本次请求的基础值，绝不能反向写回 CookieJar 覆盖
        // playback/Set-Cookie 下发的新凭证；发送前用最新 CookieBridge 值合并，新值优先。
        var domain = _extractDomain(url);
        var explicitCookieKey = null;
        for (var hk in headers) {
          if (hk.toLowerCase() === 'cookie') {
            explicitCookieKey = hk;
            break;
          }
        }
        if (explicitCookieKey) {
          var liveCookie = '';
          try { liveCookie = String(global.getCookie(url) || ''); } catch (_) {}
          if (liveCookie) {
            headers[explicitCookieKey] = _mergeCookies(headers[explicitCookieKey], liveCookie);
            if (domain) global._cookieJar[domain] = _mergeCookies(global._cookieJar[domain] || '', liveCookie);
          } else if (domain && headers[explicitCookieKey]) {
            global._cookieJar[domain] = _mergeCookies(global._cookieJar[domain] || '', headers[explicitCookieKey]);
          }
        } else if (domain) {
          var liveCookie = '';
          try { liveCookie = String(global.getCookie(url) || ''); } catch (_) {}
          if (liveCookie) {
            headers['Cookie'] = liveCookie;
          } else if (global._cookieJar[domain]) {
            headers['Cookie'] = global._cookieJar[domain];
          }
        }

        // 跨宿主同步调用
        var bodyBase64 = (method !== 'GET' && method !== 'HEAD') ? __encodeBinaryBodyBase64IfNeeded(body, headers) : '';
        var syncRet = '';
        try {
          syncRet = sendMessage('__native_fetch_sync', JSON.stringify({
            url: url,
            method: method,
            headers: headers,
            body: bodyBase64 ? '' : body,
            bodyBase64: bodyBase64,
            timeout: timeout,
            withHeaders: withHeaders,
            withStatusCode: withStatusCode,
            onlyHeaders: onlyHeaders,
            redirect: redirect,
            toHex: toHex
          }));
        } catch(e0) {
          syncRet = '';
        }

        var safeRet = (syncRet !== undefined && syncRet !== null && typeof syncRet === 'string') ? (typeof global.__assembleSyncRet === 'function' ? global.__assembleSyncRet(syncRet) : syncRet) : '';

        // 3. 智能信封解包与 Set-Cookie 捕获
        var envelope = null;
        try {
          if (safeRet.length > 2 && safeRet.charCodeAt(0) === 123) { // 以 '{' 开头
            var parsed = JSON.parse(safeRet);
            if (parsed && typeof parsed === 'object' && parsed.statusCode !== undefined && parsed.headers !== undefined) {
              envelope = parsed;
            }
          }
        } catch(eParse) {}

        if (envelope) {
          // 自动捕获响应头中的 Set-Cookie (包含单个字符串或多个数组)
          var setCk = envelope.headers['set-cookie'] || envelope.headers['Set-Cookie'];
          if (setCk && domain) {
            if (Array.isArray(setCk)) {
              setCk = setCk.join('; ');
            }
            global.setCookie(url, setCk);
          }

          if (wantEnvelope) {
            return safeRet;
          } else {
            return envelope.body !== undefined ? envelope.body : safeRet;
          }
        }

        // 兜底纯字符串分支
        return safeRet;
      };

      global.request = global.fetch;
      window.request = global.fetch;
      var request = global.fetch;
      var fetch = global.fetch;

      global.__syncRuleDynamicBindings = _syncRuleDynamicBindings;

      // 增强 getResCode/getCode：若规则从 hiker://empty 起始或动态切换了 MY_URL，按新 MY_URL 自动懒拉取页面
      global.getResCode = function() {
        var curRaw = (typeof global.MY_URL === 'string') ? global.MY_URL.trim().replace(/^hiker:\/\/empty##/i, '').trim() : '';
        var resolved = _resolveRuleRelativeUrl(curRaw);
        var resolvedCore = _stripHikerUrlModifiers(resolved, true);
        var isHttpTarget = /^https?:\/\/[^\/?#]+/i.test(resolvedCore);
        var preUrl = (typeof global.__preloadedUrl === 'string') ? global.__preloadedUrl.trim().replace(/^hiker:\/\/empty##/i, '').trim() : '';
        var preCore = _stripHikerUrlModifiers(preUrl, true);
        if (global.html && String(global.html).length > 0 && (!isHttpTarget || !preCore || resolvedCore === preCore)) {
          return global.html;
        }
        // 懒拉取使用剥离 ##修饰符 后的干净 URL（保留 ; 参数）；原始 MY_URL 常带 ##1 / ##fypage 占位
        // 剥离 ## 修饰符与 ;get;UTF-8;{headers} 选项；否则 search_url 等带选项的地址会被当成普通 URL 发给源站
        var fetchUrl = isHttpTarget ? _stripHikerUrlModifiers(resolved, true) : resolved;
        if (isHttpTarget && typeof global.request === 'function') {
          global.__lazyResCache = global.__lazyResCache || {};
          if (global.__lazyResCache.hasOwnProperty(fetchUrl)) {
            return global.__lazyResCache[fetchUrl];
          }
          try {
            var fetched = global.request(fetchUrl) || '';
            global.__lazyResCache[fetchUrl] = fetched;
            return fetched;
          } catch (_) {}
        }
        return global.html || '';
      };
      global.getCode = global.getResCode;
      window.getResCode = global.getResCode;
      window.getCode = global.getResCode;

      global.fetchWithHeaders = function(url, options) {
        var opt = (options && typeof options === 'object') ? Object.assign({}, options) : {};
        opt.withHeaders = true;
        return global.fetch(url, opt);
      };
      global.fetchOnlyHeaders = function(url, options) {
        var opt = (options && typeof options === 'object') ? Object.assign({}, options) : {};
        opt.onlyHeaders = true;
        return global.fetch(url, opt);
      };
    ''';
  }
}
