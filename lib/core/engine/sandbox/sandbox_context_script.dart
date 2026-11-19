/// JS 沙箱上下文环境变量、网络门面与结果回传脚本生成器
///
/// 专职负责 MY_* 上下文变量、safeSendMessage 通信管道、fetch/batchFetch/fetchCodeByWebView 门面、
/// 页面参数回调以及 setResult/setPreResult/setError 结果契约。
class SandboxContextScript {
  SandboxContextScript._();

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

      var _inRequireStub = false;
      var require = function(path, options) {
        if (_inRequireStub) return function() { return []; };
        _inRequireStub = true;
        try {
          if (global.require && global.require !== require) return global.require(path, options);
          if (global.\$ && global.\$.require && global.\$.require !== require) {
            return global.\$.require(path, options);
          }
          return function() { return []; };
        } finally {
          _inRequireStub = false;
        }
      };
      global.require = require;

      var fetch = function(url, options) {
        if (global.fetch && global.fetch !== fetch) return global.fetch(url, options);
        return '';
      };
      var request = fetch;
      global.fetch = fetch;
      global.request = fetch;
      window.fetch = fetch;
      window.request = fetch;

      global.batchFetch = function(tasks, options) {
        if (!Array.isArray(tasks)) return [];
        return tasks.map(function(task, index) {
          var defaults = Array.isArray(options) ? options[index] : options;
          var descriptor = task && typeof task === 'object';
          var url = descriptor ? task.url : task;
          if (typeof url !== 'string' || !url.trim()) return '';
          var taskOpts = descriptor && task.options != null ? task.options : defaults;
          return global.fetch(url, taskOpts);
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
      window.fetchCodeByWebView = global.fetchCodeByWebView;
      window.fcbw = global.fetchCodeByWebView;

      global.executeWebRule = function(url, rule, options) {
        var opts = options;
        if (typeof opts === 'string') {
          try { opts = JSON.parse(opts); } catch (_) { opts = {}; }
        }
        opts = opts && typeof opts === 'object' ? Object.assign({}, opts) : {};
        if (typeof rule === 'function') {
          opts.checkJs = '(' + rule.toString() + ')()';
        } else if (rule !== undefined && rule !== null && String(rule).trim()) {
          opts.checkJs = String(rule);
        }
        return global.fetchCodeByWebView(url, opts);
      };
      global.ewr = global.executeWebRule;
      window.executeWebRule = global.executeWebRule;
      window.ewr = global.executeWebRule;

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

      global.MY_TYPE = window.MY_TYPE = MY_TYPE;
      global.MY_KEYWORD = MY_KEYWORD;
      global.KEYWORD = KEYWORD;
      global.MY_SEARCH_PAGE = MY_SEARCH_PAGE;
      global.getAppVersion = function() { return 8660; };
      global.MY_URL = window.MY_URL = MY_URL;
      global.MY_PAGE = window.MY_PAGE = MY_PAGE;
      global.MY_CATE = window.MY_CATE = MY_CATE;
      global.MY_INDEX = window.MY_INDEX = MY_INDEX;
      global.MY_POSITION = MY_INDEX === undefined ? 0 : MY_INDEX;
      global.MY_HOME = window.MY_HOME = MY_HOME;
      global.PC_UA = window.PC_UA = PC_UA;
      global.MOBILE_UA = window.MOBILE_UA = MOBILE_UA;
      global.UA = window.UA = UA;
      global.input = window.input = input;
      global.KEY = window.KEY = KEY;
      global.params = window.params = params;
      global.MY_PARAMS = window.MY_PARAMS = MY_PARAMS;
      global.__pageParams = Object.assign({}, MY_PARAMS, global.__pageParams || {});

      function setPageParams(newParams) {
        try {
          var p = newParams;
          if (typeof p === 'string') {
            try { p = JSON.parse(p); } catch (_) {}
          }
          if (p && typeof p === 'object') {
            global.__pageParams = Object.assign(global.__pageParams || {}, p);
            if (typeof MY_PARAMS === 'object' && MY_PARAMS !== null) Object.assign(MY_PARAMS, p);
            if (typeof global.MY_PARAMS === 'object' && global.MY_PARAMS !== null) Object.assign(global.MY_PARAMS, p);
          } else {
            global.__pageParams = p;
          }
          var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
          if (typeof send === 'function') send('__native_setPageParams', JSON.stringify(global.__pageParams));
        } catch (e) {}
      }

      function getPageParams(key, defaultValue) {
        var p = global.__pageParams || (typeof MY_PARAMS !== 'undefined' ? MY_PARAMS : {});
        if (!key) return p;
        return (p && p[key] !== undefined) ? p[key] : defaultValue;
      }

      function setPageTitle(title) {
        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
        if (typeof send === 'function') send('__native_setPageTitle', String(title || ''));
      }

      function setPagePicUrl(pic) {
        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
        if (typeof send === 'function') send('__native_setPagePicUrl', String(pic || ''));
      }

      function showLoading(text) {
        var msg = (typeof text === 'string') ? text : (text ? JSON.stringify(text) : '');
        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
        if (typeof send === 'function') send('__native_showLoading', msg);
      }

      function hideLoading() {
        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
        if (typeof send === 'function') send('__native_hideLoading', '');
      }

      function copy(text) {
        var str = String(text != null ? text : '');
        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
        if (typeof send === 'function') send('__native_setClipboard', str);
        return true;
      }
      function setClipboard(text) { return copy(text); }
      function getClipboard() {
        var send = (typeof sendMessage !== 'undefined') ? sendMessage : (global.sendMessage || null);
        if (typeof send === 'function') {
          return String(send('__native_getClipboard', '') || '');
        }
        return '';
      }

      function getUrl() {
        return (typeof MY_URL !== 'undefined' && MY_URL != null) ? String(MY_URL) : '';
      }

      function getRule() {
        try {
          return JSON.stringify(global.MY_RULE || {});
        } catch (_) {
          return '{}';
        }
      }

      function getUaObject() {
        return JSON.stringify({
          mobileUa: String(global.MOBILE_UA || global.UA || ''),
          pcUa: String(global.PC_UA || global.UA || '')
        });
      }

      function getIP() {
        return '127.0.0.1';
      }

      function isLogin() {
        return true;
      }

      function putVar2(key, val) {
        var valStr = (typeof val === 'string') ? val : (val != null ? JSON.stringify(val) : '');
        if (typeof global.putVar === 'function') {
          global.putVar(key, valStr);
        } else if (typeof global.putMyVar === 'function') {
          global.putMyVar(key, valStr);
        }
      }

      function evalScript(js) {
        var code = String(js || '');
        if (!code) return null;
        try {
          return (1, eval)(code);
        } catch (e) {
          try { sendMessage('__native_log', 'evalScript error: ' + e); } catch (_) {}
          return null;
        }
      }

      global.setPageParams = setPageParams;
      global.getPageParams = getPageParams;
      global.setPageTitle = setPageTitle;
      global.setPagePicUrl = setPagePicUrl;
      global.setPagePic = setPagePicUrl;
      global.showLoading = showLoading;
      global.hideLoading = hideLoading;
      global.copy = copy;
      global.setClipboard = setClipboard;
      global.getClipboard = getClipboard;
      global.getUrl = getUrl;
      global.getRule = getRule;
      global.getUaObject = getUaObject;
      global.getIP = getIP;
      global.isLogin = isLogin;
      global.putVar2 = putVar2;
      global.evalScript = evalScript;

      window.setPageParams = setPageParams;
      window.getPageParams = getPageParams;
      window.setPageTitle = setPageTitle;
      window.setPagePicUrl = setPagePicUrl;
      window.setPagePic = setPagePicUrl;
      window.showLoading = showLoading;
      window.hideLoading = hideLoading;
      window.copy = copy;
      window.setClipboard = setClipboard;
      window.getClipboard = getClipboard;
      window.getUrl = getUrl;
      window.getRule = getRule;
      window.getUaObject = getUaObject;
      window.getIP = getIP;
      window.isLogin = isLogin;
      window.putVar2 = putVar2;
      window.evalScript = evalScript;

      var html = $htmlJson;
      var d = [];
      global.__varCache = $varCacheJson;
      global.__rawPagesMap = {};
      global.__preloadedUrl = $preloadedUrlJson;

      function getCurrentActivity() {
        return {
          getSystemService: function() { return null; },
          getApplicationContext: function() { return this; }
        };
      }

      var _listeners = {};
      function addListener(event, fn) {
        if (!event || typeof fn !== 'function') return;
        var ev = String(event);
        if (!Array.isArray(_listeners[ev])) _listeners[ev] = [];
        _listeners[ev].push(fn);
      }
      function emitListener(event) {
        var ev = String(event);
        var list = _listeners[ev];
        if (Array.isArray(list)) {
          var args = Array.prototype.slice.call(arguments, 1);
          for (var i = 0; i < list.length; i++) {
            try { list[i].apply(null, args); } catch (e) { sendMessage('__native_log', 'lifecycle(' + event + ') error: ' + e); }
          }
        }
      }
      global.addListener = addListener;
      global.emitListener = emitListener;
      global.__dispatchLifecycleEvent = emitListener;
      if (typeof window !== 'undefined') {
        window.addListener = addListener;
        window.emitListener = emitListener;
        window.__dispatchLifecycleEvent = emitListener;
      }

      function getResCode() { return html || ''; }
      global.getResCode = getResCode;
      global.getCode = getResCode;
      window.getResCode = getResCode;
      window.getCode = getResCode;

      global.__hasSetResult = false;
      function _normalizeResultList(data) {
        if (!data) return [];
        if (Array.isArray(data)) return data.filter(function(it) { return it !== null && it !== undefined; });
        if (typeof data === 'object') {
          if (Array.isArray(data.data)) return data.data;
          if (Array.isArray(data.list)) return data.list;
          if (data.data && typeof data.data === 'object' && Array.isArray(data.data.list)) return data.data.list;
          return [data];
        }
        return [];
      }

      function setResult(data) {
        if (!data) return;
        global.__hasSetResult = true;
        var list = _normalizeResultList(data);
        global.d = list;
        sendMessage('__postResult', JSON.stringify(list));
      }
      function setHomeResult(data) { setResult(data); }
      function setPreResult(data) {
        if (!data) return;
        var list = _normalizeResultList(data);
        global.d_ = list;
        sendMessage('__postResult', JSON.stringify(list));
      }
      function getResult() { return Array.isArray(global.d) ? global.d : []; }
      function clearResult() {
        global.d = [];
        sendMessage('__postResult', '[]');
      }
      function setError(msg) {
        var text = String(msg || '规则返回错误');
        global.__hasSetResult = true;
        var errItem = { title: text, col_type: 'text_center_1', url: 'hiker://empty', extra: { isError: true } };
        global.d = [errItem];
        sendMessage('__postResult', JSON.stringify(global.d));
      }

      global.setResult = setResult;
      global.setPreResult = setPreResult;
      global.setHomeResult = setHomeResult;
      global.getResult = getResult;
      global.clearResult = clearResult;
      global.setError = setError;
      global.error = setError;

      window.setResult = setResult;
      window.setPreResult = setPreResult;
      window.setHomeResult = setHomeResult;
      window.getResult = getResult;
      window.clearResult = clearResult;
      window.setError = setError;
      window.error = setError;
    ''';
  }
}
