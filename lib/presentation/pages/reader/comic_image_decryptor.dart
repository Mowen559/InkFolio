import 'dart:convert';
import 'dart:typed_data';

/// 漫画加密图片 `@js=` / `@image=` 拆解、沙箱执行包装与明文结果解包助手
class ComicImageDecryptor {
  ComicImageDecryptor._();

  static final RegExp _trailingHeaderRe = RegExp(
    r'^(?:@(?:Headers|Referer|User-Agent|Cookie|Origin|Accept|Host|Authorization)\s*=|;(?:(?:get|post|put|head)(?:;[^;{]*)?)?;?\{)',
    caseSensitive: false,
  );

  /// 拆分 `url@js=...` 或 `url@image=.js:...`（兼容末尾附带的 `@Referer=` / `;{...}` 请求头）
  static ({String sourceUrl, String jsCode})? splitImageAndJs(String rawUrl) {
    final trimmed = rawUrl.trim();
    final jsIdx = trimmed.indexOf('@js=');
    final imgIdx = trimmed.indexOf('@image=');
    final int splitIdx;
    final int markerLen;
    if (jsIdx > 0 && (imgIdx <= 0 || jsIdx < imgIdx)) {
      splitIdx = jsIdx;
      markerLen = 4;
    } else if (imgIdx > 0) {
      splitIdx = imgIdx;
      markerLen = 7;
    } else {
      return null;
    }

    final basePrefix = trimmed.substring(0, splitIdx).trim();
    final rawAfter = trimmed.substring(splitIdx + markerLen).trim();
    var jsPart = rawAfter;
    var trailingHeader = '';

    bool inSingle = false, inDouble = false, inBacktick = false;
    bool inLineComment = false, inBlockComment = false, escaped = false;
    int paren = 0, brace = 0, bracket = 0;

    for (var i = 0; i < rawAfter.length; i++) {
      final ch = rawAfter[i];
      if (inLineComment) {
        if (ch == '\n' || ch == '\r') inLineComment = false;
        continue;
      }
      if (inBlockComment) {
        if (ch == '*' && i + 1 < rawAfter.length && rawAfter[i + 1] == '/') {
          i++;
          inBlockComment = false;
        }
        continue;
      }
      if (escaped) {
        escaped = false;
        continue;
      }
      if ((inSingle || inDouble || inBacktick) && ch == r'\') {
        escaped = true;
        continue;
      }
      if (ch == "'" && !inDouble && !inBacktick) {
        inSingle = !inSingle;
        continue;
      }
      if (ch == '"' && !inSingle && !inBacktick) {
        inDouble = !inDouble;
        continue;
      }
      if (ch == '`' && !inSingle && !inDouble) {
        inBacktick = !inBacktick;
        continue;
      }
      if (!inSingle && !inDouble && !inBacktick) {
        if (ch == '/' && i + 1 < rawAfter.length) {
          final next = rawAfter[i + 1];
          if (next == '/') {
            i++;
            inLineComment = true;
            continue;
          }
          if (next == '*') {
            i++;
            inBlockComment = true;
            continue;
          }
        }
        if (ch == '(') {
          paren++;
        } else if (ch == ')' && paren > 0) {
          paren--;
        } else if (ch == '{') {
          brace++;
        } else if (ch == '}' && brace > 0) {
          brace--;
        } else if (ch == '[') {
          bracket++;
        } else if (ch == ']' && bracket > 0) {
          bracket--;
        } else if (paren == 0 &&
            brace == 0 &&
            bracket == 0 &&
            (ch == '@' || ch == ';')) {
          final rest = rawAfter.substring(i);
          if (_trailingHeaderRe.hasMatch(rest)) {
            jsPart = rawAfter.substring(0, i).trim();
            trailingHeader = rest.trim();
            break;
          }
        }
      }
    }

    var cleanJs = jsPart.trim();
    if (cleanJs.startsWith('.js:')) cleanJs = cleanJs.substring(4).trim();
    if (cleanJs.startsWith('js:')) cleanJs = cleanJs.substring(3).trim();

    return (
      sourceUrl: '$basePrefix$trailingHeader',
      jsCode: cleanJs,
    );
  }

  /// 生成图片 `@js=` 沙箱执行包装器：
  /// 1. 注入 HTTP 响应头 `MY_HEADERS`；
  /// 2. 将 `__b64__:` 密文字节输入解码为 `java.io.ByteArrayInputStream`（匹配海阔原版 `InputStream input` 契约）；
  /// 3. 自动执行 `@js=() => { ... }` 或 `function() { ... }` 返回的函数对象；
  /// 4. 统一序列化流/数组/Buffer/Base64/URL 返回值。
  static String buildImageJsWrapper(
    String script, {
    Map<String, List<String>> responseHeaders = const {},
  }) {
    final encoded = jsonEncode(script);
    final headersJson = jsonEncode(responseHeaders);
    return '''
(() => {
  var __b64EncodeBytes = function(arr) {
    var u8 = new Uint8Array(arr.length);
    for (var i = 0; i < arr.length; i++) u8[i] = arr[i] & 0xff;
    if (typeof Buffer !== 'undefined') return Buffer.from(u8).toString('base64');
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var out = '', idx = 0, len = u8.length;
    for (; idx + 2 < len; idx += 3) {
      var n = (u8[idx] << 16) | (u8[idx + 1] << 8) | u8[idx + 2];
      out += chars.charAt((n >> 18) & 63) + chars.charAt((n >> 12) & 63) + chars.charAt((n >> 6) & 63) + chars.charAt(n & 63);
    }
    var rem = len - idx;
    if (rem === 1) {
      out += chars.charAt(u8[idx] >> 2) + chars.charAt((u8[idx] & 3) << 4) + '==';
    } else if (rem === 2) {
      out += chars.charAt(u8[idx] >> 2) + chars.charAt(((u8[idx] & 3) << 4) | (u8[idx + 1] >> 4)) + chars.charAt((u8[idx + 1] & 15) << 2) + '=';
    }
    return out;
  };
  var __b64DecodeBytes = function(b64) {
    if (typeof Buffer !== 'undefined') return new Uint8Array(Buffer.from(b64, 'base64'));
    var clean = String(b64 || '').replace(/\\s+/g, '').replace(/-/g, '+').replace(/_/g, '/').replace(/=+\$/g, '');
    var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    var outLen = (clean.length * 3) >> 2;
    var u8 = new Uint8Array(outLen);
    var p = 0;
    for (var i = 0; i < clean.length; i += 4) {
      var a = chars.indexOf(clean.charAt(i));
      var b = chars.indexOf(clean.charAt(i + 1));
      var c = i + 2 < clean.length ? chars.indexOf(clean.charAt(i + 2)) : -1;
      var d = i + 3 < clean.length ? chars.indexOf(clean.charAt(i + 3)) : -1;
      if (a < 0 || b < 0) break;
      u8[p++] = ((a << 2) | (b >> 4)) & 0xff;
      if (c >= 0 && p < outLen) u8[p++] = (((b & 15) << 4) | (c >> 2)) & 0xff;
      if (d >= 0 && p < outLen) u8[p++] = (((c & 3) << 6) | d) & 0xff;
    }
    return p === outLen ? u8 : u8.subarray(0, p);
  };

  var __g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
  var MY_HEADERS = $headersJson;
  __g.MY_HEADERS = MY_HEADERS;

  if (typeof __g.input === 'string' && __g.input.indexOf('__b64__:') === 0) {
    var __rawU8 = __b64DecodeBytes(__g.input.slice(8));
    var __stream = (__g.java && __g.java.io && __g.java.io.ByteArrayInputStream)
      ? new __g.java.io.ByteArrayInputStream(__rawU8)
      : {
          _buf: __rawU8,
          _pos: 0,
          read: function(buf, off, len) {
            if (buf === undefined) return this._pos < this._buf.length ? (this._buf[this._pos++] & 0xff) : -1;
            if (this._pos >= this._buf.length) return -1;
            var s = off || 0, c = Math.min(len !== undefined ? len : buf.length - s, this._buf.length - this._pos);
            for (var i = 0; i < c; i++) buf[s + i] = this._buf[this._pos++];
            return c;
          },
          available: function() { return Math.max(0, this._buf.length - this._pos); },
          close: function() {}
        };
    if (typeof __stream.readAllBytes !== 'function') {
      __stream.readAllBytes = function() {
        var r = this._buf.subarray(this._pos || 0);
        this._pos = this._buf.length;
        return r;
      };
    }
    input = __stream;
    __g.input = __stream;
    if (typeof window !== 'undefined') window.input = __stream;
  } else if (__g.input === '') {
    input = null;
    __g.input = null;
    if (typeof window !== 'undefined') window.input = null;
  }

  var __src = $encoded;
  var __r;
  try {
    __r = (0, eval)(__src);
  } catch (e1) {
    if (/^\\s*function\\b/.test(__src)) {
      try {
        __r = (0, eval)('(' + __src + ')');
      } catch (_) {
        __r = (new Function('input', 'MY_HEADERS', __src))(__g.input, MY_HEADERS);
      }
    } else {
      __r = (new Function('input', 'MY_HEADERS', __src))(__g.input, MY_HEADERS);
    }
  }
  for (var __ci = 0; __ci < 3 && typeof __r === 'function'; __ci++) {
    __r = __r(__g.input);
  }

  if (__r && __r._buf) {
    return '__b64__:' + __b64EncodeBytes(__r._buf);
  }
  if (__r && typeof __r.toByteArray === 'function') {
    return '__b64__:' + __b64EncodeBytes(__r.toByteArray());
  }
  if (__r && typeof __r.array === 'function') {
    return '__b64__:' + __b64EncodeBytes(__r.array());
  }
  if (__r && __r.bytes && typeof __r.bytes.length === 'number') {
    return '__b64__:' + __b64EncodeBytes(__r.bytes);
  }
  if ((typeof Buffer !== 'undefined' && Buffer.isBuffer(__r)) ||
      (typeof Uint8Array !== 'undefined' && __r instanceof Uint8Array) ||
      (typeof Int8Array !== 'undefined' && __r instanceof Int8Array) ||
      Array.isArray(__r)) {
    return '__b64__:' + __b64EncodeBytes(__r);
  }
  return __r == null ? '' : String(__r);
})()
''';
  }

  /// 解析沙箱解密输出：返回直出字节或回退远程 URL
  static ({Uint8List? bytes, String? remoteUrl}) parseDecryptedOutput(String out) {
    final trimmed = out.trim();
    if (trimmed.isEmpty) return (bytes: null, remoteUrl: null);
    if (trimmed.startsWith('__b64__:')) {
      try {
        final decoded = base64Decode(trimmed.substring(8));
        return (bytes: decoded.isEmpty ? null : decoded, remoteUrl: null);
      } catch (_) {
        return (bytes: null, remoteUrl: null);
      }
    }
    if (trimmed.startsWith('data:') && trimmed.contains(';base64,')) {
      final idx = trimmed.indexOf(';base64,');
      try {
        return (
          bytes: base64Decode(trimmed.substring(idx + 8).replaceAll(RegExp(r'\s+'), '')),
          remoteUrl: null,
        );
      } catch (_) {
        return (bytes: null, remoteUrl: null);
      }
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return (bytes: null, remoteUrl: trimmed);
    }
    return (bytes: null, remoteUrl: null);
  }
}
