/// JS 沙箱持久化变量、storage0、沙箱文件系统与白盒配置脚本生成器
///
/// 专职负责 toast/log、命名空间隔离的变量存取(含 16KB 分片)、storage0 对象、
/// 磁盘优先的文件沙箱 CRUD（支持相对路径与 hiker://files/）以及纯净白盒 config。
class SandboxStorageScript {
  SandboxStorageScript._();

  static String build() {
    return '''
      function toast(msg) { sendMessage('__native_toast', String(msg)); }
      function log(msg) {
        sendMessage('__native_log', typeof msg === 'object' ? JSON.stringify(msg) : String(msg));
      }
      global.toast = toast;
      global.log = log;
      global.__nativeLog = log;

      function _toStorageJsonStr(obj) {
        if (obj === null || obj === undefined) return '';
        if (typeof obj === 'string') return obj;
        try { return JSON.stringify(obj); } catch (_) { return String(obj); }
      }

      function normalizeStorage0Value(value, fallback) {
        if (value === null || value === undefined) return fallback;
        if (typeof value === 'string') return value;
        try { return JSON.stringify(value); } catch (_) { return String(value); }
      }

      function _parseStorage0Json(raw, fallback, found) {
        if (!found) {
          if (fallback === undefined) return '';
          if (typeof fallback === 'string') {
            var ft = fallback.trim();
            if ((ft.charAt(0) === '{' && ft.charAt(ft.length - 1) === '}') ||
                (ft.charAt(0) === '[' && ft.charAt(ft.length - 1) === ']')) {
              try { return JSON.parse(ft); } catch (_) {}
            }
            return fallback;
          }
          if (fallback !== null && typeof fallback === 'object') {
            try { return JSON.parse(JSON.stringify(fallback)); } catch (_) { return fallback; }
          }
          return fallback;
        }
        if (raw === null || raw === undefined) {
          return fallback !== undefined ? _parseStorage0Json(null, fallback, false) : '';
        }
        if (typeof raw !== 'string') return raw;
        var s = raw.trim();
        if (s === '[object Object]') {
          return fallback !== undefined ? _parseStorage0Json(null, fallback, false) : '';
        }
        if ((s.charAt(0) === '{' && s.charAt(s.length - 1) === '}') ||
            (s.charAt(0) === '[' && s.charAt(s.length - 1) === ']')) {
          try { return JSON.parse(s); } catch (_) {}
        }
        return raw;
      }

      function _scopedVarKey(key) {
        var k = String(key || '');
        var prefix = (typeof MY_RULE === 'object' && MY_RULE && MY_RULE.title) ? (MY_RULE.title + '@') : '';
        if (prefix && k.indexOf(prefix) === 0) return k;
        return prefix + k;
      }

      function _readVarRecord(key, altKeys) {
        var fullKey = _scopedVarKey(key);
        if (global.__varCache) {
          if (global.__varCache.hasOwnProperty(fullKey)) {
            return { found: true, value: global.__varCache[fullKey] };
          }
          if (global.__varCache.hasOwnProperty(key)) {
            return { found: true, value: global.__varCache[key] };
          }
        }
        if (typeof key === 'string' &&
            (key.indexOf('hiker://files/') === 0 || key.indexOf('file://') === 0) &&
            typeof global.readFile === 'function') {
          try {
            var diskContent = sendMessage('__native_readFile', key.trim());
            if (typeof diskContent === 'string' && diskContent.length > 0 && diskContent.trim() !== '[object Object]') {
              return { found: true, value: diskContent };
            }
          } catch (_) {}
        }
        if (fullKey) {
          try {
            var nativeRaw = sendMessage('__native_getMyVar', JSON.stringify({ key: fullKey, rawKey: String(key || '') }));
            if (typeof nativeRaw === 'string' && nativeRaw.length > 0) {
              var nativeParsed = JSON.parse(nativeRaw);
              if (nativeParsed && nativeParsed.found) {
                global.__varCache = global.__varCache || {};
                global.__varCache[fullKey] = nativeParsed.value;
                return { found: true, value: nativeParsed.value };
              }
            }
          } catch (_) {}
        }
        if (altKeys && altKeys.length) {
          for (var i = 0; i < altKeys.length; i++) {
            var ak = altKeys[i];
            if (!ak) continue;
            if (global.__varCache && global.__varCache.hasOwnProperty(ak)) {
              return { found: true, value: global.__varCache[ak] };
            }
            try {
              var altRaw = sendMessage('__native_getMyVar', JSON.stringify({ key: ak, rawKey: ak }));
              if (typeof altRaw === 'string' && altRaw.length > 0) {
                var altParsed = JSON.parse(altRaw);
                if (altParsed && altParsed.found) {
                  global.__varCache = global.__varCache || {};
                  global.__varCache[ak] = altParsed.value;
                  return { found: true, value: altParsed.value };
                }
              }
            } catch (_) {}
          }
        }
        return { found: false, value: undefined };
      }

      function getMyVar(key, defaultVal) {
        var rec = _readVarRecord(key);
        if (rec.found) {
          return normalizeStorage0Value(rec.value, defaultVal);
        }
        return normalizeStorage0Value(defaultVal !== undefined ? defaultVal : '', defaultVal);
      }

      function putMyVar(key, val) {
        var fullKey = _scopedVarKey(key);
        var valStr = _toStorageJsonStr(val);
        global.__varCache = global.__varCache || {};
        global.__varCache[fullKey] = valStr;

        if (valStr.length <= 16384) {
          sendMessage('__native_putMyVar', JSON.stringify({ key: fullKey, value: valStr }));
        } else {
          var chunkSize = 8192;
          var total = Math.ceil(valStr.length / chunkSize);
          for (var i = 0; i < total; i++) {
            sendMessage('__native_putMyVar_chunk', JSON.stringify({
              key: fullKey,
              index: i,
              total: total,
              data: valStr.substr(i * chunkSize, chunkSize)
            }));
          }
        }
      }

      function clearMyVar(key) {
        var fullKey = _scopedVarKey(key);
        if (global.__varCache) {
          delete global.__varCache[fullKey];
          delete global.__varCache[key];
        }
        sendMessage('__native_clearMyVar', JSON.stringify({ key: fullKey }));
      }

      function getItem(key, defaultVal) { return getMyVar(key, defaultVal); }
      function setItem(key, val) { putMyVar(key, val); }
      function clearItem(key) { clearMyVar(key); }
      function _hasStorageItem(key) {
        var fullKey = _scopedVarKey(key);
        if (!global.__varCache) return false;
        return global.__varCache.hasOwnProperty(fullKey) || global.__varCache.hasOwnProperty(key);
      }
      function _ruleTitlePrefix() {
        return (typeof MY_RULE === 'object' && MY_RULE && MY_RULE.title) ? String(MY_RULE.title) : '';
      }
      function _readStorage0Value(scope, key, def) {
        var k = String(key || '');
        var title = _ruleTitlePrefix();
        var altKeys = [];
        if (scope === 'my' && title) altKeys.push('storage0:my:' + title + ':' + k);
        if (scope === 'item') altKeys.push('storage0:item:' + k);
        var rec = _readVarRecord(key, altKeys);
        if (key === '选择主页源插件') {
          var rawStr = rec.found ? normalizeStorage0Value(rec.value, '') : '';
          if (rawStr && String(rawStr).trim().length > 0) return rawStr;
          return (def !== undefined && def !== '') ? def : '原生组件';
        }
        return _parseStorage0Json(rec.value, def, rec.found);
      }

      var storage0 = {
        getMyVar: function(key, def) { return _readStorage0Value('my', key, def); },
        putMyVar: function(key, val) { return putMyVar(key, _toStorageJsonStr(val)); },
        clearMyVar: function(key) { return clearMyVar(key); },
        getItem: function(key, def) { return _readStorage0Value('item', key, def); },
        setItem: function(key, val) { return setItem(key, _toStorageJsonStr(val)); },
        putItem: function(key, val) { return setItem(key, _toStorageJsonStr(val)); },
        clearItem: function(key) { return clearItem(key); },
        deleteItem: function(key) { return clearItem(key); },
        hasItem: function(key) { return _hasStorageItem(key); },
        getPublicItem: function(key, def) {
          var defStr = def !== undefined ? _toStorageJsonStr(def) : '';
          var raw = (typeof global.getPublicItem === 'function') ? global.getPublicItem(key, defStr) : defStr;
          return _parseStorage0Json(raw, def, true);
        },
        setPublicItem: function(key, val) {
          if (typeof global.setPublicItem === 'function') global.setPublicItem(key, _toStorageJsonStr(val));
        },
        getVar: function(key, def) {
          var raw = global.getVar(key, '__HIKER_UNSET__');
          if (raw !== '__HIKER_UNSET__') return _parseStorage0Json(raw, def, true);
          return _parseStorage0Json(null, def, false);
        },
        putVar: function(key, val) { return global.putVar(key, _toStorageJsonStr(val)); },
        clearVar: function(key) { return global.clearVar(key); },
        getVar2: function(key, def) { return _readStorage0Value('var2', key, def); },
        putVar2: function(key, val) { return putMyVar(key, _toStorageJsonStr(val)); },
        clearVar2: function(key) { return clearMyVar(key); },
        get: function(key, def) { return _readStorage0Value('item', key, def); },
        put: function(key, val) { return setItem(key, _toStorageJsonStr(val)); }
      };

      global.getMyVar = getMyVar;
      global.putMyVar = putMyVar;
      global.clearMyVar = clearMyVar;
      global.getItem = getItem;
      global.setItem = setItem;
      global.clearItem = clearItem;
      global.storage0 = storage0;
      global.storage = storage0;
      global.getVar = function(key, defaultVal) {
        var k = String(key || '');
        if (k) {
          if (global.__globalVarCache && global.__globalVarCache.hasOwnProperty(k)) {
            return normalizeStorage0Value(global.__globalVarCache[k], defaultVal);
          }
          try {
            var pubRaw = sendMessage('__native_publicItem', JSON.stringify({ op: 'get', key: 'var:' + k }));
            if (typeof pubRaw === 'string' && pubRaw.length > 0) {
              global.__globalVarCache = global.__globalVarCache || {};
              global.__globalVarCache[k] = pubRaw;
              return normalizeStorage0Value(pubRaw, defaultVal);
            }
          } catch (_) {}
        }
        return getMyVar(key, defaultVal);
      };
      global.putVar = function(key, val) {
        var k = String(key || '');
        if (!k) return;
        var valStr = _toStorageJsonStr(val);
        global.__globalVarCache = global.__globalVarCache || {};
        global.__globalVarCache[k] = valStr;
        try {
          sendMessage('__native_publicItem', JSON.stringify({ op: 'set', key: 'var:' + k, value: valStr }));
        } catch (_) {}
      };
      global.setVar = global.putVar;
      global.clearVar = function(key) {
        var k = String(key || '');
        if (!k) return;
        if (global.__globalVarCache) delete global.__globalVarCache[k];
        try {
          sendMessage('__native_publicItem', JSON.stringify({ op: 'clear', key: 'var:' + k }));
        } catch (_) {}
        clearMyVar(key);
      };

      // 沙箱文件读写：磁盘优先（确保子口令/外部写入立即可见），兼容相对路径与内存缓存兜底
      global.readFile = function(filename) {
        if (!filename) return '';
        var pathStr = String(filename).trim();
        if (!pathStr) return '';

        try {
          var diskVal = sendMessage('__native_readFile', pathStr);
          if (typeof diskVal === 'string' && diskVal.length > 0 && diskVal.trim() !== '[object Object]') {
            return diskVal;
          }
        } catch (_) {}

        var fullKey = _scopedVarKey(pathStr);
        var rawVal = '';
        if (global.__varCache) {
          if (global.__varCache.hasOwnProperty(fullKey)) rawVal = global.__varCache[fullKey];
          else if (global.__varCache.hasOwnProperty(pathStr)) rawVal = global.__varCache[pathStr];
        }
        if (rawVal === null || rawVal === undefined) return '';
        if (typeof rawVal === 'object') {
          try { return JSON.stringify(rawVal); } catch (_) { return ''; }
        }
        var strVal = String(rawVal);
        return strVal.trim() === '[object Object]' ? '' : strVal;
      };
      global.fileToString = global.readFile;

      global.writeFile = function(filename, content) {
        if (!filename) return false;
        var pathStr = String(filename).trim();
        var text = (content === null || content === undefined)
          ? ''
          : (typeof content === 'object' ? JSON.stringify(content) : String(content));
        try {
          var ok = sendMessage('__native_writeFile', JSON.stringify({ path: pathStr, content: text }));
          return ok === true || ok === 'true' || ok === undefined;
        } catch (_) {
          return false;
        }
      };
      global.saveFile = global.writeFile;

      global.deleteFile = function(filename) {
        if (!filename) return;
        var pathStr = String(filename).trim();
        clearMyVar(pathStr);
        try { sendMessage('__native_deleteFile', pathStr); } catch (_) {}
      };

      global.fileExist = function(p) {
        if (!p) return false;
        var pathStr = String(p).trim();
        try {
          var existsOnDisk = sendMessage('__native_fileExist', pathStr);
          if (existsOnDisk === true || existsOnDisk === 'true') return true;
        } catch (_) {}

        var fullKey = _scopedVarKey(pathStr);
        if (global.__varCache) {
          var val = global.__varCache.hasOwnProperty(fullKey)
            ? global.__varCache[fullKey]
            : (global.__varCache.hasOwnProperty(pathStr) ? global.__varCache[pathStr] : undefined);
          if (val !== undefined && val !== null && val !== '') {
            if (typeof val === 'string' && val.trim() === '[object Object]') return false;
            return true;
          }
        }
        return false;
      };
      global.exist = global.fileExist;

      global.writeFileHex = function(filename, hex) {
        if (!filename || !hex) return false;
        var pathStr = String(filename).trim();
        try {
          var ok = sendMessage('__native_writeHexFile', JSON.stringify({ path: pathStr, hex: String(hex) }));
          return ok === true || ok === 'true';
        } catch (_) {
          return false;
        }
      };
      global.writeHexFile = global.writeFileHex;

      global.copyFiles = function(src, dst) {
        if (!src || !dst) return false;
        try {
          var ok = sendMessage('__native_copyFiles', JSON.stringify({ src: String(src).trim(), dst: String(dst).trim() }));
          return ok === true || ok === 'true';
        } catch (_) {
          return false;
        }
      };

      global.getPath = function(filename) {
        if (!filename) return '';
        var pathStr = String(filename).trim();
        try {
          var p = sendMessage('__native_getPath', pathStr);
          return (p !== undefined && p !== null && p !== '') ? String(p) : '';
        } catch (_) {
          return '';
        }
      };

      global.downloadFile = function(url, savePath, headers) {
        var u = String(url || '').trim();
        if (!u) return '';
        var dst = String(savePath || ('hiker://files/cache/dl_' + Date.now() + '.bin'));
        var isTextLike = /\\.(?:js|json|txt|lrc|css|html|xml)(?:[?#]|\$)/i.test(u) || /\\.(?:js|json|txt|lrc|css|html|xml)\$/i.test(dst);
        if (!isTextLike) {
          try {
            var nativeDst = sendMessage('__native_downloadFile', JSON.stringify({
              url: u,
              path: dst,
              headers: (headers && typeof headers === 'object') ? headers : {}
            }));
            return (typeof nativeDst === 'string' && nativeDst.length > 0) ? nativeDst : '';
          } catch (_) {
            return '';
          }
        }
        var content = (typeof global.fetch === 'function') ? global.fetch(u, headers ? { headers: headers } : {}) : '';
        if (content) {
          if (typeof global.writeFile === 'function') {
            try { global.writeFile(dst, String(content)); } catch (_) {}
          }
          try {
            sendMessage('__native_writeFile', JSON.stringify({ path: dst, content: String(content) }));
          } catch (_) {}
        }
        return dst;
      };

      global.requireDownload = function(url, savePath, headers) {
        var dst = String(savePath || '');
        if (/xmljson\\.dex(?:[?#]|\$)/i.test(String(url || '')) || /xmljson\\.dex\$/i.test(dst)) {
          return dst || 'hiker://files/cache/xmljson.dex';
        }
        if (dst && typeof global.fileExist === 'function' && global.fileExist(dst)) {
          return dst;
        }
        return global.downloadFile(url, savePath, headers);
      };

      // 严格遵循零内置代码铁律：config 初始化为纯净白盒对象，完全由外部规则通过 initConfig 注入
      global.config = global.config && typeof global.config === 'object' ? global.config : {};
      global.initConfig = function(obj) {
        if (obj && typeof obj === 'object') {
          for (var k in obj) {
            if (obj.hasOwnProperty(k)) global.config[k] = obj[k];
          }
          try {
            sendMessage('__native_initConfig', JSON.stringify(global.config));
          } catch (_) {}
        }
        return global.config;
      };

      // 海阔视界选择主页源插件：在无外部原生插件环境下默认优雅降级为'原生组件'
      var _origGetItem = getItem;
      getItem = function(key, defVal) {
        if (key === '选择主页源插件') {
          var real = _origGetItem(key, '');
          return (real && String(real).trim().length > 0) ? real : '原生组件';
        }
        return _origGetItem(key, defVal);
      };
      global.getItem = getItem;
      window.getItem = getItem;

      // 挂载至全局 window 对象
      window.toast = global.toast;
      window.log = global.log;
      window.getMyVar = global.getMyVar;
      window.putMyVar = global.putMyVar;
      window.clearMyVar = global.clearMyVar;
      window.getItem = global.getItem;
      window.setItem = global.setItem;
      window.clearItem = global.clearItem;
      window.storage0 = global.storage0;
      window.storage = global.storage;
      window.getVar = global.getVar;
      window.putVar = global.putVar;
      window.setVar = global.setVar;
      window.clearVar = global.clearVar;
      window.readFile = global.readFile;
      window.fileToString = global.fileToString;
      window.writeFile = global.writeFile;
      window.saveFile = global.saveFile;
      window.deleteFile = global.deleteFile;
      window.fileExist = global.fileExist;
      window.exist = global.exist;
      window.writeFileHex = global.writeFileHex;
      window.writeHexFile = global.writeHexFile;
      window.copyFiles = global.copyFiles;
      window.getPath = global.getPath;
      window.downloadFile = global.downloadFile;
      window.requireDownload = global.requireDownload;
      window.config = global.config;
      window.initConfig = global.initConfig;
    ''';
  }
}
