import 'hiker_crypto_java_rhino_proxy.dart';

/// PC/QuickJS 环境下 `hiker://assets/crypto-java.js` 兼容适配器（基于 CryptoJS / CryptoUtil 对齐 Data / Digest / AES / DES API）
class HikerCryptoJavaQuickJsShim {
  HikerCryptoJavaQuickJsShim._();

  static const String script = r'''
(function() {
  var cjs = (typeof CryptoJS !== "undefined" && CryptoJS) ? CryptoJS
    : (typeof getCryptoJS === "function" ? getCryptoJS() : null);
  var cu = (typeof globalThis !== "undefined" && globalThis.CryptoUtil)
    || (typeof CryptoUtil !== "undefined" ? CryptoUtil : null);

  function _utf8ToBytes(str) {
    var out = [], s = String(str === undefined || str === null ? "" : str);
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c < 0x80) out.push(c);
      else if (c < 0x800) { out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f)); }
      else if (c >= 0xd800 && c <= 0xdbff && i + 1 < s.length) {
        var c2 = s.charCodeAt(++i);
        var cp = 0x10000 + (((c & 0x3ff) << 10) | (c2 & 0x3ff));
        out.push(0xf0 | (cp >> 18), 0x80 | ((cp >> 12) & 0x3f), 0x80 | ((cp >> 6) & 0x3f), 0x80 | (cp & 0x3f));
      } else {
        out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
      }
    }
    return out;
  }

  function _bytesToUtf8(bytes) {
    var out = "", i = 0;
    while (i < bytes.length) {
      var b0 = bytes[i++] & 0xff;
      if (b0 < 0x80) out += String.fromCharCode(b0);
      else if ((b0 & 0xe0) === 0xc0 && i < bytes.length) out += String.fromCharCode(((b0 & 0x1f) << 6) | (bytes[i++] & 0x3f));
      else if ((b0 & 0xf0) === 0xe0 && i + 1 < bytes.length) out += String.fromCharCode(((b0 & 0x0f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f));
      else if ((b0 & 0xf8) === 0xf0 && i + 2 < bytes.length) {
        var cp = ((b0 & 0x07) << 18) | ((bytes[i++] & 0x3f) << 12) | ((bytes[i++] & 0x3f) << 6) | (bytes[i++] & 0x3f);
        cp -= 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
      }
    }
    return out;
  }

  function _bytesToWordArray(bytes) {
    if (!cjs || !cjs.lib || !cjs.lib.WordArray) return null;
    var words = [];
    for (var i = 0; i < bytes.length; i++) words[i >>> 2] |= (bytes[i] & 0xff) << (24 - (i % 4) * 8);
    return cjs.lib.WordArray.create(words, bytes.length);
  }

  function _wordArrayToBytes(wa) {
    if (!wa || !wa.words) return [];
    var out = [], len = wa.sigBytes;
    for (var i = 0; i < len; i++) out.push((wa.words[i >>> 2] >>> (24 - (i % 4) * 8)) & 0xff);
    return out;
  }

  function Data(bytes) { this.bytes = Array.isArray(bytes) ? bytes : []; }
  Data.parseUTF8 = function(str) { return new Data(_utf8ToBytes(str)); };
  Data.parseStr = function(str) { return Data.parseUTF8(str); };
  Data.parseLatin1 = function(str) {
    var out = [], s = String(str || "");
    for (var i = 0; i < s.length; i++) out.push(s.charCodeAt(i) & 0xff);
    return new Data(out);
  };
  Data.parseHex = function(hex) {
    var s = String(hex || "").replace(/[^0-9a-fA-F]/g, ""), out = [];
    for (var i = 0; i + 1 < s.length; i += 2) out.push(parseInt(s.substr(i, 2), 16));
    return new Data(out);
  };
  Data.parseBase64 = function(b64) {
    if (cjs && cjs.enc && cjs.enc.Base64) return new Data(_wordArrayToBytes(cjs.enc.Base64.parse(String(b64 || "").trim())));
    if (cu && cu.Base64 && cu.Base64.decode) return Data.parseUTF8(cu.Base64.decode(String(b64 || "")));
    return new Data([]);
  };

  Data.prototype.toBytes = function() { return this.bytes; };
  Data.prototype.length = function() { return this.bytes.length; };
  Data.prototype.toHex = function() {
    var hex = "";
    for (var i = 0; i < this.bytes.length; i++) hex += ("0" + (this.bytes[i] & 0xff).toString(16)).slice(-2);
    return hex;
  };
  Data.prototype.toBase64 = function() {
    var wa = _bytesToWordArray(this.bytes);
    if (wa && cjs && cjs.enc && cjs.enc.Base64) return cjs.enc.Base64.stringify(wa);
    if (cu && cu.Base64 && cu.Base64.encode) return cu.Base64.encode(this.toString());
    return "";
  };
  Data.prototype.toString = function() { return _bytesToUtf8(this.bytes); };
  Data.prototype.toLatin1 = function() {
    var out = "";
    for (var i = 0; i < this.bytes.length; i++) out += String.fromCharCode(this.bytes[i] & 0xff);
    return out;
  };
  Data.prototype.toUint8Array = function() {
    return typeof Uint8Array !== "undefined" ? new Uint8Array(this.bytes) : this.bytes.slice();
  };
  Data.prototype.toDigest = function() { return new Digest(this); };

  function Digest(data) { this.data = data; }
  Digest.digest = function(data, algo) {
    var wa = _bytesToWordArray(data.toBytes());
    if (cjs && wa) {
      var k = String(algo || "").replace("-", "").toUpperCase();
      if (cjs[k]) return cjs[k](wa).toString(cjs.enc.Hex);
    }
    if (cu && cu[algo] && cu[algo].encode) return cu[algo].encode(data.toString());
    return "";
  };
  Digest.prototype.md5 = function() { return Digest.digest(this.data, "MD5"); };
  Digest.prototype.sha1 = function() { return Digest.digest(this.data, "SHA-1"); };
  Digest.prototype.sha256 = function() { return Digest.digest(this.data, "SHA-256"); };
  Digest.prototype.sha512 = function() { return Digest.digest(this.data, "SHA-512"); };
  Digest.prototype.sha384 = function() { return Digest.digest(this.data, "SHA-384"); };

  function _resolveModeAndPad(modeStr) {
    var m = String(modeStr || "").toUpperCase();
    var mode = cjs ? cjs.mode.CBC : null;
    if (cjs && cjs.mode) {
      if (m.indexOf("ECB") >= 0) mode = cjs.mode.ECB;
      else if (m.indexOf("CFB") >= 0) mode = cjs.mode.CFB;
      else if (m.indexOf("OFB") >= 0) mode = cjs.mode.OFB;
      else if (m.indexOf("CTR") >= 0) mode = cjs.mode.CTR;
    }
    var pad = (cjs && cjs.pad) ? (m.indexOf("NOPADDING") >= 0 ? cjs.pad.NoPadding : cjs.pad.Pkcs7) : null;
    return { mode: mode, padding: pad };
  }

  function _cipherOp(algoName, encrypt, data, key, option) {
    option = option || {};
    var inData = typeof data === "string" ? (encrypt ? Data.parseUTF8(data) : Data.parseBase64(data)) : data;
    var keyData = typeof key === "string" ? Data.parseUTF8(key) : key;
    if (cjs && cjs[algoName]) {
      var mp = _resolveModeAndPad(option.mode || (algoName + "/ECB/PKCS5Padding"));
      var cfg = { mode: mp.mode, padding: mp.padding };
      if (option.iv != null) {
        var ivData = typeof option.iv === "string" ? Data.parseUTF8(option.iv) : option.iv;
        cfg.iv = _bytesToWordArray(ivData.toBytes());
      }
      var kw = _bytesToWordArray(keyData.toBytes());
      if (encrypt) {
        var enc = cjs[algoName].encrypt(_bytesToWordArray(inData.toBytes()), kw, cfg);
        return new Data(_wordArrayToBytes(enc.ciphertext));
      }
      var dec = cjs[algoName].decrypt({ ciphertext: _bytesToWordArray(inData.toBytes()) }, kw, cfg);
      return new Data(_wordArrayToBytes(dec));
    }
    if (cu && cu.AES) {
      var ivStr = option.iv ? (typeof option.iv === "string" ? option.iv : option.iv.toString()) : null;
      if (encrypt) return Data.parseBase64(cu.AES.encrypt(inData.toString(), keyData.toString(), ivStr, option.mode));
      return Data.parseUTF8(cu.AES.decrypt(inData.toBase64(), keyData.toString(), ivStr, option.mode));
    }
    return new Data([]);
  }

  var AES = {
    encrypt: function(d, k, o) { return _cipherOp("AES", true, d, k, o); },
    decrypt: function(d, k, o) { return _cipherOp("AES", false, d, k, o); }
  };
  var DES = {
    encrypt: function(d, k, o) { return _cipherOp("DES", true, d, k, o); },
    decrypt: function(d, k, o) { return _cipherOp("DES", false, d, k, o); }
  };
  var DESede = {
    encrypt: function(d, k, o) { return _cipherOp("TripleDES", true, d, k, o); },
    decrypt: function(d, k, o) { return _cipherOp("TripleDES", false, d, k, o); }
  };
''' +
      HikerCryptoJavaRhinoProxy.attachSnippet +
      r'''
  var exported = { Data: Data, Digest: Digest, AES: AES, DES: DES, DESede: DESede };
  if (cu) {
    for (var k in cu) { if (exported[k] === undefined) exported[k] = cu[k]; }
    for (var k2 in exported) { if (cu[k2] === undefined) cu[k2] = exported[k2]; }
    if (typeof globalThis !== "undefined" && typeof globalThis.__attachCryptoJavaRhinoProxy === "function") {
      globalThis.__attachCryptoJavaRhinoProxy(cu);
    }
    if (typeof $ !== "undefined" && $) $.exports=cu;
    if (typeof module !== "undefined" && module) module.exports=cu;
    return cu;
  }
  if (typeof $ !== "undefined" && $) $.exports = exported;
  if (typeof module !== "undefined" && module) module.exports = exported;
  return exported;
})();
''';
}
