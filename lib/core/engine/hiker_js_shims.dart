/// 海阔视界 JavaScript 核心垫片与环境扩展层 (HikerJsShims)
///
/// 专职负责：
/// 1. 全局 Session CookieJar 会话镜像与管理 (getCookie / setCookie / fetchCookie)；
/// 2. 网络请求与信封协议拦截 (支持 withHeaders: true 标准响应信封结构，杜绝解析空指针)；
/// 3. 海阔视界内置伪协议 (hiker://page, hiker://home@, hiker://files 等) 同步分流；
/// 4. 为庞大的 js_engine.dart 减负，将大段内嵌 JS 垫片逻辑系统化解耦抽离。
class HikerJsShims {
  /// 生成 Cookie 管理与带有信封包装能力的 fetch/request 垫片脚本
  static String getCookieAndFetchEnvelopeShim() {
    return r'''
    (function(global) {
      // 0. 基础原型链防崩垫片与容错增强
      (function() {
        var _origKeys = Object.keys;
        Object.keys = function(o) {
          if (o === null || o === undefined) return [];
          return _origKeys.call(Object, o);
        };
        if (Object.entries) {
          var _origEntries = Object.entries;
          Object.entries = function(o) {
            if (o === null || o === undefined) return [];
            return _origEntries.call(Object, o);
          };
        }
        if (Object.values) {
          var _origValues = Object.values;
          Object.values = function(o) {
            if (o === null || o === undefined) return [];
            return _origValues.call(Object, o);
          };
        }
      })();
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
        var merged = _mergeCookies(hostCk, localCk);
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

      // 海阔官方标准 API: fetchCookie(url, options)
      global.fetchCookie = function(url, options) {
        options = options || {};
        options.withHeaders = true;
        global.fetch(url, options);
        return global.getCookie(url);
      };

      // 2. 增强型 fetch / request 核心拦截器 (完美支持 withHeaders: true 信封协议与自动 Session 会话保持)
      global.fetch = function(url, options) {
        url = String(url || '');

        // 核心同步拦截 1: hiker://page/xxx 返回该子页面的原始完整对象 (包含 rule, path, name，支持跨规则与内置元模板)
        if (url.indexOf('hiker://page/') === 0) {
          var pathAndQuery = url.substring(13);
          var qIdx = pathAndQuery.indexOf('?');
          var p = (qIdx !== -1 ? pathAndQuery.substring(0, qIdx) : pathAndQuery).trim();
          var targetRule = '';
          if (qIdx !== -1) {
            var qStr = pathAndQuery.substring(qIdx + 1);
            var mRule = qStr.match(/(?:^|&)rule=([^&]+)/);
            if (mRule) {
              try { targetRule = decodeURIComponent(mRule[1]); } catch(e) { targetRule = mRule[1]; }
            }
          }

          // 1. 若为当前规则且当前规则已有该 page
          if (!targetRule || (typeof MY_RULE !== 'undefined' && targetRule === MY_RULE.title)) {
            var rawObj = (global.__rawPagesMap && global.__rawPagesMap[p]);
            if (rawObj && rawObj.rule) {
              return JSON.stringify(rawObj);
            }
          }

          // 2. 跨规则或内置元模板查找
          try {
            var pageObjStr = sendMessage('__native_getPageObjectByRuleAndPath', JSON.stringify({ rule: targetRule, path: p }));
            if (pageObjStr && typeof pageObjStr === 'string' && pageObjStr.length > 0) {
              return pageObjStr;
            }
          } catch(e) {}

          var fallbackObj = (global.__rawPagesMap && global.__rawPagesMap[p]) || { path: p, rule: '' };
          return JSON.stringify(fallbackObj);
        }

        // 核心同步拦截 2: hiker://home@xxx 返回规则信息 (对齐海阔生态: 真实探测已安装规则，未安装则返回空字符串防假阳性)
        if (url.indexOf('hiker://home@') === 0) {
          var homeTitle = url.substring(13).split('?')[0];
          if (typeof MY_RULE !== 'undefined' && homeTitle === MY_RULE.title) {
            return JSON.stringify(MY_RULE);
          }
          var ruleInfo = '';
          try {
            ruleInfo = sendMessage('__native_getRuleByTitle', homeTitle);
          } catch(e) {}
          return (typeof ruleInfo === 'string' && ruleInfo.length > 0) ? ruleInfo : '';
        }

        // 核心同步拦截 3: hiker://files/ 与 file:// 本地沙箱文件读取 (对齐原生 fetch('hiker://files/...') 与 fetch('file:///...'))
        if ((url.indexOf('hiker://files/') === 0 || url.indexOf('file://') === 0) &&
            (!options || (typeof options === 'object' && !options.withHeaders && !options.withStatusCode && !options.onlyHeaders && !options.toHex))) {
          if (typeof global.readFile === 'function') {
            try { return String(global.readFile(url) || ''); } catch (_) {}
          }
          return '';
        }

        // 核心同步拦截 3.5: hiker://assets/beautify.js 等脚本垫片
        if (url.indexOf('beautify.js') !== -1) {
          return 'window.js_beautify = function(code) { return String(code || ""); };';
        }

        // 核心同步拦截 4: 如果请求的是当前预取的网页且已成功预取，直接同步返回；若要求特殊选项则放行真实网络请求
        var isPlainGet = !options || (typeof options === 'object' && !options.withHeaders && !options.withStatusCode && !options.onlyHeaders && options.redirect !== false && !options.toHex && !options.body && !options.data && (!options.method || String(options.method).toUpperCase() === 'GET'));
        if (isPlainGet && (url === global.MY_URL || url === global.__preloadedUrl) && global.html && String(global.html).length > 0) {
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
        var wantEnvelope = withHeaders || withStatusCode || onlyHeaders;

        // 自动注入当前域名的 Session Cookie
        var domain = _extractDomain(url);
        var hasExplicitCookie = false;
        for (var hk in headers) {
          if (hk.toLowerCase() === 'cookie') {
            hasExplicitCookie = true;
            if (domain && headers[hk]) {
              global.setCookie(url, headers[hk]);
            }
            break;
          }
        }
        if (!hasExplicitCookie && domain && global._cookieJar[domain]) {
          headers['Cookie'] = global._cookieJar[domain];
        }

        // 跨宿主同步调用
        var syncRet = '';
        try {
          syncRet = sendMessage('__native_fetch_sync', JSON.stringify({
            url: url,
            method: method,
            headers: headers,
            body: body,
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

        var safeRet = (syncRet !== undefined && syncRet !== null && typeof syncRet === 'string') ? syncRet : '';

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
      global.buildUrl = function(url, obj) {
        var res = String(url || '');
        if (!obj || typeof obj !== 'object') return res;

        var hashIdx = res.indexOf('#');
        var beforeHash = hashIdx !== -1 ? res.slice(0, hashIdx) : res;
        var hash = hashIdx !== -1 ? res.slice(hashIdx) : '';

        var qIdx = beforeHash.indexOf('?');
        var path = qIdx !== -1 ? beforeHash.slice(0, qIdx) : beforeHash;
        var qs = qIdx !== -1 ? beforeHash.slice(qIdx + 1) : '';

        var params = {};
        if (qs) {
          var segs = qs.split('&');
          for (var i = 0; i < segs.length; i++) {
            var seg = segs[i];
            if (!seg) continue;
            var eq = seg.indexOf('=');
            var k = eq !== -1 ? seg.slice(0, eq) : seg;
            var v = eq !== -1 ? seg.slice(eq + 1) : '';
            try { k = decodeURIComponent(k); } catch (_) {}
            try { v = decodeURIComponent(v); } catch (_) {}
            params[k] = v;
          }
        }

        for (var key in obj) {
          if (!Object.prototype.hasOwnProperty.call(obj, key)) continue;
          var val = obj[key];
          if (val === null || val === undefined) {
            delete params[key];
          } else {
            params[key] = String(val);
          }
        }

        var pairs = [];
        for (var pKey in params) {
          pairs.push(encodeURIComponent(pKey) + '=' + encodeURIComponent(params[pKey]));
        }

        var newQs = pairs.join('&');
        return path + (newQs ? ('?' + newQs) : '') + hash;
      };

      global.batchFetch = function(tasks, options) {
        if (!Array.isArray(tasks) || tasks.length === 0) return [];
        var normalized = [];
        var hasHttp = false;
        for (var i = 0; i < tasks.length; i++) {
          var task = tasks[i];
          var defOpt = Array.isArray(options) ? options[i] : options;
          var isObj = task && typeof task === 'object';
          var u = isObj ? String(task.url || '') : String(task || '');
          var opt = (isObj && task.options != null) ? task.options : (isObj ? task : (defOpt || {}));
          if (u.indexOf('http://') === 0 || u.indexOf('https://') === 0) hasHttp = true;
          normalized.push({ url: u, options: opt });
        }
        if (hasHttp) {
          try {
            var rawBatch = sendMessage('__native_batchFetch', JSON.stringify(normalized));
            if (typeof rawBatch === 'string' && rawBatch.charAt(0) === '[') {
              var parsedBatch = JSON.parse(rawBatch);
              if (Array.isArray(parsedBatch) && parsedBatch.length === tasks.length) {
                return parsedBatch;
              }
            }
          } catch (_) {}
        }
        return normalized.map(function(item) {
          return item.url ? global.fetch(item.url, item.options) : '';
        });
      };
      global.bf = global.batchFetch;
      window.batchFetch = global.batchFetch;
      window.bf = global.batchFetch;
      window.fetchWithHeaders = global.fetchWithHeaders;
      window.fetchOnlyHeaders = global.fetchOnlyHeaders;
      window.buildUrl = global.buildUrl;

      global.post = function(url, dataOrOptions, headers) {
        var opt = { method: 'POST' };
        if (dataOrOptions && typeof dataOrOptions === 'object' && (dataOrOptions.body || dataOrOptions.headers || dataOrOptions.data)) {
          opt.body = dataOrOptions.body || dataOrOptions.data || '';
          opt.headers = dataOrOptions.headers || {};
          if (dataOrOptions.timeout) opt.timeout = dataOrOptions.timeout;
          if (dataOrOptions.withHeaders) opt.withHeaders = true;
          if (dataOrOptions.withStatusCode) opt.withStatusCode = true;
          if (dataOrOptions.redirect === false) opt.redirect = false;
          if (dataOrOptions.toHex) opt.toHex = true;
        } else {
          opt.body = dataOrOptions;
          opt.headers = headers;
        }
        return global.fetch(url, opt);
      };
      global.postRequest = global.post;
      window.postRequest = global.post;

      global.get = function(url, headers) {
        return global.fetch(url, { method: 'GET', headers: headers });
      };

      var _DEFAULT_PC_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
      global.fetchPC = function(url, options) {
        var opt = (options && typeof options === 'object') ? Object.assign({}, options) : {};
        var hdrs = (opt.headers && typeof opt.headers === 'object') ? Object.assign({}, opt.headers) : {};
        var hasUa = false;
        for (var k in hdrs) {
          if (k.toLowerCase() === 'user-agent') { hasUa = true; break; }
        }
        if (!hasUa) hdrs['User-Agent'] = _DEFAULT_PC_UA;
        opt.headers = hdrs;
        return global.fetch(url, opt);
      };
      global.postPC = function(url, dataOrOptions, headers) {
        var opt = { method: 'POST', headers: Object.assign({ 'User-Agent': _DEFAULT_PC_UA }, headers || {}) };
        if (dataOrOptions && typeof dataOrOptions === 'object' && (dataOrOptions.body !== undefined || dataOrOptions.data !== undefined || dataOrOptions.headers)) {
          opt.body = dataOrOptions.body !== undefined ? dataOrOptions.body : (dataOrOptions.data || '');
          if (dataOrOptions.headers) opt.headers = Object.assign({ 'User-Agent': _DEFAULT_PC_UA }, dataOrOptions.headers);
          if (dataOrOptions.timeout) opt.timeout = dataOrOptions.timeout;
          if (dataOrOptions.withHeaders) opt.withHeaders = true;
          if (dataOrOptions.withStatusCode) opt.withStatusCode = true;
          if (dataOrOptions.redirect === false) opt.redirect = false;
        } else {
          opt.body = dataOrOptions;
        }
        return global.fetch(url, opt);
      };
      window.fetchPC = global.fetchPC;
      window.postPC = global.postPC;

      global.getPublicItem = function(key, defVal) {
        try {
          var res = sendMessage('__native_publicItem', JSON.stringify({ op: 'get', key: String(key || ''), def: defVal !== undefined ? String(defVal) : '' }));
          return (res !== undefined && res !== null && res !== '') ? String(res) : (defVal !== undefined ? String(defVal) : '');
        } catch (_) { return defVal !== undefined ? String(defVal) : ''; }
      };
      global.setPublicItem = function(key, val) {
        try {
          sendMessage('__native_publicItem', JSON.stringify({ op: 'set', key: String(key || ''), value: String(val ?? '') }));
        } catch (_) {}
      };
      global.clearPublicItem = function(key) {
        try {
          sendMessage('__native_publicItem', JSON.stringify({ op: 'clear', key: String(key || '') }));
        } catch (_) {}
      };
      window.getPublicItem = global.getPublicItem;
      window.setPublicItem = global.setPublicItem;
      window.clearPublicItem = global.clearPublicItem;

      global.deleteCache = function(url) {
        try {
          if (global._fetchCacheMap) {
            if (url) delete global._fetchCacheMap[String(url)];
            else global._fetchCacheMap = {};
          }
          if (global._requireCache) {
            if (url) delete global._requireCache[String(url)];
            else global._requireCache = {};
          }
        } catch (_) {}
      };
      global.requireDownload = function(url, savePath, headers) {
        var u = String(url || '').trim();
        if (!u) return '';
        var dst = String(savePath || ('hiker://files/cache/req_' + Date.now() + '.js'));
        var diskExists = false;
        try {
          var rawEx = sendMessage('__native_fileExist', dst);
          diskExists = rawEx === true || rawEx === 'true';
        } catch (_) {}
        if (diskExists) {
          var existing = typeof global.readFile === 'function' ? global.readFile(dst) : '';
          if (existing && String(existing).trim().length > 0) return dst;
        }
        var content = global.fetch(u, headers ? { headers: headers } : {});
        if (content) {
          if (typeof global.writeFile === 'function') {
            try { global.writeFile(dst, String(content)); } catch (_) {}
          }
          try {
            sendMessage('__native_writeFile', JSON.stringify({ path: dst, content: String(content) }));
          } catch (_) {}
        }
        return dst;
      };
      window.deleteCache = global.deleteCache;
      window.requireDownload = global.requireDownload;

      global.hexToBytes = function(hex) {
        var clean = String(hex || '').replace(/[^0-9a-fA-F]/g, '');
        var out = [];
        for (var i = 0; i + 1 < clean.length; i += 2) {
          out.push(parseInt(clean.substr(i, 2), 16));
        }
        return out;
      };
      global.hexToBase64 = function(hex) {
        try {
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'hexToBase64', value: String(hex || '') }));
          return typeof res === 'string' ? res : '';
        } catch (_) { return ''; }
      };
      global.writeHexFile = function(filePath, hexStr) {
        try {
          var res = sendMessage('__native_writeHexFile', JSON.stringify({ path: String(filePath || ''), hex: String(hexStr || '') }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      global.saveImage = function(urlOrHex, savePath) {
        var src = String(urlOrHex || '').trim();
        if (!src) return '';
        var dst = String(savePath || ('hiker://files/cache/img_' + Date.now() + '.jpg'));
        if (src.indexOf('http://') === 0 || src.indexOf('https://') === 0) {
          var hex = global.fetch(src, { toHex: true });
          if (hex && global.writeHexFile(dst, hex)) return dst;
          return '';
        }
        if (/^[0-9a-fA-F]+$/.test(src) && src.length >= 16) {
          return global.writeHexFile(dst, src) ? dst : '';
        }
        return dst;
      };
      global.createQRCode = function(text) {
        var raw = String(text || '');
        if (!raw) return '';
        var escaped = raw.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        var svg = '<svg xmlns="http://www.w3.org/2000/svg" width="240" height="240"><rect width="100%" height="100%" fill="#fff"/><text x="12" y="120" font-size="12" fill="#111">' + escaped.slice(0, 64) + '</text></svg>';
        return 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
      };
      window.hexToBytes = global.hexToBytes;
      window.hexToBase64 = global.hexToBase64;
      window.writeHexFile = global.writeHexFile;
      window.saveImage = global.saveImage;
      window.createQRCode = global.createQRCode;

      global.showSelectOptions = function(titleOrOpts, options, callback) {
        var payload = (titleOrOpts && typeof titleOrOpts === 'object')
          ? titleOrOpts
          : { title: String(titleOrOpts || '请选择'), options: Array.isArray(options) ? options : [], callback: typeof callback === 'function' ? callback.toString() : String(callback || '') };
        var actionObj = { action: 'showSelectOptions', payload: payload };
        try {
          if (!Array.isArray(global.__uiActions)) global.__uiActions = [];
          global.__uiActions.push(actionObj);
        } catch (_) {}
        try {
          sendMessage('__native_uiAction', JSON.stringify(actionObj));
        } catch (_) {}
      };
      global.backToHome = function() {
        try { sendMessage('__native_uiAction', JSON.stringify({ action: 'backToHome' })); } catch (_) {}
      };
      global.back = function(refresh) {
        try { sendMessage('__native_back', JSON.stringify({ refresh: !!refresh })); } catch (_) {}
      };
      global.closeMe = function() {
        try { sendMessage('__native_back', JSON.stringify({ refresh: false })); } catch (_) {}
      };
      global.setPageReverse = function(reverse) {
        try { sendMessage('__native_uiAction', JSON.stringify({ action: 'setPageReverse', payload: !!reverse })); } catch (_) {}
      };
      window.showSelectOptions = global.showSelectOptions;
      window.backToHome = global.backToHome;
      window.back = global.back;
      window.closeMe = global.closeMe;
      window.setPageReverse = global.setPageReverse;

      global.png2Ts = function(raw) {
        try {
          var res = sendMessage('__native_png2Ts', JSON.stringify({ value: String(raw || '') }));
          return typeof res === 'string' ? res : '';
        } catch (_) { return ''; }
      };
      global.addWebProxyRule = function(ruleId, config) {
        try {
          return sendMessage('__native_webProxy', JSON.stringify({ op: 'add', id: String(ruleId || ''), config: config })) || '';
        } catch (_) { return ''; }
      };
      global.refreshWebProxyRule = function(ruleId, config) {
        try {
          return sendMessage('__native_webProxy', JSON.stringify({ op: 'refresh', id: String(ruleId || ''), config: config })) || '';
        } catch (_) { return ''; }
      };
      global.removeWebProxyRule = function(ruleId) {
        try {
          var res = sendMessage('__native_webProxy', JSON.stringify({ op: 'remove', id: String(ruleId || '') }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      global.proxyClearM3u8 = function() {
        try {
          sendMessage('__native_webProxy', JSON.stringify({ op: 'clearM3u8' }));
          return true;
        } catch (_) { return false; }
      };
      global.toCorrectJSONString = function(raw) {
        try {
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'toCorrectJson', value: String(raw ?? '') }));
          return typeof res === 'string' ? res : String(raw ?? '');
        } catch (_) { return String(raw ?? ''); }
      };
      global.copyFiles = function(src, dst) {
        try {
          var res = sendMessage('__native_copyFiles', JSON.stringify({ src: String(src || ''), dst: String(dst || '') }));
          return res === 'true' || res === true;
        } catch (_) { return false; }
      };
      window.png2Ts = global.png2Ts;
      window.addWebProxyRule = global.addWebProxyRule;
      window.refreshWebProxyRule = global.refreshWebProxyRule;
      window.removeWebProxyRule = global.removeWebProxyRule;
      window.proxyClearM3u8 = global.proxyClearM3u8;
      window.toCorrectJSONString = global.toCorrectJSONString;
      window.copyFiles = global.copyFiles;

      // 核心对齐 1: 顶层全局 md5 哈希支持
      global.md5 = function(str) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.MD5) {
            return CryptoJS.MD5(String(str != null ? str : '')).toString();
          }
        } catch (_) {}
        return '';
      };
      window.md5 = global.md5;

      // 核心对齐 2: DOM 带下划线基础函数与多级列表拆解
      global._pd = function(html, rule, baseUrl) {
        return typeof global.pd === 'function' ? global.pd(html, rule, baseUrl) : '';
      };
      global._pdfh = function(html, rule) {
        return typeof global.pdfh === 'function' ? global.pdfh(html, rule) : '';
      };
      global._pdfa = function(html, rule) {
        return typeof global.pdfa === 'function' ? global.pdfa(html, rule) : [];
      };
      global._pdfl = function(html, r1, r2, r3, r4, r5) {
        var list = global._pdfa(html, r1);
        if (!Array.isArray(list)) return [];
        return list.map(function(item) {
          return {
            v1: r2 ? global._pdfh(item, r2) : '',
            v2: r3 ? global._pdfh(item, r3) : '',
            v3: r4 ? global._pdfh(item, r4) : '',
            v4: r5 ? global._pdfh(item, r5) : ''
          };
        });
      };
      global.pdfl = global._pdfl;
      window._pd = global._pd;
      window._pdfh = global._pdfh;
      window._pdfa = global._pdfa;
      window._pdfl = global._pdfl;
      window.pdfl = global.pdfl;

      // 核心对齐 3: joinUrl 与路径智能拼接 (combinPath / combinePath)
      global.joinUrl = function(base, rel) {
        if (!rel) return String(base || '');
        if (!base) return String(rel || '');
        try {
          if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rel)) return rel;
          if (rel.indexOf('//') === 0) {
            var scheme = base.indexOf('https:') === 0 ? 'https:' : 'http:';
            return scheme + rel;
          }
          var cleanBase = String(base).split(';')[0].trim();
          var bUrl = cleanBase.match(/^https?:\/\/[^\/]+/i);
          var root = bUrl ? bUrl[0] : '';
          if (rel.charAt(0) === '/') return root + rel;
          var pathPart = cleanBase.replace(/\?.*$/, '').replace(/#.*$/, '');
          var lastSlash = pathPart.lastIndexOf('/');
          var dir = lastSlash > 8 ? pathPart.substring(0, lastSlash + 1) : cleanBase + '/';
          return dir + rel;
        } catch (_) {
          return rel;
        }
      };
      global.combinPath = global.joinUrl;
      global.combinePath = global.joinUrl;
      window.joinUrl = global.joinUrl;
      window.combinPath = global.combinPath;
      window.combinePath = global.combinePath;

      // 核心对齐 4: 动态项检索 _findItem / _findItemsByCls
      global._findItem = function(id) {
        var targetId = String(id != null ? id : '');
        var list = (Array.isArray(global.d) ? global.d : (global.__HK_ITEMS__ && Array.isArray(global.__HK_ITEMS__) ? global.__HK_ITEMS__ : null));
        if (list) {
          for (var i = 0; i < list.length; i++) {
            var it = list[i];
            if (it && (String(it.id) === targetId || (it.extra && String(it.extra.id) === targetId))) {
              if (it && (!it.extra || typeof it.extra !== 'object')) {
                it.extra = {};
              }
              return it;
            }
          }
        }
        return { id: targetId, title: '', url: '', extra: {} };
      };
      global._findItemsByCls = function(cls) {
        var targetCls = String(cls != null ? cls : '');
        var list = (Array.isArray(global.d) ? global.d : (global.__HK_ITEMS__ && Array.isArray(global.__HK_ITEMS__) ? global.__HK_ITEMS__ : null));
        if (!list) return [];
        return list.filter(function(it) {
          var c = (it && it.cls) || (it && it.extra && it.extra.cls);
          if (!c) return false;
          return typeof c === 'string' && (c === targetCls || c.split(' ').indexOf(targetCls) !== -1);
        });
      };
      global.findItem = global._findItem;
      global.findItemsByCls = global._findItemsByCls;
      window._findItem = global._findItem;
      window._findItemsByCls = global._findItemsByCls;
      window.findItem = global.findItem;
      window.findItemsByCls = global.findItemsByCls;

      // 核心对齐 5: 编码转换函数 decodeStr 与 encodeStr
      global.decodeStr = function(str, charset) {
        var s = String(str != null ? str : '');
        var cs = String(charset || 'UTF-8').toUpperCase();
        try {
          if (cs === 'UTF-8' || cs === 'UTF8') return decodeURIComponent(s);
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'decodeStr', value: s, charset: cs }));
          return typeof res === 'string' && res.length > 0 ? res : decodeURIComponent(s);
        } catch (_) { return s; }
      };
      global.encodeStr = function(str, charset) {
        var s = String(str != null ? str : '');
        var cs = String(charset || 'UTF-8').toUpperCase();
        try {
          if (cs === 'UTF-8' || cs === 'UTF8') return encodeURIComponent(s);
          var res = sendMessage('__native_codec', JSON.stringify({ op: 'encodeStr', value: s, charset: cs }));
          return typeof res === 'string' && res.length > 0 ? res : encodeURIComponent(s);
        } catch (_) { return s; }
      };
      window.decodeStr = global.decodeStr;
      window.encodeStr = global.encodeStr;

      // 核心对齐 6: 变量自省 listMyVarKeys
      global.listMyVarKeys = function(ruleTitle) {
        try {
          var res = sendMessage('__native_listMyVarKeys', String(ruleTitle || ''));
          if (typeof res === 'string' && res.charAt(0) === '[') return JSON.parse(res);
          return Array.isArray(res) ? res : [];
        } catch (_) { return []; }
      };
      window.listMyVarKeys = global.listMyVarKeys;

      // 核心对齐 7: XPath 解析器支持 (xpath / xpathArray / xpa)
      global.xpath = function(html, exp) {
        try {
          return sendMessage('__native_parseDom', JSON.stringify({
            html: String(html || ''),
            selector: String(exp || ''),
            array: false,
            isXpath: true
          })) || '';
        } catch (_) { return ''; }
      };
      global.xpathArray = function(html, exp) {
        try {
          var res = sendMessage('__native_parseDom', JSON.stringify({
            html: String(html || ''),
            selector: String(exp || ''),
            array: true,
            isXpath: true
          }));
          if (Array.isArray(res)) return res;
          if (typeof res === 'string' && res.charAt(0) === '[') return JSON.parse(res);
          return [];
        } catch (_) { return []; }
      };
      global.xpa = global.xpathArray;
      window.xpath = global.xpath;
      window.xpathArray = global.xpathArray;
      window.xpa = global.xpa;

      // 核心对齐 8: 常用专用生命周期与别名回调
      global.setStrResult = function(val) {
        if (typeof global.setResult === 'function') global.setResult(val);
      };
      global.setSearchResult = function(val) {
        if (typeof global.setResult === 'function') global.setResult(val);
      };
      global.setLastChapterResult = function(val) {
        if (typeof global.setResult === 'function') global.setResult(val);
      };
      global.postRequest = global.post;
      global.refreshVideoSource = function(url, hd) {
        try {
          sendMessage('__native_x5Action', JSON.stringify({ action: 'refreshVideoSource', url: String(url || ''), headers: hd || {} }));
        } catch (_) {}
      };
      global.refreshVideoUrl = function(url, mode) {
        try {
          sendMessage('__native_x5Action', JSON.stringify({ action: 'refreshVideoUrl', url: String(url || ''), mode: mode || '' }));
        } catch (_) {}
      };
      global.getPageTitle = function() {
        try {
          var res = sendMessage('__native_getPageTitle', '');
          return typeof res === 'string' && res.length > 0 ? res : (global.MY_RULE ? String(global.MY_RULE.title || '') : '');
        } catch (_) {
          return global.MY_RULE ? String(global.MY_RULE.title || '') : '';
        }
      };
      global.findJavaClass = global.loadJavaClass || function() { return {}; };
      global.evalPrivateJS = function(key) {
        var code = typeof global.getPrivateJS === 'function' ? global.getPrivateJS(key) : '';
        return code ? (1, eval)(code) : null;
      };
      global.cacheCode0 = function(code) {
        if (typeof global.cacheCode === 'function') global.cacheCode(code);
      };
      global.getEpubContent0 = function(p, u) {
        return typeof global.getEpubContent === 'function' ? global.getEpubContent(p, u) : '';
      };
      function fixM3u8(url, content, options) {
        return sendMessage('__native_fixM3u8', JSON.stringify({
          url: String(url || ''),
          content: String(content || ''),
          options: (options && typeof options === 'object') ? options : {}
        })) || String(content || '');
      }
      global.fixM3u8 = fixM3u8;

      function cacheM3u8(url, options) {
        var u = String(url || '');
        if (!u) return '';
        var opts = (options && typeof options === 'object') ? options : {};
        var raw = typeof global.fetch === 'function' ? global.fetch(u, opts) : '';
        if (!raw) return u;
        var cleaned = fixM3u8(u, raw, opts);
        var cached = sendMessage('__native_cacheM3u8', JSON.stringify({ url: u, content: cleaned }));
        return (cached && String(cached).length > 0) ? String(cached) : u;
      }
      global.cacheM3u8 = cacheM3u8;

      function batchCacheM3u8(params) {
        if (!Array.isArray(params)) return [];
        var out = [];
        for (var i = 0; i < params.length; i++) {
          var item = params[i];
          if (typeof item === 'string') {
            out.push(cacheM3u8(item, {}));
          } else if (item && typeof item === 'object') {
            out.push(cacheM3u8(item.url || '', item.options || item));
          } else {
            out.push('');
          }
        }
        return out;
      }
      global.batchCacheM3u8 = batchCacheM3u8;

      function getColTypes() {
        return sendMessage('__native_rulesMeta', JSON.stringify({ op: 'colTypes' })) || '[]';
      }
      global.getColTypes = getColTypes;

      function getRuleCount() {
        var res = sendMessage('__native_rulesMeta', JSON.stringify({ op: 'count' }));
        return Number(res) || 0;
      }
      global.getRuleCount = getRuleCount;

      function getLastRules(count) {
        return sendMessage('__native_rulesMeta', JSON.stringify({ op: 'lastRules', count: Number(count) || 10 })) || '[]';
      }
      global.getLastRules = getLastRules;

      function setLastChapterRule(ruleStr) {
        sendMessage('__native_setLastChapterRule', String(ruleStr || ''));
      }
      global.setLastChapterRule = setLastChapterRule;

      function refreshX5WebView(url) {
        sendMessage('__native_x5Action', JSON.stringify({ action: 'refreshUrl', payload: String(url || '') }));
      }
      global.refreshX5WebView = refreshX5WebView;

      function refreshX5Desc(desc) {
        sendMessage('__native_x5Action', JSON.stringify({ action: 'refreshDesc', payload: String(desc || '') }));
      }
      global.refreshX5Desc = refreshX5Desc;

      function sharePaste(content, paste) {
        return sendMessage('__native_sharePaste', JSON.stringify({ content: String(content || ''), paste: paste ? String(paste) : null })) || '';
      }
      global.sharePaste = sharePaste;

      global.log = function(msg) {
        try { sendMessage('__native_log', String(msg || '')); } catch (_) {}
      };

      function fetchAsync(url, options, key, callback) {
        var opts = options;
        var cbKey = key;
        var cb = callback;
        if (typeof options === 'function') {
          cb = options; opts = {}; cbKey = '';
        } else if (typeof key === 'function') {
          cb = key; cbKey = '';
        }
        var res = '';
        try { res = (typeof global.fetch === 'function') ? global.fetch(url, opts || {}) : ''; } catch (e) { res = ''; }
        if (typeof cb === 'function') {
          try {
            if (cbKey !== undefined && cbKey !== '') cb(cbKey, res);
            else cb(res);
          } catch (e2) {
            try { sendMessage('__native_log', 'fetchAsync callback error: ' + e2); } catch (_) {}
          }
        }
        return res;
      }
      function requestAsync(url, options, key, callback) {
        return fetchAsync(url, options, key, callback);
      }
      global.fetchAsync = fetchAsync;
      global.requestAsync = requestAsync;

      function fetchCache(url, hours, options) {
        var u = String(url || '');
        if (!u) return '';
        var ttlMs = (Number(hours) > 0 ? Number(hours) : 24) * 3600000;
        var hashStr = (typeof global.md5 === 'function') ? global.md5(u) : encodeURIComponent(u);
        var cacheKey = '__fetchCache_' + hashStr;
        try {
          var rawCached = (typeof global.getMyVar === 'function') ? global.getMyVar(cacheKey, '') : '';
          if (rawCached) {
            var parsed = JSON.parse(rawCached);
            if (parsed && parsed.t && (Date.now() - parsed.t) < ttlMs && typeof parsed.d === 'string') {
              return parsed.d;
            }
          }
        } catch (_) {}
        var body = (typeof global.fetch === 'function') ? global.fetch(u, options || {}) : '';
        if (body && body.length > 0 && body.length < 200000) {
          try {
            if (typeof global.putMyVar === 'function') {
              global.putMyVar(cacheKey, JSON.stringify({ t: Date.now(), d: body }));
            }
          } catch (_) {}
        }
        return body;
      }
      global.fetchCache = fetchCache;

      function getPrivateJS(key) {
        return (typeof global.getMyVar === 'function') ? global.getMyVar('__private_js_' + String(key || ''), '') : '';
      }
      global.getPrivateJS = getPrivateJS;

      var _listeners = {};
      global._listeners = _listeners;
      function addListener(event, fn) {
        if (!event || typeof fn !== 'function') return;
        if (!Array.isArray(_listeners[event])) _listeners[event] = [];
        _listeners[event].push(fn);
      }
      global.addListener = addListener;

      global.__dispatchLifecycleEvent = function(event) {
        var list = _listeners[event];
        if (!Array.isArray(list)) return;
        for (var i = 0; i < list.length; i++) {
          try { list[i](); } catch (e) {
            try { sendMessage('__native_log', 'lifecycle(' + event + ') error: ' + e); } catch (_) {}
          }
        }
      };


      global.justTestSign = function() { return ''; };
      global.getPrivacyPasswordLen = function() { return 0; };
      global.checkPrivacyPassword = function() { return true; };
      global.refreshReadData = function() {};

      // === PythonHiker 与 Chaquopy 兼容沙箱门面 ===
      var PySpiderProxy = function(pyurl, key, attr) {
        this.pyurl = pyurl;
        this.key = key || pyurl;
        this.attr = attr || 'Spider';
        this._props = {};
      };
      PySpiderProxy.prototype.put = function(propName, value) {
        this._props[propName] = value;
      };
      PySpiderProxy.prototype.get = function(propName) {
        return this._props[propName];
      };

      var PyModuleWrapper = function(pyurl, key) {
        this.pyurl = pyurl;
        this.key = key || pyurl;
      };
      PyModuleWrapper.prototype.callAttr = function(attrName) {
        return new PySpiderProxy(this.pyurl, this.key, attrName);
      };

      var PythonHiker = {
        _resolvePyPath: function(pyurl) {
          if (!pyurl) return '';
          try {
            var nativePath = sendMessage('__native_getPath', String(pyurl));
            if (nativePath && nativePath.length > 0) {
              var clean = String(nativePath).replace(new RegExp('^file:///?', 'i'), '');
              try { return decodeURIComponent(clean); } catch (_) { return clean; }
            }
          } catch (_) {}
          var raw = String(pyurl).replace(new RegExp('^file:///?', 'i'), '');
          try { return decodeURIComponent(raw); } catch (_) { return raw; }
        },

        runPy: function(pyurl, key, isNew) {
          var resolvedPath = this._resolvePyPath(pyurl);
          var k = key || resolvedPath;
          try {
            sendMessage('__native_py_rpc', JSON.stringify({
              action: 'load',
              pyPath: resolvedPath,
              key: k,
              isNew: Boolean(isNew)
            }));
          } catch (_) {}
          return new PyModuleWrapper(resolvedPath, k);
        },

        runPyGetResult: function(pyurl, funcName) {
          var args = Array.prototype.slice.call(arguments, 2);
          var resolvedPath = this._resolvePyPath(pyurl);
          var proxy = new PySpiderProxy(resolvedPath, resolvedPath, 'Spider');
          return this.callFunc.apply(this, [proxy, funcName].concat(args));
        },

        runPyGetReuslt: function() {
          return this.runPyGetResult.apply(this, arguments);
        },

        callFunc: function(spiderProxy, funcName) {
          if (!spiderProxy) return null;
          var args = Array.prototype.slice.call(arguments, 2);
          var pyPath = this._resolvePyPath(spiderProxy.pyurl);
          var key = spiderProxy.key || pyPath;

          if (funcName === 'setExtendInfo' && args.length > 0) {
            spiderProxy.put('extendInfo', args[0]);
          }

          var payload = {
            action: 'invoke',
            key: key,
            pyPath: pyPath,
            method: funcName,
            args: args || []
          };

          try {
            var rawRes = sendMessage('__native_py_rpc', JSON.stringify(payload));
            if (rawRes !== undefined && rawRes !== null) {
              var jsonRes = rawRes;
              if (typeof rawRes === 'string' && rawRes.trim().length > 0) {
                try { jsonRes = JSON.parse(rawRes); } catch (_) {}
              }
              if (jsonRes && typeof jsonRes === 'object') {
                if (jsonRes.code === '200' || jsonRes.code === 200) {
                  return jsonRes.data;
                }
                if (jsonRes.code === '404' && funcName === 'getDependence') {
                  return [];
                }
                if (jsonRes.data !== undefined) {
                  return jsonRes.data;
                }
                return jsonRes;
              }
              return jsonRes;
            }
          } catch (e) {
            try { sendMessage('__native_log', '[PythonHiker] ' + funcName + ' 异常: ' + e); } catch (_) {}
          }

          if (funcName === 'getDependence') return [];
          if (funcName === 'homeVideoContent' || funcName === 'homeContent') {
            return {
              class: [{ type_id: 'err', type_name: 'Python源提示' }],
              list: [{
                vod_id: 'err_notice',
                vod_name: 'Python 引擎未能生成数据',
                vod_remarks: '执行异常'
              }]
            };
          }
          return null;
        },

        toInt: function(val) {
          var num = parseInt(val, 10);
          return isNaN(num) ? 1 : num;
        },

        toPyJson: function(obj) {
          return obj;
        }
      };

      global.PythonHiker = PythonHiker;
      global.initChaquopy = function() { return true; };

      // === Dalvik / Java 反射与 Chaquopy 全端虚拟沙箱垫片 ===
      global.Packages = global.Packages || {};
      global.Packages.dalvik = global.Packages.dalvik || {};
      global.Packages.dalvik.system = global.Packages.dalvik.system || {};
      global.Packages.dalvik.system.DexClassLoader = function() {
        this.loadClass = function(n) { return global.findJavaClass(n); };
        this.getResource = function() { return null; };
        this.getResourceAsStream = function() { return null; };
      };

      global.org = global.org || {};
      global.org.mozilla = global.org.mozilla || {};
      global.org.mozilla.javascript = global.org.mozilla.javascript || {};
      global.org.mozilla.javascript.NativeJavaClass = function(scope, clazz) {
        if (clazz && typeof clazz === 'object') return clazz;
        return function() { return clazz; };
      };

      global.java = global.java || {};
      global.java.lang = global.java.lang || {};
      global.java.lang.System = global.java.lang.System || {};
      if (typeof global.java.lang.System.getProperty !== 'function') {
        global.java.lang.System.getProperty = function(k) {
          if (k === 'os.arch') return 'arm64';
          return '';
        };
      }
      global.java.lang.Thread = {
        currentThread: function() {
          return {
            getContextClassLoader: function() {
              return {
                loadClass: function(n) { return global.findJavaClass(n); }
              };
            }
          };
        }
      };
      global.java.lang.Class = {
        forName: function(n) {
          return global.findJavaClass(n);
        }
      };

      global.java = global.java || {};
      global.java.io = global.java.io || {};
      global.java.io.File = function(pathStr, subName) {
        var full = pathStr || '';
        if (subName) {
          full = String(full).replace(/[\/\\]+$/, '') + '/' + subName;
        }
        full = String(full).replace(/^\/([a-zA-Z]:)/, '$1');
        try { full = decodeURIComponent(full); } catch (_) {}
        this.path = full;
        this.exists = function() {
          if (/[\/\\]chaquopy[\/\\]/i.test(full) || /[\/\\]chaquopy$/i.test(full)) {
            if (/chaquopy\.apk$|classes\.dex$|arm64-v8a$|libs_py$|chaquopy_rt\.jar$/i.test(full)) {
              return true;
            }
          }
          return Boolean(global.fileExist(full));
        };
        this.getName = function() {
          var p = String(full).replace(/[\/\\]+$/, '');
          var idx = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
          return idx >= 0 ? p.substring(idx + 1) : p;
        };
        this.getAbsolutePath = function() {
          return this.path;
        };
        this.toPath = function() {
          return this.path;
        };
        this.isDirectory = function() {
          if (/arm64-v8a$|libs_py$|chaquopy$/i.test(full)) {
            return true;
          }
          return Boolean(global.fileExist(full));
        };
        this.isFile = function() {
          if (/chaquopy\.apk$|classes\.dex$|chaquopy_rt\.jar$/i.test(full)) {
            return true;
          }
          return Boolean(global.fileExist(full));
        };
        this.length = function() {
          return 0;
        };
        this.lastModified = function() {
          return Date.now();
        };
        this.mkdirs = function() {
          return true;
        };
        this.listFiles = function() {
          if (typeof global.sendMessage !== 'function') return [];
          var rawList = global.sendMessage('__native_listDir', full);
          var list = [];
          try {
            list = typeof rawList === 'string' ? JSON.parse(rawList) : rawList;
          } catch (_) {}
          if (!Array.isArray(list)) return [];
          return list.map(function(item) {
            var subFile = new global.java.io.File(item.path);
            subFile.isDirectory = function() { return Boolean(item.isDirectory); };
            subFile.isFile = function() { return Boolean(item.isFile); };
            subFile.length = function() { return Number(item.size || 0); };
            subFile.lastModified = function() { return Number(item.mtime || 0); };
            return subFile;
          });
        };
      };

      global.java.nio = global.java.nio || {};
      global.java.nio.file = global.java.nio.file || {};
      global.java.nio.file.StandardCopyOption = { REPLACE_EXISTING: 1 };
      global.java.nio.file.Files = {
        copy: function(src, dst, opt) {
          var s = (typeof src === 'object' && src !== null && src.path) ? src.path : String(src);
          var d = (typeof dst === 'object' && dst !== null && dst.path) ? dst.path : String(dst);
          if (typeof global.sendMessage === 'function') {
            global.sendMessage('__native_copyFiles', JSON.stringify({ src: s, dst: d }));
          }
          return true;
        }
      };

      if (typeof global.readDir !== 'function') {
        global.readDir = function(dirPath) {
          if (typeof global.sendMessage !== 'function') return [];
          var rawList = global.sendMessage('__native_listDir', String(dirPath || ''));
          var list = [];
          try {
            list = typeof rawList === 'string' ? JSON.parse(rawList) : rawList;
          } catch (_) {}
          if (!Array.isArray(list)) return [];
          return list.map(function(item) { return item.name; });
        };
      }

      global.java.util = global.java.util || {};
      global.java.util.zip = global.java.util.zip || {};
      global.java.util.zip.ZipFile = function() {
        this.getEntry = function() { return null; };
        this.close = function() {};
      };
      if (!global.java.util.Base64 || typeof global.java.util.Base64.getEncoder !== 'function') {
        global.java.util.Base64 = global.java.util.Base64 || {};
        if (typeof global.java.util.Base64.getDecoder !== 'function') {
          global.java.util.Base64.getDecoder = function() {
            return {
              decode: function(b64) { return b64; }
            };
          };
        }
      }

      if (typeof global.getCurrentActivity !== 'function') {
        global.getCurrentActivity = function() {
          return {
            getBaseContext: function() {
              return {
                getAssets: function() {
                  return { open: function() { return { close: function() {} }; } };
                },
                getClass: function() { return { getName: function() { return 'VirtualContext'; } }; }
              };
            },
            getAssets: function() {
              return { open: function() { return { close: function() {} }; } };
            }
          };
        };
      }

      var _virtualPyhubRt = {
        _attrs: {},
        get: function(attr) {
          if (attr === 'RT_VER') return 'bf1e4cc7';
          return this._attrs[attr];
        },
        callAttr: function(attrName) {
          var args = Array.prototype.slice.call(arguments, 1);
          if (attrName === 'setup' || attrName === 'warm' || attrName === 'reset') {
            return 'ok';
          }
          if (attrName === 'stat') {
            return JSON.stringify({
              ver: '3.13.0 (DeepCloud Virtual Chaquopy)',
              mods: { 'requests': true, 'bs4': true, 'Crypto': true, 'lxml': true },
              inst: ['default'],
              path: ['virtual://libs_py']
            });
          }
          if (attrName === 'invoke') {
            var sid = args[0];
            var pyPath = args[1];
            var ext = args[2];
            var namesJson = args[4];
            var candsJson = args[5];

            var names = [];
            var cands = [];
            try { names = typeof namesJson === 'string' ? JSON.parse(namesJson) : namesJson; } catch (_) {}
            try { cands = typeof candsJson === 'string' ? JSON.parse(candsJson) : candsJson; } catch (_) {}

            var method = (names && names.length > 0) ? names[0] : 'homeContent';
            var methodArgs = (cands && cands.length > 0) ? cands[0] : [];

            var spiderProxy = new PySpiderProxy(pyPath, sid, 'Spider');
            if (ext) spiderProxy.put('extendInfo', ext);

            var result = PythonHiker.callFunc.apply(PythonHiker, [spiderProxy, method].concat(methodArgs));
            if (result === null || result === undefined) {
              return 'null';
            }
            if (typeof result === 'string') {
              return JSON.stringify({ __str: result });
            }
            return JSON.stringify(result);
          }
          if (attrName === 'many') {
            return '[]';
          }
          return 'null';
        }
      };

      var _virtualPython = {
        isStarted: function() { return true; },
        start: function() { return true; },
        getInstance: function() {
          return {
            getModule: function(modName) {
              if (modName === 'sys') {
                return {
                  get: function(prop) {
                    if (prop === 'path') {
                      return {
                        asList: function() {
                          return {
                            size: function() { return 1; },
                            get: function() { return ''; },
                            add: function() {}
                          };
                        }
                      };
                    }
                    if (prop === 'modules') {
                      return {
                        callAttr: function(cmd, name, val) {
                          if (cmd === 'get') return (name === 'pyhub_rt') ? _virtualPyhubRt : null;
                          if (cmd === '__setitem__') return val;
                          return null;
                        }
                      };
                    }
                    return null;
                  }
                };
              }
              if (modName === 'types') {
                return {
                  callAttr: function() { return _virtualPyhubRt; }
                };
              }
              if (modName === 'base.hiker') {
                return {
                  put: function() {},
                  get: function() { return function() {}; }
                };
              }
              if (modName === 'pyhub_rt') return _virtualPyhubRt;
              return PythonHiker.runPy(modName);
            },
            getBuiltins: function() {
              return {
                callAttr: function() { return null; },
                put: function() {}
              };
            }
          };
        }
      };

      var _prevFindJava = global.findJavaClass;
      global.findJavaClass = function(name) {
        if (name === 'com.chaquo.python.Python') {
          return _virtualPython;
        }
        if (name === 'com.chaquo.python.PyObject') {
          return {
            fromJava: function(x) { return x; }
          };
        }
        if (name === 'com.chaquo.python.android.AndroidPlatform') {
          return function() { return {}; };
        }
        if (typeof _prevFindJava === 'function') {
          return _prevFindJava(name);
        }
        return {};
      };

      window.setStrResult = global.setStrResult;
      window.setSearchResult = global.setSearchResult;
      window.setLastChapterResult = global.setLastChapterResult;
      window.postRequest = global.postRequest;
      window.refreshVideoSource = global.refreshVideoSource;
      window.refreshVideoUrl = global.refreshVideoUrl;
      window.getPageTitle = global.getPageTitle;
      window.findJavaClass = global.findJavaClass;
      window.evalPrivateJS = global.evalPrivateJS;
      window.cacheCode0 = global.cacheCode0;
      window.getEpubContent0 = global.getEpubContent0;
      window.justTestSign = global.justTestSign;
      window.getPrivacyPasswordLen = global.getPrivacyPasswordLen;
      window.checkPrivacyPassword = global.checkPrivacyPassword;
      window.refreshReadData = global.refreshReadData;
      window.initChaquopy = global.initChaquopy;
      window.PythonHiker = global.PythonHiker;
      window.Packages = global.Packages;
      window.org = global.org;
      window.java = global.java;
      window.getCurrentActivity = global.getCurrentActivity;

      window.fixM3u8 = global.fixM3u8;
      window.cacheM3u8 = global.cacheM3u8;
      window.batchCacheM3u8 = global.batchCacheM3u8;
      window.getColTypes = global.getColTypes;
      window.getRuleCount = global.getRuleCount;
      window.getLastRules = global.getLastRules;
      window.setLastChapterRule = global.setLastChapterRule;
      window.refreshX5WebView = global.refreshX5WebView;
      window.refreshX5Desc = global.refreshX5Desc;
      window.sharePaste = global.sharePaste;
      window.log = global.log;
      window.fetchAsync = global.fetchAsync;
      window.requestAsync = global.requestAsync;
      window.fetchCache = global.fetchCache;
      window.getPrivateJS = global.getPrivateJS;
      window.addListener = global.addListener;
      window._listeners = global._listeners;
      window.yiji = global.yiji;

    })(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this));
    ''';
  }
}
