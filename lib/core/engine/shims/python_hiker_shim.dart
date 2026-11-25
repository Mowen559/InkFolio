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

        callFunc: function(spiderProxy, funcName) {
          if (!spiderProxy) return null;
          var args = Array.prototype.slice.call(arguments, 2);
          var pyPath = this._resolvePyPath(spiderProxy.pyurl);
          var key = spiderProxy.key || pyPath;

          if (funcName === 'setExtendInfo' && args.length > 0) {
            spiderProxy.put('extendInfo', args[0]);
          }

          var payload = {
            action: 'invoke',
            key: key,
            pyPath: pyPath,
            method: funcName,
            args: args || []
          };

          try {
            var rawRes = sendMessage('__native_py_rpc', JSON.stringify(payload));
            if (rawRes !== undefined && rawRes !== null) {
              var jsonRes = rawRes;
              if (typeof rawRes === 'string' && rawRes.trim().length > 0) {
                try { jsonRes = JSON.parse(rawRes); } catch (_) {}
              }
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
