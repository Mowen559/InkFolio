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

      function normalizeStorage0Value(value, fallback) {
        if (value === null || value === undefined) return fallback;
        if (typeof value === 'object') return value;
        if (typeof value !== 'string') return value;
        var trimmed = value.trim();
        if ((trimmed.startsWith('[') && trimmed.endsWith(']')) ||
            (trimmed.startsWith('{') && trimmed.endsWith('}'))) {
          try {
            var parsed = JSON.parse(value);
            return (parsed && typeof parsed === 'object') ? parsed : value;
          } catch (_) {
            return value;
          }
        }
        return value;
      }

      function _scopedVarKey(key) {
        var k = String(key || '');
        var prefix = (typeof MY_RULE === 'object' && MY_RULE && MY_RULE.title) ? (MY_RULE.title + '@') : '';
        if (prefix && k.indexOf(prefix) === 0) return k;
        return prefix + k;
      }

      function getMyVar(key, defaultVal) {
        var fullKey = _scopedVarKey(key);
        var rawVal;
        var found = false;
        if (global.__varCache) {
          if (global.__varCache.hasOwnProperty(fullKey)) {
            rawVal = global.__varCache[fullKey];
            found = true;
          } else if (global.__varCache.hasOwnProperty(key)) {
            rawVal = global.__varCache[key];
            found = true;
          }
        }
        if (!found && typeof key === 'string' &&
            (key.indexOf('hiker://files/') === 0 || key.indexOf('file://') === 0) &&
            typeof global.readFile === 'function') {
          try {
            var diskContent = sendMessage('__native_readFile', key.trim());
            if (typeof diskContent === 'string' && diskContent.length > 0 && diskContent.trim() !== '[object Object]') {
              return normalizeStorage0Value(diskContent, defaultVal);
            }
          } catch (_) {}
        }
        if (!found && fullKey) {
          try {
            var nativeRaw = sendMessage('__native_getMyVar', JSON.stringify({ key: fullKey, rawKey: String(key || '') }));
            if (typeof nativeRaw === 'string' && nativeRaw.length > 0) {
              var nativeParsed = JSON.parse(nativeRaw);
              if (nativeParsed && nativeParsed.found) {
                global.__varCache = global.__varCache || {};
                global.__varCache[fullKey] = nativeParsed.value;
                return normalizeStorage0Value(nativeParsed.value, defaultVal);
              }
            }
          } catch (_) {}
        }
        return normalizeStorage0Value(found ? rawVal : (defaultVal !== undefined ? defaultVal : ''), defaultVal);
      }

      function putMyVar(key, val) {
        var fullKey = _scopedVarKey(key);
        var valToStore = (val !== undefined && val !== null) ? val : '';
        var valStr = (typeof valToStore === 'object') ? JSON.stringify(valToStore) : String(valToStore);
        global.__varCache = global.__varCache || {};
        global.__varCache[fullKey] = valToStore;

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

      var storage0 = {
        getMyVar: function(key, def) { return getMyVar(key, def); },
        putMyVar: function(key, val) { return putMyVar(key, val); },
        clearMyVar: function(key) { return clearMyVar(key); },
        getItem: function(key, def) { return getItem(key, def); },
        setItem: function(key, val) { return setItem(key, val); },
        clearItem: function(key) { return clearItem(key); },
        deleteItem: function(key) { return clearItem(key); },
        hasItem: function(key) { return _hasStorageItem(key); },
        get: function(key, def) { return getItem(key, def); },
        put: function(key, val) { return setItem(key, val); }
      };

      global.getMyVar = getMyVar;
      global.putMyVar = putMyVar;
      global.clearMyVar = clearMyVar;
      global.getItem = getItem;
      global.setItem = setItem;
      global.clearItem = clearItem;
      global.storage0 = storage0;
      global.storage = storage0;
      global.getVar = function(key, defaultVal) { return getMyVar(key, defaultVal); };
      global.putVar = function(key, val) { putMyVar(key, val); };
      global.setVar = function(key, val) { putMyVar(key, val); };
      global.clearVar = function(key) { clearMyVar(key); };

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
            if (typeof nativeDst === 'string' && nativeDst.length > 0) return nativeDst;
          } catch (_) {}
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
