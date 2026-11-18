/// 海阔视界持久化存储、Java/Android 模拟与云口令垫片脚本生成器 (HikerEnvStorageScript)
///
/// 专职负责：
/// 1. toast / log 交互提示；
/// 2. storage0 与 storage 容灾与数据归一化；
/// 3. putVar / getVar / clearVar 管道与大尺寸 Chunk 分片；
/// 4. java.lang.Thread.sleep / android.content.Context 等平台类模拟；
/// 5. Base64 编解码与常用加解密/URL 构造函数；
/// 6. readFile / writeFile / fileExist 文件沙箱操作；
/// 7. parsePaste 云口令（cmd.im, pasteme, textdb 等）在线解析；
/// 8. 复杂小程序一级入口（如聚阅脱机自治）。
class HikerEnvStorageScript {
  /// 生成存储与运行时模拟垫片脚本
  static String build() {
    return '''

      // 提示消息

      function toast(msg) {

        sendMessage('__native_toast', String(msg));

      }

      // 日志输出

      function log(msg) {

        sendMessage('__native_log', typeof msg === 'object' ? JSON.stringify(msg) : String(msg));

      }

      // 100% 对齐 PC 端 storage0 反序列化与容灾规范 (保证 Array / Object 原生形态还原)

      function normalizeStorage0Value(value, fallback) {

        if (value === null || value === undefined) return fallback;

        if (typeof value === 'object') return value;

        if (typeof value !== 'string') return value;

        var trimmed = value.trim();

        if ((trimmed.startsWith('[') && trimmed.endsWith(']')) || (trimmed.startsWith('{') && trimmed.endsWith('}'))) {

          try {

            var parsed = JSON.parse(value);

            return (parsed && typeof parsed === 'object') ? parsed : value;

          } catch (_) {

            return value;

          }

        }

        return value;

      }

      // 变量存取 (同步缓存 + 异步入库)

      function getMyVar(key, defaultVal) {

        var fullKey = MY_RULE.title + "@" + key;

        var rawVal = defaultVal !== undefined ? defaultVal : "";

        if (global.__varCache) {

          if (global.__varCache.hasOwnProperty(fullKey)) rawVal = global.__varCache[fullKey];

          else if (global.__varCache.hasOwnProperty(key)) rawVal = global.__varCache[key];

        }

        return normalizeStorage0Value(rawVal, defaultVal);

      }

      function putMyVar(key, val) {

        var fullKey = MY_RULE.title + "@" + key;

        var valToStore = (val !== undefined && val !== null) ? val : '';

        var valStr = (typeof valToStore === 'object') ? JSON.stringify(valToStore) : String(valToStore);

        global.__varCache = global.__varCache || {};

        global.__varCache[fullKey] = valToStore;

        global.__varCache[key] = valToStore;

        // 严格控制单条消息尺寸在 16KB 以内，杜绝 QuickJS 底层 C 管道缓冲区溢出崩溃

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

        var fullKey = MY_RULE.title + "@" + key;

        if (global.__varCache) {

          delete global.__varCache[fullKey];

          delete global.__varCache[key];

        }

        sendMessage('__native_clearMyVar', JSON.stringify({ key: fullKey }));

      }

      // 海阔视界配置项与全局变量通用别名

      function getItem(key, defaultVal) { return getMyVar(key, defaultVal); }

      function setItem(key, val) { putMyVar(key, val); }

      function clearItem(key) { clearMyVar(key); }

      // 海阔视界持久化存储对象 storage0 与 storage 全局挂载 (轻云听书等海量规则必备)

      var storage0 = {

        getMyVar: function(key, def) { return getMyVar(key, def); },

        putMyVar: function(key, val) { return putMyVar(key, val); },

        clearMyVar: function(key) { return clearMyVar(key); },

        getItem: function(key, def) { return getItem(key, def); },

        setItem: function(key, val) { return setItem(key, val); },

        clearItem: function(key) { return clearItem(key); },

        deleteItem: function(key) { return clearItem(key); },

        get: function(key, def) { return getItem(key, def); },

        put: function(key, val) { return setItem(key, val); }

      };

      global.storage0 = storage0;

      global.storage = storage0;

      // Java 核心类模拟与并发休眠守护 (消灭规则恶性死循环与崩溃)

      if (typeof global.java === 'undefined') {

        global.java = {

          lang: {

            Thread: {},

            System: { currentTimeMillis: function() { return Date.now(); } },

            String: String,

            Integer: Number,

            Long: Number,

            Boolean: Boolean

          },

          util: { Date: Date }

        };

      }

      if (!global.java.lang) global.java.lang = {};

      if (!global.java.lang.Thread) global.java.lang.Thread = {};

      global.java.lang.Thread.sleep = function(ms) {

        // 限制 sleep 耗时，防止规则中的恶性 20 秒倒计时死循环卡死 UI 线程，直接返回放行

        return;

      };

      global.java.lang.Thread.currentThread = function() {

        return {

          getName: function() { return 'main'; },

          getId: function() { return 1; },

          isInterrupted: function() { return false; },

          interrupt: function() {}

        };

      };

      if (typeof global.Packages === 'undefined') {

        global.Packages = { java: global.java };

      }

      global.Thread = global.java.lang.Thread;

      // Android 基础类模拟与跨平台安全垫片
      if (typeof global.android === 'undefined') {
        global.android = {
          content: { Context: {} },
          os: {
            Build: {
              VERSION: { SDK_INT: 34 },
              VERSION_CODES: { O: 26, P: 28, Q: 29, R: 30, S: 31, T: 33, U: 34 }
            }
          },
          widget: {},
          app: {},
          view: { View: function() {} }
        };
      }
      if (!global.android.os) {
        global.android.os = {};
      }
      if (!global.android.os.Build) {
        global.android.os.Build = {
          VERSION: { SDK_INT: 34 },
          VERSION_CODES: { O: 26, P: 28, Q: 29, R: 30, S: 31, T: 33, U: 34 }
        };
      }
      global.JavaAdapter = global.JavaAdapter || function() {
        var obj = {};
        for (var i = 1; i < arguments.length; i++) {
          if (arguments[i] && typeof arguments[i] === 'object') {
            Object.assign(obj, arguments[i]);
          }
        }
        return obj;
      };

      // Base64 编解码与常用加密、URL 算法

      function _b64Encode(str) {

        if (str === null || str === undefined) return '';

        str = String(str);

        var b64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';

        var output = '';

        var chr1, chr2, chr3, enc1, enc2, enc3, enc4;

        var i = 0;

        var utf8Str = unescape(encodeURIComponent(str));

        while (i < utf8Str.length) {

          chr1 = utf8Str.charCodeAt(i++);

          chr2 = utf8Str.charCodeAt(i++);

          chr3 = utf8Str.charCodeAt(i++);

          enc1 = chr1 >> 2;

          enc2 = ((chr1 & 3) << 4) | (chr2 >> 4);

          enc3 = ((chr2 & 15) << 2) | (chr3 >> 6);

          enc4 = chr3 & 63;

          if (isNaN(chr2)) {

            enc3 = enc4 = 64;

          } else if (isNaN(chr3)) {

            enc4 = 64;

          }

          output = output + b64Chars.charAt(enc1) + b64Chars.charAt(enc2) + b64Chars.charAt(enc3) + b64Chars.charAt(enc4);

        }

        return output;

      }

      function _b64Decode(str) {

        if (!str) return '';

        str = String(str).replace(/[^A-Za-z0-9+/=]/g, '');

        var b64Chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';

        var output = '';

        var chr1, chr2, chr3;

        var enc1, enc2, enc3, enc4;

        var i = 0;

        while (i < str.length) {

          enc1 = b64Chars.indexOf(str.charAt(i++));

          enc2 = b64Chars.indexOf(str.charAt(i++));

          enc3 = b64Chars.indexOf(str.charAt(i++));

          enc4 = b64Chars.indexOf(str.charAt(i++));

          chr1 = (enc1 << 2) | (enc2 >> 4);

          chr2 = ((enc2 & 15) << 4) | (enc3 >> 2);

          chr3 = ((enc3 & 3) << 6) | enc4;

          output += String.fromCharCode(chr1);

          if (enc3 != 64) output += String.fromCharCode(chr2);

          if (enc4 != 64) output += String.fromCharCode(chr3);

        }

        try {

          return decodeURIComponent(escape(output));

        } catch (_) {

          return output;

        }

      }

      global.base64Encode = _b64Encode;

      global.toBase64 = _b64Encode;

      global.base64 = _b64Encode;

      global.base64Decode = _b64Decode;

      global.fromBase64 = _b64Decode;

      global.urlEncode = function(s) { return encodeURIComponent(String(s || '')); };

      global.urlDecode = function(s) { try { return decodeURIComponent(String(s || '')); } catch(_) { return String(s || ''); } };

      global.buildUrl = function(url, obj) {

        var res = url || '';

        if (obj && typeof obj === 'object') {

          var params = [];

          for (var key in obj) {

            if (obj.hasOwnProperty(key)) {

              params.push(encodeURIComponent(key) + '=' + encodeURIComponent(String(obj[key] || '')));

            }

          }

          var qs = params.join('&');

          if (qs) {

            var hashIdx = res.indexOf('#');

            if (hashIdx !== -1) {

              var beforeHash = res.slice(0, hashIdx);

              var hashPart = res.slice(hashIdx);

              res = beforeHash + (beforeHash.indexOf('?') !== -1 ? '&' : '?') + qs + hashPart;

            } else {

              res += (res.indexOf('?') !== -1 ? '&' : '?') + qs;

            }

          }

        }

        return res;

      };

      global.getVar = function(key, defaultVal) { return getMyVar(key, defaultVal); };

      global.putVar = function(key, val) { putMyVar(key, val); };

      global.setVar = function(key, val) { putMyVar(key, val); };

      global.clearVar = function(key) { clearMyVar(key); };

      global.readFile = function(filename) {

        if (!filename) return '';

        var fullKey = MY_RULE.title + "@" + filename;

        var rawVal = '';

        if (global.__varCache) {

          if (global.__varCache.hasOwnProperty(fullKey)) rawVal = global.__varCache[fullKey];

          else if (global.__varCache.hasOwnProperty(filename)) rawVal = global.__varCache[filename];

        }

        if ((rawVal === null || rawVal === undefined || rawVal === '') && (String(filename).indexOf('hiker://files/') === 0 || String(filename).indexOf('file://') === 0)) {

          try {

            var diskVal = sendMessage('__native_readFile', String(filename));

            if (typeof diskVal === 'string' && diskVal.length > 0) return diskVal;

          } catch(_) {}

        }

        if (rawVal === null || rawVal === undefined) return '';

        if (typeof rawVal === 'object') {

          try { return JSON.stringify(rawVal); } catch(_) { return ''; }

        }

        var strVal = String(rawVal);

        // 自动防御被 [object Object] 污染的损坏缓存

        if (strVal.indexOf('[object Object]') !== -1) {

          return '';

        }

        return strVal;

      };

      global.fileToString = global.readFile;

      global.writeFile = function(filename, content) {

        putMyVar(filename, content);

        if (filename) {

          try {

            var text = (content === null || content === undefined)

              ? ''

              : (typeof content === 'object' ? JSON.stringify(content) : String(content));

            sendMessage('__native_writeFile', JSON.stringify({ path: String(filename), content: text }));

          } catch(_) {}

        }

      };

      global.saveFile = global.writeFile;

      global.deleteFile = function(filename) {

        clearMyVar(filename);

        if (filename) {

          try { sendMessage('__native_deleteFile', String(filename)); } catch(_) {}

        }

      };

      // 海阔视界文件探测与存在性检查

      global.fileExist = function(p) {

        if (!p) return false;

        var fullKey = MY_RULE.title + "@" + p;

        if (global.__varCache) {

          var val = global.__varCache.hasOwnProperty(fullKey) ? global.__varCache[fullKey] : (global.__varCache.hasOwnProperty(p) ? global.__varCache[p] : undefined);

          if (val !== undefined && val !== null && val !== '') {

            if (typeof val === 'string' && val.indexOf('[object Object]') !== -1) return false;

            return true;

          }

        }

        try {

          var existsOnDisk = sendMessage('__native_fileExist', String(p));

          if (existsOnDisk === true || existsOnDisk === 'true') return true;

        } catch(_) {}

        return false;

      };

      global.exist = global.fileExist;

      // 海阔视界配置项与全局 config (聚阅及复杂小程序通用中枢)

      var defaultJuDep = 'https://cnb.cool/src48597962/Juyue/-/git/raw/master/SrcJu.js';

      global.config = {

        依赖: defaultJuDep,

        聚阅: defaultJuDep

      };

      global.initConfig = function(obj) {

        if (obj && typeof obj === 'object') {

          for (var k in obj) {

            if (obj.hasOwnProperty(k)) {

              global.config[k] = obj[k];

            }

          }

        }

        return global.config;

      };

      // 剪贴板与云口令解析 (100% 对齐 Android 原生 JSEngine.java parsePaste 契约，拉取云端原始 Base64 载荷)

      global.parsePaste = function(url) {
        url = String(url || '').trim();
        try {
          // 1. cmd.im (云5oooole / cmd.im)
          if (url.indexOf('云5') !== -1 || url.indexOf('cmd.im') !== -1) {
            var parts5 = url.split('/');
            var codeId5 = parts5[parts5.length - 1];
            var html = global.fetch('https://cmd.im/' + codeId5);
            if (html) {
              var pIdx = html.indexOf('<pre');
              if (pIdx !== -1) {
                var start = html.indexOf('>', pIdx) + 1;
                var end = html.indexOf('</pre>', start);
                if (start > 0 && end > start) return html.substring(start, end).trim();
              }
              return html.trim();
            }
          }
          // 2. PasteMe (云6oooole / pasteme.tyrantg.com)
          if (url.indexOf('云6') !== -1 || url.indexOf('pasteme') !== -1) {
            var parts6 = url.split('/');
            var codeParam = parts6[parts6.length - 1];
            var resp = global.fetch('https://pasteme.tyrantg.com/api/getContent/' + codeParam);
            if (resp) {
              try {
                var j = JSON.parse(resp);
                if (j && j.data) return String(j.data).trim();
              } catch (_) {}
            }
          }
          // 3. NetCut / TextDB (云2oooole / textdb.online / netcut.cn)
          if (url.indexOf('云2') !== -1 || url.indexOf('textdb') !== -1 || url.indexOf('netcut') !== -1) {
            var parts2 = url.split('/');
            var codeId2 = parts2[parts2.length - 1];
            var tdb = global.fetch('https://textdb.online/' + codeId2);
            if (tdb && tdb.length > 5) return tdb.trim();
            var netcut = global.fetch('https://netcut.cn/api/note/data/?note_id=' + codeId2);
            if (netcut) {
              try {
                var jn = JSON.parse(netcut);
                if (jn && jn.data && jn.data.note_content) return String(jn.data.note_content).trim();
              } catch (_) {}
            }
          }
        } catch(e) {}
        return String(url || '');
      };

      // 聚阅等顶级复杂小程序一级入口安全兜底与脱机自治

      if (typeof global.yiji === 'undefined') {

        global.yiji = function() {

          if (typeof \$.require === 'function') {

            try {

              var m = \$.require('jiekou');

              if (m && typeof m['一级'] === 'function') return m['一级']();

              if (m && typeof m.yiji === 'function') return m.yiji();

            } catch(_) {}

          }

          // 当脱机或远程依赖未载入时，提供符合聚阅原生视觉体系的初始/脱机书架条目

          return [

            {

              title: "““””<b><font color='#33CC99'>聚阅√</font></b> · 小说聚合中心",

              desc: "优质全本小说 · 正版源极速聚合",

              col_type: "pic_1_card",

              url: "hiker://empty"

            },

            {

              title: "““””📚 本地书架",

              col_type: "flex_button",

              url: "hiker://page/bookshelf"

            },

            {

              title: "““””🔍 全网搜书",

              col_type: "flex_button",

              url: "hiker://page/sousuopage"

            },

            {

              title: "““””⚙️ 规则设置",

              col_type: "flex_button",

              url: "hiker://page/config"

            },

            {

              title: "—— 暂无正在阅读的在线书籍，点击搜书开启阅读 ——",

              col_type: "text_center_1",

              url: "hiker://empty"

            }

          ];

        };

      }

    ''';
  }
}
