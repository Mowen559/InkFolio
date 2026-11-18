import '../hiker_js_shims.dart';

/// 海阔视界基础运行时环境与微内核脚本构建器 (HikerSandboxKernel)
///
/// 专职负责：
/// 1. 生成 QuickJS 运行时首帧微内核不可破坏全局对象；
/// 2. 组装 MY_RULE, MY_URL, MY_PAGE, MY_PARAMS 核心环境变量脚本。
class HikerSandboxKernel {
  /// 生成首屏微内核垫片脚本
  static String buildMicroKernelScript() {
    return '''

      var global = (typeof globalThis !== 'undefined') ? globalThis : this;

      var window = global;

      if (typeof globalThis !== 'undefined') {

        globalThis.global = globalThis;

        globalThis.window = globalThis;

        globalThis.\$ = globalThis.\$ || {};

      }

      global.global = global;

      global.window = global;

      // 0. QuickJS BigInt 原生垫片 (防御 QuickJS bignum 未开启导致 HikerCoreShim 挂载异常)

      if (typeof BigInt === 'undefined') {

        global.BigInt = function(v) {

          if (typeof v === 'string') {

            var n = parseInt(v, 10);

            return isNaN(n) ? 0 : n;

          }

          return Math.floor(Number(v) || 0);

        };

      }

      global.getCryptoJS = global.getCryptoJS || function() { return "/* ready */"; };

      window.getCryptoJS = global.getCryptoJS;

      // 全局 JSON.parse 鲁棒性加固 (防空字符串、null/undefined 引发 SyntaxError: unexpected end of input)
      var NativeJSONParse = global.JSON.parse;
      global.JSON.parse = function(text, reviver) {
        if (text === null || text === undefined) return {};
        if (typeof text === 'object') return text;
        if (typeof text === 'string') {
          var cleaned = text.replace(/^[\uFEFF\u200B-\u200D]+/, '').trim();
          if (cleaned === '' || cleaned === 'null' || cleaned === 'undefined') return {};
          try {
            return NativeJSONParse.call(global.JSON, cleaned, reviver);
          } catch (err) {
            if (cleaned.charAt(0) === '[') return [];
            return {};
          }
        }
        try {
          return NativeJSONParse.call(global.JSON, text, reviver);
        } catch (_) {
          return {};
        }
      };

      // 100% 对齐 PC 端 Function 构造器兼容性 (海阔视界 ES6 对象方法简写与形参重复声明自愈)

      var NativeFunction = global.Function;

      var CompatibleFunction = function() {

        var args = Array.prototype.slice.call(arguments);

        var bodyIndex = args.length - 1;

        if (bodyIndex >= 0 && typeof args[bodyIndex] === 'string') {

          var method = args[bodyIndex].match(/^\\s*[A-Za-z_\$][\\w\$]*\\s*\\([^)]*\\)\\s*\\{([\\s\\S]*)\\}\\s*\$/);

          if (method && method.index !== -1) args[bodyIndex] = method[1];

          for (var p = 0; p < bodyIndex; p++) {

            var param = args[p];

            if (typeof param !== 'string' || !/^[A-Za-z_\$][\\w\$]*\$/.test(param)) continue;

            var decl = new RegExp('\\\\b(?:let|const|var)\\\\s+' + param + '\\\\s*=', 'g');

            args[bodyIndex] = args[bodyIndex].replace(decl, param + ' =');

          }

        }

        try {

          return NativeFunction.apply(this, args);

        } catch (error) {

          var body = bodyIndex >= 0 ? args[bodyIndex] : '';

          var isSyntax = error instanceof SyntaxError || (error && error.name === 'SyntaxError');

          if (!isSyntax || typeof body !== 'string' || !body.trim().endsWith('}')) throw error;

          args[bodyIndex] = body.trim().slice(0, -1);

          return NativeFunction.apply(this, args);

        }

      };

      CompatibleFunction.prototype = NativeFunction.prototype;

      global.Function = CompatibleFunction;

      if (typeof globalThis !== 'undefined') globalThis.Function = CompatibleFunction;

      (function() {

        var origToString = Function.prototype.toString;

        Function.prototype.toString = function() {

          var s = origToString.call(this);

          if (typeof s === 'string') {

            var openParenIdx = s.indexOf('(');

            if (openParenIdx > 0) {

              var name = s.substring(0, openParenIdx).trim();

              if (name && !name.startsWith('function') && !name.startsWith('async') && name.indexOf(' ') === -1) {

                s = 'function ' + s;

              }

            }

            if (!s.endsWith(String.fromCharCode(10))) {

              s = s + String.fromCharCode(10);

            }

          }

          return s;

        };

      })();

      // 海阔安全字符串回退 (防止规则直接对 storage0.getItem 返回的空值或字符串调用数组迭代方法)

      if (typeof String.prototype.splice !== 'function') {

        String.prototype.splice = function() { return []; };

      }

      if (typeof String.prototype.unshift !== 'function') {

        String.prototype.unshift = function() { return 0; };

      }

      if (typeof String.prototype.forEach !== 'function') {

        String.prototype.forEach = function() {};

      }

      if (typeof String.prototype.map !== 'function') {

        String.prototype.map = function() { return []; };

      }

      if (typeof String.prototype.filter !== 'function') {

        String.prototype.filter = function() { return []; };

      }

      // ES2022+ 垫片 (防御 QuickJS 引擎未实现 Array.prototype.at / String.prototype.at 导致现代规则报错)

      if (typeof Array.prototype.at !== 'function') {

        Array.prototype.at = function(n) {

          n = Math.trunc(n) || 0;

          if (n < 0) n += this.length;

          if (n < 0 || n >= this.length) return undefined;

          return this[n];

        };

      }

      if (typeof String.prototype.at !== 'function') {

        String.prototype.at = function(n) {

          n = Math.trunc(n) || 0;

          if (n < 0) n += this.length;

          if (n < 0 || n >= this.length) return undefined;

          return this.charAt(n);

        };

      }

      if (typeof Array.prototype.findLast !== 'function') {

        Array.prototype.findLast = function(predicate, thisArg) {

          for (var i = this.length - 1; i >= 0; i--) {

            if (predicate.call(thisArg, this[i], i, this)) return this[i];

          }

          return undefined;

        };

      }

      if (typeof Array.prototype.findLastIndex !== 'function') {

        Array.prototype.findLastIndex = function(predicate, thisArg) {

          for (var i = this.length - 1; i >= 0; i--) {

            if (predicate.call(thisArg, this[i], i, this)) return i;

          }

          return -1;

        };

      }

      if (typeof Object.hasOwn !== 'function') {

        Object.hasOwn = function(obj, prop) {

          return Object.prototype.hasOwnProperty.call(obj, prop);

        };

      }

      global.__pageParams = global.__pageParams || {};

      global.setPageParams = global.setPageParams || function(params) {

        try {

          var p = params;

          if (typeof p === 'string') {

            try { p = JSON.parse(p); } catch(_) {}

          }

          if (p && typeof p === 'object') {

            global.__pageParams = Object.assign(global.__pageParams || {}, p);

            if (typeof MY_PARAMS === 'object' && MY_PARAMS !== null) {

              Object.assign(MY_PARAMS, p);

            }

            if (typeof global.MY_PARAMS === 'object' && global.MY_PARAMS !== null) {

              Object.assign(global.MY_PARAMS, p);

            }

          } else {

            global.__pageParams = p;

          }

          var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);

          if (typeof send === 'function') {

            send('__native_setPageParams', JSON.stringify(global.__pageParams));

          }

        } catch(e) {}

      };

      global.getPageParams = global.getPageParams || function(key, defaultValue) {

        var p = global.__pageParams || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS : {});

        if (!key) return p;

        return (p && p[key] !== undefined) ? p[key] : defaultValue;

      };

      global.setPageTitle = global.setPageTitle || function(title) {

        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);

        if (typeof send === 'function') {

          send('__native_setPageTitle', String(title || ''));

        }

      };

      global.setPagePicUrl = global.setPagePicUrl || function(pic) {

        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);

        if (typeof send === 'function') {

          send('__native_setPagePicUrl', String(pic || ''));

        }

      };

      global.setResult = global.setResult || function(data) {

        if (!data) return;

        global.__hasSetResult = true;

        var list = [];

        if (Array.isArray(data)) list = data;

        else if (typeof data === 'object') {

          if (Array.isArray(data.data)) list = data.data;

          else if (Array.isArray(data.list)) list = data.list;

          else list = [data];

        }

        global.d = list;

        if (typeof sendMessage !== 'undefined') {

          sendMessage('__postResult', JSON.stringify(list));

        }

      };

      global.setPreResult = global.setPreResult || function(data) {
        if (!data) return;
        var list = [];
        if (Array.isArray(data)) list = data;
        else if (typeof data === 'object') {
          if (Array.isArray(data.data)) list = data.data;
          else if (Array.isArray(data.list)) list = data.list;
          else list = [data];
        }
        global.d_ = list;
        if (typeof sendMessage !== 'undefined') {
          sendMessage('__postResult', JSON.stringify(list));
        }
      };

      global.setHomeResult = global.setResult;

      global.setError = global.setError || function(err) { log('setError: ' + err); };

    ''';
  }

  /// 组装海阔视界完整环境变量与 API 原生垫片脚本
  static String buildEnvironmentScript({
    required String ruleJson,
    required String pageListJson,
    required String currentUrlJson,
    required int page,
    required String myCateJson,
    required String inputJson,
    required String keywordJson,
    required String myTypeJson,
    required int? myIndex,
    required String ruleUrlJson,
    required String defaultUaJson,
    required String myParamsJson,
    required String htmlJson,
    required String varCacheJson,
    required String preloadedUrlJson,
  }) {
    return '''

      var global = (typeof globalThis !== 'undefined') ? globalThis : this;

      var window = global;

      // 0. 安全通信通道代理 (修复 flutter_js 内部对 payload 强行 jsonDecode 触发 FormatException 的底层缺陷)

      var require = function(path, options) {

        if (global.require && global.require !== require) return global.require(path, options);

        if (global.\$ && global.\$.require) return global.\$.require(path, options);

        return function() { return []; };

      };

      global.require = require;

      var fetch = function(url, options) {
        if (global.fetch && global.fetch !== fetch) return global.fetch(url, options);
        return '';
      };

      var request = fetch;

      global.fetch = fetch;
      global.batchFetch = function(tasks, options) {
        if (!Array.isArray(tasks)) return [];
        return tasks.map(function(task, index) {
          var defaults = Array.isArray(options) ? options[index] : options;
          var descriptor = task && typeof task === 'object';
          var url = descriptor ? task.url : task;
          if (typeof url !== 'string' || !url.trim()) return '';
          return global.fetch(url, descriptor && task.options != null ? task.options : defaults);
        });
      };
      global.bf = global.batchFetch;
      global.fetchCodeByWebView = function(url, options) {
        var opts = options;
        if (typeof opts === 'string') {
          try { opts = JSON.parse(opts); } catch (_) { opts = {}; }
        }
        opts = opts && typeof opts === 'object' ? Object.assign({}, opts) : {};
        ['js', 'checkJs'].forEach(function(key) {
          if (typeof opts[key] === 'function') {
            opts[key] = '(' + opts[key].toString() + ')()';
          }
        });
        return sendMessage('__native_fetchWebView', {url: String(url || ''), options: opts}) || '';
      };
      global.fcbw = global.fetchCodeByWebView;

      global.request = fetch;
      window.fetch = fetch;
      window.request = fetch;

      var _nativeSendMessage = (typeof sendMessage !== 'undefined') ? sendMessage : function() {};

      function safeSendMessage(channel, payload) {

        var str = '';

        if (typeof payload === 'string') {

          var trimmed = payload.trim();

          if ((trimmed.startsWith('{') && trimmed.endsWith('}')) ||

              (trimmed.startsWith('[') && trimmed.endsWith(']')) ||

              (trimmed.startsWith('"') && trimmed.endsWith('"'))) {

            str = payload;

          } else {

            str = JSON.stringify(payload);

          }

        } else {

          str = JSON.stringify(payload !== undefined ? payload : '');

        }

        return _nativeSendMessage(channel, str);

      }

      sendMessage = safeSendMessage;

      global.sendMessage = safeSendMessage;

      var MY_RULE = $ruleJson;
      try {
        MY_RULE.pageList = JSON.parse($pageListJson);
      } catch (ePageList) {
        MY_RULE.pageList = [];
      }
      MY_RULE.pages = MY_RULE.pageList;
      global.MY_RULE = MY_RULE;

      var MY_URL = $currentUrlJson;

      var MY_PAGE = $page;

      var MY_CATE = $myCateJson;

      var input = $inputJson;

      var KEY = ($keywordJson && $keywordJson.length > 0) ? $keywordJson : $inputJson;
      var MY_KEYWORD = $keywordJson;
      var KEYWORD = MY_KEYWORD;
      var MY_SEARCH_PAGE = $page;

      var MY_TYPE = $myTypeJson;

      var MY_INDEX = ${myIndex ?? 'undefined'};

      var MY_HOME = $ruleUrlJson;

      var PC_UA = $defaultUaJson;

      var MOBILE_UA = $defaultUaJson;

      var UA = $defaultUaJson;

      var MY_PARAMS = $myParamsJson;

      var params = MY_PARAMS;

      global.MY_TYPE = MY_TYPE;
      window.MY_TYPE = MY_TYPE;
      global.MY_KEYWORD = MY_KEYWORD;
      global.KEYWORD = KEYWORD;
      global.MY_SEARCH_PAGE = MY_SEARCH_PAGE;
      // Match the desktop host's Hiker compatibility version.
      global.getAppVersion = function() { return 8660; };
      global.MY_URL = MY_URL;
      window.MY_URL = MY_URL;
      global.MY_PAGE = MY_PAGE;
      window.MY_PAGE = MY_PAGE;
      global.MY_CATE = MY_CATE;
      window.MY_CATE = MY_CATE;
      global.MY_INDEX = MY_INDEX;
      window.MY_INDEX = MY_INDEX;
      global.MY_POSITION = MY_INDEX === undefined ? 0 : MY_INDEX;
      global.MY_HOME = MY_HOME;
      window.MY_HOME = MY_HOME;
      global.PC_UA = PC_UA;
      window.PC_UA = PC_UA;
      global.MOBILE_UA = MOBILE_UA;
      window.MOBILE_UA = MOBILE_UA;
      global.UA = UA;
      window.UA = UA;
      global.input = input;
      window.input = input;
      global.KEY = KEY;
      window.KEY = KEY;
      global.params = params;
      window.params = params;
      global.MY_PARAMS = MY_PARAMS;
      window.MY_PARAMS = MY_PARAMS;

      global.__pageParams = Object.assign({}, MY_PARAMS, global.__pageParams || {});

      function setPageParams(newParams) {

        try {

          var p = newParams;

          if (typeof p === 'string') {

            try { p = JSON.parse(p); } catch(_) {}

          }

          if (p && typeof p === 'object') {

            global.__pageParams = Object.assign(global.__pageParams || {}, p);

            if (typeof MY_PARAMS === 'object' && MY_PARAMS !== null) {

              Object.assign(MY_PARAMS, p);

            }

            if (typeof global.MY_PARAMS === 'object' && global.MY_PARAMS !== null) {

              Object.assign(global.MY_PARAMS, p);

            }

          } else {

            global.__pageParams = p;

          }

          var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);

          if (typeof send === 'function') {

            send('__native_setPageParams', JSON.stringify(global.__pageParams));

          }

        } catch(e) {}

      }

      function getPageParams(key, defaultValue) {

        var p = global.__pageParams || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS : {});

        if (!key) return p;

        return (p && p[key] !== undefined) ? p[key] : defaultValue;

      }

      function setPageTitle(title) {

        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);

        if (typeof send === 'function') {

          send('__native_setPageTitle', String(title || ''));

        }

      }

      function setPagePicUrl(pic) {

        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);

        if (typeof send === 'function') {

          send('__native_setPagePicUrl', String(pic || ''));

        }

      }

      global.setPageParams = setPageParams;

      global.getPageParams = getPageParams;

      global.setPageTitle = setPageTitle;

      global.setPagePicUrl = setPagePicUrl;

      // 海阔视界预置核心全局变量 (html 与 d 数组)

      var html = $htmlJson;

      var d = [];

      // 预热变量内存缓存 (title@key 命名空间隔离)

      global.__varCache = $varCacheJson;

      global.__rawPagesMap = {};

      global.__preloadedUrl = $preloadedUrlJson;

      // 移动端安全活动上下文 (跨平台环境安全虚拟对象，防御 getSystemService 等调用空指针异常)

      function getCurrentActivity() {

        return {

          getSystemService: function() { return null; },

          getApplicationContext: function() { return this; }

        };

      }

      // 规则页面生命周期监听

      var _listeners = {};

      function addListener(event, fn) {

        _listeners[event] = fn;

      }

      // 海阔视界核心函数 getResCode (获取当前下载的 HTML 源码)

      function getResCode() {

        return html || '';

      }

      // 结果回传 (智能解包数组、{data: [...]}, {list: [...]} 等海阔规范格式)

      global.__hasSetResult = false;

      function setResult(data) {

        if (!data) return;

        global.__hasSetResult = true;

        var list = [];

        if (Array.isArray(data)) {

          list = data;

        } else if (typeof data === 'object') {

          if (Array.isArray(data.data)) {

            list = data.data;

          } else if (Array.isArray(data.list)) {

            list = data.list;

          } else if (data.data && typeof data.data === 'object' && Array.isArray(data.data.list)) {

            list = data.data.list;

          } else {

            list = [data];

          }

        }

        global.d = list;

        sendMessage('__postResult', JSON.stringify(list));

      }

      function setHomeResult(data) { setResult(data); }

      function setPreResult(data) {
        if (!data) return;
        var list = [];
        if (Array.isArray(data)) list = data;
        else if (typeof data === 'object') {
          if (Array.isArray(data.data)) list = data.data;
          else if (Array.isArray(data.list)) list = data.list;
          else list = [data];
        }
        global.d_ = list;
        sendMessage('__postResult', JSON.stringify(list));
      }

      global.setResult = setResult;

      global.setPreResult = setPreResult;

      global.setHomeResult = setHomeResult;

      // 海阔视界动态 UI DOM 局部操作 API

      global.__uiActions = [];

      function addItemBefore(targetId, items) {

        var list = Array.isArray(items) ? items : [items];

        var tid = String(targetId);

        if (Array.isArray(global.d)) {

          var idx = -1;

          for (var i = 0; i < global.d.length; i++) {

            var it = global.d[i];

            if (it && (String(it.id) === tid || (it.extra && String(it.extra.id) === tid))) {

              idx = i;

              break;

            }

          }

          if (idx >= 0) {

            global.d.splice.apply(global.d, [idx, 0].concat(list));

          } else {

            global.d = global.d.concat(list);

          }

        }

        var payload = { action: 'addItemBefore', targetId: tid, payload: list };

        global.__uiActions.push(payload);

        sendMessage('__native_uiAction', JSON.stringify(payload));

      }

      function addItemAfter(targetId, items) {

        var list = Array.isArray(items) ? items : [items];

        var tid = String(targetId);

        if (Array.isArray(global.d)) {

          var idx = -1;

          for (var i = 0; i < global.d.length; i++) {

            var it = global.d[i];

            if (it && (String(it.id) === tid || (it.extra && String(it.extra.id) === tid))) {

              idx = i;

              break;

            }

          }

          if (idx >= 0) {

            global.d.splice.apply(global.d, [idx + 1, 0].concat(list));

          } else {

            global.d = global.d.concat(list);

          }

        }

        var payload = { action: 'addItemAfter', targetId: tid, payload: list };

        global.__uiActions.push(payload);

        sendMessage('__native_uiAction', JSON.stringify(payload));

      }

      function updateItem(targetId, item) {

        var tid = String(targetId);

        if (Array.isArray(global.d)) {

          for (var i = 0; i < global.d.length; i++) {

            var it = global.d[i];

            if (it && (String(it.id) === tid || (it.extra && String(it.extra.id) === tid))) {

              for (var k in item) {

                if (k === 'extra' && typeof item.extra === 'object') {

                  it.extra = Object.assign({}, it.extra || {}, item.extra);

                } else {

                  it[k] = item[k];

                }

              }

              break;

            }

          }

        }

        var payload = { action: 'updateItem', targetId: tid, payload: item };

        global.__uiActions.push(payload);

        sendMessage('__native_uiAction', JSON.stringify(payload));

      }

      function deleteItem(targetId) {

        var tid = String(targetId);

        if (Array.isArray(global.d)) {

          global.d = global.d.filter(function(it) {

            return !(it && (String(it.id) === tid || (it.extra && String(it.extra.id) === tid)));

          });

        }

        var payload = { action: 'deleteItem', targetId: tid };

        global.__uiActions.push(payload);

        sendMessage('__native_uiAction', JSON.stringify(payload));

      }

      function deleteItemByCls(cls) {

        var targetCls = String(cls);

        if (Array.isArray(global.d)) {

          global.d = global.d.filter(function(it) {

            var itemCls = (it && it.extra && it.extra.cls) ? String(it.extra.cls) : '';

            return !(itemCls === targetCls || itemCls.split(' ').indexOf(targetCls) >= 0);

          });

        }

        var payload = { action: 'deleteItemByCls', cls: targetCls };

        global.__uiActions.push(payload);

        sendMessage('__native_uiAction', JSON.stringify(payload));

      }

      global.addItemBefore = addItemBefore;

      global.addItemAfter = addItemAfter;

      global.updateItem = updateItem;

      global.deleteItem = deleteItem;

      global.deleteItemByCls = deleteItemByCls;

      global.addItem = addItemAfter;

      // 海阔视界动态项查找与搜索辅助 (云盘君及海量规则必备)

      function findItem(targetId) {

        if (Array.isArray(global.d)) {

          for (var i = 0; i < global.d.length; i++) {

            var it = global.d[i];

            if (it && it.extra && String(it.extra.id) === String(targetId)) return it;

            if (it && String(it.id) === String(targetId)) return it;

          }

        }

        return { extra: {} };

      }

      global.findItem = findItem;

      function searchContains(title, keyword, caseInsensitive) {

        if (!title || !keyword) return false;

        var t = String(title);

        var k = String(keyword);

        if (caseInsensitive) {

          t = t.toLowerCase();

          k = k.toLowerCase();

        }

        return t.indexOf(k) !== -1;

      }

      global.searchContains = searchContains;

      // 任务并发批量执行器 batchExecute (100% 对齐海阔原生多源并发契约)

      function batchExecute(tasks, listener) {

        var queue = Array.isArray(tasks) ? tasks.slice(0, 500) : [];

        var stop = false;

        var listenerFunc = typeof listener === 'function' ? listener : (listener && listener.func);

        var listenerParam = (listener && listener.param) || { i: 0, all: queue.length };

        if (typeof listenerParam === 'object' && listenerParam !== null) {

          if (!listenerParam.hasOwnProperty('i')) listenerParam.i = 0;

          if (!listenerParam.hasOwnProperty('all')) listenerParam.all = queue.length;

        }

        for (var i = 0; i < queue.length && !stop; i++) {

          var task = queue[i];

          var result = null;

          var error = null;

          try {

            result = task && typeof task.func === 'function' ? task.func(task.param) : null;

          } catch(err) {

            error = err;

          }

          try {

            if (typeof listenerFunc === 'function') {

              var safeResult = error ? null : (result !== undefined ? result : null);

              var listenerRes = listenerFunc(listenerParam, (task && task.id) || '', error, safeResult);

              if (listenerRes === 'break') stop = true;

            }

          } catch(_) {}

        }

      }

      global.batchExecute = batchExecute;

      global.be = batchExecute;

      global.syncExecute = batchExecute;

      // 增强 Function.prototype.toString 兼容 Rhino / 旧版 V8 元编程 (云盘君及海阔正则剥离函数签名必备)

      (function() {

        var origToString = Function.prototype.toString;

        Function.prototype.toString = function() {

          var s = origToString.call(this);

          if (typeof s === 'string') {

            var openParenIdx = s.indexOf('(');

            if (openParenIdx > 0) {

              var name = s.substring(0, openParenIdx).trim();

              if (name && !name.startsWith('function') && !name.startsWith('async') && name.indexOf(' ') === -1) {

                s = 'function ' + s;

              }

            }

            if (!s.endsWith(String.fromCharCode(10))) {

              s = s + String.fromCharCode(10);

            }

          }

          return s;

        };

      })();

      global.startProxyServer = function(proxyRule) {

        return "http://127.0.0.1:18000/proxy";

      };

      global.downloadFile = function(url, path, headers) { return ''; };

      global.getPath = function(path) {

        var p = String(path || '');

        if (!p) return '';

        if (p.indexOf('hiker://files/') === 0 || p.indexOf('file://') !== 0) {

          try {

            var resolved = sendMessage('__native_getPath', p);

            if (typeof resolved === 'string' && resolved.length > 0) return resolved;

          } catch(_) {}

        }

        return p;

      };

      function showLoading(text) {

        sendMessage('__native_showLoading', String(text || '正在加载...'));

      }

      function hideLoading() {

        sendMessage('__native_hideLoading', '');

      }

      global.showLoading = showLoading;

      global.hideLoading = hideLoading;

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

      // String.prototype 原生 HTML 包装方法兼容垫片

      if (!String.prototype.bold) {

        String.prototype.bold = function() { return '<b>' + this + '</b>'; };

      }

      if (!String.prototype.small) {

        String.prototype.small = function() { return '<small>' + this + '</small>'; };

      }

      if (!String.prototype.fontcolor) {

        String.prototype.fontcolor = function(color) { return '<font color="' + color + '">' + this + '</font>'; };

      }

      if (!String.prototype.link) {

        String.prototype.link = function(url) { return '<a href="' + (url || '') + '">' + this + '</a>'; };

      }

      if (!String.prototype.big) {

        String.prototype.big = function() { return '<big>' + this + '</big>'; };

      }

      if (!String.prototype.italics) {

        String.prototype.italics = function() { return '<i>' + this + '</i>'; };

      }

      if (!String.prototype.strike) {

        String.prototype.strike = function() { return '<strike>' + this + '</strike>'; };

      }

      var _existingDollar = global.\$;

      // 海阔视界全功能链式 DSL 构造器 (\$ 构造器)

      function \$(arg1, arg2, arg3, arg4) {

        if (Array.isArray(arg1)) {

          return {

            options: arg1 || [],

            col_type: arg2 || 1,

            title: arg3 || '请选择',

            defaultIndex: arg4 || 0,

            select: function(callback) {

              var args = Array.prototype.slice.call(arguments, 1);

              var paramStrs = args.map(function(p) {

                return JSON.stringify(p !== undefined ? p : null);

              }).join(',');

              var optsStr = this.options.join(',');

              var titleStr = encodeURIComponent(this.title);

              var cbStr = callback ? '(' + callback.toString() + ')(' + paramStrs + ')' : 'input';

              return 'select://' + titleStr + '?' + optsStr + '@lazyRule=.js:' + cbStr;

            }

          };

        }

        var targetUrl = String(arg1 || '');

        var subRule = arg2;

        return {

          url: targetUrl,

          lazyRule: function() {

            var args = Array.prototype.slice.call(arguments);

            var callback = args[0];

            var callParams = args.slice(1);

            var paramStrs = callParams.map(function(p) {

              return JSON.stringify(p !== undefined ? p : null);

            }).join(',');

            var cbStr = callback ? '(' + callback.toString() + ')(' + paramStrs + ')' : 'input';

            if (subRule && typeof subRule === 'string') {

              return targetUrl + '@lazyRule=' + subRule + '.js:' + cbStr;

            }

            return targetUrl + '@lazyRule=.js:' + cbStr;

          },

          rule: function() {

            var args = Array.prototype.slice.call(arguments);

            var callback = args[0];

            var callParams = args.slice(1);

            var paramStrs = callParams.map(function(p) {

              return JSON.stringify(p !== undefined ? p : null);

            }).join(',');

            var cbStr = callback ? '(' + callback.toString() + ')(' + paramStrs + ')' : 'input';

            return targetUrl + '@rule=js:' + cbStr;

          },

          input: function(callback) {

            var args = Array.prototype.slice.call(arguments, 1);

            var paramStrs = args.map(function(p) {

              return JSON.stringify(p !== undefined ? p : null);

            }).join(',');

            var hint = encodeURIComponent(arg2 || targetUrl || '');

            var defVal = encodeURIComponent(targetUrl || '');

            var cbStr = callback ? '(' + callback.toString() + ')(' + paramStrs + ')' : 'input';

            return 'input://' + hint + '?' + defVal + '@lazyRule=.js:' + cbStr;

          },

          confirm: function(callback) {

            var args = Array.prototype.slice.call(arguments, 1);

            var paramStrs = args.map(function(p) {

              return JSON.stringify(p !== undefined ? p : null);

            }).join(',');

            var hint = encodeURIComponent(targetUrl || '');

            var cbStr = callback ? '(' + callback.toString() + ')(' + paramStrs + ')' : 'input';

            return 'confirm://' + hint + '@lazyRule=.js:' + cbStr;

          }

        };

      }

      if (_existingDollar && typeof _existingDollar === 'object') {

        for (var key in _existingDollar) {

          if (Object.prototype.hasOwnProperty.call(_existingDollar, key)) {

            \$[key] = _existingDollar[key];

          }

        }

      }

      \$.toString = function() {

        var args = Array.prototype.slice.call(arguments);

        var fn = args[0];

        if (typeof fn === 'function') {

          var passArgs = args.slice(1).map(function(a) {

            return JSON.stringify(a);

          }).join(',');

          return '(' + fn.toString() + ')(' + passArgs + ')';

        }

        return String(fn || '');

      };

      \$.exports = \$.exports || {};

      var hikerExtend = function() {
        var target = arguments[0] || {};
        var deep = false;
        var i = 1;
        if (typeof target === 'boolean') {
          deep = target;
          target = arguments[1] || {};
          i = 2;
        }
        if (i === arguments.length) {
          target = (typeof global !== 'undefined' && global['\$']) ? global['\$'] : (this || {});
          i--;
        }
        var isObject = function(item) {
          return item && typeof item === 'object' && !Array.isArray(item);
        };
        for (; i < arguments.length; i++) {
          var source = arguments[i];
          if (!source) continue;
          for (var key in source) {
            if (Object.prototype.hasOwnProperty.call(source, key)) {
              if (deep && isObject(source[key])) {
                if (!target[key] || typeof target[key] !== 'object') {
                  target[key] = Array.isArray(source[key]) ? [] : {};
                }
                hikerExtend(true, target[key], source[key]);
              } else if (source[key] !== undefined) {
                target[key] = source[key];
              }
            }
          }
        }
        return target;
      };

      var hikerType = function(obj) {
        if (obj === null) return 'null';
        if (obj === undefined) return 'undefined';
        if (Array.isArray(obj)) return 'array';
        var t = typeof obj;
        if (t === 'object') {
          if (obj instanceof Date) return 'date';
          if (obj instanceof RegExp) return 'regexp';
          if (obj instanceof Error) return 'error';
        }
        return t;
      };

      var hikerDateFormat = function(value, pattern) {
        if (!pattern || typeof pattern !== 'string') pattern = 'yyyy-MM-dd HH:mm:ss';
        if (!value) return '';
        var date = (value instanceof Date) ? value : new Date(value);
        if (isNaN(date.getTime())) {
          var num = Number(value);
          if (!isNaN(num) && num > 0) {
            date = new Date(num < 1e11 ? num * 1000 : num);
          }
        }
        if (isNaN(date.getTime())) return '';
        var pad = function(n, w) {
          w = w || 2;
          var s = String(n);
          while (s.length < w) s = '0' + s;
          return s;
        };
        var weekdays = ['日', '一', '二', '三', '四', '五', '六'];
        var tokens = {
          yyyy: pad(date.getFullYear(), 4),
          yy: pad(date.getFullYear() % 100, 2),
          MM: pad(date.getMonth() + 1, 2),
          M: String(date.getMonth() + 1),
          dd: pad(date.getDate(), 2),
          d: String(date.getDate()),
          HH: pad(date.getHours(), 2),
          H: String(date.getHours()),
          hh: pad((date.getHours() % 12) || 12, 2),
          h: String((date.getHours() % 12) || 12),
          mm: pad(date.getMinutes(), 2),
          m: String(date.getMinutes()),
          ss: pad(date.getSeconds(), 2),
          s: String(date.getSeconds()),
          SSS: pad(date.getMilliseconds(), 3),
          S: String(date.getMilliseconds()),
          q: String(Math.floor(date.getMonth() / 3) + 1),
          E: weekdays[date.getDay()]
        };
        return pattern.replace(/yyyy|SSS|yy|MM|dd|HH|hh|mm|ss|M|d|H|h|m|s|S|q|E/g, function(t) {
          return tokens[t] !== undefined ? tokens[t] : t;
        });
      };

      \$.extend = hikerExtend;
      \$.type = hikerType;
      \$.dateFormat = hikerDateFormat;
      \$.formatDate = hikerDateFormat;
      global.dateFormat = hikerDateFormat;

      \$.hiker = \$.hiker || { window: global.window || global };

      var _safeBeautify = function(code) { return String(code || ''); };

      if (!global.js_beautify) global.js_beautify = _safeBeautify;

      if (global.window && !global.window.js_beautify) global.window.js_beautify = _safeBeautify;

      if (\$.hiker && !\$.hiker.window) \$.hiker.window = global.window || global;

      if (\$.hiker.window && !\$.hiker.window.js_beautify) \$.hiker.window.js_beautify = _safeBeautify;

      global.\$ = \$;

      global.\$\$\$ = \$;

      // 海阔视界域名与主页提取核心内置 API getHome(url)

      function getHome(url) {

        var str = String(url || global.MY_URL || global.MY_HOME || '');

        var idx = str.indexOf('://');

        if (idx === -1) return '';

        var slashIdx = str.indexOf('/', idx + 3);

        if (slashIdx === -1) return str;

        return str.substring(0, slashIdx);

      }

      global.getHome = getHome;

      // 海阔视界原生移动端通信桥梁 fy_bridge_app 兼容沙箱

      global.fy_bridge_app = global.fy_bridge_app || {

        open: function(jsonStr) {

          try {

            var obj = typeof jsonStr === 'string' ? JSON.parse(jsonStr) : jsonStr;

            sendMessage('__native_log', 'fy_bridge_app.open: ' + JSON.stringify(obj));

          } catch(e) {}

        },

        openThirdApp: function(url) {

          sendMessage('__native_log', 'openThirdApp: ' + url);

        },

        parseLazyRule: function(r) {

          sendMessage('__native_log', 'parseLazyRule: ' + r);

        },

        log: function(msg) {

          sendMessage('__native_log', String(msg));

        }

      };

      function urlEncode(str) { return encodeURIComponent(str || ''); }

      function urlDecode(str) { try { return decodeURIComponent(str || ''); } catch(e) { return str; } }

      function refreshPage(isEmpty) {

        sendMessage('__native_refreshPage', JSON.stringify({ isEmpty: !!isEmpty }));

      }

      global.refreshPage = refreshPage;

      function back(refresh) {
        sendMessage('__native_back', JSON.stringify({ refresh: !!refresh }));
      }
      global.back = back;

      function alert(msg) { toast(msg); }

      function confirm(arg1, arg2, arg3) {

        if (arg1 && typeof arg1 === 'object') {

          if (typeof arg1.confirm === 'function') arg1.confirm();

          return;

        }

        if (typeof arg3 === 'function') arg3();

      }

      global.urlEncode = urlEncode;

      global.urlDecode = urlDecode;

      global.back = back;

      global.alert = alert;

      global.confirm = confirm;

      window.urlEncode = urlEncode;

      window.urlDecode = urlDecode;

      window.refreshPage = refreshPage;

      window.back = back;

      window.alert = alert;

      window.confirm = confirm;

      window.fy_bridge_app = global.fy_bridge_app;

      window.getHome = getHome;

      // 混合网络管道 (针对海阔内置协议实现零等待同步直接返回，完美契合海阔原生生态)

      global.__pendingRequests = {};

      global.__resolveRequest = function(reqId, data) {

        if (global.__pendingRequests[reqId]) {

          global.__pendingRequests[reqId].resolve(data);

          delete global.__pendingRequests[reqId];

        }

      };

      global.__rejectRequest = function(reqId, err) {

        if (global.__pendingRequests[reqId]) {

          global.__pendingRequests[reqId].reject(new Error(err));

          delete global.__pendingRequests[reqId];

        }

      };

      ${HikerJsShims.getCookieAndFetchEnvelopeShim()}

      // 海阔视界 URL 参数提取 (对齐 PC 与 Android 原生签名: getParam(key, defaultValue, targetUrl))

      global.getParam = function(key, defaultValue, targetUrl) {

        var def = (defaultValue !== undefined) ? defaultValue : '';

        var explicitUrl = (typeof targetUrl === 'string' && targetUrl.trim()) ? targetUrl : String(global.MY_URL || '');

        if (key) {

          try {

            var qs = explicitUrl.indexOf('?') !== -1 ? explicitUrl.split('?')[1].split('#')[0] : '';

            if (qs) {

              var reg = new RegExp('(^|&)' + key + '=([^&]*)');

              var m = qs.match(reg);

              if (m != null) {

                try { return decodeURIComponent(m[2]); } catch(_) { return m[2]; }

              }

            }

          } catch (_) {}

          if (global.MY_PARAMS && global.MY_PARAMS.hasOwnProperty(key)) {

            var val = global.MY_PARAMS[key];

            return val !== undefined && val !== null ? String(val) : def;

          }

        }

        return def;

      };

      // 搜索模式配置存取 (云盘君等小程序核心依赖)

      global.getSearchMode = function() {

        var v = global.getItem('searchMode', '0');

        return (v === '1' || v === 1) ? 1 : 0;

      };

      global.setSearchMode = function(mode) {

        global.setItem('searchMode', String(mode || 0));

      };

      // 序列化

      global.stringify = function(obj) {

        try { return JSON.stringify(obj); } catch(e) { return String(obj); }

      };

    ''';
  }
}