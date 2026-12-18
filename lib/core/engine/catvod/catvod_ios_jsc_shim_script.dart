import 'dart:convert';
import 'catvod_ios_jsc_polyfills.dart';

/// iOS JavaScriptCore CatVod 沙箱垫片主脚本生成器
///
/// 兼容标准 Node `http.Server` (`catServerFactory((req, res) => ...)` + `srv.listen`)、
/// Fastify 风格直连路由、`catDartServerPort()` + `http.request('/msg')` 事件回传，
/// 以及沙箱 `fs`/`path`/`buffer`/`url`/`crypto`/`axios`/`req` 与 Node 原生边界检测。
class CatVodIosJscShimScript {
  CatVodIosJscShimScript._();

  static const int virtualDartBridgePort = 39891;

  static const Set<String> unsupportedNativeModules = {
    'worker_threads',
    'child_process',
    'cluster',
    'vm2',
    'puppeteer',
    'puppeteer-core',
    'playwright',
    'playwright-core',
    'sqlite3',
    'better-sqlite3',
    'sharp',
    'ffi-napi',
    'koffi',
    'dgram',
    'canvas',
    'native-dns',
    'node-pty',
    'serialport',
  };

  /// 静态检测脚本中是否明确引用了 iOS JSC 不支持的 Node 原生模块
  static String? detectUnsupportedModuleInSource(String source) {
    final reqRe = RegExp(
      r'''(?:require\s*\(\s*['"]([^'"]+)['"]\s*\)|import\s+(?:.+?\s+from\s+)?['"]([^'"]+)['"])''',
    );
    for (final m in reqRe.allMatches(source)) {
      final raw = (m.group(1) ?? m.group(2) ?? '').trim();
      final mod = raw.startsWith('node:') ? raw.substring(5) : raw;
      if (mod.isEmpty) continue;
      if (unsupportedNativeModules.contains(mod) || mod.endsWith('.node')) {
        return raw;
      }
    }
    return null;
  }

  static String buildBootstrapScript({
    required String rootDir,
    required Map<String, String> vfsFiles,
    required Map<String, dynamic> serverConfig,
  }) {
    final blockedJson = jsonEncode(unsupportedNativeModules.toList());
    final rootJson = jsonEncode(rootDir);
    final vfsJson = jsonEncode(vfsFiles);
    final cfgJson = jsonEncode(serverConfig);

    return '''
(function() {
  var __rootDir = $rootJson, __vfs = $vfsJson, __blocked = new Set($blockedJson), __serverCfg = $cfgJson;
  var __bridgePort = $virtualDartBridgePort, __modCache = Object.create(null);
${CatVodIosJscPolyfills.script}
  function __normPath(raw) {
    var s = String(raw || '').replace(/\\\\/g, '/'), isAbs = s.indexOf('/') === 0, parts = s.split('/'), out = [];
    for (var i = 0; i < parts.length; i++) {
      var seg = parts[i];
      if (!seg || seg === '.') continue;
      if (seg === '..') { if (out.length > 0 && out[out.length - 1] !== '..') out.pop(); else if (!isAbs) out.push('..'); }
      else out.push(seg);
    }
    return (isAbs ? '/' : '') + out.join('/') || (isAbs ? '/' : '.');
  }
  function __dirname(p) { var n = __normPath(p), idx = n.lastIndexOf('/'); return idx <= 0 ? (n.indexOf('/') === 0 ? '/' : '.') : n.slice(0, idx); }
  function __join() {
    var parts = [];
    for (var i = 0; i < arguments.length; i++) if (arguments[i] !== undefined && arguments[i] !== null && String(arguments[i]) !== '') parts.push(String(arguments[i]));
    return __normPath(parts.join('/'));
  }
  function __toRelKey(raw) {
    var n = __normPath(raw), nr = __normPath(__rootDir);
    if (n === nr) return '';
    if (nr === '/') return n.replace(/^\\/+/, '');
    if (n.indexOf(nr + '/') === 0) return n.slice(nr.length + 1);
    return n.replace(/^\\.\\//, '');
  }
  function __EventEmitter() {
    var ls = {};
    this.on = function(e, f) { (ls[e] = ls[e] || []).push(f); return this; };
    this.addListener = this.on;
    this.once = function(e, f) { var s = this; function w() { s.off(e, w); f.apply(s, arguments); } return this.on(e, w); };
    this.off = function(e, f) { ls[e] = (ls[e] || []).filter(function(x) { return x !== f; }); return this; };
    this.removeListener = this.off;
    this.emit = function(e) { var a = Array.prototype.slice.call(arguments, 1), l = (ls[e] || []).slice(); for (var i = 0; i < l.length; i++) l[i].apply(this, a); return l.length > 0; };
  }
  if (typeof globalThis.process === 'undefined') {
    globalThis.process = {
      env: { NODE_ENV: 'production', NODE_PATH: __join(__rootDir, 'data') },
      platform: 'ios', version: 'v18.0.0-jsc', cwd: function() { return __rootDir; },
      nextTick: function(fn) { var a = Array.prototype.slice.call(arguments, 1); Promise.resolve().then(function() { fn.apply(null, a); }); },
      on: function() {}
    };
  }
  globalThis.__catPendingHttp = new Map();
  globalThis.__catHttpSeq = 0;
  globalThis.__catResolveHttp = function(id, replyJson) {
    var cb = globalThis.__catPendingHttp.get(String(id));
    if (cb) {
      globalThis.__catPendingHttp.delete(String(id));
      try { cb(typeof replyJson === 'string' ? JSON.parse(replyJson) : replyJson); } catch (e) { cb({ status: 0, error: String(e), data: '' }); }
    }
  };
  globalThis.__catHostHttpAsync = function(req) {
    return new Promise(function(resolve) {
      var id = String(++globalThis.__catHttpSeq);
      globalThis.__catPendingHttp.set(id, resolve);
      sendMessage('catHttpAsync', JSON.stringify([{ id: id, req: req }]));
    });
  };
  function __doHttp(urlOrCfg, maybeOpts) {
    var cfg = (typeof urlOrCfg === 'string') ? Object.assign({ url: urlOrCfg }, maybeOpts || {}) : Object.assign({}, urlOrCfg || {});
    var method = String(cfg.method || (cfg.data !== undefined || cfg.body !== undefined ? 'POST' : 'GET')).toUpperCase();
    var targetUrl = String(cfg.url || '');
    if (cfg.baseURL && !/^https?:\\/\\//i.test(targetUrl)) targetUrl = String(cfg.baseURL).replace(/\\/+\$/, '') + '/' + targetUrl.replace(/^\\/+/, '');
    if (cfg.params && typeof cfg.params === 'object') { var qs = __stringifyQuery(cfg.params); if (qs) targetUrl += (targetUrl.indexOf('?') >= 0 ? '&' : '?') + qs; }
    var reqBody = cfg.data !== undefined ? cfg.data : cfg.body;
    if (cfg.json !== undefined && reqBody === undefined) reqBody = JSON.stringify(cfg.json);
    else if (reqBody !== undefined && typeof reqBody === 'object' && !(reqBody instanceof Uint8Array)) reqBody = JSON.stringify(reqBody);
    return globalThis.__catHostHttpAsync({
      url: targetUrl, method: method, headers: cfg.headers || {},
      body: reqBody !== undefined && reqBody !== null ? String(reqBody) : null,
      responseType: cfg.responseType || (cfg.buffer ? 'arraybuffer' : 'text'), timeout: cfg.timeout || 15000
    }).then(function(res) {
      var data = res.data;
      if (res.isBinary && res.bodyBase64) data = globalThis.Buffer.from(res.bodyBase64, 'base64');
      else if (typeof data === 'string' && (!cfg.responseType || cfg.responseType === 'json')) {
        var tr = data.trim();
        if ((tr.indexOf('{') === 0 || tr.indexOf('[') === 0) && cfg.dataType !== 'text') { try { data = JSON.parse(data); } catch (_) {} }
      }
      var status = res.status || 0;
      return { status: status, statusCode: status, headers: res.headers || {}, data: data, content: res.content !== undefined ? res.content : data, config: cfg };
    });
  }
  function __nodeHttpRequest(defaultProto, urlOrOpts, maybeOpts, maybeCb) {
    var opts = typeof urlOrOpts === 'string' ? __parseUrlObj(urlOrOpts) : Object.assign({}, urlOrOpts || {});
    var cb = typeof maybeOpts === 'function' ? maybeOpts : maybeCb;
    if (typeof maybeOpts === 'object' && maybeOpts) Object.assign(opts, maybeOpts);
    var reqEv = new __EventEmitter(), chunks = [];
    reqEv.setTimeout = function() { return reqEv; };
    reqEv.destroy = function() { return reqEv; };
    reqEv.write = function(c) { if (c !== undefined && c !== null) chunks.push(typeof c === 'string' ? c : (c.toString ? c.toString('utf8') : String(c))); return true; };
    reqEv.end = function(c) {
      if (c !== undefined && c !== null) reqEv.write(c);
      var bodyStr = chunks.join('');
      var host = String(opts.hostname || opts.host || ''), port = Number(opts.port || 0), reqPath = String(opts.path || opts.pathname || '/');
      if ((host === '127.0.0.1' || host === 'localhost') && port === __bridgePort && reqPath.indexOf('/msg') === 0) {
        try { sendMessage('catHostEvent', JSON.stringify([bodyStr ? JSON.parse(bodyStr) : {}])); } catch (_) {}
        var resOk = new __EventEmitter(); resOk.statusCode = 200; resOk.headers = {}; resOk.resume = function() {};
        if (cb) Promise.resolve().then(function() { cb(resOk); resOk.emit('data', 'null'); resOk.emit('end'); });
        return reqEv;
      }
      var target = opts.href && /^https?:\\/\\//i.test(opts.href) ? opts.href : (defaultProto + '://' + (host || '127.0.0.1') + (port ? ':' + port : '') + (reqPath.indexOf('/') === 0 ? reqPath : '/' + reqPath));
      __doHttp({ url: target, method: opts.method || 'GET', headers: opts.headers || {}, body: bodyStr || undefined, dataType: 'text', responseType: 'text' }).then(function(r) {
        var inc = new __EventEmitter(); inc.statusCode = r.status; inc.headers = r.headers || {}; inc.resume = function() {};
        if (cb) cb(inc);
        inc.emit('data', typeof r.data === 'string' ? r.data : JSON.stringify(r.data));
        inc.emit('end');
      }).catch(function(e) { reqEv.emit('error', e); });
      return reqEv;
    };
    return reqEv;
  }
  function __makeAxios(defaults) {
    var fn = function(u, o) {
      var m = typeof u === 'string' ? Object.assign({ url: u }, defaults || {}, o || {}) : Object.assign({}, defaults || {}, u || {});
      if (defaults && defaults.headers && m.headers) m.headers = Object.assign({}, defaults.headers, m.headers);
      return __doHttp(m);
    };
    fn.request = fn; fn.get = function(u, c) { return fn(Object.assign({}, c || {}, { url: u, method: 'GET' })); };
    fn.post = function(u, d, c) { return fn(Object.assign({}, c || {}, { url: u, data: d, method: 'POST' })); };
    fn.put = function(u, d, c) { return fn(Object.assign({}, c || {}, { url: u, data: d, method: 'PUT' })); };
    fn.delete = function(u, c) { return fn(Object.assign({}, c || {}, { url: u, method: 'DELETE' })); };
    fn.create = function(d) { return __makeAxios(Object.assign({}, defaults || {}, d || {})); };
    fn.defaults = defaults || { headers: { common: {} } };
    return fn;
  }
  globalThis.req = function(u, o) { return __doHttp(u, o); };
  if (typeof globalThis.fetch === 'undefined') {
    globalThis.fetch = function(url, init) {
      return __doHttp(Object.assign({ url: url }, init || {}, { dataType: 'text', responseType: 'text' })).then(function(r) {
        var txt = typeof r.data === 'string' ? r.data : JSON.stringify(r.data);
        return { ok: r.status >= 200 && r.status < 300, status: r.status, headers: { get: function(k) { return (r.headers || {})[String(k || '').toLowerCase()] || (r.headers || {})[k] || null; } }, text: function() { return Promise.resolve(txt); }, json: function() { return Promise.resolve(typeof r.data === 'string' ? JSON.parse(r.data) : r.data); } };
      });
    };
  }
  var __builtins = {
    path: {
      join: __join, resolve: __join, dirname: __dirname, normalize: __normPath, sep: '/',
      basename: function(p, ext) { var b = __normPath(p).split('/').pop() || ''; return (ext && b.endsWith(ext)) ? b.slice(0, b.length - ext.length) : b; },
      extname: function(p) { var b = __normPath(p).split('/').pop() || '', idx = b.lastIndexOf('.'); return idx > 0 ? b.slice(idx) : ''; }
    },
    fs: {
      existsSync: function(p) { var rk = __toRelKey(p); if (!rk || Object.prototype.hasOwnProperty.call(__vfs, rk)) return true; var pf = rk.replace(/\\/+\$/, '') + '/'; for (var k in __vfs) if (k.indexOf(pf) === 0) return true; return false; },
      readFileSync: function(p, opt) { var rk = __toRelKey(p); if (!Object.prototype.hasOwnProperty.call(__vfs, rk)) throw new Error('ENOENT: ' + p); var raw = __vfs[rk], enc = typeof opt === 'string' ? opt : (opt && opt.encoding); return enc ? raw : globalThis.Buffer.from(raw, 'utf8'); },
      writeFileSync: function(p, d) { var rk = __toRelKey(p), txt = typeof d === 'string' ? d : (d && d.toString ? d.toString('utf8') : String(d)); __vfs[rk] = txt; sendMessage('catFsWrite', JSON.stringify([{ path: rk, content: txt }])); },
      mkdirSync: function() {},
      readdirSync: function(p) { var rk = __toRelKey(p).replace(/\\/+\$/, ''), pf = rk ? rk + '/' : '', s = new Set(); for (var k in __vfs) if (!pf || k.indexOf(pf) === 0) { var r = pf ? k.slice(pf.length) : k; if (r) s.add(r.split('/')[0]); } return Array.from(s); },
      statSync: function(p) { var rk = __toRelKey(p), ok = Object.prototype.hasOwnProperty.call(__vfs, rk); return { isFile: function() { return ok; }, isDirectory: function() { return !ok; }, size: ok ? __vfs[rk].length : 0 }; }
    },
    buffer: { Buffer: globalThis.Buffer },
    url: { URL: globalThis.URL, URLSearchParams: globalThis.URLSearchParams, parse: __parseUrlObj, format: function(u) { return typeof u === 'string' ? u : (u && u.href) || ''; }, pathToFileURL: function(p) { return { href: 'file://' + __normPath(p) }; } },
    querystring: { parse: __parseQuery, stringify: __stringifyQuery },
    axios: __makeAxios({}), req: globalThis.req, 'node-fetch': globalThis.fetch, crypto: __makeCrypto(),
    events: { EventEmitter: __EventEmitter },
    util: { promisify: function(fn) { return fn; }, inherits: function(c, s) { c.super_ = s; c.prototype = Object.create(s.prototype, { constructor: { value: c } }); }, format: function() { return Array.prototype.join.call(arguments, ' '); } },
    http: { request: function(u, o, c) { return __nodeHttpRequest('http', u, o, c); }, get: function(u, o, c) { var r = __nodeHttpRequest('http', u, o, c); r.end(); return r; } },
    https: { request: function(u, o, c) { return __nodeHttpRequest('https', u, o, c); }, get: function(u, o, c) { var r = __nodeHttpRequest('https', u, o, c); r.end(); return r; } }
  };
  __builtins['fs/promises'] = { readFile: function(p, o) { return Promise.resolve(__builtins.fs.readFileSync(p, o)); }, writeFile: function(p, d) { __builtins.fs.writeFileSync(p, d); return Promise.resolve(); }, mkdir: function() { return Promise.resolve(); }, readdir: function(p) { return Promise.resolve(__builtins.fs.readdirSync(p)); } };
  __builtins.path.posix = __builtins.path;
  function __resolveVfs(fromDir, id) {
    var rel = id.indexOf('/') === 0 ? __toRelKey(id) : __normPath((fromDir ? fromDir + '/' : '') + id);
    var cands = [rel, rel + '.js', rel + '.json', rel + '/index.js', rel + '/index.json'];
    for (var i = 0; i < cands.length; i++) { var k = cands[i].replace(/^\\.\\//, ''); if (Object.prototype.hasOwnProperty.call(__vfs, k)) return k; }
    return null;
  }
  function __makeRequire(curDir) {
    return function(id) {
      var raw = String(id || '').trim(), name = raw.indexOf('node:') === 0 ? raw.slice(5) : raw;
      if (__blocked.has(name) || /\\.node\$/i.test(name)) throw new Error('__CATVOD_UNSUPPORTED_NODE_MODULE__:' + raw);
      if (Object.prototype.hasOwnProperty.call(__builtins, name)) return __builtins[name];
      if (name === 'crypto-js' && globalThis.CryptoJS) return globalThis.CryptoJS;
      var rk = (name.indexOf('./') === 0 || name.indexOf('../') === 0 || name.indexOf('/') === 0) ? __resolveVfs(curDir, name)
        : (__resolveVfs('', 'node_modules/' + name) || __resolveVfs(curDir, 'node_modules/' + name));
      if (!rk && Object.prototype.hasOwnProperty.call(__vfs, 'node_modules/' + name + '/package.json')) {
        try { var pkg = JSON.parse(__vfs['node_modules/' + name + '/package.json']); if (pkg && pkg.main) rk = __resolveVfs('', 'node_modules/' + name + '/' + pkg.main); } catch (_) {}
      }
      if (!rk) throw new Error('__CATVOD_UNSUPPORTED_NODE_MODULE__:' + raw);
      if (Object.prototype.hasOwnProperty.call(__modCache, rk)) return __modCache[rk].exports;
      var code = __vfs[rk], mod = { exports: {} }; __modCache[rk] = mod;
      if (/\\.json\$/i.test(rk)) { mod.exports = JSON.parse(code); return mod.exports; }
      var md = __dirname(rk); if (md === '.') md = '';
      var fn = new Function('exports', 'require', 'module', '__filename', '__dirname', code);
      fn(mod.exports, __makeRequire(md), mod, __join(__rootDir, rk), md ? __join(__rootDir, md) : __rootDir);
      return mod.exports;
    };
  }
  var __nodeHandler = null, __routes = [], __hooks = { onRequest: [], preHandler: [] }, __pendingPlugins = [], __listenPort = 39892;
  function __compilePath(pat) {
    var keys = [], reStr = '^' + String(pat || '/').replace(/\\*/g, '.*').replace(/:([a-zA-Z0-9_]+)/g, function(_, k) { keys.push(k); return '([^/]+)'; }) + '\$';
    return { keys: keys, re: new RegExp(reStr) };
  }
  function __addRoute(method, path, a, b) {
    var handler = typeof a === 'function' ? a : b;
    if (typeof handler === 'function') { var c = __compilePath(path); __routes.push({ method: String(method || 'ALL').toUpperCase(), re: c.re, keys: c.keys, handler: handler }); }
  }
  function __createNodeServer(handler) {
    __nodeHandler = handler;
    var srv = new __EventEmitter();
    srv.listening = true;
    srv.listen = function(port, host, cb) {
      var fn = typeof port === 'function' ? port : (typeof host === 'function' ? host : cb);
      srv.listening = true;
      if (typeof fn === 'function') Promise.resolve().then(function() { fn(); srv.emit('listening'); });
      return srv;
    };
    srv.address = function() { return { address: '127.0.0.1', family: 'IPv4', port: __listenPort }; };
    srv.close = function(cb) { srv.listening = false; if (typeof cb === 'function') cb(); return srv; };
    srv.setTimeout = function() { return srv; };
    return srv;
  }
  function __createFastifyApp() {
    var app = {
      server: { listening: true }, log: { info: function() {}, warn: function() {}, error: function() {}, debug: function() {} },
      decorate: function(k, v) { app[k] = v; return app; }, addHook: function(n, f) { if (__hooks[n]) __hooks[n].push(f); return app; },
      register: function(plugin, opts) { if (typeof plugin === 'function') __pendingPlugins.push(Promise.resolve().then(function() { return plugin(app, opts || {}); })); return app; },
      get: function(p, a, b) { __addRoute('GET', p, a, b); return app; }, post: function(p, a, b) { __addRoute('POST', p, a, b); return app; },
      put: function(p, a, b) { __addRoute('PUT', p, a, b); return app; }, delete: function(p, a, b) { __addRoute('DELETE', p, a, b); return app; },
      all: function(p, a, b) { __addRoute('ALL', p, a, b); return app; },
      route: function(o) { if (o && o.url) { var ms = Array.isArray(o.method) ? o.method : [o.method || 'GET']; for (var i = 0; i < ms.length; i++) __addRoute(ms[i], o.url, o.handler); } return app; },
      use: function(a, b) { if (typeof a === 'string' && typeof b === 'function') __addRoute('ALL', a, b); else if (typeof a === 'function') __hooks.preHandler.push(a); return app; },
      listen: function(_, cb) { if (typeof cb === 'function') cb(null, 'http://127.0.0.1:' + __listenPort); return Promise.resolve('http://127.0.0.1:' + __listenPort); },
      close: function() { return Promise.resolve(); }
    };
    return app;
  }
  globalThis.catServerFactory = function(arg) { return typeof arg === 'function' ? __createNodeServer(arg) : __createFastifyApp(); };
  globalThis.catDartServerPort = function() { return __bridgePort; };
  globalThis.__catBootSource = function() {
    return Promise.resolve().then(function() {
      var r = __makeRequire('');
      var loadedCfg = Object.keys(__serverCfg || {}).length > 0 ? __serverCfg : (Object.prototype.hasOwnProperty.call(__vfs, 'index.config.js') ? r('./index.config.js') : {});
      var effectiveCfg = (loadedCfg && loadedCfg.default) ? loadedCfg.default : (loadedCfg || {});
      var mod = r('./index.js'), start = mod && (mod.start || (mod.default && mod.default.start));
      if (typeof start !== 'function') throw new Error('CatVod index.js 未导出 start(config) 函数');
      return Promise.resolve(start(effectiveCfg)).then(function() { return Promise.all(__pendingPlugins).then(function() { return { ok: true, routes: __routes.length, nodeMode: Boolean(__nodeHandler) }; }); });
    });
  };
  globalThis.__catInvokeRoute = function(callId, reqJson) {
    new Promise(function(resolveRoute, rejectRoute) {
      var info = typeof reqJson === 'string' ? JSON.parse(reqJson) : reqJson, method = String(info.method || 'GET').toUpperCase();
      var fullUrl = String(info.url || '/'), qIdx = fullUrl.indexOf('?'), pathname = qIdx >= 0 ? fullUrl.slice(0, qIdx) : fullUrl;
      var query = __parseQuery(qIdx >= 0 ? fullUrl.slice(qIdx + 1) : ''), rawBody = info.body;
      if (__nodeHandler) {
        var nReq = new __EventEmitter();
        nReq.method = method; nReq.url = fullUrl; nReq.headers = info.headers || {}; nReq.socket = { remoteAddress: '127.0.0.1' };
        var nRes = new __EventEmitter(), rHeaders = {}, rChunks = [];
        nRes.statusCode = 200; nRes.headersSent = false;
        nRes.setHeader = function(k, v) { rHeaders[String(k).toLowerCase()] = String(v); };
        nRes.getHeader = function(k) { return rHeaders[String(k).toLowerCase()]; };
        nRes.removeHeader = function(k) { delete rHeaders[String(k).toLowerCase()]; };
        nRes.writeHead = function(code, hdrs) { nRes.statusCode = Number(code) || 200; if (hdrs) for (var k in hdrs) nRes.setHeader(k, hdrs[k]); };
        nRes.write = function(chunk) { if (chunk !== undefined && chunk !== null) rChunks.push(chunk instanceof Uint8Array ? chunk : __utf8ToBytes(chunk)); return true; };
        nRes.end = function(chunk) {
          if (chunk !== undefined && chunk !== null) nRes.write(chunk);
          nRes.headersSent = true;
          var joined = rChunks.length === 1 ? (rChunks[0]._u8 || rChunks[0]) : (rChunks.length > 1 ? globalThis.Buffer.concat(rChunks)._u8 : new Uint8Array(0));
          var ct = String(rHeaders['content-type'] || '');
          var isText = !ct || /json|text|javascript|xml|mpegurl/i.test(ct);
          var out = isText ? { status: nRes.statusCode, headers: rHeaders, body: __bytesToUtf8(joined) } : { status: nRes.statusCode, headers: rHeaders, bodyBase64: __bytesToBase64(joined) };
          nRes.emit('finish'); resolveRoute(out);
        };
        try {
          var maybeP = __nodeHandler(nReq, nRes);
          if (maybeP && typeof maybeP.catch === 'function') maybeP.catch(rejectRoute);
          Promise.resolve().then(function() {
            var bs = (rawBody !== undefined && rawBody !== null && rawBody !== '') ? (typeof rawBody === 'string' ? rawBody : JSON.stringify(rawBody)) : '';
            if (bs) nReq.emit('data', bs);
            nReq.emit('end');
          });
        } catch (err) { rejectRoute(err); }
        return;
      }
      var match = null, params = {}, body = rawBody;
      if (typeof body === 'string' && (body.trim().indexOf('{') === 0 || body.trim().indexOf('[') === 0)) { try { body = JSON.parse(body); } catch (_) {} }
      for (var i = 0; i < __routes.length; i++) {
        var r = __routes[i];
        if (r.method !== 'ALL' && r.method !== method) continue;
        var m = r.re.exec(pathname);
        if (m) { match = r; for (var j = 0; j < r.keys.length; j++) params[r.keys[j]] = decodeURIComponent(m[j + 1] || ''); break; }
      }
      if (!match) return resolveRoute({ status: 404, headers: { 'content-type': 'application/json' }, body: JSON.stringify({ error: 'Route not found: ' + pathname }) });
      var status = 200, resHeaders = {}, sent = false, payload;
      var reply = {
        code: function(c) { status = Number(c) || 200; return reply; }, status: function(c) { status = Number(c) || 200; return reply; },
        header: function(k, v) { resHeaders[String(k).toLowerCase()] = String(v); return reply; },
        headers: function(h) { for (var k in h) resHeaders[String(k).toLowerCase()] = String(h[k]); return reply; },
        type: function(t) { resHeaders['content-type'] = String(t); return reply; },
        redirect: function(a, b) { status = typeof a === 'number' ? a : 302; resHeaders['location'] = String(typeof a === 'number' ? b : a); sent = true; payload = ''; return reply; },
        send: function(d) { sent = true; payload = d; return reply; }, json: function(d) { sent = true; payload = d; resHeaders['content-type'] = resHeaders['content-type'] || 'application/json; charset=utf-8'; return reply; }
      };
      var reqObj = { method: method, url: fullUrl, path: pathname, query: query, params: params, body: body, headers: info.headers || {} };
      var chain = Promise.resolve(), allHooks = __hooks.onRequest.concat(__hooks.preHandler);
      for (var hi = 0; hi < allHooks.length; hi++) (function(hf) { chain = chain.then(function() { return sent ? undefined : hf(reqObj, reply); }); })(allHooks[hi]);
      chain.then(function() { return sent ? payload : match.handler(reqObj, reply); }).then(function(ret) {
        var finalBody = sent ? payload : ret;
        if (finalBody instanceof Uint8Array) return resolveRoute({ status: status, headers: resHeaders, bodyBase64: __bytesToBase64(finalBody._u8 || finalBody) });
        if (typeof finalBody === 'object' && finalBody !== null) { resHeaders['content-type'] = resHeaders['content-type'] || 'application/json; charset=utf-8'; return resolveRoute({ status: status, headers: resHeaders, body: JSON.stringify(finalBody) }); }
        resolveRoute({ status: status, headers: resHeaders, body: finalBody === undefined || finalBody === null ? '' : String(finalBody) });
      }).catch(rejectRoute);
    }).then(function(out) { sendMessage('catRouteDone', JSON.stringify([{ callId: callId, ok: true, result: out }])); })
      .catch(function(err) { sendMessage('catRouteDone', JSON.stringify([{ callId: callId, ok: false, error: String(err && err.message ? err.message : err) }])); });
  };
})();
''';
  }
}
