// DeepCloud Skulpt Python 兜底桥接器（纯 JS/Python 适配层）
// 为 iOS / 无原生 Python 环境提供 Spider 基类与 requests 同步桥接

(function (root) {
  var _PY_SHIMS = {
    'json.py': [
      'def loads(s, *args, **kwargs):',
      '    return __skulptJsonLoads(s)',
      'def dumps(obj, *args, **kwargs):',
      '    return __skulptJsonDumps(obj)',
    ].join('\n'),
    'base/__init__.py': '',
    'base/spider.py': [
      'import json',
      'import requests',
      '',
      'class Spider:',
      '    def getName(self):',
      '        return ""',
      '    def init(self, extend=""):',
      '        pass',
      '    def homeContent(self, filter):',
      '        return {"class": [], "list": []}',
      '    def homeVideoContent(self):',
      '        return {"list": []}',
      '    def categoryContent(self, tid, pg, filter, extend):',
      '        return {"list": []}',
      '    def detailContent(self, ids):',
      '        return {"list": []}',
      '    def searchContent(self, key, quick, pg="1"):',
      '        return {"list": []}',
      '    def playerContent(self, flag, id, vipFlags):',
      '        return {"parse": 0, "url": id}',
      '    def localProxy(self, param):',
      '        return [200, "video/MP2T", "", {}]',
      '    def fetch(self, url, params=None, headers=None, cookies=None, timeout=10, verify=True, stream=False):',
      '        return requests.get(url, params=params, headers=headers, cookies=cookies, timeout=timeout)',
      '    def post(self, url, params=None, data=None, json=None, headers=None, cookies=None, timeout=10):',
      '        return requests.post(url, params=params, data=data, json=json, headers=headers, cookies=cookies, timeout=timeout)',
    ].join('\n'),
    'spider.py': 'from base.spider import Spider\n',
    'requests.py': [
      'import json',
      '',
      'class Response:',
      '    def __init__(self, payload):',
      '        self.status_code = payload.get("statusCode", 0)',
      '        self.text = payload.get("body", "")',
      '        self.headers = payload.get("headers", {})',
      '        self.url = payload.get("url", "")',
      '    def json(self):',
      '        return json.loads(self.text)',
      '',
      'def request(method, url, params=None, data=None, json_body=None, headers=None, cookies=None, timeout=10, **kwargs):',
      '    if "json" in kwargs and json_body is None:',
      '        json_body = kwargs["json"]',
      '    raw = __skulptHttpSync(method, url, json.dumps({',
      '        "params": params,',
      '        "data": data,',
      '        "json": json_body,',
      '        "headers": headers or {},',
      '        "timeout": timeout',
      '    }))',
      '    return Response(json.loads(raw))',
      '',
      'def get(url, **kwargs):',
      '    return request("GET", url, **kwargs)',
      '',
      'def post(url, **kwargs):',
      '    return request("POST", url, **kwargs)',
      '',
      'class Session:',
      '    def get(self, url, **kwargs):',
      '        return get(url, **kwargs)',
      '    def post(self, url, **kwargs):',
      '        return post(url, **kwargs)',
    ].join('\n'),
  };

  function resolveShimFile(filename) {
    var clean = String(filename || '').replace(/^\.\//, '');
    if (clean === 'src/lib/json/__init__.py' || clean === 'src/lib/json.py') {
      return _PY_SHIMS['json.py'];
    }
    if (Object.prototype.hasOwnProperty.call(_PY_SHIMS, clean)) {
      return _PY_SHIMS[clean];
    }
    if (Sk && Sk.builtinFiles && Sk.builtinFiles.files && Sk.builtinFiles.files[filename]) {
      return Sk.builtinFiles.files[filename];
    }
    throw new Error('File not found: ' + filename);
  }

  root.__skulptRunSpider = function (sourceCode, method, argsJson, extendStr) {
    if (typeof Sk === 'undefined') {
      throw new Error('Skulpt runtime not loaded');
    }
    Sk.configure({
      read: resolveShimFile,
      __future__: Sk.python3,
      execLimit: 12000,
    });
    if (typeof Sk.builtins === 'object') {
      Sk.builtins.__skulptJsonLoads = new Sk.builtin.func(function (pyStr) {
        return Sk.ffi.remapToPy(JSON.parse(Sk.ffi.remapToJs(pyStr)));
      });
      Sk.builtins.__skulptJsonDumps = new Sk.builtin.func(function (pyObj) {
        return new Sk.builtin.str(JSON.stringify(Sk.ffi.remapToJs(pyObj)));
      });
      Sk.builtins.__skulptHttpSync = new Sk.builtin.func(function (pyMethod, pyUrl, pyOptsJson) {
        var req = {
          method: Sk.ffi.remapToJs(pyMethod),
          url: Sk.ffi.remapToJs(pyUrl),
          options: JSON.parse(Sk.ffi.remapToJs(pyOptsJson) || '{}'),
        };
        if (typeof globalThis.__skulptHostHttpAsync === 'function') {
          return Sk.misceval.promiseToSuspension(
            globalThis.__skulptHostHttpAsync(JSON.stringify(req)).then(function (reply) {
              return new Sk.builtin.str(String(reply || '{}'));
            })
          );
        }
        var reply = typeof globalThis.__skulptHostHttp === 'function'
          ? globalThis.__skulptHostHttp(JSON.stringify(req))
          : JSON.stringify({ statusCode: 0, body: '', headers: {}, url: req.url });
        return new Sk.builtin.str(String(reply || '{}'));
      });
    }

    var runnerTail = [
      '',
      'import json as __dc_json',
      'def __dc_invoke():',
      '    _cls = None',
      '    for _v in list(globals().values()):',
      '        if isinstance(_v, type) and _v.__name__ != "Spider" and hasattr(_v, "homeContent"):',
      '            _cls = _v',
      '            break',
      '    if _cls is None:',
      '        raise RuntimeError("未在 Python 脚本中找到有效的 Spider 子类")',
      '    _inst = _cls()',
      '    _inst.init(' + JSON.stringify(String(extendStr || '')) + ')',
      '    _m = ' + JSON.stringify(String(method || 'homeContent')),
      '    _args = __dc_json.loads(' + JSON.stringify(String(argsJson || '[]')) + ')',
      '    _fn = getattr(_inst, _m)',
      '    return __dc_json.dumps(_fn(*_args), ensure_ascii=False)',
      '__dc_result = __dc_invoke()',
    ].join('\n');

    return Sk.misceval.asyncToPromise(function () {
      return Sk.importMainWithBody('<deepcloud_spider>', false, String(sourceCode || '') + runnerTail, true);
    }).then(function (mod) {
      var pyRes = mod.$d && mod.$d.__dc_result;
      return pyRes ? Sk.ffi.remapToJs(pyRes) : '{}';
    });
  };
})(typeof globalThis !== 'undefined' ? globalThis : this);
