/// 海阔视界 JS 垫片：生命周期钩子、异步请求、M3U8 缓存与规则元信息 API
class HikerLifecycleAndProxyShim {
  HikerLifecycleAndProxyShim._();

  static String build() {
    return r'''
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
        var hNum = (hours === undefined || hours === null || hours === '') ? 24 : Number(hours);
        var hashStr = (typeof global.md5 === 'function') ? global.md5(u) : encodeURIComponent(u);
        var cacheKey = '__fetchCache_' + hashStr;
        var staleData = '';
        try {
          var rawCached = (typeof global.getMyVar === 'function') ? global.getMyVar(cacheKey, '') : '';
          if (rawCached) {
            var parsed = JSON.parse(rawCached);
            if (parsed && typeof parsed.d === 'string' && parsed.d.length > 0) {
              staleData = parsed.d;
              if (hNum < 0) return staleData;
              if (hNum > 0 && parsed.t && (Date.now() - parsed.t) < hNum * 3600000) {
                return staleData;
              }
            }
          }
        } catch (_) {}
        var body = (typeof global.fetch === 'function') ? global.fetch(u, options || {}) : '';
        var trimmed = String(body || '').trim();
        var isInvalid = trimmed.length === 0 ||
            trimmed.indexOf('<!DOCTYPE') === 0 ||
            trimmed.indexOf('<html') === 0 ||
            (trimmed.length < 2000 && (
              trimmed.indexOf('404: Not Found') !== -1 ||
              trimmed.indexOf('403 Forbidden') !== -1 ||
              trimmed.indexOf('502 Bad Gateway') !== -1
            ));
        if (isInvalid && staleData) {
          return staleData;
        }
        if (!isInvalid && body && body.length < 200000) {
          try {
            if (typeof global.putMyVar === 'function') {
              global.putMyVar(cacheKey, JSON.stringify({ t: Date.now(), d: body }));
            }
          } catch (_) {}
        }
        return body || '';
      }
      global.fetchCache = fetchCache;
      global.fc = fetchCache;
      if (typeof window !== 'undefined') {
        window.fetchCache = fetchCache;
        window.fc = fetchCache;
      }

      global.registerTask = global.registerTask || function(id, intervalMs, code) {};
      global.unRegisterTask = global.unRegisterTask || function(id) {};
      if (typeof window !== 'undefined') {
        window.registerTask = global.registerTask;
        window.unRegisterTask = global.unRegisterTask;
      }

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
    ''';
  }
}
