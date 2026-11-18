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
      // 0. 字符串链式调用防崩垫片
      if (!String.prototype.then) {
        String.prototype.then = function(onResolve) {
          return typeof onResolve === 'function' ? onResolve(this.toString()) : this;
        };
      }
      if (!String.prototype.catch) {
        String.prototype.catch = function() { return this; };
      }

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

      // 海阔官方标准 API: getCookie(url)
      global.getCookie = function(url) {
        var domain = _extractDomain(url);
        return (domain && global._cookieJar[domain]) ? global._cookieJar[domain] : '';
      };

      // 海阔官方标准 API: setCookie(url, cookieStr)
      global.setCookie = function(url, cookieStr) {
        var domain = _extractDomain(url);
        if (!domain || !cookieStr) return;
        var cur = global._cookieJar[domain] || '';
        global._cookieJar[domain] = _mergeCookies(cur, cookieStr);
      };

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

        // 核心同步拦截 3: hiker://files/ 本地文件直接返回空防崩
        if (url.indexOf('hiker://files/') === 0) {
          return '';
        }

        // 核心同步拦截 3.5: hiker://assets/beautify.js 等脚本垫片
        if (url.indexOf('beautify.js') !== -1) {
          return 'window.js_beautify = function(code) { return String(code || ""); };';
        }

        // 核心同步拦截 4: 如果请求的是当前预取的网页且已成功预取，直接同步返回；若未预取成功则放行真实网络请求
        if ((url === global.MY_URL || url === global.__preloadedUrl) && global.html && String(global.html).length > 0) {
          return global.html;
        }

        options = options || {};
        var method = 'GET';
        var headers = {};
        var body = '';
        var timeout = 12000;
        var withHeaders = false;
        var redirect = true;
        var toHex = false;

        if (typeof options === 'string') {
          body = options;
          method = 'POST';
        } else if (typeof options === 'object') {
          method = (options.method || (options.body || options.data ? 'POST' : 'GET')).toUpperCase();
          headers = options.headers || {};
          body = options.body || options.data || '';
          timeout = options.timeout || 12000;
          withHeaders = !!(options.withHeaders || options.withStatusCode);
          if (options.redirect === false) redirect = false;
          if (options.toHex === true) toHex = true;
        }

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

          if (withHeaders) {
            // 满足海阔规则对 withHeaders 的官方标准信封契约 (ro = JSON.parse(r); ro.body; ro.headers)
            return safeRet;
          } else {
            // 普通模式：返回纯正文 body 字符串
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

      global.post = function(url, dataOrOptions, headers) {
        var opt = { method: 'POST' };
        if (dataOrOptions && typeof dataOrOptions === 'object' && (dataOrOptions.body || dataOrOptions.headers || dataOrOptions.data)) {
          opt.body = dataOrOptions.body || dataOrOptions.data || '';
          opt.headers = dataOrOptions.headers || {};
          if (dataOrOptions.timeout) opt.timeout = dataOrOptions.timeout;
          if (dataOrOptions.withHeaders) opt.withHeaders = true;
        } else {
          opt.body = dataOrOptions;
          opt.headers = headers;
        }
        return global.fetch(url, opt);
      };

      global.get = function(url, headers) {
        return global.fetch(url, { method: 'GET', headers: headers });
      };

    })(typeof globalThis !== 'undefined' ? globalThis : (typeof window !== 'undefined' ? window : this));
    ''';
  }
}
