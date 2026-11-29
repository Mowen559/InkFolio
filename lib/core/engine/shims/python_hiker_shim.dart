/// 海阔视界 JS 垫片：PythonHiker 跨语言 RPC 代理门面
class HikerPythonHikerShim {
  HikerPythonHikerShim._();

  static String build() {
    return r'''
      // === PythonHiker 与 Chaquopy 兼容沙箱门面 ===
      var PySpiderProxy = function(pyurl, key, attr) {
        this.pyurl = pyurl;
        this.key = key || pyurl;
        this.attr = attr || 'Spider';
        this._props = {};
      };
      PySpiderProxy.prototype.put = function(propName, value) {
        this._props[propName] = value;
      };
      PySpiderProxy.prototype.get = function(propName) {
        return this._props[propName];
      };

      var PyModuleWrapper = function(pyurl, key) {
        this.pyurl = pyurl;
        this.key = key || pyurl;
        this._props = {};
      };
      PyModuleWrapper.prototype.put = function(propName, value) {
        this._props[propName] = value;
      };
      PyModuleWrapper.prototype.get = function(propName) {
        return this._props[propName];
      };
      PyModuleWrapper.prototype.callAttr = function(attrName) {
        return new PySpiderProxy(this.pyurl, this.key, attrName);
      };

      var PythonHiker = {
        _resolvePyPath: function(pyurl) {
          if (!pyurl) return '';
          try {
            var nativePath = sendMessage('__native_getPath', String(pyurl));
            if (nativePath && nativePath.length > 0) {
              var clean = String(nativePath).replace(new RegExp('^file:///?', 'i'), '');
              try { return decodeURIComponent(clean); } catch (_) { return clean; }
            }
          } catch (_) {}
          var raw = String(pyurl).replace(new RegExp('^file:///?', 'i'), '');
          try { return decodeURIComponent(raw); } catch (_) { return raw; }
        },

        runPy: function(pyurl, key, isNew) {
          var resolvedPath = this._resolvePyPath(pyurl);
          var k = key || resolvedPath;
          try {
            sendMessage('__native_py_rpc', JSON.stringify({
              action: 'load',
              pyPath: resolvedPath,
              key: k,
              isNew: Boolean(isNew)
            }));
          } catch (_) {}
          return new PyModuleWrapper(resolvedPath, k);
        },

        runPyGetResult: function(pyurl, funcName) {
          var args = Array.prototype.slice.call(arguments, 2);
          var resolvedPath = this._resolvePyPath(pyurl);
          var proxy = new PySpiderProxy(resolvedPath, resolvedPath, 'Spider');
          return this.callFunc.apply(this, [proxy, funcName].concat(args));
        },

        runPyGetReuslt: function() {
          return this.runPyGetResult.apply(this, arguments);
        },

        _rpcJson: function(payload) {
          var rawRes = sendMessage('__native_py_rpc', JSON.stringify(payload));
          if (rawRes === undefined || rawRes === null) return null;
          if (typeof rawRes === 'string' && rawRes.trim().length > 0) {
            try { return JSON.parse(rawRes); } catch (_) {}
          }
          return rawRes;
        },

        callCandidates: function(spiderProxy, methods, argCandidates, proxyBase) {
          if (!spiderProxy) return { __err: 'Missing spider proxy' };
          var pyPath = this._resolvePyPath(spiderProxy.pyurl);
          var key = spiderProxy.key || pyPath;
          var list = (Array.isArray(methods) && methods.length > 0) ? methods : ['homeContent'];
          var cands = (Array.isArray(argCandidates) && argCandidates.length > 0) ? argCandidates : [[]];
            var ext = (typeof spiderProxy.get === 'function' ? spiderProxy.get('extendInfo') : (spiderProxy._props && spiderProxy._props.extendInfo)) || '';
            var payload = {
              action: 'invoke',
              key: key,
              pyPath: pyPath,
              method: list[0],
              methods: list,
              args: cands[0] || [],
              argCandidates: cands,
              extend: ext,
              proxyBase: proxyBase || ''
            };
          try {
            var jsonRes = this._rpcJson(payload);
            if (jsonRes !== undefined && jsonRes !== null) {
              if (typeof jsonRes === 'object' && jsonRes.data !== undefined && (jsonRes.code === '200' || jsonRes.code === 200)) {
                return jsonRes.data;
              }
              return jsonRes;
            }
          } catch (e) {
            try { sendMessage('__native_log', '[PythonHiker] invoke 异常: ' + e); } catch (_) {}
            return { __err: String(e && e.message ? e.message : e) };
          }
          return { __err: 'Python 引擎未返回有效结果' };
        },

        probeSource: function(pyurl, extend, proxyBase) {
          try {
            var res = this._rpcJson({
              action: 'probe',
              pyPath: this._resolvePyPath(pyurl),
              extend: extend || '',
              proxyBase: proxyBase || ''
            });
            if (res && typeof res === 'object') return res;
          } catch (e) {
            return { ok: false, note: String(e), ms: 0 };
          }
          return { ok: false, note: '检测无响应', ms: 0 };
        },

        callBatch: function(tasks, perTimeout, workers) {
          try {
            var resolved = (Array.isArray(tasks) ? tasks : []).map(function(t) {
              var copy = Object.assign({}, t || {});
              if (copy.path) copy.path = PythonHiker._resolvePyPath(copy.path);
              return copy;
            });
            var res = this._rpcJson({
              action: 'batch',
              tasks: resolved,
              perTimeout: Number(perTimeout) || 8,
              workers: Number(workers) || 4
            });
            if (Array.isArray(res)) return res;
          } catch (e) {
            try { sendMessage('__native_log', '[PythonHiker] batch 异常: ' + e); } catch (_) {}
          }
          return [];
        },

        inspectFile: function(pyurl) {
          try {
            var res = this._rpcJson({ action: 'inspect', pyPath: this._resolvePyPath(pyurl) });
            if (res && typeof res === 'object' && !res.__err) return res;
          } catch (_) {}
          return { syntax: null, missing: [], warn: [] };
        },

        runtimeStat: function() {
          try {
            var res = this._rpcJson({ action: 'stat' });
            if (res && typeof res === 'object' && res.ver) return res;
          } catch (_) {}
          return {
            ver: '3.13.0 (DeepCloud Virtual Chaquopy)',
            mods: { requests: true, bs4: true, Crypto: true, lxml: true },
            inst: ['default'],
            path: ['virtual://libs_py']
          };
        },

        callFunc: function(spiderProxy, funcName) {
          if (!spiderProxy) return null;
          var args = Array.prototype.slice.call(arguments, 2);
          var pyPath = this._resolvePyPath(spiderProxy.pyurl);
          var key = spiderProxy.key || pyPath;

          if (funcName === 'setExtendInfo' && args.length > 0) {
            spiderProxy.put('extendInfo', args[0]);
          }

          var ext = (typeof spiderProxy.get === 'function' ? spiderProxy.get('extendInfo') : (spiderProxy._props && spiderProxy._props.extendInfo)) || '';
          var payload = {
            action: 'invoke',
            key: key,
            pyPath: pyPath,
            method: funcName,
            args: args || [],
            extend: ext
          };

          try {
            var jsonRes = this._rpcJson(payload);
            if (jsonRes !== undefined && jsonRes !== null) {
              if (jsonRes && typeof jsonRes === 'object') {
                if (jsonRes.code === '200' || jsonRes.code === 200) {
                  return jsonRes.data;
                }
                if (jsonRes.code === '404' && funcName === 'getDependence') {
                  return [];
                }
                if (jsonRes.data !== undefined) {
                  return jsonRes.data;
                }
                return jsonRes;
              }
              return jsonRes;
            }
          } catch (e) {
            try { sendMessage('__native_log', '[PythonHiker] ' + funcName + ' 异常: ' + e); } catch (_) {}
          }

          if (funcName === 'getDependence') return [];
          if (funcName === 'homeVideoContent' || funcName === 'homeContent') {
            return {
              class: [{ type_id: 'err', type_name: 'Python源提示' }],
              list: [{
                vod_id: 'err_notice',
                vod_name: 'Python 引擎未能生成数据',
                vod_remarks: '执行异常'
              }]
            };
          }
          return null;
        },

        toInt: function(val) {
          var num = parseInt(val, 10);
          return isNaN(num) ? 1 : num;
        },

        toPyJson: function(obj) {
          return obj;
        }
      };

      global.PythonHiker = PythonHiker;
      global.initChaquopy = function() { return true; };
    ''';
  }
}
