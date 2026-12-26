/// `hiker://assets/crypto-java.js` 与 `global.CryptoUtil` 的透明 Rhino 块级加速代理
/// （支持 Digest/AES/DES/DESede：有 `rhinoEnhancement` 时走 `javaEval`，无 Rhino 时自动回退 Direct FFI / CryptoJS）
class HikerCryptoJavaRhinoProxy {
  HikerCryptoJavaRhinoProxy._();

  static const String attachSnippet = r'''
  (function() {
    function _canUseRhino() {
      if (typeof globalThis === "undefined" || typeof globalThis.javaEval !== "function") return false;
      if (typeof globalThis.getRuntimeCapabilities !== "function") return false;
      try {
        var caps = globalThis.getRuntimeCapabilities();
        return Boolean(caps && caps.java && caps.java.rhinoEnhancement === true);
      } catch (_) {
        return false;
      }
    }

    function _b64HelpersJs() {
      return "function _b64Dec(s){return (typeof java!=='undefined'&&java.util&&java.util.Base64)?java.util.Base64.getMimeDecoder().decode(s):android.util.Base64.decode(s,0);}" +
             "function _b64Enc(b){return (typeof java!=='undefined'&&java.util&&java.util.Base64)?java.util.Base64.getEncoder().encodeToString(b):android.util.Base64.encodeToString(b,2);}";
    }

    function _attachToModule(mod) {
      if (!mod || typeof mod !== "object" || mod.__dcRhinoWrapped) return mod;
      var DataCls = mod.Data;
      if (!DataCls) return mod;
      mod.__dcRhinoWrapped = true;

      if (mod.Digest && typeof mod.Digest.digest === "function") {
        var _origDigest = mod.Digest.digest;
        mod.Digest.digest = function(data, algo) {
          var algoStr = String(algo || "MD5");
          if (_canUseRhino()) {
            try {
              var b64 = (data && typeof data.toBase64 === "function") ? data.toBase64() : DataCls.parseUTF8(String(data || "")).toBase64();
              var hex = globalThis.javaEval(
                _b64HelpersJs() +
                "var md = java.security.MessageDigest.getInstance(algo);" +
                "var bytes = _b64Dec(b64);" +
                "var d = md.digest(bytes);" +
                "var sb = new java.lang.StringBuilder();" +
                "for (var i = 0; i < d.length; i++) sb.append(java.lang.String.format('%02x', java.lang.Byte.valueOf(d[i])));" +
                "String(sb.toString());",
                { b64: b64, algo: algoStr }
              );
              if (typeof hex === "string" && hex.length > 0) return hex;
            } catch (_) {}
          }
          if (typeof globalThis.__native_ffi_digestHex === "function") {
            try {
              var raw = (data && typeof data.toUint8Array === "function") ? data.toUint8Array() : String(data || "");
              var fastHex = globalThis.__native_ffi_digestHex(algoStr, raw);
              if (typeof fastHex === "string" && fastHex.length > 0) return fastHex;
            } catch (_) {}
          }
          return _origDigest(data, algo);
        };
      }

      function _wrapCipher(targetObj, algoPrefix, defaultMode) {
        if (!targetObj || typeof targetObj.encrypt !== "function" || typeof targetObj.decrypt !== "function") return;
        var _origEnc = targetObj.encrypt;
        var _origDec = targetObj.decrypt;
        function _runRhinoCipher(isEnc, data, key, option) {
          if (!_canUseRhino()) return null;
          option = option || {};
          try {
            var inB64 = typeof data === "string"
              ? (isEnc ? DataCls.parseUTF8(data).toBase64() : String(data))
              : (data && typeof data.toBase64 === "function" ? data.toBase64() : null);
            var keyB64 = typeof key === "string"
              ? DataCls.parseUTF8(key).toBase64()
              : (key && typeof key.toBase64 === "function" ? key.toBase64() : null);
            if (!inB64 || !keyB64) return null;
            var ivB64 = "";
            if (option.iv != null) {
              ivB64 = typeof option.iv === "string"
                ? DataCls.parseUTF8(option.iv).toBase64()
                : (option.iv && typeof option.iv.toBase64 === "function" ? option.iv.toBase64() : "");
            }
            var modeStr = String(option.mode || defaultMode);
            var outB64 = globalThis.javaEval(
              _b64HelpersJs() +
              "var cipher = javax.crypto.Cipher.getInstance(mode);" +
              "var keyBytes = _b64Dec(keyB64);" +
              "var keySpec = new javax.crypto.spec.SecretKeySpec(keyBytes, algo);" +
              "if (ivB64 && ivB64.length > 0) {" +
              "  var ivBytes = _b64Dec(ivB64);" +
              "  cipher.init(opmode, keySpec, new javax.crypto.spec.IvParameterSpec(ivBytes));" +
              "} else { cipher.init(opmode, keySpec); }" +
              "var inBytes = _b64Dec(inB64);" +
              "var outBytes = cipher.doFinal(inBytes);" +
              "String(_b64Enc(outBytes));",
              { inB64: inB64, keyB64: keyB64, ivB64: ivB64, mode: modeStr, algo: algoPrefix, opmode: isEnc ? 1 : 2 }
            );
            if (typeof outB64 === "string") return DataCls.parseBase64(outB64);
          } catch (_) {}
          return null;
        }
        targetObj.encrypt = function(d, k, o) { return _runRhinoCipher(true, d, k, o) || _origEnc.call(targetObj, d, k, o); };
        targetObj.decrypt = function(d, k, o) { return _runRhinoCipher(false, d, k, o) || _origDec.call(targetObj, d, k, o); };
      }

      _wrapCipher(mod.AES, "AES", "AES/ECB/PKCS5Padding");
      _wrapCipher(mod.DES, "DES", "DES/ECB/PKCS5Padding");
      _wrapCipher(mod.DESede, "DESede", "DESede/ECB/PKCS5Padding");
      return mod;
    }

    globalThis.__attachCryptoJavaRhinoProxy = _attachToModule;
    if (typeof globalThis.CryptoUtil === "object" && globalThis.CryptoUtil) {
      _attachToModule(globalThis.CryptoUtil);
    }
    if (typeof AES !== "undefined" && typeof Digest !== "undefined" && typeof Data !== "undefined") {
      _attachToModule({ Data: Data, Digest: Digest, AES: AES, DES: DES, DESede: DESede });
    }
  })();
  ''';
}
