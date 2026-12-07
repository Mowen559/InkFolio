/// 沙箱 JS 二进制字符串请求体无损 Base64 编码助手
class BinaryFetchBodyShim {
  BinaryFetchBodyShim._();

  static const String jsHelper = r'''
    function __encodeBinaryBodyBase64IfNeeded(body, headers) {
      if (typeof body !== 'string' || body.length === 0) return '';
      var hasNullOrCtrl = false;
      var hasLatin1High = false;
      for (var i = 0; i < body.length; i++) {
        var cc = body.charCodeAt(i);
        if (cc > 255) return '';
        if (cc === 0 || (cc < 32 && cc !== 9 && cc !== 10 && cc !== 13)) {
          hasNullOrCtrl = true;
        } else if (cc >= 128) {
          hasLatin1High = true;
        }
      }
      var ct = '';
      if (headers && typeof headers === 'object') {
        for (var k in headers) {
          if (String(k).toLowerCase() === 'content-type') {
            ct = String(headers[k] || '').toLowerCase();
            break;
          }
        }
      }
      if (!hasNullOrCtrl && !(ct.indexOf('octet-stream') >= 0 && hasLatin1High)) {
        return '';
      }
      var chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
      var out = '', len = body.length, idx = 0;
      for (; idx + 2 < len; idx += 3) {
        var b1 = body.charCodeAt(idx) & 0xff;
        var b2 = body.charCodeAt(idx + 1) & 0xff;
        var b3 = body.charCodeAt(idx + 2) & 0xff;
        out += chars.charAt(b1 >> 2) + chars.charAt(((b1 & 3) << 4) | (b2 >> 4)) + chars.charAt(((b2 & 15) << 2) | (b3 >> 6)) + chars.charAt(b3 & 63);
      }
      var rem = len - idx;
      if (rem === 1) {
        var c1 = body.charCodeAt(idx) & 0xff;
        out += chars.charAt(c1 >> 2) + chars.charAt((c1 & 3) << 4) + '==';
      } else if (rem === 2) {
        var c1b = body.charCodeAt(idx) & 0xff;
        var c2b = body.charCodeAt(idx + 1) & 0xff;
        out += chars.charAt(c1b >> 2) + chars.charAt(((c1b & 3) << 4) | (c2b >> 4)) + chars.charAt((c2b & 15) << 2) + '=';
      }
      return out;
    }
  ''';
}
