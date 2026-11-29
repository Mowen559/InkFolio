import 'java_io_file_shim_script.dart';
import 'xml_to_json_shim_script.dart';

/// 海阔视界 JS 垫片：Dalvik / Java IO / Chaquopy 虚拟沙箱与 window 全局挂载
class HikerJavaChaquopyShim {
  HikerJavaChaquopyShim._();

  static String build() {
    final ioFileShim = HikerJavaIoFileShimScript.build();
    final xmlToJsonShim = HikerXmlToJsonShimScript.build();
    return '''
      // === Dalvik / Java 反射与 Chaquopy 全端虚拟沙箱垫片 ===
      $xmlToJsonShim
      global.Packages = global.Packages || {};
      global.Packages.dalvik = global.Packages.dalvik || {};
      global.Packages.dalvik.system = global.Packages.dalvik.system || {};
      global.Packages.dalvik.system.DexClassLoader = function() {
        this.loadClass = function(n) { return global.findJavaClass(n); };
        this.getResource = function() { return null; };
        this.getResourceAsStream = function() { return null; };
      };

      global.org = global.org || {};
      global.org.mozilla = global.org.mozilla || {};
      global.org.mozilla.javascript = global.org.mozilla.javascript || {};
      global.org.mozilla.javascript.NativeJavaClass = function(scope, clazz) {
        if (clazz && typeof clazz === 'object') return clazz;
        return function() { return clazz; };
      };

      global.java = global.java || {};
      global.java.lang = global.java.lang || {};
      global.java.lang.System = global.java.lang.System || {};
      if (typeof global.java.lang.System.getProperty !== 'function') {
        global.java.lang.System.getProperty = function(k) {
          if (k === 'os.arch') return 'arm64';
          return '';
        };
      }
      global.java.lang.Thread = {
        currentThread: function() {
          return {
            getContextClassLoader: function() {
              return {
                loadClass: function(n) { return global.findJavaClass(n); }
              };
            }
          };
        }
      };
      global.java.lang.Class = {
        forName: function(n) {
          return global.findJavaClass(n);
        }
      };

      $ioFileShim
    '''
        r'''

      global.java.util = global.java.util || {};
      global.java.util.zip = global.java.util.zip || {};
      global.java.util.zip.ZipFile = function() {
        this.getEntry = function() { return null; };
        this.close = function() {};
      };
      if (!global.java.util.Base64 || typeof global.java.util.Base64.getEncoder !== 'function') {
        global.java.util.Base64 = global.java.util.Base64 || {};
        if (typeof global.java.util.Base64.getDecoder !== 'function') {
          global.java.util.Base64.getDecoder = function() {
            return {
              decode: function(b64) { return b64; }
            };
          };
        }
      }

      global.android = global.android || {};
      global.android.provider = global.android.provider || {};
      global.android.provider.MediaStore = global.android.provider.MediaStore || {};
      global.android.provider.MediaStore.Audio = global.android.provider.MediaStore.Audio || {};
      global.android.provider.MediaStore.Audio.Media = global.android.provider.MediaStore.Audio.Media || {
        EXTERNAL_CONTENT_URI: 'content://media/external/audio/media',
        INTERNAL_CONTENT_URI: 'content://media/internal/audio/media',
        DATA: '_data',
        SIZE: '_size',
        DISPLAY_NAME: '_display_name',
        TITLE: 'title',
        ARTIST: 'artist',
        ALBUM: 'album',
        DURATION: 'duration',
        MIME_TYPE: 'mime_type',
        DATE_MODIFIED: 'date_modified'
      };
      global.Packages.android = global.android;

      var _createMediaStoreCursor = function(rows, projection) {
        var cols = (Array.isArray(projection) && projection.length > 0)
          ? projection.map(function(c) { return String(c); })
          : ['_data', '_size', '_display_name', 'title', 'artist', 'album', 'duration', 'mime_type', 'date_modified'];
        var list = Array.isArray(rows) ? rows : [];
        var pos = -1;
        var closed = false;
        var _valAt = function(idx) {
          if (closed || pos < 0 || pos >= list.length || idx < 0 || idx >= cols.length) return null;
          var row = list[pos] || {};
          var key = cols[idx];
          if (row[key] !== undefined && row[key] !== null) return row[key];
          if (key === '_data') return row.path !== undefined ? row.path : null;
          if (key === '_size') return row.size !== undefined ? row.size : null;
          if (key === '_display_name') return row.name !== undefined ? row.name : null;
          return null;
        };
        return {
          moveToNext: function() { if (closed) return false; pos += 1; return pos < list.length; },
          moveToFirst: function() { if (closed || list.length === 0) return false; pos = 0; return true; },
          moveToPosition: function(p) { if (closed || p < 0 || p >= list.length) return false; pos = p; return true; },
          getPosition: function() { return pos; },
          getCount: function() { return list.length; },
          getColumnCount: function() { return cols.length; },
          getColumnNames: function() { return cols.slice(); },
          getColumnIndex: function(name) { return cols.indexOf(String(name || '')); },
          getColumnIndexOrThrow: function(name) { return cols.indexOf(String(name || '')); },
          isNull: function(idx) { var v = _valAt(idx); return v === null || v === undefined; },
          getString: function(idx) { var v = _valAt(idx); return (v === null || v === undefined) ? '' : String(v); },
          getLong: function(idx) { var v = Number(_valAt(idx)); return isNaN(v) ? 0 : Math.floor(v); },
          getInt: function(idx) { var v = Number(_valAt(idx)); return isNaN(v) ? 0 : Math.floor(v); },
          getDouble: function(idx) { var v = Number(_valAt(idx)); return isNaN(v) ? 0 : v; },
          isClosed: function() { return closed; },
          close: function() { closed = true; }
        };
      };

      var _virtualContentResolver = {
        query: function(uri, projection) {
          var uriStr = String(uri || '');
          var rows = [];
          if (typeof global.sendMessage === 'function' && (!uriStr || /audio|media/i.test(uriStr))) {
            try {
              var raw = global.sendMessage('__native_queryMediaStoreAudio', JSON.stringify({ uri: uriStr }));
              var parsed = typeof raw === 'string' ? JSON.parse(raw) : raw;
              if (Array.isArray(parsed)) rows = parsed;
            } catch (_) {}
          }
          return _createMediaStoreCursor(rows, projection);
        }
      };

      var _virtualContext = {
        getContentResolver: function() { return _virtualContentResolver; },
        getApplicationContext: function() { return _virtualContext; },
        getBaseContext: function() { return _virtualContext; },
        getAssets: function() {
          return { open: function() { return { close: function() {} }; } };
        },
        getClass: function() { return { getName: function() { return 'VirtualContext'; } }; }
      };

      if (typeof global.context === 'undefined' || !global.context) {
        global.context = _virtualContext;
      }
      if (typeof global.getContext !== 'function') {
        global.getContext = function() { return _virtualContext; };
      }
      if (typeof global.getCurrentActivity !== 'function') {
        global.getCurrentActivity = function() {
          return {
            getBaseContext: function() { return _virtualContext; },
            getApplicationContext: function() { return _virtualContext; },
            getContentResolver: function() { return _virtualContentResolver; },
            getAssets: function() { return _virtualContext.getAssets(); }
          };
        };
      }

      var _virtualPyhubRt = {
        _attrs: {},
        get: function(attr) {
          if (attr === 'RT_VER') return 'bf1e4cc7';
          return this._attrs[attr];
        },
        callAttr: function(attrName) {
          var args = Array.prototype.slice.call(arguments, 1);
          if (attrName === 'setup' || attrName === 'warm' || attrName === 'reset') {
            return 'ok';
          }
          if (attrName === 'stat') {
            return JSON.stringify(PythonHiker.runtimeStat());
          }
          if (attrName === 'inspect_file') {
            return JSON.stringify(PythonHiker.inspectFile(args[0]));
          }
          if (attrName === 'probe_json') {
            return JSON.stringify(PythonHiker.probeSource(args[1], args[2], args[3]));
          }
          if (attrName === 'invoke') {
            var sid = args[0];
            var pyPath = args[1];
            var ext = args[2];
            var pb = args[3];
            var namesJson = args[4];
            var candsJson = args[5];

            var names = [];
            var cands = [];
            try { names = typeof namesJson === 'string' ? JSON.parse(namesJson) : namesJson; } catch (_) {}
            try { cands = typeof candsJson === 'string' ? JSON.parse(candsJson) : candsJson; } catch (_) {}

            var spiderProxy = new PySpiderProxy(pyPath, sid, 'Spider');
            if (ext) spiderProxy.put('extendInfo', ext);

            var result = PythonHiker.callCandidates(spiderProxy, names, cands, pb);
            if (result && typeof result === 'object') {
              if (typeof result.__err === 'string' && result.__err.length > 0) {
                return JSON.stringify({ __err: result.__err });
              }
              if (Array.isArray(result.list) && result.list.length > 0 && result.list[0] && result.list[0].vod_id === 'err_notice') {
                return JSON.stringify({ __err: String(result.list[0].vod_remarks || result.list[0].vod_name || 'Python 爬虫执行失败') });
              }
            }
            if (result === null || result === undefined) {
              return 'null';
            }
            if (typeof result === 'string') {
              return JSON.stringify({ __str: result });
            }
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
                      return {
                        asList: function() {
                          return {
                            size: function() { return 1; },
                            get: function() { return ''; },
                            add: function() {}
                          };
                        }
                      };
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
              if (modName === 'types') {
                return {
                  callAttr: function() { return _virtualPyhubRt; }
                };
              }
              if (modName === 'base.hiker') {
                return {
                  put: function() {},
                  get: function() { return function() {}; }
                };
              }
              if (modName === 'pyhub_rt') return _virtualPyhubRt;
              return PythonHiker.runPy(modName);
            },
            getBuiltins: function() {
              return {
                callAttr: function() { return null; },
                put: function() {}
              };
            }
          };
        }
      };

      var _prevFindJava = global.findJavaClass;
      global.findJavaClass = function(arg1, arg2) {
        var name = (typeof arg2 === 'string' && arg2.length > 0) ? arg2 : String(arg1 || '');
        if (name === 'com.example.hikerview.service.parser.XmlToJson\$Builder' ||
            name === 'fr.arnaudguyon.xmltojsonlib.XmlToJson\$Builder' ||
            name === 'com.example.hikerview.service.parser.XmlToJson') {
          return global.__createXmlToJsonClass();
        }
        if (name === 'com.chaquo.python.Python') {
          return _virtualPython;
        }
        if (name === 'com.chaquo.python.PyObject') {
          return {
            fromJava: function(x) { return x; }
          };
        }
        if (name === 'com.chaquo.python.android.AndroidPlatform') {
          return function() { return {}; };
        }
        if (typeof _prevFindJava === 'function') {
          return _prevFindJava(name);
        }
        return {};
      };
      global.loadJavaClass = global.findJavaClass;

      window.setStrResult = global.setStrResult;
      window.setSearchResult = global.setSearchResult;
      window.setLastChapterResult = global.setLastChapterResult;
      window.postRequest = global.postRequest;
      window.refreshVideoSource = global.refreshVideoSource;
      window.refreshVideoUrl = global.refreshVideoUrl;
      window.getPageTitle = global.getPageTitle;
      window.findJavaClass = global.findJavaClass;
      window.loadJavaClass = global.loadJavaClass;
      window.evalPrivateJS = global.evalPrivateJS;
      window.cacheCode0 = global.cacheCode0;
      window.getEpubContent0 = global.getEpubContent0;
      window.justTestSign = global.justTestSign;
      window.getPrivacyPasswordLen = global.getPrivacyPasswordLen;
      window.checkPrivacyPassword = global.checkPrivacyPassword;
      window.refreshReadData = global.refreshReadData;
      window.initChaquopy = global.initChaquopy;
      window.PythonHiker = global.PythonHiker;
      window.Packages = global.Packages;
      window.org = global.org;
      window.java = global.java;
      window.android = global.android;
      window.context = global.context;
      window.getContext = global.getContext;
      window.getCurrentActivity = global.getCurrentActivity;

      window.fixM3u8 = global.fixM3u8;
      window.cacheM3u8 = global.cacheM3u8;
      window.batchCacheM3u8 = global.batchCacheM3u8;
      window.getColTypes = global.getColTypes;
      window.getRuleCount = global.getRuleCount;
      window.getLastRules = global.getLastRules;
      window.setLastChapterRule = global.setLastChapterRule;
      window.refreshX5WebView = global.refreshX5WebView;
      window.refreshX5Desc = global.refreshX5Desc;
      window.sharePaste = global.sharePaste;
      window.log = global.log;
      window.fetchAsync = global.fetchAsync;
      window.requestAsync = global.requestAsync;
      window.fetchCache = global.fetchCache;
      window.getPrivateJS = global.getPrivateJS;
      window.addListener = global.addListener;
      window._listeners = global._listeners;
      window.yiji = global.yiji;
    ''';
  }
}
