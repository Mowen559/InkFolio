/// 海阔视界 JS 垫片：Java NIO (`ByteBuffer`)、IO 流 (`ByteArrayOutputStream` / `ByteArrayInputStream`)、
/// `java.lang.String` 字节编解码与 `java.net.URL` / `HttpURLConnection` 二进制网络请求桥接
class JavaNetNioShimScript {
  JavaNetNioShimScript._();

  static String build() {
    return r'''
      (function(global) {
        global.java = global.java || {};
        global.java.io = global.java.io || {};
        global.java.nio = global.java.nio || {};
        global.java.net = global.java.net || {};
        global.java.lang = global.java.lang || {};
        global.Packages = global.Packages || {};
        global.Packages.java = global.java;

        function _utf8ToInt8(str) {
          var s = String(str === undefined || str === null ? '' : str);
          var bytes = [];
          for (var i = 0; i < s.length; i++) {
            var c = s.charCodeAt(i);
            if (c < 0x80) {
              bytes.push(c);
            } else if (c < 0x800) {
              bytes.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
            } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
              var c2 = s.charCodeAt(++i);
              if (c2 >= 0xdc00 && c2 <= 0xdfff) {
                var cp = 0x10000 + ((c - 0xd800) << 10) + (c2 - 0xdc00);
                bytes.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
              } else {
                bytes.push(0xef, 0xbf, 0xbd);
              }
            } else {
              bytes.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
            }
          }
          return new Int8Array(bytes);
        }

        function _bytesToUtf8(arr) {
          if (!arr || !arr.length) return '';
          var out = '';
          var i = 0, len = arr.length;
          while (i < len) {
            var b1 = arr[i++] & 0xff;
            if (b1 < 0x80) {
              out += String.fromCharCode(b1);
            } else if ((b1 & 0xe0) === 0xc0 && i < len) {
              var b2 = arr[i++] & 0x3f;
              out += String.fromCharCode(((b1 & 0x1f) << 6) | b2);
            } else if ((b1 & 0xf0) === 0xe0 && i + 1 < len) {
              var b2e = arr[i++] & 0x3f;
              var b3e = arr[i++] & 0x3f;
              out += String.fromCharCode(((b1 & 0x0f) << 12) | (b2e << 6) | b3e);
            } else if ((b1 & 0xf8) === 0xf0 && i + 2 < len) {
              var b2f = arr[i++] & 0x3f;
              var b3f = arr[i++] & 0x3f;
              var b4f = arr[i++] & 0x3f;
              var cp = ((b1 & 0x07) << 18) | (b2f << 12) | (b3f << 6) | b4f;
              cp -= 0x10000;
              out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
            } else {
              out += String.fromCharCode(b1);
            }
          }
          return out;
        }

        function _isByteArrayLike(v) {
          return Array.isArray(v) || (typeof Int8Array !== 'undefined' && v instanceof Int8Array) ||
                 (typeof Uint8Array !== 'undefined' && v instanceof Uint8Array);
        }

        function _bytesToBase64(bytes) {
          if (!bytes || !bytes.length) return '';
          var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
          var out = '', n = bytes.length, i = 0;
          while (i + 2 < n) {
            var a = ((bytes[i] & 0xff) << 16) | ((bytes[i + 1] & 0xff) << 8) | (bytes[i + 2] & 0xff);
            out += chars.charAt((a >> 18) & 63) + chars.charAt((a >> 12) & 63) + chars.charAt((a >> 6) & 63) + chars.charAt(a & 63);
            i += 3;
          }
          var rem = n - i;
          if (rem === 1) {
            var a1 = (bytes[i] & 0xff) << 16;
            out += chars.charAt((a1 >> 18) & 63) + chars.charAt((a1 >> 12) & 63) + '==';
          } else if (rem === 2) {
            var a2 = ((bytes[i] & 0xff) << 16) | ((bytes[i + 1] & 0xff) << 8);
            out += chars.charAt((a2 >> 18) & 63) + chars.charAt((a2 >> 12) & 63) + chars.charAt((a2 >> 6) & 63) + '=';
          }
          return out;
        }

        function _hexToInt8(hexStr) {
          var h = String(hexStr || '').replace(/\s+/g, '');
          var n = Math.floor(h.length / 2);
          var out = new Int8Array(n);
          for (var i = 0; i < n; i++) {
            out[i] = parseInt(h.substr(i * 2, 2), 16) & 0xff;
          }
          return out;
        }

        // 1. java.lang.String (支持字节数组解码与 getBytes)
        if (typeof String.prototype.getBytes !== 'function') {
          Object.defineProperty(String.prototype, 'getBytes', {
            enumerable: false,
            configurable: true,
            writable: true,
            value: function(charset) {
              var cs = String(charset || 'UTF-8').toUpperCase();
              if (cs === 'LATIN1' || cs === 'ISO-8859-1') {
                var s = String(this);
                var arr = new Int8Array(s.length);
                for (var i = 0; i < s.length; i++) arr[i] = s.charCodeAt(i) & 0xff;
                return arr;
              }
              return _utf8ToInt8(String(this));
            }
          });
        }

        function JavaString(arg, charsetOrOff, lenOrCs) {
          if (!(this instanceof JavaString)) {
            if (_isByteArrayLike(arg)) return _bytesToUtf8(arg);
            return String(arg === undefined || arg === null ? '' : arg);
          }
          var str = '';
          if (_isByteArrayLike(arg)) {
            if (typeof charsetOrOff === 'number') {
              var off = Math.max(0, charsetOrOff);
              var len = (typeof lenOrCs === 'number') ? Math.max(0, lenOrCs) : (arg.length - off);
              var slice = [];
              for (var i = 0; i < len && off + i < arg.length; i++) slice.push(arg[off + i]);
              str = _bytesToUtf8(slice);
            } else {
              str = _bytesToUtf8(arg);
            }
          } else {
            str = String(arg === undefined || arg === null ? '' : arg);
          }
          var boxed = new String(str);
          return boxed;
        }
        JavaString.valueOf = function(v) { return String(v); };
        global.java.lang.String = JavaString;

        // 2. java.nio.ByteBuffer
        function ByteBuffer(buf) {
          this._buf = buf;
          this._pos = 0;
        }
        ByteBuffer.allocate = function(n) {
          var size = Math.max(0, parseInt(n, 10) || 0);
          return new ByteBuffer(new Int8Array(size));
        };
        ByteBuffer.wrap = function(arr, off, len) {
          if (typeof off === 'number') {
            var end = (typeof len === 'number') ? off + len : arr.length;
            var sub = new Int8Array(Math.max(0, end - off));
            for (var i = 0; i < sub.length && off + i < arr.length; i++) sub[i] = arr[off + i];
            return new ByteBuffer(sub);
          }
          return new ByteBuffer(arr instanceof Int8Array ? arr : new Int8Array(arr || 0));
        };
        ByteBuffer.prototype.array = function() { return this._buf; };
        ByteBuffer.prototype.capacity = function() { return this._buf.length; };
        ByteBuffer.prototype.limit = function() { return this._buf.length; };
        ByteBuffer.prototype.position = function(p) {
          if (typeof p === 'number') { this._pos = p; return this; }
          return this._pos;
        };
        ByteBuffer.prototype.remaining = function() { return Math.max(0, this._buf.length - this._pos); };
        ByteBuffer.prototype.put = function(v) {
          if (_isByteArrayLike(v)) {
            for (var i = 0; i < v.length && this._pos < this._buf.length; i++) this._buf[this._pos++] = v[i];
          } else if (this._pos < this._buf.length) {
            this._buf[this._pos++] = v & 0xff;
          }
          return this;
        };
        ByteBuffer.prototype.get = function() {
          return this._pos < this._buf.length ? this._buf[this._pos++] : 0;
        };
        ByteBuffer.prototype.order = function() { return this; };
        global.java.nio.ByteBuffer = ByteBuffer;

        // 3. java.io.ByteArrayOutputStream & ByteArrayInputStream
        function ByteArrayOutputStream() {
          this._bytes = [];
        }
        ByteArrayOutputStream.prototype.write = function(b, off, len) {
          if (_isByteArrayLike(b)) {
            var start = (typeof off === 'number') ? Math.max(0, off) : 0;
            var count = (typeof len === 'number') ? Math.max(0, len) : (b.length - start);
            for (var i = 0; i < count && start + i < b.length; i++) {
              this._bytes.push((b[start + i] & 0xff));
            }
          } else if (typeof b === 'number') {
            this._bytes.push(b & 0xff);
          }
        };
        ByteArrayOutputStream.prototype.toByteArray = function() { return new Int8Array(this._bytes); };
        ByteArrayOutputStream.prototype.size = function() { return this._bytes.length; };
        ByteArrayOutputStream.prototype.reset = function() { this._bytes = []; };
        ByteArrayOutputStream.prototype.toString = function() { return _bytesToUtf8(this._bytes); };
        ByteArrayOutputStream.prototype.flush = function() {};
        ByteArrayOutputStream.prototype.close = function() {};
        global.java.io.ByteArrayOutputStream = ByteArrayOutputStream;

        function ByteArrayInputStream(bytes, off, len) {
          var arr = bytes || [];
          var start = (typeof off === 'number') ? Math.max(0, off) : 0;
          var end = (typeof len === 'number') ? Math.min(arr.length, start + len) : arr.length;
          this._buf = new Int8Array(Math.max(0, end - start));
          for (var i = 0; i < this._buf.length; i++) this._buf[i] = arr[start + i];
          this._pos = 0;
          this._mark = 0;
        }
        ByteArrayInputStream.prototype.read = function(buf, off, len) {
          if (buf === undefined) {
            return this._pos < this._buf.length ? (this._buf[this._pos++] & 0xff) : -1;
          }
          if (this._pos >= this._buf.length) return -1;
          var start = (typeof off === 'number') ? Math.max(0, off) : 0;
          var maxLen = (typeof len === 'number') ? Math.max(0, len) : (buf.length - start);
          var count = Math.min(maxLen, this._buf.length - this._pos, buf.length - start);
          for (var i = 0; i < count; i++) {
            buf[start + i] = this._buf[this._pos++];
          }
          return count;
        };
        ByteArrayInputStream.prototype.readAllBytes = function() {
          var rest = this._buf.subarray(this._pos);
          this._pos = this._buf.length;
          return rest;
        };
        ByteArrayInputStream.prototype.skip = function(n) {
          var k = Math.max(0, Math.min(Number(n) || 0, this._buf.length - this._pos));
          this._pos += k;
          return k;
        };
        ByteArrayInputStream.prototype.mark = function() { this._mark = this._pos; };
        ByteArrayInputStream.prototype.reset = function() { this._pos = this._mark || 0; };
        ByteArrayInputStream.prototype.available = function() { return Math.max(0, this._buf.length - this._pos); };
        ByteArrayInputStream.prototype.close = function() {};
        global.java.io.ByteArrayInputStream = ByteArrayInputStream;

        if (!global.java.lang) global.java.lang = {};
        if (!global.java.lang.Byte) {
          global.java.lang.Byte = { TYPE: 'byte', MAX_VALUE: 127, MIN_VALUE: -128 };
        } else if (!global.java.lang.Byte.TYPE) {
          global.java.lang.Byte.TYPE = 'byte';
        }
        if (!global.java.util) global.java.util = {};
        if (!global.java.util.Arrays) global.java.util.Arrays = {};
        if (!global.java.util.Arrays.copyOf) {
          global.java.util.Arrays.copyOf = function(original, newLength) {
            var src = original || [];
            var len = Math.max(0, Number(newLength) || 0);
            var out = (src instanceof Int8Array) ? new Int8Array(len) : new Uint8Array(len);
            for (var i = 0; i < len && i < src.length; i++) out[i] = src[i];
            return out;
          };
        }
        if (!global.java.util.Arrays.copyOfRange) {
          global.java.util.Arrays.copyOfRange = function(original, from, to) {
            var src = original || [];
            var f = Math.max(0, Number(from) || 0);
            var t = Math.max(f, Number(to) || 0);
            var out = (src instanceof Int8Array) ? new Int8Array(t - f) : new Uint8Array(t - f);
            for (var i = f; i < t && i < src.length; i++) out[i - f] = src[i];
            return out;
          };
        }
        if (!global.org) global.org = {};
        if (!global.org.apache) global.org.apache = {};
        if (!global.org.apache.commons) global.org.apache.commons = {};
        if (!global.org.apache.commons.io) global.org.apache.commons.io = {};
        if (!global.org.apache.commons.io.IOUtils) {
          global.org.apache.commons.io.IOUtils = {
            toByteArray: function(stream) {
              if (!stream) return new Int8Array(0);
              if (stream._buf) return stream._buf.subarray(stream._pos || 0);
              if (typeof stream.readAllBytes === 'function') return stream.readAllBytes();
              if (typeof stream.toByteArray === 'function') return stream.toByteArray();
              if (Array.isArray(stream) || ArrayBuffer.isView(stream)) return stream;
              return new Int8Array(0);
            },
            toInputStream: function(data, encoding) {
              if (typeof data === 'string') {
                var arr = [];
                for (var i = 0; i < data.length; i++) arr.push(data.charCodeAt(i) & 0xff);
                return new ByteArrayInputStream(arr);
              }
              return new ByteArrayInputStream(data);
            }
          };
        }
        if (!global.Packages) global.Packages = {};
        global.Packages.org = global.Packages.org || global.org;
        if (global.Packages.org && !global.Packages.org.apache) {
          global.Packages.org.apache = global.org.apache;
        }

        // 4. java.net.URL & HttpURLConnection
        function HttpURLConnection(urlStr) {
          this._url = String(urlStr || '');
          this._method = 'GET';
          this._headers = {};
          this._connectTimeout = 15000;
          this._readTimeout = 15000;
          this._followRedirects = true;
          this._reqStream = new ByteArrayOutputStream();
          this._executed = false;
          this._statusCode = 0;
          this._respHeaders = {};
          this._respBytes = new Int8Array(0);
        }
        HttpURLConnection.prototype.setRequestMethod = function(m) { this._method = String(m || 'GET').toUpperCase(); };
        HttpURLConnection.prototype.setConnectTimeout = function(ms) { this._connectTimeout = parseInt(ms, 10) || 15000; };
        HttpURLConnection.prototype.setReadTimeout = function(ms) { this._readTimeout = parseInt(ms, 10) || 15000; };
        HttpURLConnection.prototype.setRequestProperty = function(k, v) { this._headers[String(k)] = String(v); };
        HttpURLConnection.prototype.addRequestProperty = function(k, v) { this.setRequestProperty(k, v); };
        HttpURLConnection.prototype.setDoOutput = function() {};
        HttpURLConnection.prototype.setDoInput = function() {};
        HttpURLConnection.prototype.setUseCaches = function() {};
        HttpURLConnection.prototype.setInstanceFollowRedirects = function(b) { this._followRedirects = !!b; };
        HttpURLConnection.prototype.getOutputStream = function() { return this._reqStream; };
        HttpURLConnection.prototype.connect = function() { this._execute(); };
        HttpURLConnection.prototype.disconnect = function() {};
        HttpURLConnection.prototype._execute = function() {
          if (this._executed) return;
          this._executed = true;
          var reqBytes = this._reqStream.toByteArray();
          var payload = {
            url: this._url,
            method: this._method,
            headers: this._headers,
            timeout: Math.max(this._connectTimeout, this._readTimeout),
            redirect: this._followRedirects,
            withHeaders: true,
            toHex: true
          };
          if (reqBytes.length > 0 && this._method !== 'GET' && this._method !== 'HEAD') {
            payload.bodyBase64 = _bytesToBase64(reqBytes);
          }
          var raw = (typeof sendMessage === 'function')
            ? sendMessage('__native_fetch_sync', JSON.stringify(payload))
            : '';
          if (raw) {
            try {
              var parsed = JSON.parse(raw);
              this._statusCode = Number(parsed.statusCode || parsed.code || 0);
              this._respHeaders = parsed.headers || {};
              this._respBytes = parsed.body ? _hexToInt8(parsed.body) : new Int8Array(0);
            } catch (_) {
              this._statusCode = 0;
            }
          }
        };
        HttpURLConnection.prototype.getResponseCode = function() {
          this._execute();
          return this._statusCode;
        };
        HttpURLConnection.prototype.getInputStream = function() {
          this._execute();
          return new ByteArrayInputStream(this._respBytes);
        };
        HttpURLConnection.prototype.getErrorStream = function() {
          this._execute();
          return this._statusCode >= 400 ? new ByteArrayInputStream(this._respBytes) : null;
        };
        HttpURLConnection.prototype.getHeaderField = function(name) {
          this._execute();
          var target = String(name || '').toLowerCase();
          for (var k in this._respHeaders) {
            if (String(k).toLowerCase() === target) return String(this._respHeaders[k]);
          }
          return null;
        };
        HttpURLConnection.prototype.getHeaderFields = function() {
          this._execute();
          return this._respHeaders;
        };
        HttpURLConnection.prototype.getDate = function() {
          var d = this.getHeaderField('date');
          var parsed = d ? Date.parse(d) : NaN;
          return isNaN(parsed) ? Date.now() : parsed;
        };
        HttpURLConnection.prototype.getContentLength = function() {
          this._execute();
          return this._respBytes.length;
        };

        function JavaURL(urlStr) {
          this._url = String(urlStr || '');
        }
        JavaURL.prototype.toString = function() { return this._url; };
        JavaURL.prototype.toExternalForm = function() { return this._url; };
        JavaURL.prototype.openConnection = function() { return new HttpURLConnection(this._url); };
        global.java.net.URL = JavaURL;
      })(global);
    ''';
  }
}
