import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'html_parser.dart';
import 'hiker_ui_actions.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙箱 (全功能原生桥接，高兼容性)
class HikerJsEngine {
  late final JavascriptRuntime jsRuntime;
  final HikerRule rule;

  // 接收规则执行输出结果的通道
  Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();
  final List<RuleItem> _resultItems = [];
  final List<HikerUiAction> collectedUiActions = [];
  Function(HikerUiAction action)? onUiAction;

  // 子页面缓存与原始对象表
  final Map<String, String> _subPages = {};
  final Map<String, dynamic> _rawPages = {};

  // 变量预热缓存
  Map<String, String> _preloadedVars = {};

  // 预取的网页 HTML 内容 (海阔视界核心环境变量)
  String _preloadedHtml = '';
  String _preloadedUrl = '';

  HikerJsEngine({required this.rule}) {
    jsRuntime = getJavascriptRuntime();
    _initSubPages();
  }

  void _initSubPages() {
    if (rule.pages != null && rule.pages!.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(rule.pages!);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map && item['path'] != null) {
              final path = item['path'].toString();
              _rawPages[path] = item;
              if (item['rule'] != null) {
                _subPages[path] = item['rule'].toString();
              }
            }
          }
        } else if (parsed is Map) {
          parsed.forEach((k, v) {
            if (v is Map && v['path'] != null) {
              final path = v['path'].toString();
              _rawPages[path] = v;
              if (v['rule'] != null) {
                _subPages[path] = v['rule'].toString();
              }
            }
          });
        }
      } catch (_) {}
    }
  }

  /// 获取指定子页面的代码
  String? getSubPageRule(String path) => _subPages[path];

  /// 获取指定子页面的原始配置信息
  Map<String, dynamic>? getSubPage(String path) {
    final raw = _rawPages[path];
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  /// 初始化沙箱全局作用域与海阔视界标准内置 API
  Future<void> initSandbox({
    required String currentUrl,
    int page = 1,
    String keyword = '',
    String input = '',
    String myCate = '',
  }) async {
    // 1. 预热该规则专属的前缀变量
    _preloadedVars = await AppDatabase.instance.getVarsByPrefix('${rule.title}@');

    // 2. 真实目标网址提纯与预取 (海阔规范：支持 hiker://empty##http://... 真实网址提取)
    String fetchUrl = currentUrl;
    fetchUrl = fetchUrl.replaceAll('fypage', page.toString());
    fetchUrl = fetchUrl.replaceAll('fyAll', myCate);
    if (myCate.isNotEmpty) {
      fetchUrl = fetchUrl.replaceAll('fyclass', myCate);
    } else {
      fetchUrl = fetchUrl.replaceAll('fyclass', '');
    }
    if (fetchUrl.contains('##')) {
      final parts = fetchUrl.split('##');
      for (final p in parts) {
        if (p.startsWith('http://') || p.startsWith('https://')) {
          fetchUrl = p;
          break;
        }
      }
    }

    _preloadedUrl = fetchUrl;
    _preloadedHtml = '';
    if (fetchUrl.startsWith('http://') || fetchUrl.startsWith('https://')) {
      try {
        _preloadedHtml = await AppHttpClient.instance.fetchText(
          fetchUrl,
          headers: rule.ua != null && rule.ua!.isNotEmpty ? {'User-Agent': rule.ua!} : null,
          timeoutMs: 12000,
        );
      } catch (e) {
        // ignore: avoid_print
        print('[HikerJsEngine] 预取网页失败或脱网: $e');
      }
    }

    // 3. 注册核心通信管道
    _registerCommunicationChannels();

    // 4. 提取当前 URL 中的查询参数构造 MY_PARAMS
    final paramsMap = <String, String>{};
    try {
      final uri = Uri.tryParse(currentUrl);
      if (uri != null && uri.hasQuery) {
        paramsMap.addAll(uri.queryParameters);
      }
    } catch (_) {}
    final myParamsJson = jsonEncode(paramsMap);

    // 5. 注入标准 JS 全局运行时环境变量
    final ruleJson = jsonEncode(rule.toMap());
    final varCacheJson = jsonEncode(_preloadedVars);
    final htmlJson = jsonEncode(_preloadedHtml);
    final rawPagesJson = jsonEncode(_rawPages);

    final initScript = '''
      var global = this;
      var window = this;

      // 0. 安全通信通道代理 (修复 flutter_js 内部对 payload 强行 jsonDecode 触发 FormatException 的底层缺陷)
      var require = function(path, options) {
        if (global.require && global.require !== require) return global.require(path, options);
        if (global.\$ && global.\$.require) return global.\$.require(path, options);
        return function() { return []; };
      };
      global.require = require;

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
      var MY_URL = "$currentUrl";
      var MY_PAGE = $page;
      var MY_CATE = "$myCate";
      var input = "$input";
      var MY_HOME = "${rule.url}";
      var PC_UA = "${AppHttpClient.defaultUa}";
      var MY_PARAMS = $myParamsJson;
      var params = MY_PARAMS;

      // 海阔视界预置核心全局变量 (html 与 d 数组)
      var html = $htmlJson;
      var d = [];

      // 预热变量内存缓存 (title@key 命名空间隔离)
      global.__varCache = $varCacheJson;
      global.__rawPagesMap = $rawPagesJson;
      global.__preloadedUrl = "$_preloadedUrl";

      // 移动端安全活动上下文 (跨平台环境返回 null)
      function getCurrentActivity() { return null; }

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
        sendMessage('__postResult', JSON.stringify(list));
      }
      function setHomeResult(data) { setResult(data); }

      // 海阔视界动态 UI DOM 局部操作 API
      global.__uiActions = [];
      function addItemBefore(targetId, items) {
        var list = Array.isArray(items) ? items : [items];
        var payload = { action: 'addItemBefore', targetId: String(targetId), payload: list };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      }
      function addItemAfter(targetId, items) {
        var list = Array.isArray(items) ? items : [items];
        var payload = { action: 'addItemAfter', targetId: String(targetId), payload: list };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      }
      function updateItem(targetId, item) {
        var payload = { action: 'updateItem', targetId: String(targetId), payload: item };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      }
      function deleteItem(targetId) {
        var payload = { action: 'deleteItem', targetId: String(targetId) };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      }
      function deleteItemByCls(cls) {
        var payload = { action: 'deleteItemByCls', cls: String(cls) };
        global.__uiActions.push(payload);
        sendMessage('__native_uiAction', JSON.stringify(payload));
      }

      global.addItemBefore = addItemBefore;
      global.addItemAfter = addItemAfter;
      global.updateItem = updateItem;
      global.deleteItem = deleteItem;
      global.deleteItemByCls = deleteItemByCls;
      global.addItem = addItemAfter;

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

      // 变量存取 (同步缓存 + 异步入库)
      function getMyVar(key, defaultVal) {
        var fullKey = MY_RULE.title + "@" + key;
        if (global.__varCache && global.__varCache.hasOwnProperty(fullKey)) {
          return global.__varCache[fullKey];
        }
        return defaultVal !== undefined ? defaultVal : "";
      }

      function putMyVar(key, val) {
        var fullKey = MY_RULE.title + "@" + key;
        global.__varCache = global.__varCache || {};
        global.__varCache[fullKey] = String(val);
        sendMessage('__native_putMyVar', JSON.stringify({ key: fullKey, value: String(val) }));
      }

      function clearMyVar(key) {
        var fullKey = MY_RULE.title + "@" + key;
        if (global.__varCache) delete global.__varCache[fullKey];
        sendMessage('__native_clearMyVar', JSON.stringify({ key: fullKey }));
      }

      // 海阔视界配置项与全局变量通用别名
      function getItem(key, defaultVal) { return getMyVar(key, defaultVal); }
      function setItem(key, val) { putMyVar(key, val); }
      function clearItem(key) { clearMyVar(key); }

      global.getVar = function(key, defaultVal) { return getMyVar(key, defaultVal); };
      global.putVar = function(key, val) { putMyVar(key, val); };
      global.setVar = function(key, val) { putMyVar(key, val); };
      global.clearVar = function(key) { clearMyVar(key); };

      global.readFile = function(filename) { return getMyVar(filename, ''); };
      global.writeFile = function(filename, content) { putMyVar(filename, content); };
      global.saveFile = function(filename, content) { putMyVar(filename, content); };
      global.deleteFile = function(filename) { clearMyVar(filename); };

      // 海阔视界文件探测与存在性检查
      global.fileExist = function(p) {
        if (!p) return false;
        var fullKey = MY_RULE.title + "@" + p;
        if (global.__varCache && (global.__varCache.hasOwnProperty(p) || global.__varCache.hasOwnProperty(fullKey))) {
          return true;
        }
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

      // 剪贴板与云口令解析 (云盘君.简 核心依赖)
      global.parsePaste = function(url) {
        return String(url || '');
      };

      // 原生 Java 运行时调用兼容垫片 (云盘君.简 Thread.sleep 等高频调用)
      global.java = {
        lang: {
          Thread: { sleep: function(ms) {} },
          System: { currentTimeMillis: function() { return Date.now(); } },
          String: String,
          Math: Math
        }
      };
      global.Packages = { java: global.java };
      global.sleep = function(ms) {};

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

      // 海阔视界全功能链式 DSL 构造器 (\$ 构造器)
      function \$(arg1, arg2, arg3, arg4) {
        if (Array.isArray(arg1)) {
          return {
            options: arg1 || [],
            col_type: arg2 || 1,
            title: arg3 || '请选择',
            defaultIndex: arg4 || 0,
            select: function(callback) {
              var optsStr = this.options.join(',');
              var titleStr = encodeURIComponent(this.title);
              var cbStr = callback ? callback.toString() : '';
              return 'select://' + titleStr + '?' + optsStr + '@lazyRule=.js:(' + cbStr + ')()';
            }
          };
        }
        var targetUrl = String(arg1 || '');
        var subRule = arg2;
        return {
          url: targetUrl,
          lazyRule: function(callback, params) {
            var cbStr = callback ? '(' + callback.toString() + ')(' + JSON.stringify(params || {}) + ')' : 'input';
            if (subRule && typeof subRule === 'string') {
              return targetUrl + '@lazyRule=' + subRule + '.js:' + cbStr;
            }
            return targetUrl + '@lazyRule=.js:' + cbStr;
          },
          rule: function(callback, params) {
            var cbStr = callback ? '(' + callback.toString() + ')(' + JSON.stringify(params || {}) + ')' : 'input';
            return targetUrl + '@rule=js:' + cbStr;
          },
          input: function(callback) {
            var hint = encodeURIComponent(arg2 || targetUrl || '');
            var defVal = encodeURIComponent(targetUrl || '');
            var cbStr = callback ? '(' + callback.toString() + ')()' : '';
            return 'input://' + hint + '?' + defVal + '@lazyRule=.js:' + cbStr;
          },
          confirm: function(callback) {
            var hint = encodeURIComponent(targetUrl || '');
            var cbStr = callback ? '(' + callback.toString() + ')()' : '';
            return 'confirm://' + hint + '@lazyRule=.js:' + cbStr;
          }
        };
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
      \$.exports = {};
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

      // Base64 编码解码安全增强
      var _b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
      function base64Encode(input) {
        try {
          var str = String(input === undefined || input === null ? '' : input);
          if (typeof btoa === 'function') {
            try { return btoa(unescape(encodeURIComponent(str))); } catch (_) {}
          }
          var output = '';
          for (var block, charCode, idx = 0, map = _b64chars;
              str.charAt(idx | 0) || (map = '=', idx % 1);
              output += map.charAt(63 & block >> 8 - idx % 1 * 8)) {
            charCode = str.charCodeAt(idx += 3/4);
            if (charCode > 0xFF) return encodeURIComponent(str);
            block = block << 8 | charCode;
          }
          return output;
        } catch (_) {
          return String(input || '');
        }
      }
      function base64Decode(input) {
        try {
          var str = String(input === undefined || input === null ? '' : input).replace(/=+\$/, '');
          if (typeof atob === 'function') {
            try { return decodeURIComponent(escape(atob(str))); } catch (_) {}
          }
          var output = '';
          for (var bc = 0, bs, buffer, idx = 0;
              buffer = str.charAt(idx++);
              ~buffer && (bs = bc % 4 ? bs * 64 + buffer : buffer,
                bc++ % 4) ? output += String.fromCharCode(255 & bs >> (-2 * bc & 6)) : 0
          ) {
            buffer = _b64chars.indexOf(buffer);
          }
          return output;
        } catch (_) {
          return String(input || '');
        }
      }
      global.base64Encode = base64Encode;
      global.base64Decode = base64Decode;

      function urlEncode(str) { return encodeURIComponent(str || ''); }
      function urlDecode(str) { try { return decodeURIComponent(str || ''); } catch(e) { return str; } }
      function refreshPage() {}
      function back() {}
      function alert(msg) { toast(msg); }
      function confirm(arg1, arg2, arg3) {
        if (arg1 && typeof arg1 === 'object') {
          if (typeof arg1.confirm === 'function') arg1.confirm();
          return;
        }
        if (typeof arg3 === 'function') arg3();
      }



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

      global.fetch = function(url, options) {
        url = String(url || '');
        // 核心同步拦截 1: hiker://page/xxx 返回该子页面的原始完整对象 (包含 rule, path, name)
        if (url.indexOf('hiker://page/') === 0) {
          var p = url.replace(/^hiker:\\/\\/page\\//, '').split('?')[0];
          var rawObj = (global.__rawPagesMap && global.__rawPagesMap[p]) || { path: p, rule: '' };
          return JSON.stringify(rawObj);
        }

        // 核心同步拦截 2: hiker://home@xxx 返回规则信息
        if (url.indexOf('hiker://home@') === 0) {
          var homeTitle = url.replace(/^hiker:\\/\\/home@/, '').split('?')[0];
          return JSON.stringify({ title: homeTitle, url: 'hiker://empty##', find_rule: '' });
        }

        // 核心同步拦截 3: hiker://files/ 本地文件直接返回空防崩
        if (url.indexOf('hiker://files/') === 0) {
          return '';
        }

        // 核心同步拦截 4: 如果请求的是当前预取的网页，直接同步返回已预取的 html！
        if (url === global.MY_URL || url === global.__preloadedUrl) {
          return global.html || '';
        }

        options = options || {};
        var method = 'GET';
        var headers = {};
        var body = '';
        var timeout = 12000;

        if (typeof options === 'string') {
          body = options;
          method = 'POST';
        } else if (typeof options === 'object') {
          method = (options.method || (options.body || options.data ? 'POST' : 'GET')).toUpperCase();
          headers = options.headers || {};
          body = options.body || options.data || '';
          timeout = options.timeout || 12000;
        }

        // 优先通过原生同步通道获取网络数据 (海阔标准同步生态)
        var syncRet = '';
        try {
          syncRet = sendMessage('__native_fetch_sync', JSON.stringify({
            url: url,
            method: method,
            headers: headers,
            body: body,
            timeout: timeout
          }));
        } catch(e0) {
          syncRet = '';
        }

        if (syncRet !== undefined && syncRet !== null && typeof syncRet === 'string' && syncRet.length > 0) {
          var retStr = new String(syncRet);
          retStr.then = function(onResolve) {
            if (typeof onResolve === 'function') return onResolve(syncRet);
            return retStr;
          };
          retStr.catch = function() { return retStr; };
          retStr.body = syncRet;
          return retStr;
        }

        // 降级异步通道
        var reqId = 'req_' + Math.random().toString(36).substring(2) + Date.now();
        return new Promise(function(resolve, reject) {
          global.__pendingRequests[reqId] = { resolve: resolve, reject: reject };
          sendMessage('__native_fetch', JSON.stringify({
            reqId: reqId,
            url: url,
            method: method,
            headers: headers,
            body: body,
            timeout: timeout
          }));
        });
      };
      global.request = global.fetch;
      global.post = function(url, data, headers) {
        return global.fetch(url, { method: 'POST', body: data, headers: headers });
      };
      global.get = function(url, headers) {
        return global.fetch(url, { method: 'GET', headers: headers });
      };
      // 海阔视界 URL 参数提取 (支持单参数 getParam(key) 和双参数 getParam(url, key))
      global.getParam = function(arg1, arg2) {
        var url = arg2 ? String(arg1 || '') : String(global.MY_URL || '');
        var key = arg2 ? String(arg2 || '') : String(arg1 || '');
        if (!key) return '';
        var reg = new RegExp('(^|&|\\\\?)' + key + '=([^&#]*)(&|\$|#)');
        var r = url.match(reg);
        if (r != null) {
          try { return decodeURIComponent(r[2]); } catch(e) { return r[2]; }
        }
        return (global.MY_PARAMS && global.MY_PARAMS[key]) ? String(global.MY_PARAMS[key]) : '';
      };

      // 序列化
      global.stringify = function(obj) {
        try { return JSON.stringify(obj); } catch(e) { return String(obj); }
      };

      // 标准 MD5 轻量纯 JS 实现
      function _safeAdd(x, y) { var lsw = (x & 0xffff) + (y & 0xffff); var msw = (x >> 16) + (y >> 16) + (lsw >> 16); return (msw << 16) | (lsw & 0xffff); }
      function _bitRotateLeft(num, cnt) { return (num << cnt) | (num >>> (32 - cnt)); }
      function _md5cmn(q, a, b, x, s, t) { return _safeAdd(_bitRotateLeft(_safeAdd(_safeAdd(a, q), _safeAdd(x, t)), s), b); }
      function _md5ff(a, b, c, d, x, s, t) { return _md5cmn((b & c) | (~b & d), a, b, x, s, t); }
      function _md5gg(a, b, c, d, x, s, t) { return _md5cmn((b & d) | (c & ~d), a, b, x, s, t); }
      function _md5hh(a, b, c, d, x, s, t) { return _md5cmn(b ^ c ^ d, a, b, x, s, t); }
      function _md5ii(a, b, c, d, x, s, t) { return _md5cmn(c ^ (b | ~d), a, b, x, s, t); }
      function _binlMD5(x, len) {
        x[len >> 5] |= 0x80 << (len % 32);
        x[(((len + 64) >>> 9) << 4) + 14] = len;
        var a = 1732584193, b = -271733879, c = -1732584194, d = 271733878;
        for (var i = 0; i < x.length; i += 16) {
          var olda = a, oldb = b, oldc = c, oldd = d;
          a = _md5ff(a, b, c, d, x[i], 7, -680876936); d = _md5ff(d, a, b, c, x[i + 1], 12, -389564586); c = _md5ff(c, d, a, b, x[i + 2], 17, 606105819); b = _md5ff(b, c, d, a, x[i + 3], 22, -1044525330);
          a = _md5ff(a, b, c, d, x[i + 4], 7, -176418897); d = _md5ff(d, a, b, c, x[i + 5], 12, 1200080426); c = _md5ff(c, d, a, b, x[i + 6], 17, -1473231341); b = _md5ff(b, c, d, a, x[i + 7], 22, -45705983);
          a = _md5ff(a, b, c, d, x[i + 8], 7, 1770035416); d = _md5ff(d, a, b, c, x[i + 9], 12, -1958414417); c = _md5ff(c, d, a, b, x[i + 10], 17, -42063); b = _md5ff(b, c, d, a, x[i + 11], 22, -1990404162);
          a = _md5ff(a, b, c, d, x[i + 12], 7, 1804603682); d = _md5ff(d, a, b, c, x[i + 13], 12, -40341101); c = _md5ff(c, d, a, b, x[i + 14], 17, -1502002290); b = _md5ff(b, c, d, a, x[i + 15], 22, 1236535329);
          a = _md5gg(a, b, c, d, x[i + 1], 5, -165796510); d = _md5gg(d, a, b, c, x[i + 6], 9, -1069501632); c = _md5gg(c, d, a, b, x[i + 11], 14, 643717713); b = _md5gg(b, c, d, a, x[i], 20, -373897302);
          a = _md5gg(a, b, c, d, x[i + 5], 5, -701558691); d = _md5gg(d, a, b, c, x[i + 10], 9, 38016083); c = _md5gg(c, d, a, b, x[i + 15], 14, -660478335); b = _md5gg(b, c, d, a, x[i + 4], 20, -405537848);
          a = _md5gg(a, b, c, d, x[i + 9], 5, 568446438); d = _md5gg(d, a, b, c, x[i + 14], 9, -1019803690); c = _md5gg(c, d, a, b, x[i + 3], 14, -187363961); b = _md5gg(b, c, d, a, x[i + 8], 20, 1163531501);
          a = _md5gg(a, b, c, d, x[i + 13], 5, -1444681467); d = _md5gg(d, a, b, c, x[i + 2], 9, -51403784); c = _md5gg(c, d, a, b, x[i + 7], 14, 1735328473); b = _md5gg(b, c, d, a, x[i + 12], 20, -1926607734);
          a = _md5hh(a, b, c, d, x[i + 5], 4, -378558); d = _md5hh(d, a, b, c, x[i + 8], 11, -2022574463); c = _md5hh(c, d, a, b, x[i + 11], 16, 1839030562); b = _md5hh(b, c, d, a, x[i + 14], 23, -35309556);
          a = _md5hh(a, b, c, d, x[i + 1], 4, -1530992060); d = _md5hh(d, a, b, c, x[i + 4], 11, 1272893353); c = _md5hh(c, d, a, b, x[i + 7], 16, -155497632); b = _md5hh(b, c, d, a, x[i + 10], 23, -1094730640);
          a = _md5hh(a, b, c, d, x[i + 13], 4, 681279174); d = _md5hh(d, a, b, c, x[i], 11, -358537222); c = _md5hh(c, d, a, b, x[i + 3], 16, -722521979); b = _md5hh(b, c, d, a, x[i + 6], 23, 76029189);
          a = _md5hh(a, b, c, d, x[i + 9], 4, -640364487); d = _md5hh(d, a, b, c, x[i + 12], 11, -421815835); c = _md5hh(c, d, a, b, x[i + 15], 16, 530742520); b = _md5hh(b, c, d, a, x[i + 2], 23, -995338651);
          a = _md5ii(a, b, c, d, x[i], 6, -198630844); d = _md5ii(d, a, b, c, x[i + 7], 10, 1126891415); c = _md5ii(c, d, a, b, x[i + 14], 15, -1416354905); b = _md5ii(b, c, d, a, x[i + 5], 21, -57434055);
          a = _md5ii(a, b, c, d, x[i + 12], 6, 1700485571); d = _md5ii(d, a, b, c, x[i + 3], 10, -1894986606); c = _md5ii(c, d, a, b, x[i + 10], 15, -1051523); b = _md5ii(b, c, d, a, x[i + 1], 21, -2054922799);
          a = _md5ii(a, b, c, d, x[i + 8], 6, 1873313359); d = _md5ii(d, a, b, c, x[i + 15], 10, -30611744); c = _md5ii(c, d, a, b, x[i + 6], 15, -1560198380); b = _md5ii(b, c, d, a, x[i + 13], 21, 1309151649);
          a = _md5ii(a, b, c, d, x[i + 4], 6, -145523070); d = _md5ii(d, a, b, c, x[i + 11], 10, -1120210379); c = _md5ii(c, d, a, b, x[i + 2], 15, 718787259); b = _md5ii(b, c, d, a, x[i + 9], 21, -343485551);
          a = _safeAdd(a, olda); b = _safeAdd(b, oldb); c = _safeAdd(c, oldc); d = _safeAdd(d, oldd);
        }
        return [a, b, c, d];
      }
      function _rstr2binl(input) {
        var output = [];
        output[(input.length >> 2) - 1] = undefined;
        for (var i = 0; i < output.length; i++) output[i] = 0;
        var length8 = input.length * 8;
        for (var i = 0; i < length8; i += 8) output[i >> 5] |= (input.charCodeAt(i / 8) & 0xff) << (i % 32);
        return output;
      }
      function _binl2hex(binarray) {
        var hex_tab = '0123456789abcdef';
        var str = '';
        for (var i = 0; i < binarray.length * 4; i++) {
          str += hex_tab.charAt((binarray[i >> 2] >> ((i % 4) * 8 + 4)) & 0x0f) + hex_tab.charAt((binarray[i >> 2] >> ((i % 4) * 8)) & 0x0f);
        }
        return str;
      }
      global.md5 = function(string) {
        if (!string) return '';
        var str = unescape(encodeURIComponent(String(string)));
        return _binl2hex(_binlMD5(_rstr2binl(str), str.length * 8));
      };

      // 经典海阔 DOM 解析器 (pdfh, parseDom, parseDomForHtml, pdfa, parseDomForArray, pd)
      global.pdfh = function(html, selector) {
        if (!html || !selector) return '';
        var parts = selector.split('&&');
        var query = parts[0].trim();
        var attr = parts.length > 1 ? parts[1].trim() : 'text';

        var queryParts = query.split(',');
        var tag = queryParts[0].trim();
        var idx = queryParts.length > 1 ? parseInt(queryParts[1].trim()) : 0;
        if (isNaN(idx) || idx < 0) idx = 0;

        var matchRegex;
        if (tag.indexOf('.') === 0) {
          var cls = tag.substring(1);
          matchRegex = new RegExp('<([a-zA-Z0-9]+)[^>]*class=["\\\'][^"\\\']*\\\\b' + cls + '\\\\b[^"\\\']*["\\\'][^>]*>([\\\\s\\\\S]*?)<\\\\/\\\\1>', 'gi');
        } else if (tag.indexOf('#') === 0) {
          var id = tag.substring(1);
          matchRegex = new RegExp('<([a-zA-Z0-9]+)[^>]*id=["\\\']' + id + '["\\\'][^>]*>([\\\\s\\\\S]*?)<\\\\/\\\\1>', 'gi');
        } else {
          matchRegex = new RegExp('<' + tag + '[^>]*>([\\\\s\\\\S]*?)<\\/' + tag + '>', 'gi');
        }

        var match;
        var count = 0;
        var targetMatch = null;
        while ((match = matchRegex.exec(html)) !== null) {
          if (count === idx) {
            targetMatch = match;
            break;
          }
          count++;
        }

        if (!targetMatch) {
          var singleReg = new RegExp('<' + tag + '[^>]*>([\\\\s\\\\S]*?)<\\/' + tag + '>', 'i');
          var m = html.match(singleReg);
          if (m) targetMatch = m;
        }

        if (!targetMatch) return '';

        var fullTag = targetMatch[0];
        var innerContent = targetMatch[1];

        if (attr.toLowerCase() === 'text') {
          return innerContent.replace(/<[^>]+>/g, '').trim();
        } else if (attr.toLowerCase() === 'html') {
          return innerContent.trim();
        }

        var attrReg = new RegExp('[\\\\s]' + attr + '=["\\\']([^"\\\']+)["\\\']', 'i');
        var attrMatch = fullTag.match(attrReg);
        return attrMatch ? attrMatch[1].trim() : '';
      };
      global.parseDom = global.pdfh;
      global.parseDomForHtml = global.pdfh;

      global.pd = function(html, selector, base) {
        var val = global.pdfh(html, selector);
        if (!val) return '';
        if (/^https?:\\/\\//i.test(val)) return val;
        if (base) {
          if (val.indexOf('/') === 0) {
            var m = base.match(/^(https?:\\/\\/[^\\/]+)/i);
            return m ? m[1] + val : val;
          }
          return base.replace(/\\/[^\\/]*\$/, '/') + val;
        }
        return val;
      };

      global.pdfa = function(html, selector) {
        if (!html || !selector) return [];
        var tag = selector.split('&&')[0].trim();
        var reg;
        if (tag.indexOf('.') === 0) {
          var cls = tag.substring(1);
          reg = new RegExp('(<[a-zA-Z0-9]+[^>]*class=["\\\'][^"\\\']*\\\\b' + cls + '\\\\b[^"\\\']*["\\\'][^>]*>[\\\\s\\\\S]*?<\\/[a-zA-Z0-9]+>)', 'gi');
        } else {
          reg = new RegExp('(<' + tag + '[^>]*>[\\\\s\\\\S]*?<\\/' + tag + '>)', 'gi');
        }
        var matches = html.match(reg);
        return matches || [];
      };
      global.parseDomForArray = global.pdfa;
    ''';

    final initEvalRet = jsRuntime.evaluate(initScript);
    if (initEvalRet.isError) {
      debugPrint('[HikerJsEngine] initScript ERROR: ${initEvalRet.stringResult}');
    }

    // 5. 注入通用跨平台垫片 (先注入基础库)
    await _injectUniversalShims();

    // 6. 注入模块加载器 $.require (后注入以拥有最高优先级)
    _injectModuleLoader();

    // 7. 执行规则预加载脚本 (preRule / prerule)
    if (rule.preRule != null && rule.preRule!.trim().isNotEmpty) {
      String preCode = rule.preRule!.trim();
      if (preCode.startsWith('js:')) {
        preCode = preCode.substring(3).trim();
      }
      try {
        jsRuntime.evaluate('''
          (function() {
            try {
              $preCode
            } catch(e) {
              sendMessage('__native_log', 'preRule 执行异常: ' + (e.message || e));
            }
          })();
        ''');
      } catch (e) {
        debugPrint('[HikerJsEngine] preRule 执行异常: $e');
      }
    }
  }

  Future<void> _injectUniversalShims() async {
    String shimCode = '';
    try {
      shimCode = await rootBundle.loadString('assets/shims/hiker-core-shim.bundle.js');
    } catch (_) {
      try {
        final f = File('assets/shims/hiker-core-shim.bundle.js');
        if (f.existsSync()) {
          shimCode = f.readAsStringSync();
        }
      } catch (_) {}
    }
    if (shimCode.isNotEmpty) {
      jsRuntime.evaluate(shimCode);
      jsRuntime.evaluate('''
        (function() {
          var savedSetResult = global.setResult;
          var savedPutMyVar = global.putMyVar;
          var savedGetMyVar = global.getMyVar;
          var savedClearMyVar = global.clearMyVar;
          var savedFetch = global.fetch;
          var savedGetHome = global.getHome;
          var savedToString = (global.\$ && global.\$.toString);

          if (typeof HikerCoreShim !== 'undefined' && HikerCoreShim.attachHikerCoreBuiltins) {
            try {
              HikerCoreShim.attachHikerCoreBuiltins(global);
            } catch(e) {}
          }

          // 恢复原生通信通道与海阔核心 API 的绝对支配权
          if (savedSetResult) global.setResult = savedSetResult;
          if (savedPutMyVar) global.putMyVar = savedPutMyVar;
          if (savedGetMyVar) global.getMyVar = savedGetMyVar;
          if (savedClearMyVar) global.clearMyVar = savedClearMyVar;
          if (savedFetch) global.fetch = savedFetch;
          if (savedGetHome) global.getHome = savedGetHome;

          // 保持 \$ 对象完整性并挂载 \$.toString
          global.\$ = global.\$ || {};
          if (savedToString) {
            global.\$.toString = savedToString;
          } else {
            global.\$.toString = function() {
              var args = Array.prototype.slice.call(arguments);
              var fn = args[0];
              if (typeof fn === 'function') {
                var passArgs = args.slice(1).map(function(a) { return JSON.stringify(a); }).join(',');
                return '(' + fn.toString() + ')(' + passArgs + ')';
              }
              return String(fn || '');
            };
          }
          global.\$\$\$ = global.\$;
          global.parseDomForArray = global.pdfa;
          global.parseDomForHtml = global.pdfh;
          global.parseDom = global.pdfh;
        })();
      ''');
    }
  }

  static Map<String, dynamic>? _safeMap(dynamic args) {
    if (args == null) return null;
    if (args is Map) return Map<String, dynamic>.from(args);
    if (args is String) {
      final s = args.trim();
      if (s.isEmpty) return null;
      try {
        final decoded = jsonDecode(s);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  void _registerCommunicationChannels() {
    // 0. 动态 UI Actions 响应式通道
    jsRuntime.onMessage('__native_uiAction', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return;
        final act = HikerUiAction.fromJson(map);
        collectedUiActions.add(act);
        onUiAction?.call(act);
      } catch (e) {
        debugPrint('[HikerJsEngine] parse uiAction error: $e');
      }
    });

    // 1. 结果回传通道 (自适应兼容 List 与 Map/JSON String)
    jsRuntime.onMessage('__postResult', (dynamic args) {
      try {
        dynamic data = args;
        if (data is String && data.trim().isNotEmpty) {
          try {
            data = jsonDecode(data);
          } catch (_) {}
        }
        if (data is List) {
          if (data.isNotEmpty || _resultItems.isEmpty) {
            _resultItems.clear();
            for (final item in data) {
              if (item is Map) {
                _resultItems.add(RuleItem.fromJson(Map<String, dynamic>.from(item)));
              }
            }
          }
        }
      } catch (e) {
        // ignore: avoid_print
        print('[HikerJsEngine] parse __postResult error: $e');
      } finally {
        if (!_resultCompleter.isCompleted) {
          _resultCompleter.complete(_resultItems);
        }
      }
    });

    // 1.5 原生同步网络通道 (海阔规则同步阻塞请求底层支撑)
    jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
      try {
        final map = _safeMap(args);
        if (map == null) return '';
        final url = map['url']?.toString() ?? '';
        if (url.isEmpty) return '';
        final method = (map['method'] ?? 'GET').toString().toUpperCase();
        final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : <String, dynamic>{};
        final body = map['body'];

        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
          final List<String> curlArgs = ['-s', '-L', '--compressed'];

          bool hasUa = false;
          bool hasCookie = false;
          headers.forEach((k, v) {
            if (k.toLowerCase() == 'user-agent') hasUa = true;
            if (k.toLowerCase() == 'cookie') hasCookie = true;
            curlArgs.addAll(['-H', '$k: $v']);
          });

          if (!hasUa) {
            final defaultUa = rule.ua != null && rule.ua!.isNotEmpty ? rule.ua! : AppHttpClient.defaultUa;
            curlArgs.addAll(['-H', 'User-Agent: $defaultUa']);
          }

          if (!hasCookie) {
            final savedCookie = _preloadedVars['${rule.title}@cookie'];
            if (savedCookie != null && savedCookie.isNotEmpty) {
              curlArgs.addAll(['-H', 'Cookie: $savedCookie']);
            }
          }

          if (!headers.containsKey('Accept') && !headers.containsKey('accept')) {
            curlArgs.addAll(['-H', 'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8']);
          }
          if (!headers.containsKey('Accept-Language') && !headers.containsKey('accept-language')) {
            curlArgs.addAll(['-H', 'Accept-Language: zh-CN,zh;q=0.9,en;q=0.8']);
          }

          if (method == 'POST') {
            curlArgs.addAll(['-X', 'POST']);
            if (body != null) {
              curlArgs.addAll(['--data-raw', body.toString()]);
            }
          }
          curlArgs.add(url);

          final result = Process.runSync('curl.exe', curlArgs, runInShell: true);
          if (result.exitCode == 0) {
            return result.stdout.toString();
          }
        }
      } catch (e) {
        // ignore: avoid_print
        print('[HikerJsEngine] __native_fetch_sync 异常: $e');
      }
      return '';
    });

    // 2. 异步网络通道 (处理真实网络请求)
    jsRuntime.onMessage('__native_fetch', (dynamic args) async {
      try {
        final map = _safeMap(args);
        if (map == null) return;
        final reqId = map['reqId']?.toString() ?? '';
        final url = map['url']?.toString() ?? '';
        final method = (map['method'] ?? 'GET').toString();
        final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null;
        final body = map['body'];
        final timeout = map['timeout'] is int ? map['timeout'] as int : 12000;

        final responseText = await AppHttpClient.instance.fetchText(
          url,
          method: method,
          headers: headers,
          data: body,
          timeoutMs: timeout,
        );

        final safeResponse = jsonEncode(responseText);
        jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');
      } catch (e) {
        if (args is Map && args['reqId'] != null) {
          final reqId = args['reqId'].toString();
          jsRuntime.evaluate('global.__rejectRequest("$reqId", "${e.toString()}");');
        }
      }
    });

    // 3. 变量持久化通道 (putMyVar / clearMyVar)
    jsRuntime.onMessage('__native_putMyVar', (dynamic args) async {
      try {
        final map = _safeMap(args);
        if (map == null) return;
        final k = map['key']?.toString();
        final v = map['value']?.toString();
        if (k != null && v != null) {
          await AppDatabase.instance.putVar(k, v);
        }
      } catch (_) {}
    });

    jsRuntime.onMessage('__native_clearMyVar', (dynamic args) async {
      try {
        final map = _safeMap(args);
        if (map == null) return;
        final k = map['key']?.toString();
        if (k != null) {
          await AppDatabase.instance.clearVar(k);
        }
      } catch (_) {}
    });

    // 4. 日志与提示
    jsRuntime.onMessage('__native_log', (dynamic args) {
      // ignore: avoid_print
      print('[HikerJS][${rule.title}] $args');
    });
  }

  void _injectModuleLoader() {
    final moduleLoader = '''
      var \$ = global.\$ || {};
      global.__subPages = ${jsonEncode(_subPages)};
      global.__moduleCache = {};

      // \$.require 与全局 require 模块加载器 (支持 CommonJS、函数闭包、网络动态加载与依赖缓存)
      global.require = function(path, options) {
        if (!path) return function() { return []; };
        var pathStr = String(path);
        var cleanPath = (pathStr.indexOf('hiker://page/') === 0 ? pathStr.substring(13) : pathStr).split('?')[0];
        if (global.__moduleCache[cleanPath]) {
          return global.__moduleCache[cleanPath];
        }

        // 1. 如果在 subPages 中定义
        if (global.__subPages && global.__subPages[cleanPath]) {
          var code = String(global.__subPages[cleanPath] || '').trim();
          if (code.indexOf('js:') === 0) {
            code = code.substring(3).trim();
          }
          var initialExports = {};
          var module = { exports: initialExports };
          var prevExports = \$.exports;
          \$.exports = module.exports;
          var evaluatedRes;
          try {
            evaluatedRes = eval.call(null, "(function(module, exports, \$){\\n" + code + "\\n})(module, module.exports, global.\$);");
          } catch(e) {
            try {
              evaluatedRes = eval.call(null, code);
            } catch(e2) {
              log('subPage eval error [' + cleanPath + ']: ' + (e2.stack || e2.message || e2));
            }
          }

          var res = undefined;
          if (typeof module.exports === 'function') {
            res = module.exports;
          } else if (typeof \$.exports === 'function') {
            res = \$.exports;
          } else if (module.exports && (module.exports !== initialExports || Object.keys(module.exports).length > 0)) {
            res = module.exports;
          } else if (\$.exports && (\$.exports !== initialExports || Object.keys(\$.exports).length > 0)) {
            res = \$.exports;
          } else if (evaluatedRes !== undefined) {
            res = evaluatedRes;
          } else {
            res = module.exports || \$.exports || {};
          }

          \$.exports = prevExports;
          global.__moduleCache[cleanPath] = res;
          // 符号提升至全局作用域
          if (res && typeof res === 'object') {
            for (var k in res) {
              if (res.hasOwnProperty(k) && typeof global[k] === 'undefined') {
                global[k] = res[k];
              }
            }
          }
          return res;
        }

        // 2. 如果是网络 URL
        if (pathStr.indexOf('http://') === 0 || pathStr.indexOf('https://') === 0) {
          try {
            var netCode = global.fetch(path);
            if (netCode && typeof netCode === 'string' && netCode.length > 0) {
              var netInitialExports = {};
              var netModule = { exports: netInitialExports };
              var netPrevExports = \$.exports;
              \$.exports = netModule.exports;
              var netEvaluated;
              try {
                netEvaluated = eval.call(null, "(function(module, exports, \$){\\n" + netCode + "\\n})(netModule, netModule.exports, global.\$);");
              } catch(ne) {
                try {
                  netEvaluated = eval.call(null, netCode);
                } catch(_) {}
              }
              var netRes = undefined;
              if (typeof netModule.exports === 'function') {
                netRes = netModule.exports;
              } else if (typeof \$.exports === 'function') {
                netRes = \$.exports;
              } else if (netModule.exports && (netModule.exports !== netInitialExports || Object.keys(netModule.exports).length > 0)) {
                netRes = netModule.exports;
              } else if (\$.exports && (\$.exports !== netInitialExports || Object.keys(\$.exports).length > 0)) {
                netRes = \$.exports;
              } else if (netEvaluated !== undefined) {
                netRes = netEvaluated;
              } else {
                netRes = netModule.exports || {};
              }
              \$.exports = netPrevExports;
              global.__moduleCache[cleanPath] = netRes;
              return netRes;
            }
          } catch(e) {
            log('require network error: ' + e);
          }
        }

        if (cleanPath === 'csdown') {
          return function() { return []; };
        }
        return function() { return []; };
      };
      \$.require = global.require;
      global.\$.require = global.require;
      global.\$\$\$ = global.\$;
    ''';
    final evalRet = jsRuntime.evaluate(moduleLoader);
    if (evalRet.isError) {
      debugPrint('[HikerJsEngine] _injectModuleLoader ERROR: ${evalRet.stringResult}');
    }
  }

  Future<List<RuleItem>> _executeSelectorRule(String selectorCode) async {
    String pageHtml = _preloadedHtml;
    if (pageHtml.isEmpty && (_preloadedUrl.startsWith('http://') || _preloadedUrl.startsWith('https://'))) {
      try {
        pageHtml = await AppHttpClient.instance.fetchText(
          _preloadedUrl,
          headers: rule.ua != null && rule.ua!.isNotEmpty ? {'User-Agent': rule.ua!} : null,
          timeoutMs: 10000,
        );
      } catch (_) {}
    }
    if (pageHtml.isEmpty) return [];

    final parts = selectorCode.split(';');
    if (parts.length < 2) return [];

    final listSelector = parts[0].trim();
    final titleSelector = parts.length > 1 ? parts[1].trim() : '';
    final imgSelector = parts.length > 2 ? parts[2].trim() : '';
    final descSelector = parts.length > 3 ? parts[3].trim() : '';
    final urlSelector = parts.length > 4 ? parts[4].trim() : '';
    final colTypeStr = parts.length > 5 ? parts[5].trim() : 'movie_3';

    final elements = HikerHtmlParser.pdfa(pageHtml, listSelector);
    final List<RuleItem> items = [];

    for (final el in elements) {
      final title = titleSelector.isNotEmpty && titleSelector != '*'
          ? HikerHtmlParser.pdfh(el, titleSelector)
          : '';
      final img = imgSelector.isNotEmpty && imgSelector != '*'
          ? HikerHtmlParser.pd(el, imgSelector, rule.url)
          : '';
      final desc = descSelector.isNotEmpty && descSelector != '*'
          ? HikerHtmlParser.pdfh(el, descSelector)
          : '';
      final url = urlSelector.isNotEmpty && urlSelector != '*'
          ? HikerHtmlParser.pd(el, urlSelector, rule.url)
          : '';

      if (title.isNotEmpty || img.isNotEmpty) {
        items.add(RuleItem(
          title: title.isNotEmpty ? title : '未知标题',
          img: img.isNotEmpty ? img : null,
          desc: desc.isNotEmpty ? desc : null,
          url: url.isNotEmpty ? url : null,
          colType: ArticleColType.fromString(colTypeStr),
        ));
      }
    }
    return items;
  }

  /// 执行通用代码块并等待结果回传
  Future<List<RuleItem>> executeCode(String rawCode) async {
    String code = rawCode.trim();

    // 1. 海阔复合选择器规则快速通路
    if (!code.startsWith('js:') && code.contains(';')) {
      return await _executeSelectorRule(code);
    }

    if (code.startsWith('js:')) {
      code = code.substring(3).trim();
    }
    if (code.isEmpty) {
      return [];
    }

    _resultItems.clear();
    if (_resultCompleter.isCompleted) {
      _resultCompleter = Completer<List<RuleItem>>();
    }

    // 智能补齐海阔规则最后表达式 return (同构海阔原生求值语义，兼容无 return 的规则如聚阅 yiji())
    String wrappedCode = code;
    if (!wrappedCode.contains('return ') && !wrappedCode.contains('setResult(')) {
      final lines = wrappedCode.split('\n');
      int lastIdx = -1;
      for (int i = lines.length - 1; i >= 0; i--) {
        final line = lines[i].trim();
        if (line.isNotEmpty && !line.startsWith('//') && !line.startsWith('/*')) {
          lastIdx = i;
          break;
        }
      }
      if (lastIdx != -1) {
        final lastLine = lines[lastIdx].trim();
        final trimmed = lastLine.endsWith(';') ? lastLine.substring(0, lastLine.length - 1).trim() : lastLine;
        final nonReturnPrefixes = ['let ', 'var ', 'const ', 'function ', 'if ', 'for ', 'while ', 'switch ', 'try ', 'catch ', '}', 'd.push'];
        bool isDecl = nonReturnPrefixes.any((p) => trimmed.startsWith(p));
        if (!isDecl && trimmed.isNotEmpty) {
          lines[lastIdx] = 'return ($trimmed);';
          wrappedCode = lines.join('\n');
        }
      }
    }

    try {
      final evalRet = jsRuntime.evaluate('''
        (function() {
          try {
            global.__hasSetResult = false;
            d = [];
            var __ret = (function() {
              $wrappedCode
            })();
            if (global.__hasSetResult) {
              return;
            }
            if (Array.isArray(__ret) && __ret.length > 0) {
              setResult(__ret);
            } else if (Array.isArray(d) && d.length > 0) {
              setResult(d);
            } else if (__ret && typeof __ret === 'object') {
              setResult(__ret);
            } else {
              sendMessage('__postResult', '[]');
            }
          } catch(e) {
            sendMessage('__native_log', '执行报错: ' + (e.message || e) + ' ' + (e.stack || '') + ' at line: ' + (e.lineNumber || 'unknown'));
            try {
              sendMessage('__native_log', '错误详情: ' + JSON.stringify(e));
            } catch(_) {}
            setResult([{
              title: '⚠️ 规则执行异常: ' + (e.message || e),
              col_type: 'text_center_1',
              desc: '请检查网络连接或规则脚本'
            }]);
          }
        })();
      ''');

      
      if (evalRet.isError) {
        // ignore: avoid_print
        print('[HikerJsEngine][${rule.title}] EVAL ERROR: ${evalRet.stringResult}');
      }

      return await _resultCompleter.future.timeout(
        const Duration(seconds: 12),
        onTimeout: () => _resultItems,
      );
    } catch (e) {
      return [
        RuleItem(
          title: '⚠️ 规则解析失败: $e',
          colType: ArticleColType.textCenter1,
        )
      ];
    }
  }

  /// 执行规则主页/分类入口 (find_rule)
  Future<List<RuleItem>> executeHome() async {
    return await executeCode(rule.findRule ?? '');
  }

  /// 释放引擎资源
  void dispose() {
    jsRuntime.dispose();
  }
}
