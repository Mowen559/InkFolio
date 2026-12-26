import '../../../network/hiker_crypto_java_rhino_proxy.dart';

/// JS 层加密原语、Java 数组/BigInteger/Base64/SecureRandom 垫片脚本
class HikerCryptoJsPrimitivesShim {
  HikerCryptoJsPrimitivesShim._();

  static String build() {
    return r'''
      var global = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
      var window = (typeof window !== 'undefined') ? window : global;
      var $ = (global && global.$) ? global.$ : {};

      if (typeof global.__native_ffi_digestHex === 'function') {
        global.md5 = function(val) {
          return String(global.__native_ffi_digestHex('MD5', String(val != null ? val : '')) || '');
        };
        global.sha1 = function(val) {
          return String(global.__native_ffi_digestHex('SHA-1', String(val != null ? val : '')) || '');
        };
        global.sha256 = function(val) {
          return String(global.__native_ffi_digestHex('SHA-256', String(val != null ? val : '')) || '');
        };
      }
      global.md5 = global.md5 || function(val) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.MD5) {
            return CryptoJS.MD5(String(val != null ? val : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_md5', String(val != null ? val : '')) || '');
      };

      global.sha1 = global.sha1 || function(val) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.SHA1) {
            return CryptoJS.SHA1(String(val != null ? val : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_sha1', String(val != null ? val : '')) || '');
      };

      global.sha256 = global.sha256 || function(val) {
        try {
          if (typeof CryptoJS !== 'undefined' && CryptoJS.SHA256) {
            return CryptoJS.SHA256(String(val != null ? val : '')).toString();
          }
        } catch (_) {}
        return String(sendMessage('__native_sha256', String(val != null ? val : '')) || '');
      };

      global.base64Encode = global.base64Encode || function(val) {
        if (typeof global.__native_ffi_base64Encode === 'function') {
          try { return String(global.__native_ffi_base64Encode(String(val != null ? val : '')) || ''); } catch (_) {}
        }
        return String(sendMessage('__native_base64Encode', String(val != null ? val : '')) || '');
      };

      global.base64Decode = global.base64Decode || function(val) {
        if (typeof global.__native_ffi_base64Decode === 'function') {
          try { return String(global.__native_ffi_base64Decode(String(val != null ? val : '')) || ''); } catch (_) {}
        }
        return String(sendMessage('__native_base64Decode', String(val != null ? val : '')) || '');
      };

      global.aesEncode = global.aesEncode || function(key, value) {
        if (typeof global.__native_ffi_aesEncode === 'function') {
          try { return String(global.__native_ffi_aesEncode(String(key || ''), String(value ?? '')) || ''); } catch (_) {}
        }
        return String(sendMessage('__native_aesEncode', JSON.stringify({ key: String(key || ''), value: String(value ?? '') })) || '');
      };

      global.aesDecode = global.aesDecode || function(key, value) {
        if (typeof global.__native_ffi_aesDecode === 'function') {
          try { return String(global.__native_ffi_aesDecode(String(key || ''), String(value ?? '')) || ''); } catch (_) {}
        }
        return String(sendMessage('__native_aesDecode', JSON.stringify({ key: String(key || ''), value: String(value ?? '') })) || '');
      };

      global.rsaEncrypt = global.rsaEncrypt || function(data, key, options) {
        return String(sendMessage('__native_rsaEncrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
      };

      global.rsaDecrypt = global.rsaDecrypt || function(data, key, options) {
        return String(sendMessage('__native_rsaDecrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
      };
''' +
        HikerCryptoJavaRhinoProxy.attachSnippet +
        r'''

      window.md5 = global.md5;
      window.sha1 = global.sha1;
      window.sha256 = global.sha256;
      window.base64Encode = global.base64Encode;
      window.base64Decode = global.base64Decode;
      window.aesEncode = global.aesEncode;
      window.aesDecode = global.aesDecode;
      window.rsaEncrypt = global.rsaEncrypt;
      window.rsaDecrypt = global.rsaDecrypt;

      $.md5 = global.md5;
      $.sha1 = global.sha1;
      $.sha256 = global.sha256;
      $.base64Encode = global.base64Encode;
      $.base64Decode = global.base64Decode;
      $.aesEncode = global.aesEncode;
      $.aesDecode = global.aesDecode;
      $.rsaEncrypt = global.rsaEncrypt;
      $.rsaDecrypt = global.rsaDecrypt;

      // ==========================================
      // Java & Android 密码学与反射底层垫片全生态增强
      // ==========================================
      if (!global.java) global.java = {};
      if (!global.java.lang) global.java.lang = {};
      if (!global.java.util) global.java.util = {};
      if (!global.java.security) global.java.security = {};
      if (!global.javax) global.javax = {};
      if (!global.javax.crypto) global.javax.crypto = {};
      if (!global.javax.crypto.spec) global.javax.crypto.spec = {};
      if (!global.Packages) global.Packages = {};

      // 1. Arraycopy & copyOfRange & Array.newInstance 增强
      global.java.lang.System = global.java.lang.System || {};
      global.java.lang.System.getProperties = global.java.lang.System.getProperties || function() {
        if (!global.__javaSysProps) global.__javaSysProps = {};
        return global.__javaSysProps;
      };
      global.java.lang.System.arraycopy = function(src, srcPos, dest, destPos, length) {
        if (!src || !dest) return;
        for (var i = 0; i < length; i++) {
          dest[destPos + i] = src[srcPos + i];
        }
      };

      global.java.util.Arrays = global.java.util.Arrays || {};
      global.java.util.Arrays.copyOfRange = function(arr, from, to) {
        if (!arr) return [];
        var len = to - from;
        var isTyped = (typeof Uint8Array !== 'undefined' && (arr instanceof Uint8Array || arr instanceof Int8Array));
        var out = isTyped ? new arr.constructor(len) : new Int8Array(len);
        for (var i = 0; i < len; i++) {
          var val = typeof arr.charCodeAt === 'function' ? arr.charCodeAt(from + i) : arr[from + i];
          out[i] = (val != null ? val : 0) & 0xff;
        }
        return out;
      };

      if (!global.java.lang.Character) global.java.lang.Character = {};
      if (!global.java.lang.Character.TYPE) global.java.lang.Character.TYPE = 'char';
      if (!global.java.lang.reflect) global.java.lang.reflect = {};
      global.java.lang.reflect.Array = global.java.lang.reflect.Array || {};
      global.java.lang.reflect.Array.newInstance = function(type, length) {
        var len = Math.max(0, parseInt(length, 10) || 0);
        if (type === 'char' || type === 'C' || (global.java.lang.Character && type === global.java.lang.Character.TYPE)) {
          return new Uint16Array(len);
        }
        return new Int8Array(len);
      };
      global.java.lang.reflect.Array.getByte = function(arr, idx) {
        var v = (arr && idx >= 0 && idx < arr.length) ? arr[idx] : 0;
        v = v & 0xff;
        return v > 127 ? v - 256 : v;
      };
      global.java.lang.reflect.Array.setByte = function(arr, idx, val) {
        if (arr && idx >= 0 && idx < arr.length) {
          var v = Number(val) & 0xff;
          arr[idx] = v > 127 ? v - 256 : v;
        }
      };

      // 1.5 java.math.BigInteger 兜底（若 HikerCoreShim 已挂载完整高精度实现则保留，禁止覆写降级）
      if (!global.java.math) global.java.math = {};
      var _existingBI = global.java.math.BigInteger || global.BigInteger;
      if (_existingBI && _existingBI.prototype && typeof _existingBI.prototype.modInverse === 'function' && typeof _existingBI.prototype.bitLength === 'function') {
        global.java.math.BigInteger = _existingBI;
        global.BigInteger = _existingBI;
      } else {
        function MyBigInteger(arg1, arg2) {
          if (typeof arg2 !== 'undefined' && (Array.isArray(arg2) || arg2 instanceof Int8Array || arg2 instanceof Uint8Array)) {
            var hex = '';
            for (var i = 0; i < arg2.length; i++) {
              hex += ('0' + (arg2[i] & 0xff).toString(16)).slice(-2);
            }
            this._hex = hex || '0';
            this._sign = arg1 >= 0 ? 1 : -1;
          } else if (typeof arg1 === 'string') {
            var trimmed = arg1.trim();
            if (arg2 === 16 || /^0x/i.test(trimmed)) {
              this._hex = trimmed.replace(/^0x/i, '');
            } else if (typeof arg2 === 'number') {
              this._hex = parseInt(trimmed, arg2).toString(16);
            } else {
              this._hex = trimmed.replace(/^0x/i, '');
            }
            this._sign = 1;
          } else if (typeof arg1 === 'number') {
            this._hex = Math.abs(arg1).toString(16);
            this._sign = arg1 >= 0 ? 1 : -1;
          } else if (Array.isArray(arg1) || arg1 instanceof Int8Array || arg1 instanceof Uint8Array) {
            var hex = '';
            for (var i = 0; i < arg1.length; i++) {
              hex += ('0' + (arg1[i] & 0xff).toString(16)).slice(-2);
            }
            this._hex = hex || '0';
            this._sign = 1;
          } else {
            this._hex = '0';
            this._sign = 1;
          }
        }
        MyBigInteger.prototype.toString = function(radix) {
          if (!radix || radix === 16) return this._hex;
          try {
            if (typeof BigInt === 'function' && typeof BigInt(1) === 'bigint') {
              var bi = BigInt('0x' + this._hex);
              return (this._sign < 0 ? '-' : '') + bi.toString(radix);
            }
          } catch (_) {}
          return this._hex;
        };
        MyBigInteger.prototype.toByteArray = function() {
          var hex = this._hex;
          if (hex.length % 2 !== 0) hex = '0' + hex;
          var out = new Int8Array(hex.length / 2);
          for (var i = 0; i < hex.length; i += 2) {
            var b = parseInt(hex.substr(i, 2), 16);
            out[i / 2] = b > 127 ? b - 256 : b;
          }
          return out;
        };
        global.java.math.BigInteger = MyBigInteger;
        global.BigInteger = MyBigInteger;
      }

      // 2. 纯二进制字节流 Base64 编解码器 (杜绝 UTF-8 字符扩张与乱码)
      var _b64Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
      function _rawBytesToBase64(bytes) {
        if (!bytes) return '';
        var output = '';
        var i = 0;
        var len = bytes.length;
        while (i < len) {
          var b1 = bytes[i++] & 0xff;
          var b2 = i < len ? (bytes[i++] & 0xff) : NaN;
          var b3 = i < len ? (bytes[i++] & 0xff) : NaN;

          var enc1 = b1 >> 2;
          var enc2 = ((b1 & 3) << 4) | (isNaN(b2) ? 0 : (b2 >> 4));
          var enc3 = isNaN(b2) ? 64 : (((b2 & 15) << 2) | (isNaN(b3) ? 0 : (b3 >> 6)));
          var enc4 = isNaN(b3) ? 64 : (b3 & 63);

          output += _b64Alphabet.charAt(enc1) + _b64Alphabet.charAt(enc2) + _b64Alphabet.charAt(enc3) + _b64Alphabet.charAt(enc4);
        }
        return output;
      }

      function _base64ToRawBytes(str) {
        if (!str) return new Int8Array(0);
        var normalized = String(str).replace(/\s+/g, '').replace(/-/g, '+').replace(/_/g, '/');
        while (normalized.length % 4 !== 0) normalized += '=';
        var i = 0;
        var out = [];
        while (i < normalized.length) {
          var enc1 = _b64Alphabet.indexOf(normalized.charAt(i++));
          var enc2 = _b64Alphabet.indexOf(normalized.charAt(i++));
          var enc3 = _b64Alphabet.indexOf(normalized.charAt(i++));
          var enc4 = _b64Alphabet.indexOf(normalized.charAt(i++));
          if (enc1 < 0 || enc2 < 0) break;
          var b1 = (enc1 << 2) | (enc2 >> 4);
          var b2 = ((enc2 & 15) << 4) | (enc3 >> 2);
          var b3 = ((enc3 & 3) << 6) | enc4;
          out.push(b1 > 127 ? b1 - 256 : b1);
          if (enc3 >= 0 && enc3 !== 64) out.push(b2 > 127 ? b2 - 256 : b2);
          if (enc4 >= 0 && enc4 !== 64) out.push(b3 > 127 ? b3 - 256 : b3);
        }
        return new Int8Array(out);
      }

      // 2.5 android.util.Base64 字节级覆写，防止 Int8Array 被字符串化为 "65,66,67" 再 Base64。
      if (!global.android) global.android = {};
      if (!global.android.util) global.android.util = {};
      global.android.util.Base64 = {
        DEFAULT: 0, NO_PADDING: 1, NO_WRAP: 2, CRLF: 4, URL_SAFE: 8, NO_CLOSE: 16,
        encodeToString: function(bytes, flags) {
          if (bytes == null) return '';
          if (typeof bytes === 'string') {
            var utf8 = unescape(encodeURIComponent(bytes));
            var strBytes = [];
            for (var si = 0; si < utf8.length; si++) strBytes.push(utf8.charCodeAt(si) & 0xff);
            bytes = strBytes;
          } else if (bytes.bytes && typeof bytes.length !== 'number') {
            bytes = bytes.bytes;
          }
          var encoded = _rawBytesToBase64(bytes);
          var fl = (typeof flags === 'number') ? flags : 0;
          if (fl & 8) encoded = encoded.replace(/\+/g, '-').replace(/\//g, '_');
          if (fl & 1) encoded = encoded.replace(/=+$/, '');
          return encoded;
        },
        encode: function(bytes, flags) {
          var text = global.android.util.Base64.encodeToString(bytes, flags);
          var out = [];
          for (var i = 0; i < text.length; i++) out.push(text.charCodeAt(i) & 0xff);
          return out;
        },
        decode: function(str, flags) {
          return _base64ToRawBytes(str);
        }
      };
      if (typeof window !== 'undefined') window.android = global.android;

      global.java.util.Base64 = {
        getEncoder: function() {
          return {
            encodeToString: function(bytes) {
              return _rawBytesToBase64(bytes);
            }
          };
        },
        getDecoder: function() {
          return {
            decode: function(str) {
              return _base64ToRawBytes(str);
            }
          };
        }
      };

      // 3. java.security.SecureRandom
      function SecureRandom() {}
      SecureRandom.prototype.nextBytes = function(bytes) {
        if (!bytes) return;
        var len = bytes.length || 0;
        for (var i = 0; i < len; i++) {
          bytes[i] = Math.floor(Math.random() * 256) - 128;
        }
      };
      SecureRandom.getInstance = function() { return new SecureRandom(); };
      global.java.security.SecureRandom = SecureRandom;

      // 4. 内部辅助函数
      function _bytesToHex(bytes) {
        if (!bytes) return '';
        var s = '';
        for (var i = 0; i < bytes.length; i++) {
          s += ('0' + (bytes[i] & 0xff).toString(16)).slice(-2);
        }
        return s;
      }
      function _bytesToB64(bytes) {
        return _rawBytesToBase64(bytes);
      }

      // 5. Rhino Synchronizer 同步锁垫片
      global.org = global.org || {};
      global.org.mozilla = global.org.mozilla || {};
      global.org.mozilla.javascript = global.org.mozilla.javascript || {};
      global.org.mozilla.javascript.Synchronizer = function(fn, lockObj) {
        return (typeof fn === 'function') ? fn : function() {};
      };
      global.Packages.org = global.Packages.org || global.org;
      global.Packages.org.mozilla = global.org.mozilla;
    ''';
  }
}
