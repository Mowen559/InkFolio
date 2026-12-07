import '../shims/java_net_nio_shim_script.dart';

/// JS 沙箱跨平台 Java/Android 垫片、编解码、URL 构造与云剪贴板解析脚本生成器
///
/// 专职负责 java/android 兼容层（含 URLEncoder/URLDecoder/UUID）、URL-Safe Base64 & atob/btoa、
/// 支持同名覆盖的 buildUrl 以及支持密码/HTML 实体解码的 parsePaste。
class SandboxRuntimeShims {
  SandboxRuntimeShims._();

  static String build() {
    return '''
      // 1. Java / Android 跨平台安全垫片
      if (typeof global.java === 'undefined') global.java = {};
      if (!global.java.lang) global.java.lang = {};
      if (!global.java.lang.Thread) global.java.lang.Thread = {};
      global.java.lang.System = global.java.lang.System || {
        currentTimeMillis: function() { return Date.now(); },
        nanoTime: function() { return Date.now() * 1000000; }
      };
      global.java.lang.String = global.java.lang.String || String;
      global.java.lang.Integer = global.java.lang.Integer || Number;
      global.java.lang.Long = global.java.lang.Long || global.java.lang.Integer;
      global.java.lang.Boolean = global.java.lang.Boolean || Boolean;
      global.java.lang.Thread.sleep = function(ms) {
        var n = Math.max(0, Math.min(5000, parseInt(ms, 10) || 0));
        if (n > 0 && typeof sendMessage === 'function') {
          sendMessage('__native_sleep', JSON.stringify({ ms: n }));
        }
      };
      global.java.lang.Thread.currentThread = function() {
        return {
          getName: function() { return 'main'; },
          getId: function() { return 1; },
          isInterrupted: function() { return false; },
          interrupt: function() {}
        };
      };
      global.java.net = global.java.net || {};
      global.java.net.URLEncoder = global.java.net.URLEncoder || {
        encode: function(s) { return encodeURIComponent(String(s || '')); }
      };
      global.java.net.URLDecoder = global.java.net.URLDecoder || {
        decode: function(s) {
          try { return decodeURIComponent(String(s || '').replace(/\\+/g, ' ')); }
          catch (_) { return String(s || ''); }
        }
      };
      global.java.util = global.java.util || { Date: Date };
      global.java.util.UUID = global.java.util.UUID || {
        randomUUID: function() {
          var s = 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c) {
            var r = Math.random() * 16 | 0;
            return (c === 'x' ? r : (r & 0x3 | 0x8)).toString(16);
          });
          return { toString: function() { return s; } };
        }
      };

      if (typeof global.Packages === 'undefined') global.Packages = { java: global.java };
      global.Thread = global.java.lang.Thread;

      if (typeof global.android === 'undefined') {
        global.android = {
          content: { Context: {} },
          os: {
            Build: {
              VERSION: { SDK_INT: 34 },
              VERSION_CODES: { O: 26, P: 28, Q: 29, R: 30, S: 31, T: 33, U: 34 }
            }
          },
          widget: {},
          app: {},
          view: { View: function() {} }
        };
      }
      if (!global.android.os) global.android.os = {};
      if (!global.android.os.Build) {
        global.android.os.Build = {
          VERSION: { SDK_INT: 34 },
          VERSION_CODES: { O: 26, P: 28, Q: 29, R: 30, S: 31, T: 33, U: 34 }
        };
      }
      // JavaAdapter / JavaImporter / importClass / importPackage 由 @deepcloud/hiker-shims 统一提供

      // 2. 标准 + URL-Safe Base64 编解码与 atob / btoa 挂载
      var _b64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
      function _b64Encode(str) {
        if (str === null || str === undefined) return '';
        if (Array.isArray(str) || (typeof Uint8Array !== 'undefined' && str instanceof Uint8Array) || (typeof Int8Array !== 'undefined' && str instanceof Int8Array)) {
          var res = '';
          var len = str.length;
          var k = 0;
          for (; k + 2 < len; k += 3) {
            var b1 = str[k] & 0xff;
            var b2 = str[k + 1] & 0xff;
            var b3 = str[k + 2] & 0xff;
            res += _b64Chars.charAt(b1 >> 2);
            res += _b64Chars.charAt(((b1 & 3) << 4) | (b2 >> 4));
            res += _b64Chars.charAt(((b2 & 15) << 2) | (b3 >> 6));
            res += _b64Chars.charAt(b3 & 63);
          }
          if (k < len) {
            var b1 = str[k] & 0xff;
            res += _b64Chars.charAt(b1 >> 2);
            if (k + 1 < len) {
              var b2 = str[k + 1] & 0xff;
              res += _b64Chars.charAt(((b1 & 3) << 4) | (b2 >> 4));
              res += _b64Chars.charAt((b2 & 15) << 2);
              res += '=';
            } else {
              res += _b64Chars.charAt((b1 & 3) << 4);
              res += '==';
            }
          }
          return res;
        }
        try {
          if (typeof sendMessage === 'function') {
            return String(sendMessage('__native_base64Encode', JSON.stringify({ v: String(str) })) || '');
          }
        } catch (_) {}
        var utf8Str = unescape(encodeURIComponent(String(str)));
        var output = '';
        var i = 0;
        while (i < utf8Str.length) {
          var chr1 = utf8Str.charCodeAt(i++);
          var chr2 = utf8Str.charCodeAt(i++);
          var chr3 = utf8Str.charCodeAt(i++);
          var enc1 = chr1 >> 2;
          var enc2 = ((chr1 & 3) << 4) | (chr2 >> 4);
          var enc3 = ((chr2 & 15) << 2) | (chr3 >> 6);
          var enc4 = chr3 & 63;
          if (isNaN(chr2)) { enc3 = enc4 = 64; }
          else if (isNaN(chr3)) { enc4 = 64; }
          output += _b64Chars.charAt(enc1) + _b64Chars.charAt(enc2) + _b64Chars.charAt(enc3) + _b64Chars.charAt(enc4);
        }
        return output;
      }

      function _b64Decode(str) {
        if (!str) return '';
        try {
          if (typeof sendMessage === 'function') {
            return String(sendMessage('__native_base64Decode', JSON.stringify({ v: String(str) })) || '');
          }
        } catch (_) {}
        var normalized = String(str).replace(/-/g, '+').replace(/_/g, '/').replace(/[^A-Za-z0-9+/=]/g, '');
        while (normalized.length % 4 !== 0) normalized += '=';
        var output = '';
        var i = 0;
        while (i < normalized.length) {
          var enc1 = _b64Chars.indexOf(normalized.charAt(i++));
          var enc2 = _b64Chars.indexOf(normalized.charAt(i++));
          var enc3 = _b64Chars.indexOf(normalized.charAt(i++));
          var enc4 = _b64Chars.indexOf(normalized.charAt(i++));
          if (enc1 < 0 || enc2 < 0) break;
          var chr1 = (enc1 << 2) | (enc2 >> 4);
          var chr2 = ((enc2 & 15) << 4) | (enc3 >> 2);
          var chr3 = ((enc3 & 3) << 6) | enc4;
          output += String.fromCharCode(chr1);
          if (enc3 >= 0 && enc3 !== 64) output += String.fromCharCode(chr2);
          if (enc4 >= 0 && enc4 !== 64) output += String.fromCharCode(chr3);
        }
        try { return decodeURIComponent(escape(output)); }
        catch (_) { return output; }
      }

      global.base64Encode = global.toBase64 = global.base64 = _b64Encode;
      global.base64Decode = global.fromBase64 = _b64Decode;
      if (typeof global.btoa !== 'function') global.btoa = _b64Encode;
      if (typeof global.atob !== 'function') global.atob = _b64Decode;

      // 2.5 官方 window0 兼容对象 (挂载 btoa, atob, location 与 Proxy 全局兜底)
      var _window0 = {
        btoa: function(s) { return typeof global.btoa === 'function' ? global.btoa(s) : _b64Encode(s); },
        atob: function(s) { return typeof global.atob === 'function' ? global.atob(s) : _b64Decode(s); },
        get location() {
          return {
            href: String((typeof MY_URL !== 'undefined' ? MY_URL : '') || ''),
            pathname: '',
            search: '',
            hash: '',
            host: '',
            hostname: ''
          };
        },
        document: {
          cookie: '',
          title: ''
        }
      };
      if (typeof Proxy !== 'undefined') {
        _window0 = new Proxy(_window0, {
          get: function(target, prop) {
            if (prop in target) return target[prop];
            if (typeof global !== 'undefined' && prop in global) return global[prop];
            if (typeof window !== 'undefined' && prop in window) return window[prop];
            return undefined;
          }
        });
      }
      global.window0 = _window0;
      if (typeof window !== 'undefined') window.window0 = _window0;
      if (typeof globalThis !== 'undefined') globalThis.window0 = _window0;

      global.urlEncode = function(s) { return encodeURIComponent(String(s || '')); };
      global.urlDecode = function(s) {
        try { return decodeURIComponent(String(s || '')); } catch (_) { return String(s || ''); }
      };

      // 3. 增强 buildUrl：支持覆盖已有同名参数、过滤空值并完整保留 #hash
      global.buildUrl = function(url, obj) {
        var res = String(url || '');
        if (!obj || typeof obj !== 'object') return res;

        var hashIdx = res.indexOf('#');
        var beforeHash = hashIdx !== -1 ? res.slice(0, hashIdx) : res;
        var hashPart = hashIdx !== -1 ? res.slice(hashIdx) : '';

        var qIdx = beforeHash.indexOf('?');
        var basePath = qIdx !== -1 ? beforeHash.slice(0, qIdx) : beforeHash;
        var existingQs = qIdx !== -1 ? beforeHash.slice(qIdx + 1) : '';

        var paramOrder = [];
        var paramMap = {};
        if (existingQs) {
          existingQs.split('&').forEach(function(pair) {
            if (!pair) return;
            var eq = pair.indexOf('=');
            var k = eq !== -1 ? decodeURIComponent(pair.slice(0, eq)) : decodeURIComponent(pair);
            var v = eq !== -1 ? pair.slice(eq + 1) : '';
            if (!paramMap.hasOwnProperty(k)) paramOrder.push(k);
            paramMap[k] = v;
          });
        }

        for (var key in obj) {
          if (obj.hasOwnProperty(key) && obj[key] !== undefined && obj[key] !== null) {
            if (!paramMap.hasOwnProperty(key)) paramOrder.push(key);
            paramMap[key] = encodeURIComponent(String(obj[key]));
          }
        }

        var parts = paramOrder.map(function(k) { return encodeURIComponent(k) + '=' + paramMap[k]; });
        return basePath + (parts.length > 0 ? '?' + parts.join('&') : '') + hashPart;
      };

      // 4. 云剪贴板在线解析（支持带密码 PasteMe、cmd.im HTML 实体解码与 NetCut/TextDB 双源容错）
      function _decodeHtmlEntities(raw) {
        if (!raw || raw.indexOf('&') === -1) return raw || '';
        return raw
          .replace(/&quot;/g, '"').replace(/&#34;/g, '"')
          .replace(/&apos;/g, "'").replace(/&#39;/g, "'")
          .replace(/&lt;/g, '<').replace(/&gt;/g, '>')
          .replace(/&amp;/g, '&');
      }

      global.parsePaste = function(url) {
        var rawInput = String(url || '');
        url = rawInput.split('小程序：')[0].split('插件：')[0].split(/[\\r\\n]+/)[0].trim();
        if (!url) return '';
        try {
          if (url.indexOf('云5') !== -1 || url.indexOf('cmd.im') !== -1) {
            var seg5 = url.split('/').filter(function(s) { return s.length > 0; });
            var codeId5 = seg5[seg5.length - 1];
            var html = global.fetch('https://cmd.im/' + codeId5);
            if (html) {
              var boxMatch = new RegExp('<(?:div|pre)[^>]*class=["\\x27][^"\\x27]*\\\\btest_box\\\\b[^"\\x27]*["\\x27][^>]*>([\\\\s\\\\S]*?)</(?:div|pre)>', 'i').exec(html);
              if (boxMatch && boxMatch[1]) return _decodeHtmlEntities(boxMatch[1].trim());
              var pIdx = html.indexOf('<pre');
              if (pIdx !== -1) {
                var start = html.indexOf('>', pIdx) + 1;
                var end = html.indexOf('</pre>', start);
                if (start > 0 && end > start) return _decodeHtmlEntities(html.substring(start, end).trim());
              }
              return _decodeHtmlEntities(html.trim());
            }
          }
          if (url.indexOf('云6') !== -1 || url.indexOf('pasteme') !== -1) {
            var seg6 = url.split('/').filter(function(s) { return s.length > 0; });
            var codeParam = seg6[seg6.length - 1] || '';
            if (codeParam.indexOf('@') === -1 && seg6.length >= 2) {
              var maybePwd = seg6[seg6.length - 2];
              if (maybePwd && maybePwd !== 'xxxxxx' && maybePwd !== 'getContent' &&
                  maybePwd.indexOf('云6') === -1 && maybePwd.indexOf('pasteme') === -1) {
                codeParam = codeParam + '@' + maybePwd;
              }
            }
            var resp = global.fetch('https://pasteme.tyrantg.com/api/getContent/' + codeParam, {
              headers: { 'Referer': 'https://pasteme.tyrantg.com/' }
            });
            if (resp) {
              try {
                var j = JSON.parse(resp);
                if (j && j.data) return _decodeHtmlEntities(String(j.data).trim());
              } catch (_) {}
            }
            try { sendMessage('__native_log', '[parsePaste] PasteMe 获取失败: ' + codeParam); } catch (_) {}
          }
          if (url.indexOf('云2') !== -1 || url.indexOf('textdb') !== -1 || url.indexOf('netcut') !== -1) {
            var seg2 = url.split('/').filter(function(s) { return s.length > 0; });
            var codeId2 = seg2[seg2.length - 1];
            var netcut = global.fetch('https://netcut.cn/api/note/data/?note_id=' + codeId2);
            if (netcut) {
              try {
                var jn = JSON.parse(netcut);
                if (jn && jn.data && jn.data.note_content) return _decodeHtmlEntities(String(jn.data.note_content).trim());
              } catch (_) {}
            }
            var tdb = global.fetch('https://textdb.online/' + codeId2);
            if (tdb && tdb.trim().length > 5 && tdb.trim().indexOf('<!DOCTYPE') !== 0) {
              return _decodeHtmlEntities(tdb.trim());
            }
          }
        } catch (e) {}
        return String(url || '');
      };
      ${JavaNetNioShimScript.build()}
    ''';
  }
}
