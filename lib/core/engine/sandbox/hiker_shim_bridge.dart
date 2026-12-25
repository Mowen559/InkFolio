import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import '../hiker_js_shims.dart';
import '../shims/host_bridge_shim.dart';
import 'hiker_crypto_bridge.dart';
import 'hiker_dom_bridge.dart';
import 'hiker_dsl_builder.dart';

/// 海阔视界通用垫片注入桥接中枢 (HikerShimBridge)
///
/// 专职负责：
/// 1. BigInt、CryptoJS 与 hiker-core-shim 核心运行时垫片加载；
/// 2. HikerCoreShim 宿主桥接挂载与原生通道优先权恢复；
/// 3. 注入 DOM、DSL、Crypto、Cookie 专用垫片套件。
class HikerShimBridge {
  /// 向 QuickJS 运行时全量注入通用垫片库
  static Future<void> injectUniversalShims(
    JavascriptRuntime jsRuntime, {
    ({String crypto, String shims, String template})? assets,
  }) async {
    // 0. QuickJS 引擎原生 BigInt 垫片守卫与全域 global 规范化
    final runtimePlatform = Platform.operatingSystem;
    final runtimeEngine = (Platform.isIOS || Platform.isMacOS) ? 'javascriptcore' : 'quickjs';
    jsRuntime.evaluate('''
      globalThis.__hikerRuntimeInfo = { platform: '$runtimePlatform', engine: '$runtimeEngine' };
      var _g = (typeof globalThis !== 'undefined') ? globalThis : this;
      _g.global = _g;
      _g.window = _g;
      var global = _g;
      var window = _g;
      if (typeof BigInt === 'undefined') {
        global.BigInt = function(v) {
          if (typeof v === 'string') {
            var n = parseInt(v, 10);
            return isNaN(n) ? 0 : n;
          }
          return Math.floor(Number(v) || 0);
        };
      }
      null;
    ''');

    // 0.5 注入标准 CryptoJS 全功能加密套件
    String cryptoCode = assets?.crypto ?? '';
    final cf = File('assets/shims/crypto-js.js');
    if (assets == null && cf.existsSync()) {
      cryptoCode = cf.readAsStringSync();
    } else if (assets == null) {
      try {
        cryptoCode = await rootBundle.loadString('assets/shims/crypto-js.js');
      } catch (_) {}
    }

    if (cryptoCode.isNotEmpty) {
      final resCrypto = jsRuntime.evaluate('$cryptoCode\nnull;');
      if (resCrypto.isError) {
        debugPrint('[HikerShimBridge] CryptoJS 预装载告警: ${resCrypto.stringResult}');
      }
    }

    // 1. 注入海阔核心 Bundle 垫片
    String shimCode = assets?.shims ?? '';
    final f = File('assets/shims/hiker-core-shim.bundle.js');
    if (assets == null && f.existsSync()) {
      shimCode = f.readAsStringSync();
    } else if (assets == null) {
      try {
        shimCode = await rootBundle.loadString('assets/shims/hiker-core-shim.bundle.js');
      } catch (_) {}
    }

    if (shimCode.isNotEmpty) {
      final res1 = jsRuntime.evaluate('$shimCode\nnull;');
      if (res1.isError) {
        debugPrint('[HikerShimBridge] shimCode evaluate 异常: ${res1.stringResult}');
      }

      // 2. 先挂载统一宿主原语契约 __hostBridge，再由 HikerCoreShim 绑定标准库、fetchCache 与原生反射桩
      jsRuntime.evaluate('${HikerHostBridgeShim.build()}\nnull;');
      jsRuntime.evaluate('''
        (function() {
          var savedSetResult = global.setResult;
          var savedPutMyVar = global.putMyVar;
          var savedGetMyVar = global.getMyVar;
          var savedClearMyVar = global.clearMyVar;
          var savedFetch = global.fetch;
          var savedGetHome = global.getHome;
          var savedRefreshPage = global.refreshPage;
          var savedBack = global.back;
          var savedConfirm = global.confirm;
          var savedAlert = global.alert;
          var savedUrlEncode = global.urlEncode;
          var savedUrlDecode = global.urlDecode;
          var savedStorage0 = global.storage0;
          var savedDollar = global['\$'];

          if (typeof HikerCoreShim !== 'undefined' && HikerCoreShim.attachHikerCoreBuiltins) {
            try {
              var hostBridge = global.__hostBridge || {};
              hostBridge.toast = function(msg) { sendMessage('__native_toast', String(msg)); };
              hostBridge.showLoading = function(text) { sendMessage('__native_showLoading', String(text || '')); };
              hostBridge.hideLoading = function() { sendMessage('__native_hideLoading', ''); };
              var initialCtx = {
                input: global.input, MY_URL: global.MY_URL, MY_PAGE: global.MY_PAGE,
                MY_CATE: global.MY_CATE, MY_KEYWORD: global.MY_KEYWORD, KEYWORD: global.KEYWORD,
                MY_RULE: global.MY_RULE, MY_PARAMS: global.MY_PARAMS
              };
              HikerCoreShim.attachHikerCoreBuiltins(global, hostBridge, initialCtx);
            } catch(e) {
              sendMessage('__native_log', 'HikerCoreShim attach 异常: ' + (e.message || e));
            }
          }

          if (savedSetResult) global.setResult = savedSetResult;
          if (savedPutMyVar) global.putMyVar = savedPutMyVar;
          if (savedGetMyVar) global.getMyVar = savedGetMyVar;
          if (savedClearMyVar) global.clearMyVar = savedClearMyVar;
          if (savedFetch) global.fetch = savedFetch;
          if (savedGetHome) global.getHome = savedGetHome;
          if (savedRefreshPage) { global.refreshPage = savedRefreshPage; window.refreshPage = savedRefreshPage; }
          if (savedBack) { global.back = savedBack; window.back = savedBack; }
          if (savedConfirm) { global.confirm = savedConfirm; window.confirm = savedConfirm; }
          if (savedAlert) { global.alert = savedAlert; window.alert = savedAlert; }
          if (savedUrlEncode) { global.urlEncode = savedUrlEncode; window.urlEncode = savedUrlEncode; }
          if (savedUrlDecode) { global.urlDecode = savedUrlDecode; window.urlDecode = savedUrlDecode; }

          // `\$` 必须保持「可调用 + 带命名空间成员」双形态：
          // 历史实现强制 `global['\$'] = global['\$'] || {}`，把函数形态覆盖成普通对象，
          // 于是 `\$.require('common')` / `\$('')` 全部抛 "TypeError: \$ 非可调用（object）"。
          if (savedDollar || global['\$']) {
            var curDollar = global['\$'];
            var baseDollar = (typeof curDollar === 'function') ? curDollar : savedDollar;
            var callableDollar = baseDollar;
            if (typeof callableDollar !== 'function') {
              callableDollar = function(arg) {
                // 兜底可调用语义：`\$('selector')` 返回惰性规则载体，避免整条规则短路
                try {
                  if (typeof global.__hkDollarCallFallback === 'function') {
                    return global.__hkDollarCallFallback(arg);
                  }
                } catch (_) {}
                return {
                  lazyRule: function(fn) {
                    return '@lazyRule=.' + String(fn == null ? '' : fn);
                  },
                  toString: function() { return String(arg == null ? '' : arg); }
                };
              };
            }
            var mergeInto = function(target, source) {
              if (!source || (typeof source !== 'object' && typeof source !== 'function')) return target;
              for (var k in source) {
                if (!Object.prototype.hasOwnProperty.call(source, k)) continue;
                try {
                  if (typeof target[k] === 'undefined' || k === 'type' || k === 'dateFormat' ||
                      k === 'formatDate' || k === 'extend' || k === 'require') {
                    target[k] = source[k];
                  }
                } catch (_) {}
              }
              return target;
            };
            mergeInto(callableDollar, savedDollar);
            mergeInto(callableDollar, curDollar);
            if (typeof callableDollar.require !== 'function') {
              callableDollar.require = function(path, options) {
                if (typeof global.require === 'function' && global.require !== callableDollar.require) {
                  return global.require(path, options);
                }
                return function() { return []; };
              };
            }
            if (typeof callableDollar.movie === 'undefined') {
              callableDollar.movie = ['mp4', 'm3u8', 'flv', 'mkv', 'ts', 'avi', 'rmvb', 'wmv', 'mov', 'webm'];
            }
            global['\$'] = callableDollar;
            if (typeof window !== 'undefined') window['\$'] = callableDollar;
          }

          global.request = global.fetch;
          global.toast = function(msg) { sendMessage('__native_toast', String(msg)); };
          global.showLoading = function(text) { sendMessage('__native_showLoading', String(text || '')); };
          global.hideLoading = function() { sendMessage('__native_hideLoading', ''); };

          // 防止 SrcParse 等模块执行 `log = log2` 时触发 hiker-core-shim 内部 log2 -> global.log 的无限递归
          var nativeLog = global.__nativeLog || global.log;
          if (typeof nativeLog !== 'function') {
            nativeLog = function(msg) {
              try { sendMessage('__native_log', typeof msg === 'object' ? JSON.stringify(msg) : String(msg)); } catch (_) {}
            };
          }
          global.__nativeLog = nativeLog;
          var _inSafeLog = false;
          var makeSafeLogAlias = function() {
            return function() {
              if (_inSafeLog) {
                return nativeLog.apply(global, arguments);
              }
              _inSafeLog = true;
              try {
                var target = (typeof global.log === 'function' && global.log !== global.log2 && global.log !== global.xlog)
                    ? global.log
                    : nativeLog;
                return target.apply(global, arguments);
              } finally {
                _inSafeLog = false;
              }
            };
          };
          global.log2 = makeSafeLogAlias();
          global.xlog = makeSafeLogAlias();
          if (typeof window !== 'undefined') {
            window.__nativeLog = nativeLog;
            window.log2 = global.log2;
            window.xlog = global.xlog;
          }

          var storage0 = savedStorage0 || {
            getMyVar: function(key, def) { return global.getMyVar(key, def); },
            putMyVar: function(key, val) { return global.putMyVar(key, val); },
            clearMyVar: function(key) { return global.clearMyVar(key); },
            getItem: function(key, def) { return global.getMyVar(key, def); },
            setItem: function(key, val) { return global.putMyVar(key, val); },
            clearItem: function(key) { return global.clearMyVar(key); },
            deleteItem: function(key) { return global.clearMyVar(key); },
            hasItem: function(key) { return global.getMyVar(key, null) !== null; },
            get: function(key, def) { return global.getMyVar(key, def); },
            put: function(key, val) { return global.putMyVar(key, val); }
          };
          global.storage0 = storage0;
          global.storage = storage0;

          global.getCryptoJS = function() { return "(typeof globalThis!=='undefined'&&globalThis.CryptoJS?globalThis.CryptoJS:(typeof global!=='undefined'?global.CryptoJS:undefined))"; };
          window.getCryptoJS = global.getCryptoJS;
          if (typeof CryptoJS !== 'undefined') {
            global.CryptoJS = CryptoJS;
            window.CryptoJS = CryptoJS;
          }
          if (typeof global.window0 !== 'undefined') {
            window.window0 = global.window0;
          }
        })();
        null;
      ''');

      // 3. 注入专用模块垫片
      jsRuntime.evaluate('${HikerDslBuilder.getJsDslShim()}\nnull;');
      jsRuntime.evaluate('${HikerDomBridge.getJsDomShim()}\nnull;');
      jsRuntime.evaluate('${HikerCryptoBridge.getJsCryptoShim()}\nnull;');
      // javax.crypto.Cipher 真实现（用项目自带 CryptoJS 兜底）：bundle 里的 Cipher 是空桩，
      // doFinal 返回 null → crypto-java.js 里 new Data(null) → .bytes 缺失，@image= 封面全白。
      jsRuntime.evaluate('''
        (function() {
          var g = (typeof globalThis !== 'undefined') ? globalThis : this;
          var C = g.CryptoJS;
          if (!C || !C.AES) return;
          function bytesOf(v) {
            if (!v) return [];
            if (typeof v.getEncoded === 'function') { try { return bytesOf(v.getEncoded()); } catch (_) {} }
            if (v.bytes) return bytesOf(v.bytes);
            if (v.encoded) return bytesOf(v.encoded);
            if (typeof v.length === 'number') return Array.prototype.slice.call(v);
            return [];
          }
          // CryptoJS 的 WordArray.create(plainArray) 会把普通数组当 32 位字数组（sigBytes = len*4）：
          // 实测 decrypt 16 字节密文得 15 字节乱码、encrypt 11 字节明文得 48 字节密文。
          // 这里逐字节打包并显式给出 sigBytes，Uint8Array / 普通数组都能按字节处理。
          function bytesToWordArray(C, bytes) {
            var src = bytes || [];
            var len = src.length || 0;
            var words = [];
            for (var i = 0; i < len; i++) {
              var b = src[i] & 0xff;
              words[i >>> 2] = (words[i >>> 2] || 0) | (b << (24 - (i % 4) * 8));
            }
            return C.lib.WordArray.create(words, len);
          }
          function CipherShim(t) { this.transformation = String(t || 'AES'); this.mode = 0; this.key = null; this.iv = null; }
          CipherShim.ENCRYPT_MODE = 1;
          CipherShim.DECRYPT_MODE = 2;
          CipherShim.getInstance = function(t) { return new CipherShim(t); };
          CipherShim.prototype.init = function(mode, key, spec) {
            this.mode = mode;
            this.key = key;
            this.iv = (spec && spec.iv) ? spec.iv : ((spec && spec.getIV) ? spec.getIV() : null);
          };
          CipherShim.prototype.doFinal = function(data) {
            try { sendMessage('__native_log', '[Crypto] doFinal mode=' + this.mode + ' payload=' + (data && data.length ? data.length : -1)); } catch (_) {}
            var payload = bytesOf(data);
            var keyBytes = bytesOf(this.key);
            var ivBytes = this.iv ? bytesOf(this.iv) : null;
            try { sendMessage('__native_log', '[Crypto] key=' + keyBytes.length + ' iv=' + (ivBytes ? ivBytes.length : -1)); } catch (_) {}
            if (!keyBytes.length) throw new Error('Cipher: empty key');
            var keyWA = bytesToWordArray(C, keyBytes);
            var opt = { padding: C.pad.Pkcs7 };
            if (ivBytes && ivBytes.length) opt.iv = bytesToWordArray(C, ivBytes);
            var out;
            if (this.mode === CipherShim.ENCRYPT_MODE) {
              out = C.AES.encrypt(bytesToWordArray(C, payload), keyWA, opt).ciphertext;
            } else {
              out = C.AES.decrypt({ ciphertext: bytesToWordArray(C, payload) }, keyWA, opt);
              if (out.sigBytes < 0) throw new Error('Cipher: BadPadding');
            }
            try { sendMessage('__native_log', '[Crypto] doFinal out bytes=' + out.sigBytes); } catch (_) {}
            var words = out.words, len = out.sigBytes, arr = [];
            for (var i = 0; i < len; i++) { arr.push((words[i >>> 2] >>> (24 - (i % 4) * 8)) & 0xff); }
            return arr;
          };
          g.javax = g.javax || {};
          g.javax.crypto = g.javax.crypto || {};
          g.javax.crypto.Cipher = CipherShim;
          if (typeof window !== 'undefined') { window.javax = g.javax; }
        })();
        null;
      ''');

      final resEnv = jsRuntime.evaluate('${HikerJsShims.getCookieAndFetchEnvelopeShim()}\nnull;');
      if (resEnv.isError) {
        debugPrint('[HikerShimBridge] CookieAndFetchEnvelopeShim 异常: ${resEnv.stringResult}');
      }
    }
  }
}
