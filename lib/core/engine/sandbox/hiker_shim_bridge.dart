import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import '../../network/hiker_virtual_protocol_resolver.dart';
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
    ({
      String crypto,
      String shims,
      String template,
      String cryptoJava
    })? assets,
  }) async {
    // 0. 先向虚拟协议解析器注册真实 crypto-java.js 源码，保证本 Isolate 内
    //    `$.require('hiker://assets/crypto-java.js')` 同步通道能拿到完整实现而非 dummy。
    var cryptoJavaCode = assets?.cryptoJava ?? '';
    if (cryptoJavaCode.trim().isEmpty) {
      try {
        final cjf = File('assets/shims/crypto-java.js');
        if (cjf.existsSync()) cryptoJavaCode = cjf.readAsStringSync();
      } catch (_) {}
    }
    if (cryptoJavaCode.trim().isEmpty) {
      try {
        cryptoJavaCode = await rootBundle.loadString('assets/shims/crypto-java.js');
      } catch (_) {}
    }
    if (cryptoJavaCode.trim().isNotEmpty) {
      HikerVirtualProtocolResolver.registerCryptoJavaSource(cryptoJavaCode);
    }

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

          // `\$` 必须保持「可调用 + 带命名空间成员」双形态，防止覆盖成普通对象导致 TypeError。
          if (savedDollar || global['\$']) {
            var curDollar = global['\$'];
            var callableDollar = (typeof curDollar === 'function') ? curDollar : savedDollar;
            if (typeof callableDollar !== 'function') {
              callableDollar = function(arg) {
                try {
                  if (typeof global.__hkDollarCallFallback === 'function') {
                    return global.__hkDollarCallFallback(arg);
                  }
                } catch (_) {}
                return {
                  lazyRule: function(fn) { return '@lazyRule=.' + String(fn == null ? '' : fn); },
                  toString: function() { return String(arg == null ? '' : arg); }
                };
              };
            }
            var mergeDollarProps = function(src, force) {
              if (!src) return;
              for (var k in src) {
                if (!Object.prototype.hasOwnProperty.call(src, k)) continue;
                if (force || typeof callableDollar[k] === 'undefined' || k === 'type' || k === 'dateFormat' || k === 'formatDate' || k === 'extend' || k === 'require') {
                  callableDollar[k] = src[k];
                }
              }
            };
            mergeDollarProps(curDollar, false);
            mergeDollarProps(savedDollar, true);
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

          // 同步通道分块重组：消除引擎单次返回超 ~256 KiB 静默截断，按 token/index 取回并自校验长度。
          global.__assembleSyncRet = function(raw) {
            if (typeof raw !== 'string' || raw.indexOf('{"__syncChunked"') !== 0) return raw;
            var head = null;
            try { head = JSON.parse(raw); } catch (_) { return raw; }
            if (!head || head.__syncChunked !== true) return raw;
            var token = String(head.token || '');
            var parts = Number(head.parts || 0);
            var expected = Number(head.len || 0);
            var out = '';
            // 长度校验失败（偶发截断 / 缺块）时按 token 整体重取一次再比长度
            for (var attempt = 0; attempt < 2; attempt++) {
              out = '';
              for (var ci = 0; ci < parts; ci++) {
                var piece = '';
                try { piece = sendMessage('__native_fetch_chunk', JSON.stringify({ token: token, index: ci })); } catch (_) { piece = ''; }
                if (piece !== undefined && piece !== null) out += String(piece);
              }
              if (out.length === expected) return out;
            }
            var diag = 'fetch 分块重组失败 token=' + token + ' len=' + out.length + ' expected=' + expected + ' parts=' + parts;
            try { sendMessage('__native_log', '[fetch] ' + diag); } catch (_) {}
            throw new Error(diag);
          };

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

          // 兼容 eval(getCryptoJS())（非字符串原样返回对象）与 var CryptoJS = getCryptoJS() 两种写法
          global.getCryptoJS = function() { return (typeof globalThis!=='undefined'&&globalThis.CryptoJS) ? globalThis.CryptoJS : (typeof global!=='undefined'?global.CryptoJS:undefined); };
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
      final resEnv = jsRuntime.evaluate('${HikerJsShims.getCookieAndFetchEnvelopeShim()}\nnull;');
      if (resEnv.isError) {
        debugPrint('[HikerShimBridge] CookieAndFetchEnvelopeShim 异常: ${resEnv.stringResult}');
      }
    }
  }
}
