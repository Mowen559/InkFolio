import 'dart:convert';

/// 生成兼容 LX Music v2 自定义音源协议的 `globalThis.lx` 沙箱前置脚本
String buildLxScriptPrelude({
  required String scriptName,
  required String scriptVersion,
  required String rawCode,
  String? payloadJson,
  bool invokeHandler = true,
}) {
  final safeName = jsonEncode(scriptName);
  final safeVer = jsonEncode(scriptVersion);
  final safeCode = jsonEncode(rawCode);
  final safePayload = payloadJson ?? 'null';

  return '''
    (function() {
      var global = typeof globalThis !== 'undefined' ? globalThis : this;
      var _handlers = {};
      var _pendingReqs = [];
      var _callbacks = {};
      var _nextReqId = 1;
      var _state = { done: false, result: null, error: null };
      var _inited = { called: false, sources: null, raw: null };
      var _b64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

      function _utf8Encode(str) {
        var out = [];
        for (var i = 0; i < str.length; i++) {
          var c = str.charCodeAt(i);
          if (c < 0x80) out.push(c);
          else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
          else if (c >= 0xd800 && c <= 0xdbff && i + 1 < str.length) {
            var c2 = str.charCodeAt(++i);
            var cp = 0x10000 + (((c & 0x3ff) << 10) | (c2 & 0x3ff));
            out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
          } else {
            out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
          }
        }
        return new Uint8Array(out);
      }

      function _utf8Decode(bytes) {
        var out = '', i = 0;
        while (i < bytes.length) {
          var c = bytes[i++];
          if (c < 0x80) out += String.fromCharCode(c);
          else if (c < 0xe0) out += String.fromCharCode(((c & 0x1f) << 6) | (bytes[i++] & 0x3f));
          else if (c < 0xf0) out += String.fromCharCode(((c & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f));
          else {
            var cp = ((c & 0x07) << 18) | ((bytes[i++] & 0x3f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f);
            cp -= 0x10000;
            out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
          }
        }
        return out;
      }

      function _toBase64(bytes) {
        var out = '', i = 0, len = bytes.length;
        for (; i < len; i += 3) {
          var b1 = bytes[i], b2 = i + 1 < len ? bytes[i + 1] : 0, b3 = i + 2 < len ? bytes[i + 2] : 0;
          out += _b64Chars[b1 >> 2] + _b64Chars[((b1 & 3) << 4) | (b2 >> 4)];
          out += i + 1 < len ? _b64Chars[((b2 & 15) << 2) | (b3 >> 6)] : '=';
          out += i + 2 < len ? _b64Chars[b3 & 63] : '=';
        }
        return out;
      }

      function _fromBase64(b64) {
        var clean = String(b64 || '').replace(/[^A-Za-z0-9+\\/]/g, '');
        var out = [];
        for (var i = 0; i < clean.length; i += 4) {
          var a = _b64Chars.indexOf(clean[i]);
          var b = _b64Chars.indexOf(clean[i + 1]);
          var c = i + 2 < clean.length ? _b64Chars.indexOf(clean[i + 2]) : -1;
          var d = i + 3 < clean.length ? _b64Chars.indexOf(clean[i + 3]) : -1;
          out.push((a << 2) | (b >> 4));
          if (c >= 0) out.push(((b & 15) << 4) | (c >> 2));
          if (d >= 0) out.push(((c & 3) << 6) | d);
        }
        return new Uint8Array(out);
      }

      function _bufFrom(input, encoding) {
        if (input instanceof Uint8Array) return input;
        if (Array.isArray(input)) return new Uint8Array(input);
        var enc = String(encoding || 'utf8').toLowerCase();
        var s = String(input == null ? '' : input);
        if (enc === 'base64') return _fromBase64(s);
        if (enc === 'hex') {
          var clean = s.replace(/\\s+/g, '');
          var arr = new Uint8Array(Math.floor(clean.length / 2));
          for (var i = 0; i < arr.length; i++) arr[i] = parseInt(clean.substr(i * 2, 2), 16) || 0;
          return arr;
        }
        if (enc === 'latin1' || enc === 'binary') {
          var l = new Uint8Array(s.length);
          for (var j = 0; j < s.length; j++) l[j] = s.charCodeAt(j) & 0xff;
          return l;
        }
        return _utf8Encode(s);
      }

      function _bufToString(buf, format) {
        var bytes = _bufFrom(buf, 'utf8');
        var fmt = String(format || 'utf8').toLowerCase();
        if (fmt === 'base64') return _toBase64(bytes);
        if (fmt === 'hex') {
          var h = '';
          for (var i = 0; i < bytes.length; i++) h += ('0' + bytes[i].toString(16)).slice(-2);
          return h;
        }
        if (fmt === 'latin1' || fmt === 'binary') {
          var s = '';
          for (var j = 0; j < bytes.length; j++) s += String.fromCharCode(bytes[j]);
          return s;
        }
        return _utf8Decode(bytes);
      }

      var EVENT_NAMES = { request: 'request', inited: 'inited', updateAlert: 'updateAlert' };
      var lx = {
        version: '2.0.0',
        env: 'desktop',
        EVENT_NAMES: EVENT_NAMES,
        currentScriptInfo: { name: $safeName, version: $safeVer, rawScript: $safeCode },
        on: function(evt, fn) { _handlers[evt] = fn; },
        send: function(evt, data) {
          if (evt === EVENT_NAMES.inited || evt === 'inited') {
            _inited.called = true;
            _inited.raw = data || null;
            _inited.sources = (data && data.sources && typeof data.sources === 'object') ? data.sources : {};
          }
          return Promise.resolve();
        },
        request: function(url, options, callback) {
          if (typeof options === 'function') {
            callback = options;
            options = {};
          }
          var id = _nextReqId++;
          var opt = options || {};
          var bodyVal = opt.body;
          var bodyB64 = '';
          if (bodyVal instanceof Uint8Array) {
            bodyB64 = _toBase64(bodyVal);
            bodyVal = undefined;
          }
          _callbacks[id] = callback;
          _pendingReqs.push({
            id: id,
            url: String(url || ''),
            method: opt.method || 'GET',
            headers: opt.headers || {},
            body: bodyVal,
            bodyB64: bodyB64,
            form: opt.form,
            formData: opt.formData,
            json: opt.json,
            responseType: opt.responseType,
            timeout: opt.timeout
          });
          return function() { delete _callbacks[id]; };
        },
        utils: {
          buffer: { from: _bufFrom, bufToString: _bufToString },
          crypto: {
            md5: function(str) {
              if (str instanceof Uint8Array) {
                return String(sendMessage('audioMd5B64', JSON.stringify(_toBase64(str))) || '');
              }
              return String(sendMessage('audioMd5', JSON.stringify(String(str == null ? '' : str))) || '');
            },
            randomBytes: function(n) {
              var b64 = String(sendMessage('audioRandomBytes', JSON.stringify(String(Number(n || 16)))) || '');
              return b64 ? _fromBase64(b64) : new Uint8Array(Number(n || 16));
            },
            aesEncrypt: function(buffer, mode, key, iv) {
              var payload = JSON.stringify({
                dataB64: _toBase64(_bufFrom(buffer, 'utf8')),
                mode: String(mode || 'aes-128-ecb'),
                keyB64: _toBase64(_bufFrom(key, 'utf8')),
                ivB64: iv != null ? _toBase64(_bufFrom(iv, 'utf8')) : ''
              });
              var outB64 = String(sendMessage('audioAesEncrypt', payload) || '');
              return outB64 ? _fromBase64(outB64) : new Uint8Array(0);
            },
            rsaEncrypt: function(buffer, key) {
              var payload = JSON.stringify({
                dataB64: _toBase64(_bufFrom(buffer, 'utf8')),
                key: String(key || '')
              });
              var outB64 = String(sendMessage('audioRsaEncrypt', payload) || '');
              return outB64 ? _fromBase64(outB64) : new Uint8Array(0);
            }
          },
          zlib: {
            deflate: function(buf) {
              var outB64 = String(sendMessage('audioZlibDeflate', JSON.stringify(_toBase64(_bufFrom(buf, 'utf8')))) || '');
              return Promise.resolve(outB64 ? _fromBase64(outB64) : new Uint8Array(0));
            },
            inflate: function(buf) {
              var outB64 = String(sendMessage('audioZlibInflate', JSON.stringify(_toBase64(_bufFrom(buf, 'utf8')))) || '');
              return Promise.resolve(outB64 ? _fromBase64(outB64) : new Uint8Array(0));
            }
          }
        }
      };

      global.lx = lx;
      if (typeof global.btoa !== 'function') {
        global.btoa = function(s) { return _toBase64(_bufFrom(String(s == null ? '' : s), 'latin1')); };
      }
      if (typeof global.atob !== 'function') {
        global.atob = function(s) { return _bufToString(_fromBase64(String(s == null ? '' : s)), 'latin1'); };
      }
      if (typeof global.console !== 'object' || !global.console) {
        global.console = { log: function(){}, warn: function(){}, error: function(){}, info: function(){} };
      }
      if (typeof global.Buffer !== 'function') {
        global.Buffer = {
          from: _bufFrom,
          isBuffer: function(v) { return v instanceof Uint8Array; },
          alloc: function(n, fill) {
            var a = new Uint8Array(Number(n || 0));
            if (fill != null) a.fill(typeof fill === 'number' ? fill : 0);
            return a;
          },
          concat: function(list) {
            var total = 0, i;
            for (i = 0; i < list.length; i++) total += list[i].length;
            var out = new Uint8Array(total), off = 0;
            for (i = 0; i < list.length; i++) { out.set(list[i], off); off += list[i].length; }
            return out;
          },
          byteLength: function(s, enc) { return _bufFrom(s, enc).length; }
        };
      }
      var _timers = {};
      var _nextTimerId = 1;
      if (typeof global.setTimeout !== 'function') {
        global.setTimeout = function(fn) {
          var tid = _nextTimerId++;
          _timers[tid] = true;
          Promise.resolve().then(function() { if (_timers[tid]) { delete _timers[tid]; if (typeof fn === 'function') fn(); } });
          return tid;
        };
      }
      if (typeof global.clearTimeout !== 'function') {
        global.clearTimeout = function(tid) { delete _timers[tid]; };
      }
      global.__dcDrainHttp = function() {
        var copy = _pendingReqs.slice();
        _pendingReqs.length = 0;
        return JSON.stringify(copy);
      };
      global.__dcDeliverHttp = function(id, resObj) {
        var cb = _callbacks[id];
        delete _callbacks[id];
        if (typeof cb === 'function') {
          var err = resObj && resObj.error ? new Error(resObj.error) : null;
          if (resObj && typeof resObj.bytesB64 === 'string' && resObj.bytesB64.length > 0) {
            resObj.bytes = _fromBase64(resObj.bytesB64);
          }
          cb(err, resObj, resObj ? resObj.body : '');
        }
      };
      global.__dcReadState = function() { return JSON.stringify(_state); };
      global.__dcReadInited = function() { return JSON.stringify(_inited); };

      var module = { exports: {} };
      var exports = module.exports;

      function _invoke(payloadObj) {
        _state = { done: false, result: null, error: null };
        _pendingReqs.length = 0;
        _callbacks = {};
        var handler = _handlers['request'] || (module.exports && (module.exports.resolveAudio || module.exports.musicUrl));
        if (typeof handler !== 'function') {
          _state.done = true;
          return false;
        }
        try {
          Promise.resolve(handler(payloadObj)).then(function(out) {
            _state.done = true;
            _state.result = out;
          }).catch(function(err) {
            _state.done = true;
            _state.error = String(err);
          });
        } catch (syncErr) {
          _state.done = true;
          _state.error = String(syncErr);
        }
        return true;
      }
      global.__dcInvokeRequest = function(payload) { return _invoke(payload); };

      try {
        var fn = new Function('lx', 'module', 'exports', $safeCode);
        fn(lx, module, exports);
      } catch (initErr) {
        _state.done = true;
        _state.error = String(initErr);
        return;
      }

      if (!${invokeHandler ? 'true' : 'false'}) {
        _state.done = true;
        return;
      }

      _invoke($safePayload);
    })();
  ''';
}
