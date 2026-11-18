/// 海阔视界基础环境变量挂载与 DOM/UI Action 局部操作脚本生成器 (HikerEnvDomScript)
///
/// 专职负责：
/// 1. require / fetch / batchFetch / fetchCodeByWebView 网络入口门面；
/// 2. safeSendMessage 管道安全包装；
/// 3. MY_RULE, MY_URL, MY_PAGE, MY_CATE, MY_INDEX, MY_PARAMS, MY_TYPE, html 等核心环境上下文挂载；
/// 4. 页面参数与标题回调 (setPageParams, getPageParams, setPageTitle, setPagePicUrl)；
/// 5. 结果回传契约 (setResult, setPreResult, setHomeResult, getResCode)；
/// 6. 动态 UI DOM 局部操作 API (addItemBefore, addItemAfter, updateItem, deleteItem, deleteItemByCls, findItem, searchContains)；
/// 7. 任务并发批量执行器 batchExecute；
/// 8. Function.prototype.toString 兼容扩展与加载指示 (showLoading, hideLoading)。
class HikerEnvDomScript {
  /// 生成环境变量与 DOM 操作脚本
  static String build({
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

    ''';
  }
}
