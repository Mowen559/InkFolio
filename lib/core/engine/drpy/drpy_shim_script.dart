import 'dart:convert';
import '../catvod/catvod_ios_jsc_polyfills.dart';
import '../sandbox/hiker_dom_bridge.dart';

/// 自有底座（QuickJS / JavaScriptCore）`drpy2` / FongMi JS 源轻量兼容薄壳（零 WebView、零内置业务规则）
///
/// 直接复用 `HikerDomBridge` 原生 Dart 选择器（`pdfh`/`pdfa`/`pd`/`xpath`）与
/// `CatVodIosJscPolyfills` 基础垫片（`Buffer`/`URL`/`URLSearchParams`/`Crypto`）。
class DrpyShimScript {
  DrpyShimScript._();

  static final RegExp _exportDefaultRe = RegExp(r'(^|\n)\s*export\s+default\s+');
  static final RegExp _exportNamedConstRe = RegExp(
    r'(^|\n)\s*export\s+(const|let|var)\s+([A-Za-z_$][\w$]*)\s*=',
  );
  static final RegExp _exportNamedFnRe = RegExp(
    r'(^|\n)\s*export\s+(async\s+)?function\s+([A-Za-z_$][\w$]*)\s*\(',
  );

  /// 将单文件 ES Module 常见导出语法轻量转译为 CommonJS，兼容 QuickJS 与 JSC
  static String transpileModuleSyntax(String source) {
    var out = source;
    if (out.startsWith('\uFEFF')) out = out.substring(1);
    out = out.replaceFirstMapped(_exportDefaultRe, (m) => '${m.group(1)}module.exports = ');
    out = out.replaceAllMapped(_exportNamedConstRe, (m) => '${m.group(1)}${m.group(2)} ${m.group(3)} = exports.${m.group(3)} =');
    out = out.replaceAllMapped(_exportNamedFnRe, (m) => '${m.group(1)}${m.group(2) ?? ''}function ${m.group(3)}(');
    return out;
  }

  /// 构建挂载在现有 `JavascriptRuntime` 上的纯中立宿主引导脚本
  static String buildBootstrapScript({
    required String sourceId,
    required String sourceCode,
    String proxyBaseUrl = 'http://127.0.0.1:9978/proxy?do=js',
    dynamic initExt = '',
  }) {
    final safeSourceId = jsonEncode(sourceId);
    final safeProxy = jsonEncode(proxyBaseUrl);
    final safeInitExt = jsonEncode(initExt);
    final transpiled = transpileModuleSyntax(sourceCode);
    final isDeclarativeVarRule =
        RegExp(r'(^|\n)\s*(var|let|const)\s+rule\s*=\s*\{').hasMatch(transpiled) &&
            !RegExp(r'\b(export\s+default|module\.exports|exports\.home)\b').hasMatch(sourceCode);
    final domShim = HikerDomBridge.getJsDomShim();

    return '''
(function (global) {
  if (global.__drpyHostReady) return;
  global.__drpyHostReady = true;
  var __sourceId = $safeSourceId;
  var __proxyBase = $safeProxy;
  var __pendingHttp = Object.create(null);
  var __httpSeq = 0;

${CatVodIosJscPolyfills.script}

  function __decodeReqResult(raw, opts) {
    var res = { code: 0, status: 0, headers: {}, content: '' };
    if (typeof raw === 'string' && raw.length > 0) {
      try { res = JSON.parse(raw); } catch (_) { res.content = raw; }
    } else if (raw && typeof raw === 'object') {
      res = raw;
    }
    if (opts && opts.buffer === 1 && typeof res.content === 'string' && res.content.length > 0) {
      var u8 = global.__catBase64ToBytes(res.content);
      var arr = new Array(u8.length);
      for (var i = 0; i < u8.length; i++) arr[i] = u8[i];
      res.content = arr;
    }
    return res;
  }

  // 同步网络桥（推荐运行于 Isolate + IsolateSyncRpcBridge 下）
  global.req = function (url, obj) {
    var opts = obj || {};
    var raw = sendMessage('__drpy_req_sync', JSON.stringify([{
      url: String(url || ''),
      method: String(opts.method || 'GET').toUpperCase(),
      headers: opts.headers || {},
      body: opts.body !== undefined ? opts.body : opts.data,
      timeout: opts.timeout || 15000,
      buffer: opts.buffer || 0
    }]));
    return __decodeReqResult(raw, opts);
  };

  global.request = function (url, obj) {
    var r = global.req(url, obj);
    return typeof r.content === 'string' ? r.content : JSON.stringify(r.content || '');
  };

  // 异步网络桥（支持单 Isolate 或 async/await 规则零阻塞执行）
  global.__drpyResolveHttp = function (id, rawJson) {
    var entry = __pendingHttp[id];
    if (!entry) return;
    delete __pendingHttp[id];
    try {
      var parsed = JSON.parse(rawJson || '{}');
      entry.resolve(__decodeReqResult(parsed, entry.opts));
    } catch (e) {
      entry.reject(e);
    }
  };

  global.reqAsync = function (url, obj) {
    var opts = obj || {};
    return new Promise(function (resolve, reject) {
      var id = 'h' + (++__httpSeq);
      __pendingHttp[id] = { resolve: resolve, reject: reject, opts: opts };
      sendMessage('__drpy_req_async', JSON.stringify([{
        id: id,
        url: String(url || ''),
        method: String(opts.method || 'GET').toUpperCase(),
        headers: opts.headers || {},
        body: opts.body !== undefined ? opts.body : opts.data,
        timeout: opts.timeout || 15000,
        buffer: opts.buffer || 0
      }]));
    });
  };

  global.local = {
    get: function (rule, key) {
      var v = sendMessage('__drpy_local_get', JSON.stringify([__sourceId, String(rule || ''), String(key || '')]));
      return v == null ? '' : String(v);
    },
    set: function (rule, key, value) {
      return sendMessage('__drpy_local_set', JSON.stringify([__sourceId, String(rule || ''), String(key || ''), String(value == null ? '' : value)]));
    },
    delete: function (rule, key) {
      return sendMessage('__drpy_local_del', JSON.stringify([__sourceId, String(rule || ''), String(key || '')]));
    }
  };

  global.getProxy = function () { return __proxyBase; };

  global.joinUrl = function (parent, child) {
    try { return String(new global.URL(String(child || ''), String(parent || ''))); }
    catch (_) { return String(child || ''); }
  };

  global.xpath = function (html, selector) {
    if (typeof html !== 'string' || typeof selector !== 'string') return '';
    var r = sendMessage('__native_parseDom', JSON.stringify({ html: html, selector: selector, array: false, isXpath: true }));
    return r == null ? '' : r;
  };
  global.xpathArray = function (html, selector) {
    if (typeof html !== 'string' || typeof selector !== 'string') return [];
    var r = sendMessage('__native_parseDom', JSON.stringify({ html: html, selector: selector, array: true, isXpath: true }));
    return Array.isArray(r) ? r : [];
  };

  global.__drpyBoot = function (factory) {
    var module = { exports: {} };
    var exports = module.exports;
    factory(module, exports);
    var entry = module.exports && module.exports.default ? module.exports.default : module.exports;
    if (!entry || typeof entry.home !== 'function') {
      if ($isDeclarativeVarRule) {
        throw new Error('检测到声明式 drpy2 var rule 配置对象（无 home/category 函数），需配合 drpy2 运行库（api: drpy2.min.js + ext: 本规则）执行');
      }
      throw new Error('非可识别的 drpy2/FongMi JS 源（缺少 home/category/detail/search/play）');
    }
    global.__drpyEntry = entry;
    return Promise.resolve(typeof entry.init === 'function' ? entry.init($safeInitExt) : undefined)
      .then(function () { return true; });
  };

  global.__drpyCall = function (callId, method, argsJson) {
    function parseObj(v) {
      return Promise.resolve(v).then(function (x) {
        if (x == null) return {};
        if (typeof x === 'string') { try { return JSON.parse(x || '{}'); } catch (_) { return {}; } }
        return x;
      });
    }
    function reply(ok, val, err) {
      sendMessage('__drpy_call_done', JSON.stringify([{
        callId: String(callId),
        ok: !!ok,
        result: ok ? (typeof val === 'string' ? val : JSON.stringify(val || {})) : '',
        error: ok ? '' : String(err && err.message ? err.message : (err || 'unknown error'))
      }]));
    }
    try {
      var d = global.__drpyEntry;
      if (!d) return reply(false, '', 'drpy2 入口模块尚未初始化');
      var a = JSON.parse(argsJson || '[]'), r;
      if (method === 'home') {
        r = parseObj(d.home(a[0] !== false)).then(function (home) {
          if ((home.list && home.list.length) || typeof d.homeVod !== 'function') return home;
          return parseObj(d.homeVod()).then(function (hv) {
            if (hv && hv.list) home.list = hv.list;
            return home;
          }, function () { return home; });
        });
      } else if (method === 'homeVideo') r = typeof d.homeVod === 'function' ? d.homeVod() : {};
      else if (method === 'category') r = d.category(String(a[0] || ''), String(parseInt(a[1] || 1, 10)), a[2] !== false, a[3] || {});
      else if (method === 'detail') r = d.detail(String(Array.isArray(a[0]) ? a[0][0] : a[0] || ''));
      else if (method === 'search') r = d.search(String(a[0] || ''), !!a[1], String(parseInt(a[2] || 1, 10)));
      else if (method === 'player') r = d.play(String(a[0] || ''), String(a[1] || ''), a[2] || []);
      else if (method === 'action' && typeof d.action === 'function') r = d.action(String(a[0] || ''), a[1] == null ? '' : String(a[1]));
      else r = {};
      Promise.resolve(r).then(function (v) { reply(true, v, ''); }, function (e) { reply(false, '', e); });
    } catch (e) {
      reply(false, '', e);
    }
  };
})(typeof globalThis !== 'undefined' ? globalThis : this);

$domShim

// 统一 QuickJsRuntime2 / JavaScriptCore sendMessage 字符串参数契约，直通原生 Dart HikerDomBridge
(function (global) {
  function _wrapNativeDom(array, resolveUrl) {
    return function (html, selector, baseUrl) {
      if (typeof html !== 'string' || typeof selector !== 'string') return array ? [] : '';
      var payload = { html: html, selector: selector, array: array, baseUrl: resolveUrl ? String(baseUrl || '') : '' };
      var res = sendMessage('__native_parseDom', JSON.stringify(payload));
      return res == null ? (array ? [] : '') : res;
    };
  }
  global.pdfa = _wrapNativeDom(true, false);
  global.pdfh = _wrapNativeDom(false, false);
  global.pd = _wrapNativeDom(false, true);
  global.parseDomForArray = global.pdfa;
  global.parseDomForHtml = global.pdfh;
  global.parseDom = global.pd;
})(typeof globalThis !== 'undefined' ? globalThis : this);

globalThis.__drpyBootPromise = globalThis.__drpyBoot(function (module, exports) {
$transpiled
});
''';
  }
}
