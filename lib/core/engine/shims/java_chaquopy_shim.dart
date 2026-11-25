/// 海阔视界 JS 垫片：Dalvik / Java IO / Chaquopy 虚拟沙箱与 window 全局挂载
class HikerJavaChaquopyShim {
  HikerJavaChaquopyShim._();

  static String build() {
    return r'''
      // === Dalvik / Java 反射与 Chaquopy 全端虚拟沙箱垫片 ===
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

      global.java = global.java || {};
      global.java.io = global.java.io || {};
      global.java.io.File = function(pathStr, subName) {
        var full = pathStr || '';
        if (subName) {
          full = String(full).replace(/[\/\\]+$/, '') + '/' + subName;
        }
        full = String(full).replace(/^\/([a-zA-Z]:)/, '$1');
        try { full = decodeURIComponent(full); } catch (_) {}
        this.path = full;
        this.exists = function() {
          if (/[\/\\]chaquopy[\/\\]/i.test(full) || /[\/\\]chaquopy$/i.test(full)) {
            if (/chaquopy\.apk$|classes\.dex$|arm64-v8a$|libs_py$|chaquopy_rt\.jar$/i.test(full)) {
              return true;
            }
          }
          return Boolean(global.fileExist(full));
        };
        this.getName = function() {
          var p = String(full).replace(/[\/\\]+$/, '');
          var idx = Math.max(p.lastIndexOf('/'), p.lastIndexOf('\\'));
          return idx >= 0 ? p.substring(idx + 1) : p;
        };
        this.getAbsolutePath = function() {
          return this.path;
        };
        this.toPath = function() {
          return this.path;
        };
        this.isDirectory = function() {
          if (/arm64-v8a$|libs_py$|chaquopy$/i.test(full)) {
            return true;
          }
          return Boolean(global.fileExist(full));
        };
        this.isFile = function() {
          if (/chaquopy\.apk$|classes\.dex$|chaquopy_rt\.jar$/i.test(full)) {
            return true;
          }
          return Boolean(global.fileExist(full));
        };
        this.length = function() {
          return 0;
        };
        this.lastModified = function() {
          return Date.now();
        };
        this.mkdirs = function() {
          return true;
        };
        this.listFiles = function() {
          if (typeof global.sendMessage !== 'function') return [];
          var rawList = global.sendMessage('__native_listDir', full);
          var list = [];
          try {
            list = typeof rawList === 'string' ? JSON.parse(rawList) : rawList;
          } catch (_) {}
          if (!Array.isArray(list)) return [];
          return list.map(function(item) {
            var subFile = new global.java.io.File(item.path);
            subFile.isDirectory = function() { return Boolean(item.isDirectory); };
            subFile.isFile = function() { return Boolean(item.isFile); };
            subFile.length = function() { return Number(item.size || 0); };
            subFile.lastModified = function() { return Number(item.mtime || 0); };
            return subFile;
          });
        };
      };

      global.java.nio = global.java.nio || {};
      global.java.nio.file = global.java.nio.file || {};
      global.java.nio.file.StandardCopyOption = { REPLACE_EXISTING: 1 };
      global.java.nio.file.Files = {
        copy: function(src, dst, opt) {
          var s = (typeof src === 'object' && src !== null && src.path) ? src.path : String(src);
          var d = (typeof dst === 'object' && dst !== null && dst.path) ? dst.path : String(dst);
          if (typeof global.sendMessage === 'function') {
            global.sendMessage('__native_copyFiles', JSON.stringify({ src: s, dst: d }));
          }
          return true;
        }
      };

      if (typeof global.readDir !== 'function') {
        global.readDir = function(dirPath) {
          if (typeof global.sendMessage !== 'function') return [];
          var rawList = global.sendMessage('__native_listDir', String(dirPath || ''));
          var list = [];
          try {
            list = typeof rawList === 'string' ? JSON.parse(rawList) : rawList;
          } catch (_) {}
          if (!Array.isArray(list)) return [];
          return list.map(function(item) { return item.name; });
        };
      }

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

      if (typeof global.getCurrentActivity !== 'function') {
        global.getCurrentActivity = function() {
          return {
            getBaseContext: function() {
              return {
                getAssets: function() {
                  return { open: function() { return { close: function() {} }; } };
                },
                getClass: function() { return { getName: function() { return 'VirtualContext'; } }; }
              };
            },
            getAssets: function() {
              return { open: function() { return { close: function() {} }; } };
            }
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
            return JSON.stringify({
              ver: '3.13.0 (DeepCloud Virtual Chaquopy)',
              mods: { 'requests': true, 'bs4': true, 'Crypto': true, 'lxml': true },
              inst: ['default'],
              path: ['virtual://libs_py']
            });
          }
          if (attrName === 'invoke') {
            var sid = args[0];
            var pyPath = args[1];
            var ext = args[2];
            var namesJson = args[4];
            var candsJson = args[5];

            var names = [];
            var cands = [];
            try { names = typeof namesJson === 'string' ? JSON.parse(namesJson) : namesJson; } catch (_) {}
            try { cands = typeof candsJson === 'string' ? JSON.parse(candsJson) : candsJson; } catch (_) {}

            var method = (names && names.length > 0) ? names[0] : 'homeContent';
            var methodArgs = (cands && cands.length > 0) ? cands[0] : [];

            var spiderProxy = new PySpiderProxy(pyPath, sid, 'Spider');
            if (ext) spiderProxy.put('extendInfo', ext);

            var result = PythonHiker.callFunc.apply(PythonHiker, [spiderProxy, method].concat(methodArgs));
            if (result === null || result === undefined) {
              return 'null';
            }
            if (typeof result === 'string') {
              return JSON.stringify({ __str: result });
            }
            return JSON.stringify(result);
          }
          if (attrName === 'many') {
            return '[]';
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
      global.findJavaClass = function(name) {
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

      window.setStrResult = global.setStrResult;
      window.setSearchResult = global.setSearchResult;
      window.setLastChapterResult = global.setLastChapterResult;
      window.postRequest = global.postRequest;
      window.refreshVideoSource = global.refreshVideoSource;
      window.refreshVideoUrl = global.refreshVideoUrl;
      window.getPageTitle = global.getPageTitle;
      window.findJavaClass = global.findJavaClass;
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
