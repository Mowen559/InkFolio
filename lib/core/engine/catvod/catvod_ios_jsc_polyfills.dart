/// iOS JavaScriptCore CatVod 基础内建对象垫片（Buffer / URL / URLSearchParams / Crypto）
///
/// 仅包含中立运行时 API 兼容实现，不包含任何第三方站点或业务脚本。
class CatVodIosJscPolyfills {
  CatVodIosJscPolyfills._();

  static final RegExp _wasmUsageRe = RegExp(r'\bWebAssembly\b|\.wasm\b');

  /// 检测脚本集合是否引用 WebAssembly 或 .wasm 模块（用于按需懒加载 polywasm）
  static bool needsWebAssemblyPolyfill(Iterable<String> sources) {
    for (final s in sources) {
      if (_wasmUsageRe.hasMatch(s)) return true;
    }
    return false;
  }

  static const String script = r'''
  function __utf8ToBytes(str) {
    var s = unescape(encodeURIComponent(String(str)));
    var arr = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) arr[i] = s.charCodeAt(i);
    return arr;
  }
  function __bytesToUtf8(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i++) out += String.fromCharCode(bytes[i]);
    try { return decodeURIComponent(escape(out)); } catch (_) { return out; }
  }
  var __b64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  function __bytesToBase64(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i += 3) {
      var a = bytes[i], b = i + 1 < bytes.length ? bytes[i + 1] : 0, c = i + 2 < bytes.length ? bytes[i + 2] : 0;
      var n = (a << 16) | (b << 8) | c;
      out += __b64Chars[(n >> 18) & 63] + __b64Chars[(n >> 12) & 63];
      out += (i + 1 < bytes.length) ? __b64Chars[(n >> 6) & 63] : '=';
      out += (i + 2 < bytes.length) ? __b64Chars[n & 63] : '=';
    }
    return out;
  }
  function __base64ToBytes(str) {
    var clean = String(str || '').replace(/[^A-Za-z0-9+\/]/g, '');
    var out = [];
    for (var i = 0; i < clean.length; i += 4) {
      var c1 = __b64Chars.indexOf(clean[i]), c2 = __b64Chars.indexOf(clean[i + 1]);
      var c3 = clean[i + 2] ? __b64Chars.indexOf(clean[i + 2]) : -1;
      var c4 = clean[i + 3] ? __b64Chars.indexOf(clean[i + 3]) : -1;
      out.push((c1 << 2) | (c2 >> 4));
      if (c3 >= 0) out.push(((c2 & 15) << 4) | (c3 >> 2));
      if (c4 >= 0) out.push(((c3 & 3) << 6) | c4);
    }
    return new Uint8Array(out);
  }
  function __bytesToHex(bytes) {
    var h = '';
    for (var i = 0; i < bytes.length; i++) h += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16);
    return h;
  }
  function __hexToBytes(str) {
    var s = String(str || '').replace(/\s+/g, '');
    var out = new Uint8Array(Math.floor(s.length / 2));
    for (var i = 0; i < out.length; i++) out[i] = parseInt(s.substr(i * 2, 2), 16) || 0;
    return out;
  }
  if (typeof globalThis.Buffer === 'undefined') {
    function CatBuffer(u8) { this._u8 = u8 instanceof Uint8Array ? u8 : new Uint8Array(u8 || 0); }
    CatBuffer.prototype = Object.create(Uint8Array.prototype);
    Object.defineProperty(CatBuffer.prototype, 'length', { get: function() { return this._u8.length; } });
    CatBuffer.prototype.toString = function(enc) {
      var e = String(enc || 'utf8').toLowerCase();
      if (e === 'base64') return __bytesToBase64(this._u8);
      if (e === 'hex') return __bytesToHex(this._u8);
      return __bytesToUtf8(this._u8);
    };
    CatBuffer.prototype.slice = function(start, end) { return new CatBuffer(this._u8.slice(start, end)); };
    CatBuffer.from = function(val, enc) {
      if (val instanceof CatBuffer) return new CatBuffer(val._u8.slice());
      if (val instanceof Uint8Array) return new CatBuffer(val);
      if (Array.isArray(val)) return new CatBuffer(new Uint8Array(val));
      var e = String(enc || 'utf8').toLowerCase();
      if (e === 'base64') return new CatBuffer(__base64ToBytes(val));
      if (e === 'hex') return new CatBuffer(__hexToBytes(val));
      return new CatBuffer(__utf8ToBytes(val));
    };
    CatBuffer.alloc = function(size, fill) {
      var u8 = new Uint8Array(size || 0);
      if (fill !== undefined) u8.fill(typeof fill === 'number' ? fill : 0);
      return new CatBuffer(u8);
    };
    CatBuffer.isBuffer = function(obj) { return obj instanceof CatBuffer || obj instanceof Uint8Array; };
    CatBuffer.concat = function(list) {
      var total = 0;
      for (var i = 0; i < list.length; i++) total += list[i].length;
      var out = new Uint8Array(total), off = 0;
      for (var j = 0; j < list.length; j++) {
        var src = list[j]._u8 || list[j];
        out.set(src, off); off += src.length;
      }
      return new CatBuffer(out);
    };
    globalThis.Buffer = CatBuffer;
  }
  globalThis.__catBytesToBase64 = __bytesToBase64;
  globalThis.__catBase64ToBytes = __base64ToBytes;
  function __parseQuery(qs) {
    var obj = {}, s = String(qs || '').replace(/^\?/, '');
    if (!s) return obj;
    var pairs = s.split('&');
    for (var i = 0; i < pairs.length; i++) {
      if (!pairs[i]) continue;
      var eq = pairs[i].indexOf('=');
      var k = eq >= 0 ? pairs[i].slice(0, eq) : pairs[i], v = eq >= 0 ? pairs[i].slice(eq + 1) : '';
      try { k = decodeURIComponent(k.replace(/\+/g, ' ')); } catch (_) {}
      try { v = decodeURIComponent(v.replace(/\+/g, ' ')); } catch (_) {}
      obj[k] = v;
    }
    return obj;
  }
  function __stringifyQuery(obj) {
    if (!obj || typeof obj !== 'object') return '';
    var out = [];
    for (var k in obj) {
      if (Object.prototype.hasOwnProperty.call(obj, k) && obj[k] !== undefined && obj[k] !== null) {
        out.push(encodeURIComponent(k) + '=' + encodeURIComponent(String(obj[k])));
      }
    }
    return out.join('&');
  }
  function __parseUrlObj(raw, base) {
    var s = String(raw || '');
    if (base && !/^https?:\/\//i.test(s) && s.indexOf('/') === 0) {
      var bm = String(base).match(/^(https?:\/\/[^\/]+)/i);
      if (bm) s = bm[1] + s;
    }
    var m = s.match(/^([a-zA-Z][a-zA-Z0-9+.-]*:)?\/\/([^\/?#]+)?([^?#]*)(\?[^#]*)?(#.*)?$/);
    if (!m) {
      var qIdx = s.indexOf('?'), pPath = qIdx >= 0 ? s.slice(0, qIdx) : s, pSearch = qIdx >= 0 ? s.slice(qIdx) : '';
      return { protocol: '', host: '', hostname: '', port: '', pathname: pPath || '/', search: pSearch, hash: '', origin: '', href: s, query: __parseQuery(pSearch) };
    }
    var host = m[2] || '', colon = host.lastIndexOf(':');
    return {
      protocol: m[1] || '', host: host, hostname: colon > 0 ? host.slice(0, colon) : host,
      port: colon > 0 ? host.slice(colon + 1) : '', pathname: m[3] || '/', search: m[4] || '',
      hash: m[5] || '', origin: (m[1] || '') + '//' + host, href: s, query: __parseQuery(m[4] || '')
    };
  }
  if (typeof globalThis.URL === 'undefined') {
    globalThis.URL = function(raw, base) {
      var u = __parseUrlObj(raw, base);
      for (var k in u) this[k] = u[k];
      this.searchParams = new globalThis.URLSearchParams(u.search);
      this.toString = function() { return this.href; };
    };
  }
  if (typeof globalThis.URLSearchParams === 'undefined') {
    globalThis.URLSearchParams = function(init) {
      this._m = typeof init === 'object' && init ? Object.assign({}, init) : __parseQuery(init || '');
      this.get = function(k) { return Object.prototype.hasOwnProperty.call(this._m, k) ? this._m[k] : null; };
      this.set = function(k, v) { this._m[k] = String(v); };
      this.has = function(k) { return Object.prototype.hasOwnProperty.call(this._m, k); };
      this.toString = function() { return __stringifyQuery(this._m); };
    };
  }
  function __makeCrypto() {
    function __digest(alg, input, enc) {
      var C = globalThis.CryptoJS, s = input instanceof Uint8Array ? __bytesToUtf8(input) : String(input || '');
      if (!C) throw new Error('__CATVOD_UNSUPPORTED_NODE_MODULE__:crypto(no CryptoJS)');
      var a = String(alg || 'md5').toLowerCase();
      var res = a === 'md5' ? C.MD5(s) : a === 'sha1' ? C.SHA1(s) : a === 'sha256' ? C.SHA256(s) : a === 'sha512' ? C.SHA512(s) : null;
      if (!res) throw new Error('__CATVOD_UNSUPPORTED_NODE_MODULE__:crypto(' + alg + ')');
      if (enc === 'base64') return res.toString(C.enc.Base64);
      if (enc === 'hex') return res.toString(C.enc.Hex);
      return globalThis.Buffer.from(res.toString(C.enc.Hex), 'hex');
    }
    return {
      createHash: function(alg) {
        var acc = '';
        return {
          update: function(d) { acc += d instanceof Uint8Array ? __bytesToUtf8(d) : String(d || ''); return this; },
          digest: function(enc) { return __digest(alg, acc, enc); }
        };
      },
      createHmac: function(alg, key) {
        var acc = '';
        return {
          update: function(d) { acc += d instanceof Uint8Array ? __bytesToUtf8(d) : String(d || ''); return this; },
          digest: function(enc) {
            var C = globalThis.CryptoJS;
            if (!C) throw new Error('__CATVOD_UNSUPPORTED_NODE_MODULE__:crypto.hmac');
            var a = String(alg || 'sha256').toLowerCase();
            var fn = a === 'md5' ? C.HmacMD5 : a === 'sha1' ? C.HmacSHA1 : a === 'sha256' ? C.HmacSHA256 : a === 'sha512' ? C.HmacSHA512 : null;
            if (!fn) throw new Error('__CATVOD_UNSUPPORTED_NODE_MODULE__:crypto.hmac(' + alg + ')');
            var res = fn(acc, String(key || ''));
            if (enc === 'base64') return res.toString(C.enc.Base64);
            if (enc === 'hex') return res.toString(C.enc.Hex);
            return globalThis.Buffer.from(res.toString(C.enc.Hex), 'hex');
          }
        };
      },
      randomBytes: function(len) {
        var b = new Uint8Array(len || 0);
        for (var i = 0; i < b.length; i++) b[i] = Math.floor(Math.random() * 256);
        return globalThis.Buffer.from(b);
      },
      randomUUID: function() {
        return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, function(c) {
          var r = Math.random() * 16 | 0; return (c === 'x' ? r : (r & 3 | 8)).toString(16);
        });
      }
    };
  }
''';
}
