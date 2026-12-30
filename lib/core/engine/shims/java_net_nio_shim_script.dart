import 'java_http_url_conn_shim_script.dart';

/// 海阔视界 JS 垫片：Java NIO (`ByteBuffer`)、IO 流 (`ByteArrayOutputStream` / `ByteArrayInputStream`)、
/// `java.lang.String` 字节编解码与 `java.net.URL` / `HttpURLConnection` 二进制网络请求桥接
class JavaNetNioShimScript {
  JavaNetNioShimScript._();

  static String build() {
    const headPart = r'''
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
          if (!v) return false;
          if (Array.isArray(v)) return true;
          if (typeof ArrayBuffer !== 'undefined' && ArrayBuffer.isView && ArrayBuffer.isView(v)) return true;
          var tag = Object.prototype.toString.call(v);
          return tag === '[object Uint8Array]' || tag === '[object Int8Array]' ||
                 tag === '[object Uint8ClampedArray]' || tag === '[object ArrayBuffer]';
        }

        function _normalizeBytes(v) {
          if (!v) return [];
          if (typeof ArrayBuffer !== 'undefined' && Object.prototype.toString.call(v) === '[object ArrayBuffer]') {
            return new Uint8Array(v);
          }
          return v;
        }

        // 按 charset 解码字节：ISO-8859-1 / UTF-16(LE/BE) 纯 JS；GBK/GB18030 等经原生解码通道（Dart fast_gbk）
        function _bytesToCharset(bytes, charset) {
          bytes = _normalizeBytes(bytes);
          var cs = String(charset === undefined || charset === null ? '' : charset)
              .trim().toLowerCase().replace(/^["']|["']$/g, '').replace(/_/g, '-');
          if (!cs || cs === 'utf-8' || cs === 'utf8') return _bytesToUtf8(bytes);
          if (cs === 'iso-8859-1' || cs === 'latin1' || cs === 'us-ascii' || cs === 'ascii') {
            var s = '';
            for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i] & 0xff);
            return s;
          }
          if (cs === 'utf-16le' || cs === 'utf-16be' || cs === 'utf-16' || cs === 'unicode') {
            var le = cs === 'utf-16le';
            var start = 0;
            if (cs === 'utf-16' || cs === 'unicode') {
              // 与 Java 一致：UTF-16 默认大端，有 BOM 则按 BOM 判序并跳过 BOM
              le = false;
              if (bytes.length >= 2 && (bytes[0] & 0xff) === 0xfe && (bytes[1] & 0xff) === 0xff) { le = false; start = 2; }
              else if (bytes.length >= 2 && (bytes[0] & 0xff) === 0xff && (bytes[1] & 0xff) === 0xfe) { le = true; start = 2; }
            }
            var out = '';
            for (var j = start; j + 1 < bytes.length; j += 2) {
              var b0 = bytes[j] & 0xff, b1 = bytes[j + 1] & 0xff;
              out += String.fromCharCode(le ? (b0 | (b1 << 8)) : ((b0 << 8) | b1));
            }
            return out;
          }
          if (typeof global.sendMessage === 'function') {
            try {
              var b64 = _bytesToBase64(bytes);
              var decoded = global.sendMessage('__native_decode_charset', JSON.stringify({ data: b64, charset: cs }));
              if (typeof decoded === 'string' && (decoded.length > 0 || bytes.length === 0)) return decoded;
            } catch (_) {}
          }
          return _bytesToUtf8(bytes);
        }

        function _bytesToBase64(bytes) {
          bytes = _normalizeBytes(bytes);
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

        var _HEX_NIBBLE = (function() {
          var lut = new Int8Array(128);
          lut.fill(-1);
          for (var i = 0; i < 10; i++) lut[48 + i] = i;
          for (var i = 0; i < 6; i++) { lut[65 + i] = 10 + i; lut[97 + i] = 10 + i; }
          return lut;
        })();

        function _hexToInt8(hexStr) {
          var h = String(hexStr || '');
          if (h.indexOf(' ') >= 0 || h.indexOf('\n') >= 0 || h.indexOf('\r') >= 0 || h.indexOf('\t') >= 0) {
            h = h.replace(/\s+/g, '');
          }
          var n = Math.floor(h.length / 2);
          var out = new Int8Array(n);
          var lut = _HEX_NIBBLE;
          for (var i = 0, j = 0; i < n; i++, j += 2) {
            var hi = lut[h.charCodeAt(j) & 127];
            var lo = lut[h.charCodeAt(j + 1) & 127];
            out[i] = ((hi < 0 ? 0 : hi) << 4) | (lo < 0 ? 0 : lo);
          }
          return out;
        }

        var _B64_DEC = (function() {
          var lut = new Int8Array(128);
          lut.fill(-1);
          var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
          for (var i = 0; i < 64; i++) lut[chars.charCodeAt(i)] = i;
          lut[45] = 62; lut[95] = 63;
          return lut;
        })();

        function _b64ToInt8(b64Str) {
          var s = String(b64Str || '');
          var len = s.length;
          if (!len) return new Int8Array(0);
          var pad = s.charCodeAt(len - 1) === 61 ? (s.charCodeAt(len - 2) === 61 ? 2 : 1) : 0;
          var outLen = ((len >> 2) * 3) - pad;
          if (outLen <= 0) return new Int8Array(0);
          var out = new Int8Array(outLen);
          var lut = _B64_DEC, limit = len - (pad ? 4 : 0), oi = 0, i = 0;
          for (; i < limit; i += 4) {
            var a = lut[s.charCodeAt(i) & 127], b = lut[s.charCodeAt(i + 1) & 127];
            var c = lut[s.charCodeAt(i + 2) & 127], d = lut[s.charCodeAt(i + 3) & 127];
            out[oi++] = (a << 2) | (b >> 4);
            out[oi++] = (b << 4) | (c >> 2);
            out[oi++] = (c << 6) | d;
          }
          if (pad && i + 3 < len) {
            var a1 = lut[s.charCodeAt(i) & 127], b1 = lut[s.charCodeAt(i + 1) & 127];
            var c1 = lut[s.charCodeAt(i + 2) & 127];
            out[oi++] = (a1 << 2) | (b1 >> 4);
            if (pad === 1 && oi < outLen) out[oi++] = (b1 << 4) | (c1 >> 2);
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

        function JavaString(arg, charsetOrOff, lenOrCs, charsetName) {
          if (!(this instanceof JavaString)) {
            if (_isByteArrayLike(arg)) return _bytesToCharset(arg, typeof charsetOrOff === 'string' ? charsetOrOff : 'UTF-8');
            return String(arg === undefined || arg === null ? '' : arg);
          }
          var str = '';
          if (_isByteArrayLike(arg)) {
            var byteView = _normalizeBytes(arg);
            if (typeof charsetOrOff === 'number') {
              var off = Math.max(0, charsetOrOff);
              var len = (typeof lenOrCs === 'number') ? Math.max(0, lenOrCs) : (byteView.length - off);
              var slice = [];
              for (var i = 0; i < len && off + i < byteView.length; i++) slice.push(byteView[off + i]);
              var cs = (typeof lenOrCs === 'string') ? lenOrCs : charsetName;
              str = _bytesToCharset(slice, cs);
            } else {
              str = _bytesToCharset(byteView, charsetOrOff);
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

        // 3. java.io.ByteArrayOutputStream & ByteArrayInputStream (块切片零逐字节循环优化)
        function ByteArrayOutputStream() {
          this._chunks = [];
          this._len = 0;
        }
        ByteArrayOutputStream.prototype.write = function(b, off, len) {
          if (_isByteArrayLike(b)) {
            var start = (typeof off === 'number') ? Math.max(0, off) : 0;
            var count = (typeof len === 'number') ? Math.max(0, len) : (b.length - start);
            var end = Math.min(b.length, start + count);
            var actual = end - start;
            if (actual <= 0) return;
            var slice = (b instanceof Int8Array)
                ? b.slice(start, end)
                : (b instanceof Uint8Array)
                    ? new Int8Array(b.slice(start, end))
                    : new Int8Array(b.slice(start, end));
            this._chunks.push(slice);
            this._len += actual;
          } else if (typeof b === 'number') {
            this._chunks.push(new Int8Array([b & 0xff]));
            this._len += 1;
          }
        };
        ByteArrayOutputStream.prototype.toByteArray = function() {
          if (this._chunks.length === 1) return this._chunks[0].slice();
          var out = new Int8Array(this._len);
          var off = 0;
          for (var i = 0; i < this._chunks.length; i++) {
            var c = this._chunks[i];
            out.set(c, off);
            off += c.length;
          }
          return out;
        };
        ByteArrayOutputStream.prototype.size = function() { return this._len; };
        ByteArrayOutputStream.prototype.reset = function() { this._chunks = []; this._len = 0; };
        ByteArrayOutputStream.prototype.toString = function() { return _bytesToUtf8(this.toByteArray()); };
        ByteArrayOutputStream.prototype.flush = function() {};
        ByteArrayOutputStream.prototype.close = function() {};
        global.java.io.ByteArrayOutputStream = ByteArrayOutputStream;

        function ByteArrayInputStream(bytes, off, len) {
          var arr = bytes || [];
          var start = (typeof off === 'number') ? Math.max(0, off) : 0;
          var end = (typeof len === 'number') ? Math.min(arr.length, start + len) : arr.length;
          if (arr instanceof Int8Array && off === undefined && len === undefined) {
            this._buf = arr;
          } else {
            this._buf = new Int8Array(Math.max(0, end - start));
            if (arr.subarray && typeof arr.subarray === 'function') {
              this._buf.set(arr.subarray(start, end), 0);
            } else {
              for (var i = 0; i < this._buf.length; i++) this._buf[i] = arr[start + i];
            }
          }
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
          if (count > 0 && typeof buf.set === 'function') {
            buf.set(this._buf.subarray(this._pos, this._pos + count), start);
            this._pos += count;
            return count;
          }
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
      ''';
    final httpConnPart = JavaHttpUrlConnShimScript.buildBody();
    return '$headPart\n$httpConnPart\n' r'''
      })(global);
    ''';
  }
}
