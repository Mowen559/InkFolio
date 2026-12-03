/// 海阔规则级油猴脚本 (GM_*) 兼容与 playRule 播放前拦截钩子
class GmUserscriptShim {
  GmUserscriptShim._();

  static String build() {
    return r'''
      (function() {
        var PREFIX = '__gm_val_::';
        var KEYS_INDEX = '__gm_val_keys__';
        function readKeys() {
          try {
            var raw = typeof global.getItem === 'function' ? global.getItem(KEYS_INDEX, '[]') : '[]';
            var arr = JSON.parse(String(raw || '[]'));
            return Array.isArray(arr) ? arr : [];
          } catch (_) { return []; }
        }
        function writeKeys(keys) {
          try {
            if (typeof global.setItem === 'function') global.setItem(KEYS_INDEX, JSON.stringify(keys));
          } catch (_) {}
        }
        global.GM_getValue = function(key, defVal) {
          try {
            var raw = typeof global.getItem === 'function' ? global.getItem(PREFIX + String(key || ''), '') : '';
            if (raw === '' || raw === undefined || raw === null) return defVal;
            return JSON.parse(String(raw));
          } catch (_) { return defVal; }
        };
        global.GM_setValue = function(key, val) {
          var name = String(key || '');
          try {
            if (typeof global.setItem === 'function') global.setItem(PREFIX + name, JSON.stringify(val));
            var keys = readKeys();
            if (keys.indexOf(name) === -1) { keys.push(name); writeKeys(keys); }
          } catch (_) {}
        };
        global.GM_deleteValue = function(key) {
          var name = String(key || '');
          try {
            if (typeof global.clearItem === 'function') global.clearItem(PREFIX + name);
            else if (typeof global.setItem === 'function') global.setItem(PREFIX + name, '');
            writeKeys(readKeys().filter(function(k) { return k !== name; }));
          } catch (_) {}
        };
        global.GM_listValues = function() { return readKeys(); };
        global.GM_addStyle = function() { return null; };
        global.GM_xmlhttpRequest = function(details) {
          var opts = details && typeof details === 'object' ? details : {};
          var url = String(opts.url || '').trim();
          if (!url || typeof global.fetch !== 'function') {
            if (typeof opts.onerror === 'function') opts.onerror({ status: 0, error: 'fetch unavailable' });
            return { abort: function() {} };
          }
          try {
            var body = global.fetch(url, {
              method: String(opts.method || 'GET').toUpperCase(),
              headers: opts.headers && typeof opts.headers === 'object' ? opts.headers : {},
              body: opts.data
            });
            var text = body == null ? '' : String(body);
            if (typeof opts.onload === 'function') {
              opts.onload({ status: 200, statusText: 'OK', finalUrl: url, responseText: text, response: text });
            }
          } catch (e) {
            if (typeof opts.onerror === 'function') opts.onerror({ status: 0, error: String(e) });
          }
          return { abort: function() {} };
        };
        global.applyPlayRule = function(rawUrl, ruleObj) {
          var url = String(rawUrl || '').trim();
          if (!url) return url;
          var hook = (ruleObj && ruleObj.playRule) || global.playRule;
          if (!hook) return url;
          try {
            if (typeof hook === 'function') {
              var res = hook(url, ruleObj || global.MY_RULE || {});
              if (typeof res === 'string' && res.trim()) return res.trim();
            } else if (typeof hook === 'string' && hook.trim()) {
              var s = hook.trim().replace(/^js:/, '').trim();
              var prevUrl = global.MY_URL, prevInput = global.input;
              global.MY_URL = url; global.input = url;
              var out;
              try {
                out = (0, eval)(s);
              } finally {
                global.MY_URL = prevUrl; global.input = prevInput;
              }
              if (typeof out === 'string' && out.trim()) return out.trim();
            }
          } catch (_) {}
          return url;
        };
      })();
    ''';
  }
}
