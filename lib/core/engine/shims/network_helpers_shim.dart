/// 海阔视界 JS 垫片：URL 构造、批量抓取、PC UA 请求与公共存储/缓存辅助 API
class HikerNetworkHelpersShim {
  HikerNetworkHelpersShim._();

  static String build() {
    return r'''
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

        var _encodeBuildUrlVal = function(v) {
          return encodeURIComponent(String(v)).replace(/%25([0-9a-f]{2})/gi, '%$1');
        };
        var pairs = [];
        for (var pKey in params) {
          pairs.push(_encodeBuildUrlVal(pKey) + '=' + _encodeBuildUrlVal(params[pKey]));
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
        if (/xmljson\.dex(?:[?#]|$)/i.test(u) || /xmljson\.dex$/i.test(dst)) {
          return dst;
        }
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
    ''';
  }
}
