import 'java_io_file_shim_script.dart';
import 'java_zip_and_nio_shim_script.dart';
import 'xml_to_json_shim_script.dart';

/// 海阔视界 JS 垫片：Dalvik / Java IO / Chaquopy 虚拟沙箱与 window 全局挂载
///
/// Dalvik、XmlToJson$Builder、MediaStore 与 method_* 反射桩已全量收口至 @deepcloud/hiker-shims，
/// 本文件仅保留 IO 通道补充、Chaquopy Python 桥接与轻量 window 别名同步。
class HikerJavaChaquopyShim {
  HikerJavaChaquopyShim._();

  static String build() {
    final ioFileShim = HikerJavaIoFileShimScript.build();
    final zipAndNioShim = HikerJavaZipAndNioShimScript.build();
    final xmlToJsonShim = HikerXmlToJsonShimScript.build();
    return '''
      // === Dalvik / Java 反射与 Chaquopy 全端虚拟沙箱垫片 ===
      $xmlToJsonShim
      if (typeof HikerCoreShim !== 'undefined' && typeof HikerCoreShim.attachDalvikAndContextStubs === 'function') {
        HikerCoreShim.attachDalvikAndContextStubs(global, global.__hostBridge);
      }
      $ioFileShim
      $zipAndNioShim
    '''
        r'''
      var _virtualPyhubRt = {
        _attrs: {},
        get: function(attr) {
          if (attr === 'RT_VER') return 'bf1e4cc7';
          return this._attrs[attr];
        },
        callAttr: function(attrName) {
          var args = Array.prototype.slice.call(arguments, 1);
          if (attrName === 'setup' || attrName === 'warm' || attrName === 'reset') return 'ok';
          if (attrName === 'stat') return JSON.stringify(PythonHiker.runtimeStat());
          if (attrName === 'inspect_file') return JSON.stringify(PythonHiker.inspectFile(args[0]));
          if (attrName === 'probe_json') return JSON.stringify(PythonHiker.probeSource(args[1], args[2], args[3]));
          if (attrName === 'invoke') {
            var names = [];
            var cands = [];
            try { names = typeof args[4] === 'string' ? JSON.parse(args[4]) : args[4]; } catch (_) {}
            try { cands = typeof args[5] === 'string' ? JSON.parse(args[5]) : args[5]; } catch (_) {}
            var spiderProxy = new PySpiderProxy(args[1], args[0], 'Spider');
            if (args[2]) spiderProxy.put('extendInfo', args[2]);
            var result = PythonHiker.callCandidates(spiderProxy, names, cands, args[3]);
            if (result && typeof result === 'object') {
              if (typeof result.__err === 'string' && result.__err.length > 0) return JSON.stringify({ __err: result.__err });
              if (Array.isArray(result.list) && result.list.length > 0 && result.list[0] && result.list[0].vod_id === 'err_notice') {
                return JSON.stringify({ __err: String(result.list[0].vod_remarks || result.list[0].vod_name || 'Python 爬虫执行失败') });
              }
            }
            if (result === null || result === undefined) return 'null';
            if (typeof result === 'string') return JSON.stringify({ __str: result });
            return JSON.stringify(result);
          }
          if (attrName === 'many') {
            var tasks = [];
            try { tasks = typeof args[0] === 'string' ? JSON.parse(args[0]) : (args[0] || []); } catch (_) {}
            return JSON.stringify(PythonHiker.callBatch(tasks, args[1], args[2]));
          }
          return 'null';
        }
      };

      var _virtualPython = {
        isStarted: function() { return true; },
        start: function() { return true; },
        getInstance: function() {
          return {
            getModule: function(modName) {
              if (modName === 'sys') {
                return {
                  get: function(prop) {
                    if (prop === 'path') {
                      return { asList: function() { return { size: function() { return 1; }, get: function() { return ''; }, add: function() {} }; } };
                    }
                    if (prop === 'modules') {
                      return {
                        callAttr: function(cmd, name, val) {
                          if (cmd === 'get') return (name === 'pyhub_rt') ? _virtualPyhubRt : null;
                          if (cmd === '__setitem__') return val;
                          return null;
                        }
                      };
                    }
                    return null;
                  }
                };
              }
              if (modName === 'types') return { callAttr: function() { return _virtualPyhubRt; } };
              if (modName === 'base.hiker') return { put: function() {}, get: function() { return function() {}; } };
              if (modName === 'pyhub_rt') return _virtualPyhubRt;
              return PythonHiker.runPy(modName);
            },
            getBuiltins: function() { return { callAttr: function() { return null; }, put: function() {} }; }
          };
        }
      };

      var _prevFindJava = global.findJavaClass;
      global.findJavaClass = function(arg1, arg2) {
        var name = (typeof arg2 === 'string' && arg2.length > 0) ? arg2 : String(arg1 || '');
        if (name === 'com.chaquo.python.Python') return _virtualPython;
        if (name === 'com.chaquo.python.PyObject') return { fromJava: function(x) { return x; } };
        if (name === 'com.chaquo.python.android.AndroidPlatform') return function() { return {}; };
        if (typeof _prevFindJava === 'function') return _prevFindJava(arg1, arg2);
        return {};
      };
      global.loadJavaClass = global.findJavaClass;

      var _winSyncKeys = [
        'setStrResult', 'setSearchResult', 'setLastChapterResult', 'postRequest',
        'refreshVideoSource', 'refreshVideoUrl', 'getPageTitle', 'findJavaClass',
        'loadJavaClass', 'evalPrivateJS', 'cacheCode0', 'getEpubContent0', 'justTestSign',
        'getPrivacyPasswordLen', 'checkPrivacyPassword', 'refreshReadData', 'initChaquopy',
        'PythonHiker', 'Packages', 'org', 'java', 'android', 'context', 'getContext',
        'getCurrentActivity', 'fixM3u8', 'cacheM3u8', 'batchCacheM3u8', 'getColTypes',
        'getRuleCount', 'getLastRules', 'setLastChapterRule', 'refreshX5WebView',
        'refreshX5Desc', 'sharePaste', 'log', 'fetchAsync', 'requestAsync', 'fetchCache',
        'getPrivateJS', 'addListener', '_listeners', 'yiji'
      ];
      for (var _wi = 0; _wi < _winSyncKeys.length; _wi++) {
        var _wk = _winSyncKeys[_wi];
        window[_wk] = global[_wk];
      }

      // 原生海阔 Java 反射调用桩：优先由共享包 HikerCoreShim.attachJavaReflectionStubs 单一来源注入
      if (typeof HikerCoreShim !== 'undefined' && typeof HikerCoreShim.attachJavaReflectionStubs === 'function') {
        HikerCoreShim.attachJavaReflectionStubs(global, global.__hostBridge);
      } else {
        var _na = global.__nativeHostApi = global.__nativeHostApi || {};
        if (typeof _na.setResult !== 'function' && typeof global.setResult === 'function') _na.setResult = global.setResult;
        if (typeof _na.addItemBefore !== 'function' && typeof global.addItemBefore === 'function') _na.addItemBefore = global.addItemBefore;
        if (typeof _na.addItemAfter !== 'function' && typeof global.addItemAfter === 'function') _na.addItemAfter = global.addItemAfter;
        if (typeof _na.require !== 'function' && typeof global.require === 'function') _na.require = global.require;
        if (typeof _na.requireCache !== 'function' && typeof (global.requireCache || global.require) === 'function') {
          _na.requireCache = global.requireCache || global.require;
        }
        var _fbStub = function(fn) {
          var _busy = false;
          return {
            invoke: function(_ctx) {
              if (_busy || typeof fn !== 'function') return undefined;
              var args = [];
              for (var i = 1; i < arguments.length; i++) args.push(arguments[i]);
              _busy = true;
              try { return fn.apply(global, args); } finally { _busy = false; }
            }
          };
        };
        if (typeof global.javaContext === 'undefined') global.javaContext = {};
        if (typeof global.CALLBACK_KEY === 'undefined') global.CALLBACK_KEY = '';
        if (typeof global.MY_TYPE === 'undefined') global.MY_TYPE = '';
        if (typeof global.MY_PARAMS === 'undefined') global.MY_PARAMS = {};
        var _fbMap = {
          method_setResult: function(r) { var f = _na.setResult || global.setResult; if (typeof f === 'function') return f(r); },
          method_addItemBefore: function(id, it) { var f = _na.addItemBefore || global.addItemBefore; if (typeof f === 'function') return f(id, it); },
          method_addItemAfter: function(id, it) { var f = _na.addItemAfter || global.addItemAfter; if (typeof f === 'function') return f(id, it); },
          method_setLastChapterRule: function(s) { try { sendMessage('__native_setLastChapterRule', String(s || '')); } catch (_) {} },
          method_request: function(u, o) { return (global.request0 || _na.request || global.fetch || function() { return ''; })(u, o); },
          method_require: function(u, o) { var f = _na.require || global.require; if (typeof f === 'function') return f(u, o); },
          method_requireCache: function(u, o) { var f = _na.requireCache || global.requireCache || _na.require || global.require; if (typeof f === 'function') return f(u, o); }
        };
        for (var _mk in _fbMap) {
          if (typeof global[_mk] === 'undefined') global[_mk] = _fbStub(_fbMap[_mk]);
          window[_mk] = global[_mk];
        }
      }
      window.javaContext = global.javaContext;
      window.CALLBACK_KEY = global.CALLBACK_KEY;
      window.MY_TYPE = global.MY_TYPE;
      window.MY_PARAMS = global.MY_PARAMS;
    ''';
  }
}
