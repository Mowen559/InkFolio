import 'dart:io';

import 'dart:async';

import 'dart:convert';

import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;

import 'package:flutter/foundation.dart';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/export.dart' as pc;

import 'package:flutter_js/flutter_js.dart';

import '../../domain/models/rule.dart';

import '../../domain/models/rule_item.dart';

import '../../domain/models/col_type.dart';

import '../database/app_database.dart';

import '../network/http_client.dart';

import 'html_parser.dart';

import 'hiker_ui_actions.dart';

import '../market/rule_key_vault_service.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙箱 (全功能原生桥接，高兼容性)

class HikerJsEngine {

  /// 同步网络调用主机级智能熔断器 (记录失效或超时的 Host 与解封时间戳，彻底防御主线程反复卡死)
  static final Map<String, int> _circuitBreakerHosts = {};

  late final JavascriptRuntime jsRuntime;

  final HikerRule rule;

  // 接收规则执行输出结果的通道

  Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();

  final List<RuleItem> _resultItems = [];

  final List<HikerUiAction> collectedUiActions = [];

  Function(HikerUiAction action)? onUiAction;

  Function(List<RuleItem> items)? onInitialResult;

  VoidCallback? onRefresh;
  Function(bool refresh)? onBack;
  Function(String key, String value)? onVarChanged;

  Function(String title)? onPageTitleChanged;

  Function(String picUrl)? onPagePicUrlChanged;

  // 页面级持久化附加参数表 (对齐海阔官方 setPageParams / getPageParams 规范)

  Map<String, dynamic> pageParams = {};

  // 子页面缓存与原始对象表

  final Map<String, String> _subPages = {};

  final Map<String, dynamic> _rawPages = {};

  // 变量预热缓存

  Map<String, String> _preloadedVars = {};

  // 预取的网页 HTML 内容 (海阔视界核心环境变量)

  String _preloadedHtml = '';

  String _preloadedUrl = '';

  String get preloadedHtml => _preloadedHtml;

  bool _isDisposed = false;

  HikerJsEngine({required this.rule}) {

    // 显式禁用 flutter_js 内部脆弱的后台异步 fetch polyfill，使用海阔专属原生同步/异步通信网关

    jsRuntime = getJavascriptRuntime(xhr: false);

    _initSubPages();

  }

    /// 海阔多页面规则代码安全加固转换 (对齐 PC 端 HostAdapter.js)
  static String _transformSubPageRule(String path, String? name, String rawCode) {
    var code = rawCode;
    final isEng = path == 'eng' || name == 'eng' || name == '引擎';
    final isUi = path == 'ui' || name == 'ui' || name == '界面';
    final isSou = path == 'sou' || name == 'sou' || name == '搜索';

    // 1. 针对规则生成器/工厂类 eng 页面：为核心入口函数入参 C 提供安全默认值，并全面防护属性读取与直接访问
    if (isEng && !code.contains('playc: {}')) {
      try {
        code = 'var C = (typeof C !== "undefined" && C && typeof C === "object") ? C : { cats: [], type: "", playc: {} };\n$code';
        code = code.replaceAllMapped(
          RegExp(r'function\s+([a-zA-Z0-9_$]+)\s*\(\s*C\b([^)]*)\)\s*\{'),
          (m) => 'function ${m.group(1)}(C${m.group(2)}) { C = (typeof C !== "undefined" && C && typeof C === "object") ? C : { cats: [], type: "", playc: {} };',
        );
        code = code.replaceAllMapped(
          RegExp(r'\bC\.(cats|type|filters|host|render|drender|playc|ref|kind)\b'),
          (m) {
            final prop = m.group(1);
            if (prop == 'cats') return '((C && C.cats) || [])';
            if (prop == 'type') return '((C && C.type) || "")';
            if (prop == 'playc') return '((C && C.playc) || {})';
            return '((C && C.$prop) || undefined)';
          },
        );
      } catch (_) {}
    }

    // 2. 针对规则生成器 ui 页面：隔离 home 函数具名绑定，杜绝符号被 eng 模块覆盖
    if (isUi && !code.contains('__ui_home')) {
      try {
        code = code.replaceFirst('function home()', 'var __ui_home = function home()');
        code = code.replaceFirst(
          r'$.exports = { home: home,',
          r'$.exports = { home: (typeof __ui_home === "function" ? __ui_home : home),',
        );
      } catch (_) {}
    }

    // 3. 针对 sou 页面：item.show[2] 访问保护
    if (isSou && code.contains('item.show[2]')) {
      code = code.replaceAll('item.show[2]', '((item.show && item.show[2]) || "")');
    }

    return code;
  }

  void _initSubPages() {
    if (rule.pages != null && rule.pages!.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(rule.pages!);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) {
              final path = item['path']?.toString();
              final name = item['name']?.toString();
              final ruleCode = item['rule']?.toString();
              if (path != null && path.isNotEmpty) {
                final safeCode = ruleCode != null ? _transformSubPageRule(path, name, ruleCode) : null;
                final safeItem = Map<String, dynamic>.from(item);
                if (safeCode != null) safeItem['rule'] = safeCode;
                _rawPages[path] = safeItem;
                if (safeCode != null) _subPages[path] = safeCode;
              }
              if (name != null && name.isNotEmpty) {
                final safeCode = ruleCode != null ? _transformSubPageRule(path ?? '', name, ruleCode) : null;
                final safeItem = Map<String, dynamic>.from(item);
                if (safeCode != null) safeItem['rule'] = safeCode;
                _rawPages[name] = safeItem;
                if (safeCode != null) _subPages[name] = safeCode;
              }
            }
          }
        } else if (parsed is Map) {
          parsed.forEach((k, v) {
            if (v is Map) {
              final path = v['path']?.toString() ?? k.toString();
              final name = v['name']?.toString();
              final ruleCode = v['rule']?.toString();
              if (path.isNotEmpty) {
                final safeCode = ruleCode != null ? _transformSubPageRule(path, name, ruleCode) : null;
                final safeItem = Map<String, dynamic>.from(v);
                if (safeCode != null) safeItem['rule'] = safeCode;
                _rawPages[path] = safeItem;
                if (safeCode != null) _subPages[path] = safeCode;
              }
              if (name != null && name.isNotEmpty) {
                final safeCode = ruleCode != null ? _transformSubPageRule(path, name, ruleCode) : null;
                final safeItem = Map<String, dynamic>.from(v);
                if (safeCode != null) safeItem['rule'] = safeCode;
                _rawPages[name] = safeItem;
                if (safeCode != null) _subPages[name] = safeCode;
              }
            }
          });
        }
      } catch (_) {}
    }
  }

  /// 安全转义 JSON/JS 字符串，消除 U+2028 (Line Separator) 与 U+2029 (Paragraph Separator)

  /// 彻底解决 JavaScript 词法分析器在单行字符串字面量中抛出 SyntaxError: unexpected end of string 的经典大坑

  static String _sanitizeJsonForJs(String jsonStr) {

    return jsonStr

        .replaceAll('\u0000', '')

        .replaceAll('\u2028', r'\u2028')

        .replaceAll('\u2029', r'\u2029');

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

    int? myIndex,

    String? initialHtml,

    Map<String, dynamic>? initialPageParams,

  }) async {

    // 0. 异步触发远端密钥库增量同步（不阻塞沙箱初始化与首屏执行）
    unawaited(RuleKeyVaultService.instance.syncVault());

    // 1. 预热该规则专属的前缀变量

    try {

      _preloadedVars = await AppDatabase.instance.getVarsByPrefix('${rule.title}@');

    } catch (_) {

      _preloadedVars = {};

    }

    if (initialPageParams != null && initialPageParams.isNotEmpty) {

      pageParams.addAll(initialPageParams);

    }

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

    // 核心对齐：如果当前 URL 是 hiker://page/xxx 子页面，自动从子页面定义或主规则继承真实 HTTP 地址预取网页 HTML

    if (fetchUrl.startsWith('hiker://page/')) {

      final subPath = fetchUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();

      final subPageInfo = getSubPage(subPath);

      String inheritedUrl = '';

      if (subPageInfo != null && subPageInfo['url'] != null && subPageInfo['url'].toString().startsWith('http')) {

        inheritedUrl = subPageInfo['url'].toString();

      } else {

        inheritedUrl = rule.url;

      }

      if (inheritedUrl.contains('##')) {

        for (final p in inheritedUrl.split('##')) {

          if (p.startsWith('http://') || p.startsWith('https://')) {

            inheritedUrl = p;

            break;

          }

        }

      }

      if (inheritedUrl.startsWith('http://') || inheritedUrl.startsWith('https://')) {

        fetchUrl = inheritedUrl;

      }

    }

    _preloadedUrl = fetchUrl;

    if (initialHtml != null && initialHtml.isNotEmpty) {

      _preloadedHtml = initialHtml;

    } else {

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

    }

    // ignore: avoid_print

    print('[initSandbox STEP 0 evaluate micro-kernel]');

    // 0. 注入微内核不可破坏全局对象 (确保 global / window / $ 恒定存在，防御后续任何脚本语法异常触发雪崩)

    jsRuntime.evaluate('''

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

    ''');

    // 3. 注册核心通信管道

    _registerCommunicationChannels();

    // 4. 提取当前 URL 中的查询参数构造 MY_PARAMS 并深度聚合 pageParams

    final paramsMap = <String, dynamic>{};

    try {

      final uri = Uri.tryParse(currentUrl);

      if (uri != null && uri.hasQuery) {

        paramsMap.addAll(uri.queryParameters);

      }

    } catch (_) {}

    paramsMap.addAll(pageParams);

    final myParamsJson = _sanitizeJsonForJs(jsonEncode(paramsMap));

    // 5. 注入标准 JS 全局运行时环境变量 (全部变量严格经由 JSON 转义与 U+2028/2029 净化，严防换行符与引号破坏 JS 语法)

    // 裁剪超大冗余 pages 与 source_json，避免向 QuickJS evaluate 注入过大 AST 导致堆栈溢出 (Stack Overflow)

    final safeRuleMap = {

      'id': rule.id,

      'title': rule.title,

      'author': rule.author,

      'version': rule.version,

      'url': rule.url,

      'col_type': rule.colType,

      'type': rule.type,

      'class_name': rule.className,

      'class_url': rule.classUrl,

    };

    final ruleJson = _sanitizeJsonForJs(jsonEncode(safeRuleMap));

    final varCacheJson = _sanitizeJsonForJs(jsonEncode(_preloadedVars));

    final htmlJson = _sanitizeJsonForJs(jsonEncode(_preloadedHtml));

    final currentUrlJson = _sanitizeJsonForJs(jsonEncode(currentUrl));

    final myCateJson = _sanitizeJsonForJs(jsonEncode(myCate));

    final inputJson = _sanitizeJsonForJs(jsonEncode(input));

    final ruleUrlJson = _sanitizeJsonForJs(jsonEncode(rule.url));

    final defaultUaJson = _sanitizeJsonForJs(jsonEncode(AppHttpClient.defaultUa));

    final preloadedUrlJson = _sanitizeJsonForJs(jsonEncode(_preloadedUrl));

    final initScript = '''

      var global = (typeof globalThis !== 'undefined') ? globalThis : this;

      var window = global;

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

      var MY_URL = $currentUrlJson;

      var MY_PAGE = $page;

      var MY_CATE = $myCateJson;

      var input = $inputJson;

      var MY_INDEX = ${myIndex ?? 'undefined'};

      var MY_HOME = $ruleUrlJson;

      var PC_UA = $defaultUaJson;

      var MY_PARAMS = $myParamsJson;

      var params = MY_PARAMS;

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

      global.fetch = function(url, options) {

        url = String(url || '');

        // 核心同步拦截 1: hiker://page/xxx 返回该子页面的原始完整对象 (包含 rule, path, name)

        if (url.indexOf('hiker://page/') === 0) {

          var p = url.replace(/^hiker:\\/\\/page\\//, '').split('?')[0];

          var rawObj = (global.__rawPagesMap && global.__rawPagesMap[p]) || { path: p, rule: '' };

          return JSON.stringify(rawObj);

        }

        // 核心同步拦截 2: hiker://home@xxx 返回规则信息 (对齐海阔生态: 真实探测已安装规则，未安装则返回空字符串防假阳性)

        if (url.indexOf('hiker://home@') === 0) {

          var homeTitle = url.replace(/^hiker:\\/\\/home@/, '').split('?')[0];

          if (homeTitle === MY_RULE.title) {

            return JSON.stringify(MY_RULE);

          }

          var ruleInfo = '';

          try {

            ruleInfo = sendMessage('__native_getRuleByTitle', homeTitle);

          } catch(e) {}

          return (typeof ruleInfo === 'string' && ruleInfo.length > 0) ? ruleInfo : '';

        }

        // 核心同步拦截 3: hiker://files/ 本地文件直接返回空防崩

        if (url.indexOf('hiker://files/') === 0) {

          return '';

        }

        // 核心同步拦截 3.5: hiker://assets/beautify.js 等脚本垫片

        if (url.indexOf('beautify.js') !== -1) {

          return 'window.js_beautify = function(code) { return String(code || ""); };';

        }

        // 核心同步拦截 4: 如果请求的是当前预取的网页且已成功预取，直接同步返回；若未预取成功则放行真实网络请求

        if ((url === global.MY_URL || url === global.__preloadedUrl) && global.html && String(global.html).length > 0) {

          return global.html;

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

        // 原生同步通道获取网络数据 (海阔标准同步生态，杜绝 Promise 对象污染同步 JSON.parse)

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

        var safeRet = (syncRet !== undefined && syncRet !== null && typeof syncRet === 'string') ? syncRet : '';

        var retStr = new String(safeRet);

        retStr.then = function(onResolve) {

          if (typeof onResolve === 'function') return onResolve(safeRet);

          return retStr;

        };

        retStr.catch = function() { return retStr; };

        retStr.body = safeRet;

        return retStr;

      };

      global.request = global.fetch;

      global.post = function(url, dataOrOptions, headers) {

        var opt = { method: 'POST' };

        if (dataOrOptions && typeof dataOrOptions === 'object' && (dataOrOptions.body || dataOrOptions.headers || dataOrOptions.data)) {

          opt.body = dataOrOptions.body || dataOrOptions.data || '';

          opt.headers = dataOrOptions.headers || {};

          if (dataOrOptions.timeout) opt.timeout = dataOrOptions.timeout;

        } else {

          opt.body = dataOrOptions;

          opt.headers = headers;

        }

        return global.fetch(url, opt);

      };

      global.get = function(url, headers) {

        return global.fetch(url, { method: 'GET', headers: headers });

      };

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

    final initEvalRet = jsRuntime.evaluate(initScript);

    if (initEvalRet.isError) {

      debugPrint('[HikerJsEngine] initScript ERROR: ${initEvalRet.stringResult}');

      final lines = initScript.split('\n');

      for (var i = 0; i < lines.length; i++) {

        if (i >= 1260 && i <= 1275) {

          debugPrint('INIT LINE ${i + 1}: ${lines[i]}');

        }

      }

    }

    // ignore: avoid_print

    print('[initSandbox] 1. initScript evaluated, isError: ${initEvalRet.isError}');

    // 5. 注入通用跨平台垫片 (先注入基础库)

    await _injectUniversalShims();

    // ignore: avoid_print

    print('[initSandbox] 2. _injectUniversalShims done');

    // 6. 注入模块加载器 $.require (后注入以拥有最高优先级)

    _injectModuleLoader();

    // ignore: avoid_print

    print('[initSandbox] 3. _injectModuleLoader done');

    // 7. 执行规则预加载脚本 (preRule / prerule)

    await executePreRule();

  }

  bool _preRuleExecuted = false;

  /// 执行规则预加载脚本 (preRule / prerule)

  Future<void> executePreRule({bool force = false}) async {

    if (_preRuleExecuted && !force) return;

    if (rule.preRule == null || rule.preRule!.trim().isEmpty) {

      _preRuleExecuted = true;

      return;

    }

    String preCode = rule.preRule!.trim();

    if (preCode.startsWith('js:')) {

      preCode = preCode.substring(3).trim();

    }

    if (preCode.isEmpty) {

      _preRuleExecuted = true;

      return;

    }

    try {

      final sanitized = _sanitizeJsonForJs(jsonEncode(preCode));

      jsRuntime.evaluate('''

        global.__preRuleSource = $sanitized;

        try {

          (0, eval)($sanitized);

        } catch(e) {

          try {

            sendMessage('__native_log', 'preRule 执行异常: ' + (e.message || e));

          } catch(_) {}

        }

      ''');

      _preRuleExecuted = true;

    } catch (e) {

      debugPrint('[HikerJsEngine] preRule 执行异常: $e');

    }

  }

  Future<void> _injectUniversalShims() async {

    // 0. QuickJS 引擎原生 BigInt 垫片守卫 (彻底根除 HikerCoreShim attach 异常)

    jsRuntime.evaluate('''

      var global = (typeof globalThis !== 'undefined') ? globalThis : this;

      var window = global;

      if (typeof BigInt === 'undefined') {

        global.BigInt = function(v) {

          if (typeof v === 'string') {

            var n = parseInt(v, 10);

            return isNaN(n) ? 0 : n;

          }

          return Math.floor(Number(v) || 0);

        };

      }

    ''');

    // 0.5 注入标准 CryptoJS 全功能加密套件 (彻底防御 aliUtil.getCryptoJS 递归死循环与 C 栈溢出)

    String cryptoCode = '';

    final cf = File('assets/shims/crypto-js.js');

    if (cf.existsSync()) {

      cryptoCode = cf.readAsStringSync();

    } else {

      try {

        cryptoCode = await rootBundle.loadString('assets/shims/crypto-js.js');

      } catch (_) {}

    }

    if (cryptoCode.isNotEmpty) {

      final resCrypto = jsRuntime.evaluate(cryptoCode);

      if (resCrypto.isError) {

        debugPrint('[HikerJsEngine] CryptoJS 预装载告警: \${resCrypto.stringResult}');

      }

    }

    String shimCode = '';

    final f = File('assets/shims/hiker-core-shim.bundle.js');

    if (f.existsSync()) {

      shimCode = f.readAsStringSync();

    } else {

      try {

        shimCode = await rootBundle.loadString('assets/shims/hiker-core-shim.bundle.js');

      } catch (_) {}

    }

    if (shimCode.isNotEmpty) {

      // ignore: avoid_print

      print('[_injectUniversalShims] Evaluating shimCode (len: ${shimCode.length})...');

      final res1 = jsRuntime.evaluate(shimCode);

      // ignore: avoid_print

      print('[_injectUniversalShims] shimCode evaluated, isError: ${res1.isError}');

      final res2 = jsRuntime.evaluate('''

        (function() {

          var savedSetResult = global.setResult;

          var savedPutMyVar = global.putMyVar;

          var savedGetMyVar = global.getMyVar;

          var savedClearMyVar = global.clearMyVar;

          var savedFetch = global.fetch;

          var savedGetHome = global.getHome;

          var savedRefreshPage = global.refreshPage;

          var savedBack = global.back;

          var savedConfirm = global.confirm;

          var savedAlert = global.alert;

          var savedUrlEncode = global.urlEncode;

          var savedUrlDecode = global.urlDecode;

          var savedToString = (global.\$ && global.\$.toString);

          if (typeof HikerCoreShim !== 'undefined' && HikerCoreShim.attachHikerCoreBuiltins) {

            try {

              var hostBridge = {

                httpRequest: function(url, options) {

                  return global.fetch(url, options);

                },

                onResult: function(data) {

                  if (savedSetResult) savedSetResult(data);

                },

                toast: function(msg) {

                  sendMessage('__native_toast', String(msg));

                },

                showLoading: function(text) {

                  sendMessage('__native_showLoading', String(text || ''));

                },

                hideLoading: function() {

                  sendMessage('__native_hideLoading', '');

                },

                storage: {

                  setItem: function(k, v) { global.putMyVar(k, v); },

                  getItem: function(k, def) { return global.getMyVar(k, def); },

                  clearItem: function(k) { global.clearMyVar(k); }

                }

              };

              var initialCtx = {

                input: global.input,

                MY_URL: global.MY_URL,

                MY_PAGE: global.MY_PAGE,

                MY_CATE: global.MY_CATE,

                MY_KEYWORD: global.MY_KEYWORD,

                KEYWORD: global.KEYWORD,

                MY_RULE: global.MY_RULE,

                MY_PARAMS: global.MY_PARAMS

              };

              HikerCoreShim.attachHikerCoreBuiltins(global, hostBridge, initialCtx);

            } catch(e) {

              sendMessage('__native_log', 'HikerCoreShim attach 异常: ' + (e.message || e));

            }

          }

          // 恢复原生通信通道与海阔核心 API 的绝对支配权

          if (savedSetResult) global.setResult = savedSetResult;

          if (savedPutMyVar) global.putMyVar = savedPutMyVar;

          if (savedGetMyVar) global.getMyVar = savedGetMyVar;

          if (savedClearMyVar) global.clearMyVar = savedClearMyVar;

          if (savedFetch) global.fetch = savedFetch;

          if (savedGetHome) global.getHome = savedGetHome;

          if (savedRefreshPage) {

            global.refreshPage = savedRefreshPage;

            window.refreshPage = savedRefreshPage;

          }

          if (savedBack) {

            global.back = savedBack;

            window.back = savedBack;

          }

          if (savedConfirm) {

            global.confirm = savedConfirm;

            window.confirm = savedConfirm;

          }

          if (savedAlert) {

            global.alert = savedAlert;

            window.alert = savedAlert;

          }

          if (savedUrlEncode) {

            global.urlEncode = savedUrlEncode;

            window.urlEncode = savedUrlEncode;

          }

          if (savedUrlDecode) {

            global.urlDecode = savedUrlDecode;

            window.urlDecode = savedUrlDecode;

          }

          // 构建全功能海阔原生 URL DSL 链式构造器 (URLBuilder / lazyRule / rule / toString / require)

          function _buildHikerUrlBuilder(url, title, col, defIdx) {

            var targetUrl = url !== undefined ? String(url) : '';

            var targetTitle = title !== undefined ? String(title) : '';

            var builder = {

              __hikerUrl: true,

              url: targetUrl,

              title: targetTitle,

              columns: col || 1,

              defaultIndex: defIdx !== undefined ? defIdx : -1,

              actions: [],

              lazyRule: function(rule) {

                var args = Array.prototype.slice.call(arguments, 1);

                var code = typeof rule === 'function'

                  ? '(' + rule.toString() + ')(' + args.map(function(a){ return JSON.stringify(a); }).join(',') + ')'

                  : String(rule || '');

                this.actions.push(['lazyRule', '.js:' + code]);

                return this;

              },

              rule: function(rule) {

                var args = Array.prototype.slice.call(arguments, 1);

                var code = typeof rule === 'function'

                  ? '(' + rule.toString() + ')(' + args.map(function(a){ return JSON.stringify(a); }).join(',') + ')'

                  : String(rule || '');

                this.actions.push(['rule', '.js:' + code]);

                return this;

              },

              select: function() { return this; },

              confirm: function() { return this; },

              input: function() { return this; },

              x5Lazy: function() { return this; },

              webLazy: function() { return this; },

              toString: function() {

                var res = this.url;

                for (var i = 0; i < this.actions.length; i++) {

                  var act = this.actions[i];

                  if (act[0] === 'lazyRule') res += '@lazyRule=' + act[1];

                  else if (act[0] === 'rule') res += '@rule=' + act[1];

                }

                return res;

              }

            };

            return builder;

          }

          var _safeBeautify = function(code) { return String(code || ''); };

          var _existingDollar = (typeof global['\$'] === 'function') ? global['\$'] : null;

          var _existingToString = savedToString || (global['\$'] && global['\$'].toString);

          var _existingRequire = (global['\$'] && global['\$'].require) || global.require;

          var hikerDollar = function() {

            if (_existingDollar) {

              try {

                var r = _existingDollar.apply(global, arguments);

                if (r) return r;

              } catch(_) {}

            }

            return _buildHikerUrlBuilder.apply(null, arguments);

          };

          // 静态链式工厂与辅助方法挂载

          hikerDollar.lazyRule = function(rule) {

            var b = _buildHikerUrlBuilder('');

            return b.lazyRule.apply(b, arguments);

          };

          hikerDollar.rule = function(rule) {

            var b = _buildHikerUrlBuilder('');

            return b.rule.apply(b, arguments);

          };

          hikerDollar.toString = function() {

            if (typeof _existingToString === 'function') {

              return _existingToString.apply(global, arguments);

            }

            var args = Array.prototype.slice.call(arguments);

            var fn = args[0];

            if (typeof fn === 'function') {

              var passArgs = args.slice(1).map(function(a) { return JSON.stringify(a); }).join(',');

              return '(' + fn.toString() + ')(' + passArgs + ')';

            }

            return String(fn || '');

          };

          hikerDollar.require = _existingRequire || global.require;

          hikerDollar.exports = (global['\$'] && global['\$'].exports) || {};

          hikerDollar.hiker = (global['\$'] && global['\$'].hiker) || { window: global.window || global };

          var _oldDollarObj = global['\$'];

          if (_oldDollarObj && typeof _oldDollarObj === 'object' || typeof _oldDollarObj === 'function') {

            for (var k in _oldDollarObj) {

              if (Object.prototype.hasOwnProperty.call(_oldDollarObj, k)) {

                hikerDollar[k] = _oldDollarObj[k];

              }

            }

          }

          global['\$'] = hikerDollar;

          global['\$\$\$'] = hikerDollar;

          window['\$'] = hikerDollar;

          window['\$\$\$'] = hikerDollar;

          if (global.window && !global.window.js_beautify) global.window.js_beautify = _safeBeautify;

          if (global['\$'].hiker && !global['\$'].hiker.window) global['\$'].hiker.window = global.window || global;

          if (global['\$'].hiker.window && !global['\$'].hiker.window.js_beautify) global['\$'].hiker.window.js_beautify = _safeBeautify;

          global.parseDomForArray = global.pdfa;

          global.parseDomForHtml = global.pdfh;

          global.parseDom = global.pdfh;

          global.request = global.fetch;

          global.post = function(url, dataOrOptions, headers) {

            var opt = { method: 'POST' };

            if (dataOrOptions && typeof dataOrOptions === 'object' && (dataOrOptions.body || dataOrOptions.headers || dataOrOptions.data)) {

              opt.body = dataOrOptions.body || dataOrOptions.data || '';

              opt.headers = dataOrOptions.headers || {};

              if (dataOrOptions.timeout) opt.timeout = dataOrOptions.timeout;

            } else {

              opt.body = dataOrOptions;

              opt.headers = headers;

            }

            return global.fetch(url, opt);

          };

          global.get = function(url, headers) {

            return global.fetch(url, { method: 'GET', headers: headers });

          };

          // 彻底锁定 toast / showLoading / hideLoading 根除递归死循环

          global.toast = function(msg) {

            sendMessage('__native_toast', String(msg));

          };

          global.showLoading = function(text) {

            sendMessage('__native_showLoading', String(text || ''));

          };

          global.hideLoading = function() {

            sendMessage('__native_hideLoading', '');

          };

          // 彻底优化与守卫 java.lang.Thread.sleep (消除恶性 20 秒倒计时死循环)

          if (global.java && global.java.lang && global.java.lang.Thread) {

            global.java.lang.Thread.sleep = function(ms) {

              return;

            };

          }

          if (global.Thread) {

            global.Thread.sleep = function(ms) {

              return;

            };

          }

          // 重新锁定 storage0 与 storage 绝对权威 (轻云听书等海量规则必备)

          var storage0 = {

            getMyVar: function(key, def) { return global.getMyVar(key, def); },

            putMyVar: function(key, val) { return global.putMyVar(key, val); },

            clearMyVar: function(key) { return global.clearMyVar(key); },

            getItem: function(key, def) { return global.getMyVar(key, def); },

            setItem: function(key, val) { return global.putMyVar(key, val); },

            clearItem: function(key) { return global.clearMyVar(key); },

            deleteItem: function(key) { return global.clearMyVar(key); },

            get: function(key, def) { return global.getMyVar(key, def); },

            put: function(key, val) { return global.putMyVar(key, val); }

          };

          global.storage0 = storage0;

          global.storage = storage0;

          // 重新锁定搜索模式配置存取

          global.getSearchMode = function() {

            var v = global.getItem('searchMode', '0');

            return (v === '1' || v === 1) ? 1 : 0;

          };

          global.setSearchMode = function(mode) {

            global.setItem('searchMode', String(mode || 0));

          };

          // 彻底同步 Java、Android、XPath 与密码学顶层全局变量

          var _globalKeys = [

            'java', 'javax', 'Packages', 'android', 'com', 'org', 'androidx',

            'xpath', 'xpa', 'xpathArray',

            'Cipher', 'SecretKeySpec', 'IvParameterSpec', 'GCMParameterSpec', 'MessageDigest', 'Mac',

            'BigInteger', 'BigDecimal', 'SimpleDateFormat', 'DecimalFormat',

            'JSONObject', 'JSONArray', 'ArrayList', 'HashMap', 'HashSet', 'TreeSet',

            'md5', 'base64Encode', 'base64Decode', 'urlEncode', 'urlDecode'

          ];

          for (var i = 0; i < _globalKeys.length; i++) {

            var k = _globalKeys[i];

            if (global[k] !== undefined) {

              if (typeof window !== 'undefined') window[k] = global[k];

              if (typeof globalThis !== 'undefined') globalThis[k] = global[k];

            }

          }

        })();

      ''');

      jsRuntime.evaluate('''

        var java = global.java;

        var javax = global.javax;

        var Packages = global.Packages;

        var android = global.android;

        var com = global.com;

        var org = global.org;

        var xpath = global.xpath;

        var xpa = global.xpa;

        var xpathArray = global.xpathArray;

        var Cipher = global.Cipher;

        var SecretKeySpec = global.SecretKeySpec;

        var IvParameterSpec = global.IvParameterSpec;

        var GCMParameterSpec = global.GCMParameterSpec;

        var BigInteger = global.BigInteger;

        var BigDecimal = global.BigDecimal;

        var SimpleDateFormat = global.SimpleDateFormat;

        var DecimalFormat = global.DecimalFormat;

        var JSONObject = global.JSONObject;

        var JSONArray = global.JSONArray;

        var ArrayList = global.ArrayList;

        var HashMap = global.HashMap;

        var md5 = global.md5;

        var base64Encode = global.base64Encode;

        var base64Decode = global.base64Decode;

        var urlEncode = global.urlEncode;

        var urlDecode = global.urlDecode;

        // 重新锁定 CryptoJS 与 getCryptoJS 绝对权威 (杜绝海阔规则 aliUtil 等递归死循环)

        global.getCryptoJS = function() {

          return "/* CryptoJS is ready in global */";

        };

        window.getCryptoJS = global.getCryptoJS;

        if (typeof CryptoJS !== 'undefined') {

          global.CryptoJS = CryptoJS;

          window.CryptoJS = CryptoJS;

        }

        var CryptoJS = global.CryptoJS;

        var getCryptoJS = global.getCryptoJS;

        // 全局对象环境同步 (已由 @deepcloud/hiker-shims 统一标准打包支持)
        if (typeof window !== 'undefined') {
          window.android = global.android;
          window.java = global.java;
          window.Packages = global.Packages;
        }

        global.importClass = global.importClass || function() {};
        global.importPackage = global.importPackage || function() {};
        global.JavaImporter = global.JavaImporter || function() { return {}; };

      ''');

      // ignore: avoid_print

      print('[_injectUniversalShims] post-shim evaluated, isError: ${res2.isError}, result: ${res2.stringResult}');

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

        if (map == null) return null;

        final act = HikerUiAction.fromJson(map);

        collectedUiActions.add(act);

        onUiAction?.call(act);

      } catch (e) {

        debugPrint('[HikerJsEngine] parse uiAction error: $e');

      }

      return null;

    });

    // 0.5 页面刷新通道 (refreshPage 触发原生宿主数据重载)

    jsRuntime.onMessage('__native_refreshPage', (dynamic _) {

      onRefresh?.call();

      return null;

    });

    // 0.55 页面返回与出栈通道 (back 触发关闭当前子页面并可选刷新父页面)
    jsRuntime.onMessage('__native_back', (dynamic args) {
      bool refresh = false;
      try {
        if (args is String && args.isNotEmpty) {
          final m = jsonDecode(args);
          refresh = m['refresh'] == true;
        }
      } catch (_) {}
      onBack?.call(refresh);
      return null;
    });

    // 0.6 页面级参数持久化通道 (setPageParams 深度同步)

    jsRuntime.onMessage('__native_setPageParams', (dynamic args) {

      try {

        if (_isDisposed) return null;

        if (args is Map) {

          pageParams = Map<String, dynamic>.from(args);

        } else if (args is String && args.isNotEmpty) {

          try {

            final decoded = jsonDecode(args);

            if (decoded is Map) {

              pageParams = Map<String, dynamic>.from(decoded);

            }

          } catch (_) {}

        }

      } catch (_) {}

      return null;

    });

    // 0.7 页面标题与图片修改通道

    jsRuntime.onMessage('__native_setPageTitle', (dynamic args) {

      try {

        if (_isDisposed) return null;

        final title = args?.toString() ?? '';

        if (title.isNotEmpty) {

          onPageTitleChanged?.call(title);

        }

      } catch (_) {}

      return null;

    });

    jsRuntime.onMessage('__native_setPagePicUrl', (dynamic args) {

      try {

        if (_isDisposed) return null;

        final pic = args?.toString() ?? '';

        if (pic.isNotEmpty) {

          onPagePicUrlChanged?.call(pic);

        }

      } catch (_) {}

      return null;

    });

    // 0.8 获取已安装规则元数据通道 (fetch('hiker://home@xxx') 规则生态对齐)

    jsRuntime.onMessage('__native_getRuleByTitle', (dynamic args) {

      try {

        if (_isDisposed) return '';

        final queryTitle = args?.toString().trim() ?? '';

        if (queryTitle.isEmpty) return '';

        if (queryTitle == rule.title) {

          return jsonEncode({

            'title': rule.title,

            'url': rule.url,

            'find_rule': rule.findRule ?? '',

          });

        }

        final cached = AppDatabase.getCachedRuleByTitle(queryTitle);

        if (cached != null) {

          return jsonEncode({

            'title': cached.title,

            'url': cached.url,

            'find_rule': cached.findRule ?? '',

          });

        }

      } catch (_) {}

      return '';

    });

    // 0.9 本地虚拟文件系统映射 (hiker://files/ -> 沙箱本地缓存目录，支持去广告重写 m3u8 播放)

    jsRuntime.onMessage('__native_getPath', (dynamic args) {

      try {

        if (_isDisposed) return '';

        final target = _resolveHikerFile(args?.toString() ?? '');

        if (target == null) return '';

        return Uri.file(target.path).toString();

      } catch (_) {

        return '';

      }

    });

    jsRuntime.onMessage('__native_writeFile', (dynamic args) {

      try {

        if (_isDisposed) return false;

        final map = args is Map ? args : jsonDecode(args.toString());

        final filePath = map['path']?.toString() ?? '';

        final content = map['content']?.toString() ?? '';

        final target = _resolveHikerFile(filePath);

        if (target == null) return false;

        target.parent.createSync(recursive: true);

        target.writeAsStringSync(content);

        return true;

      } catch (_) {

        return false;

      }

    });

    jsRuntime.onMessage('__native_readFile', (dynamic args) {

      try {

        if (_isDisposed) return '';

        final target = _resolveHikerFile(args?.toString() ?? '');

        if (target != null && target.existsSync()) {

          return target.readAsStringSync();

        }

      } catch (_) {}

      return '';

    });

    jsRuntime.onMessage('__native_fileExist', (dynamic args) {

      try {

        if (_isDisposed) return false;

        final target = _resolveHikerFile(args?.toString() ?? '');

        return target != null && target.existsSync();

      } catch (_) {

        return false;

      }

    });

    jsRuntime.onMessage('__native_deleteFile', (dynamic args) {

      try {

        if (_isDisposed) return false;

        final target = _resolveHikerFile(args?.toString() ?? '');

        if (target != null && target.existsSync()) {

          target.deleteSync();

        }

        return true;

      } catch (_) {

        return false;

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

          if (_resultItems.isNotEmpty) {

            onInitialResult?.call(List<RuleItem>.from(_resultItems));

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

      return null;

    });

    // 1.5 原生同步网络通道 (海阔规则同步阻塞请求底层支撑)

    jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {

      try {

        final map = _safeMap(args);

        if (map == null) return '';

        final url = map['url']?.toString() ?? '';

        if (url.isEmpty) return '';

        // 域名级智能熔断防护：若该 Host 刚刚超时或无法连接，30 秒内秒级熔断返回空串，拯救 Flutter 主线程 UI 渲染
        final uri = Uri.tryParse(url);
        final host = uri?.host.toLowerCase() ?? '';
        if (host.isNotEmpty) {
          final blockedUntil = _circuitBreakerHosts[host];
          if (blockedUntil != null && DateTime.now().millisecondsSinceEpoch < blockedUntil) {
            // ignore: avoid_print
            print('[HikerJsEngine] 域名处于超时熔断保护期，秒级放行防卡死: $host');
            return '';
          }
        }

        // ignore: avoid_print

        print('[HikerJsEngine] __native_fetch_sync URL: $url');

        final method = (map['method'] ?? 'GET').toString().toUpperCase();

        final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : <String, dynamic>{};

        final body = map['body'];

        if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {

          final timeoutMs = (map['timeout'] is num) ? (map['timeout'] as num).toInt() : 3000;

          // 桌面端同步阻塞调用严禁长时间冻结 UI 线程：
          // 1. 连接超时硬性限制在 1 秒内（超时直接熔断）
          // 2. 总传输超时压减至 1~2 秒，彻底防御主线程卡死
          final maxSec = (timeoutMs / 1000).ceil().clamp(1, 2);

          const connSec = 1;

          final List<String> baseCurlArgs = ['-s', '-L', '--compressed', '--max-time', '$maxSec', '--connect-timeout', '$connSec'];

          bool hasUa = false;

          bool hasCookie = false;

          headers.forEach((k, v) {

            if (k.toLowerCase() == 'user-agent') hasUa = true;

            if (k.toLowerCase() == 'cookie') hasCookie = true;

            baseCurlArgs.addAll(['-H', '$k: $v']);

          });

          if (!hasUa) {

            final defaultUa = rule.ua != null && rule.ua!.isNotEmpty ? rule.ua! : AppHttpClient.defaultUa;

            baseCurlArgs.addAll(['-H', 'User-Agent: $defaultUa']);

          }

          if (!hasCookie) {

            final savedCookie = _preloadedVars['${rule.title}@cookie'];

            if (savedCookie != null && savedCookie.isNotEmpty) {

              baseCurlArgs.addAll(['-H', 'Cookie: $savedCookie']);

            }

          }

          if (!headers.containsKey('Accept') && !headers.containsKey('accept')) {

            baseCurlArgs.addAll(['-H', 'Accept: text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8']);

          }

          if (!headers.containsKey('Accept-Language') && !headers.containsKey('accept-language')) {

            baseCurlArgs.addAll(['-H', 'Accept-Language: zh-CN,zh;q=0.9,en;q=0.8']);

          }

          if (method == 'POST') {

            baseCurlArgs.addAll(['-X', 'POST']);

            if (body != null) {

              baseCurlArgs.addAll(['--data-raw', body.toString()]);

            }

          }

          final executable = Platform.isWindows ? 'curl.exe' : 'curl';

          // 构建高可用镜像梯队 (对齐海阔官方加速规范，raw.githubusercontent.com 智能降级)
          final isGithub = url.contains('raw.githubusercontent.com') ||
              url.contains('github.com') ||
              url.contains('gist.githubusercontent.com');

          final List<String> candidateUrls = [];
          if (isGithub) {
            String rawTargetUrl = url;
            for (final prefix in [
              'https://ghproxy.net/',
              'https://mirror.ghproxy.com/',
              'https://gh-proxy.com/',
              'https://ghproxy.cn/',
            ]) {
              if (rawTargetUrl.startsWith(prefix)) {
                rawTargetUrl = rawTargetUrl.substring(prefix.length);
                break;
              }
            }

            // 1. 优先当前最稳定的公共镜像代理
            candidateUrls.add('https://ghproxy.net/$rawTargetUrl');
            candidateUrls.add('https://mirror.ghproxy.com/$rawTargetUrl');
            candidateUrls.add('https://gh-proxy.com/$rawTargetUrl');
            candidateUrls.add('https://ghproxy.cn/$rawTargetUrl');

            // 2. raw.githubusercontent.com 备用源
            if (rawTargetUrl.contains('raw.githubusercontent.com/')) {
              final subPath = rawTargetUrl.substring(rawTargetUrl.indexOf('raw.githubusercontent.com/') + 24);
              candidateUrls.add('https://raw.gitmirror.com/$subPath');
            }

            // 3. 原生直连兜底
            candidateUrls.add(rawTargetUrl);
          } else {
            candidateUrls.add(url);
          }

          ProcessResult? result;

          for (final candidate in candidateUrls) {
            final curlArgs = List<String>.from(baseCurlArgs)..add(candidate);
            // 首次尝试允许系统代理正常穿透 (对齐用户本地代理工具)
            var res = Process.runSync(
              executable,
              curlArgs,
              runInShell: false,
              stdoutEncoding: const Utf8Codec(allowMalformed: true),
            );

            // 遇到超时(exitCode 28)或DNS解析失败(exitCode 6)，立即将域名加入熔断器，禁止进行二次无意义重试与主线程冻结
            if (res.exitCode == 28 || res.exitCode == 6) {
              if (host.isNotEmpty) {
                _circuitBreakerHosts[host] = DateTime.now().millisecondsSinceEpoch + 30000;
                // ignore: avoid_print
                print('[HikerJsEngine] 域名请求超时/解析失败(${res.exitCode})，加入30秒熔断断路器: $host');
              }
            } else if (res.exitCode != 0 || res.stdout.toString().trim().isEmpty) {
              // 仅当非超时且疑似代理阻断时，才尝试 --noproxy 直连
              final noProxyArgs = ['--noproxy', '*', ...curlArgs];
              final directRes = Process.runSync(
                executable,
                noProxyArgs,
                runInShell: false,
                stdoutEncoding: const Utf8Codec(allowMalformed: true),
              );
              if (directRes.exitCode == 28 || directRes.exitCode == 6) {
                if (host.isNotEmpty) {
                  _circuitBreakerHosts[host] = DateTime.now().millisecondsSinceEpoch + 30000;
                  // ignore: avoid_print
                  print('[HikerJsEngine] --noproxy直连超时(${directRes.exitCode})，加入30秒熔断断路器: $host');
                }
              } else if (directRes.exitCode == 0 && directRes.stdout.toString().trim().isNotEmpty) {
                res = directRes;
              }
            }

            final bodyStr = res.stdout.toString();
            final isHtmlError = candidate.contains('.js') &&
                (bodyStr.trimLeft().startsWith('<!DOCTYPE') ||
                 bodyStr.trimLeft().startsWith('<html') ||
                 bodyStr.contains('<title>404: Not Found</title>') ||
                 bodyStr.contains('403 Forbidden'));

            if (res.exitCode == 0 && bodyStr.trim().isNotEmpty && !isHtmlError) {
              result = res;
              break;
            } else {
              result = res;
            }
          }

          if (result != null && result.exitCode == 0) {

            String respBody = result.stdout.toString();

            // 针对百度热搜榜 API (top.baidu.com/api/board) 进行缺失 show 属性容错自愈

            // 杜绝海阔规则内部硬编码 item.show[2] 抛出 TypeError: cannot read property '2' of undefined

            if (url.contains('top.baidu.com/api/board') && respBody.isNotEmpty) {

              try {

                final json = jsonDecode(respBody);

                if (json is Map && json['data'] is Map && json['data']['cards'] is List) {

                  final cards = json['data']['cards'] as List;

                  for (final card in cards) {

                    if (card is Map && card['content'] is List) {

                      for (final item in card['content']) {

                        if (item is Map) {

                          final show = item['show'];

                          if (show == null || show is! List) {

                            item['show'] = ['', '', ''];

                          } else {

                            while (item['show'].length < 3) {

                              item['show'].add('');

                            }

                          }

                        }

                      }

                    }

                  }

                  respBody = jsonEncode(json);

                }

              } catch (_) {}

            }

            return respBody;

          } else {

            // ignore: avoid_print

            print('[HikerJsEngine] curl 退出码: ${result?.exitCode}, url: $url, stderr: ${result?.stderr}');

          }

        }

      } catch (e) {

        // ignore: avoid_print

        print('[HikerJsEngine] __native_fetch_sync 异常: $e');

      }

      return '';

    });

    // 2. 异步网络通道 (处理真实网络请求，内部异步执行，对外返回 null 杜绝 Future 句柄被 quickjs 析构触发 JSValue released)

    jsRuntime.onMessage('__native_fetch', (dynamic args) {

      Future(() async {

        try {

          if (_isDisposed) return;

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

          if (_isDisposed) return;

          final safeResponse = _sanitizeJsonForJs(jsonEncode(responseText));

          jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');

        } catch (e) {

          if (_isDisposed) return;

          if (args is Map && args['reqId'] != null) {

            final reqId = args['reqId'].toString();

            final safeErr = _sanitizeJsonForJs(jsonEncode(e.toString()));

            jsRuntime.evaluate('global.__rejectRequest("$reqId", $safeErr);');

          }

        }

      });

      return null;

    });

    // 3. 变量持久化通道 (putMyVar / putMyVar_chunk / clearMyVar)

    jsRuntime.onMessage('__native_putMyVar', (dynamic args) {

      try {

        if (_isDisposed) return null;

        final map = _safeMap(args);

        if (map != null) {

          final k = map['key']?.toString();

          final v = map['value']?.toString();

          if (k != null && v != null) {

            onVarChanged?.call(k, v);

            unawaited(AppDatabase.instance.putVar(k, v));

          }

        }

      } catch (_) {}

      return null;

    });

    final Map<String, List<String?>> chunkBuffers = {};

    jsRuntime.onMessage('__native_putMyVar_chunk', (dynamic args) {

      Future(() async {

        try {

          if (_isDisposed) return;

          final map = _safeMap(args);

          if (map == null) return;

          final k = map['key']?.toString();

          final idx = map['index'] as int?;

          final total = map['total'] as int?;

          final data = map['data']?.toString();

          if (k != null && idx != null && total != null && data != null) {

            chunkBuffers.putIfAbsent(k, () => List<String?>.filled(total, null));

            final buf = chunkBuffers[k]!;

            if (idx >= 0 && idx < total) {

              buf[idx] = data;

              if (buf.every((c) => c != null)) {

                final fullVal = buf.cast<String>().join('');

                chunkBuffers.remove(k);

                await AppDatabase.instance.putVar(k, fullVal);

                onVarChanged?.call(k, fullVal);

              }

            }

          }

        } catch (_) {}

      });

      return null;

    });

    jsRuntime.onMessage('__native_clearMyVar', (dynamic args) {

      Future(() async {

        try {

          if (_isDisposed) return;

          final map = _safeMap(args);

          if (map == null) return;

          final k = map['key']?.toString();

          if (k != null) {

            await AppDatabase.instance.clearVar(k);

          }

        } catch (_) {}

      });

      return null;

    });

    // 4. 日志与提示 (必须显式注册所有通知通道，且严格返回 null，严防 flutter_js 内部对未注册通道执行重入 jsEval 破坏 VM 栈)

    jsRuntime.onMessage('__native_log', (dynamic args) {

      // ignore: avoid_print

      print('[HikerJS][${rule.title}] $args');

      return null;

    });

    jsRuntime.onMessage('__native_toast', (dynamic args) {

      final msg = args?.toString() ?? '';

      // ignore: avoid_print

      print('[HikerToast][${rule.title}] $msg');

      return null;

    });

    jsRuntime.onMessage('__native_showLoading', (dynamic args) {

      return null;

    });

    jsRuntime.onMessage('__native_hideLoading', (dynamic args) {

      return null;

    });

    jsRuntime.onMessage('__native_alert', (dynamic args) {

      return null;

    });

    jsRuntime.onMessage('__native_aesEncode', (dynamic args) {

      final map = _safeMap(args);

      if (map == null) return '';

      return _hikerAesEncode(

        map['key']?.toString() ?? '',

        map['value']?.toString() ?? '',

      );

    });

    jsRuntime.onMessage('__native_aesDecode', (dynamic args) {

      final map = _safeMap(args);

      if (map == null) return '';

      return _hikerAesDecode(

        map['key']?.toString() ?? '',

        map['value']?.toString() ?? '',

      );

    });

    jsRuntime.onMessage('__native_rsaEncrypt', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return _hikerRsaEncrypt(
        map['data']?.toString() ?? '',
        map['key']?.toString() ?? '',
        options: map['options'] is Map ? Map<String, dynamic>.from(map['options']) : null,
      );
    });

    jsRuntime.onMessage('__native_rsaDecrypt', (dynamic args) {
      final map = _safeMap(args);
      if (map == null) return '';
      return _hikerRsaDecrypt(
        map['data']?.toString() ?? '',
        map['key']?.toString() ?? '',
        options: map['options'] is Map ? Map<String, dynamic>.from(map['options']) : null,
      );
    });

    // 0.9 独立密钥库查询通道 ($.getSecret / global.getSecret)
    jsRuntime.onMessage('__native_getSecret', (dynamic args) {
      try {
        final serviceKey = args?.toString() ?? '';
        final creds = RuleKeyVaultService.instance.getServiceCredentials(serviceKey);
        if (creds != null) {
          return jsonEncode(creds);
        }
        final s = RuleKeyVaultService.instance.getService(serviceKey);
        if (s != null) {
          return jsonEncode(s.extra);
        }
        return '{}';
      } catch (_) {
        return '{}';
      }
    });

  }

  static Uint8List? _padHikerAesKey(String key) {

    final src = utf8.encode(key);

    if (src.length > 32) return null;

    final target = Uint8List(32)..fillRange(0, 32, 0x30);

    target.setRange(0, src.length, src);

    return target;

  }

  static String _hikerAesEncode(String key, String value) {

    try {

      final padded = _padHikerAesKey(key);

      if (padded == null) return '';

      final encrypter = enc.Encrypter(

        enc.AES(enc.Key(padded), mode: enc.AESMode.ecb, padding: 'PKCS7'),

      );

      return encrypter.encrypt(value).base64;

    } catch (_) {

      return '';

    }

  }

  static String _hikerAesDecode(String key, String value) {

    try {

      final padded = _padHikerAesKey(key);

      if (padded == null) return '';

      final encrypter = enc.Encrypter(

        enc.AES(enc.Key(padded), mode: enc.AESMode.ecb, padding: 'PKCS7'),

      );

      return encrypter.decrypt64(value);

    } catch (_) {

      return '';

    }

  }

  static String _formatRsaPemKey(String rawKey, {bool isPrivate = false}) {
    final cleaned = rawKey.replaceAll(RegExp(r'\s+'), '');
    final type = isPrivate ? 'PRIVATE KEY' : 'PUBLIC KEY';
    final lines = RegExp(r'.{1,64}').allMatches(cleaned).map((m) => m.group(0)!).join('\n');
    return '-----BEGIN $type-----\n$lines\n-----END $type-----';
  }

  static String _hikerRsaEncrypt(String data, String key, {Map<String, dynamic>? options}) {
    if (data.isEmpty || key.isEmpty) return '';
    try {
      final parser = enc.RSAKeyParser();
      final pem = _formatRsaPemKey(key, isPrivate: false);
      final publicKey = parser.parse(pem) as pc.RSAPublicKey;
      final encrypter = enc.Encrypter(enc.RSA(publicKey: publicKey, encoding: enc.RSAEncoding.PKCS1));

      final bytes = utf8.encode(data);
      final modulusBytes = (publicKey.modulus!.bitLength + 7) ~/ 8;
      final maxBlock = (modulusBytes > 11) ? (modulusBytes - 11) : 117;

      final out = BytesBuilder(copy: false);
      for (int offset = 0; offset < bytes.length; offset += maxBlock) {
        final end = (offset + maxBlock < bytes.length) ? (offset + maxBlock) : bytes.length;
        final chunk = Uint8List.sublistView(Uint8List.fromList(bytes), offset, end);
        final encrypted = encrypter.encryptBytes(chunk);
        out.add(encrypted.bytes);
      }
      return base64.encode(out.takeBytes());
    } catch (e) {
      debugPrint('[HikerJsEngine] rsaEncrypt error: $e');
      return '';
    }
  }

  static String _hikerRsaDecrypt(String data, String key, {Map<String, dynamic>? options}) {
    if (data.isEmpty || key.isEmpty) return '';
    try {
      final parser = enc.RSAKeyParser();
      final pem = _formatRsaPemKey(key, isPrivate: true);
      final privateKey = parser.parse(pem) as pc.RSAPrivateKey;
      final encrypter = enc.Encrypter(enc.RSA(privateKey: privateKey, encoding: enc.RSAEncoding.PKCS1));

      final cipherBytes = base64.decode(data);
      final modulusBytes = (privateKey.modulus!.bitLength + 7) ~/ 8;
      final maxBlock = modulusBytes > 0 ? modulusBytes : 128;

      final out = BytesBuilder(copy: false);
      for (int offset = 0; offset < cipherBytes.length; offset += maxBlock) {
        final end = (offset + maxBlock < cipherBytes.length) ? (offset + maxBlock) : cipherBytes.length;
        final chunk = Uint8List.sublistView(cipherBytes, offset, end);
        final decrypted = encrypter.decryptBytes(enc.Encrypted(chunk));
        out.add(decrypted);
      }
      return utf8.decode(out.takeBytes(), allowMalformed: true);
    } catch (e) {
      debugPrint('[HikerJsEngine] rsaDecrypt error: $e');
      return '';
    }
  }

  void _injectModuleLoader() {
    final subPagesJson = _sanitizeJsonForJs(jsonEncode(_subPages));
    final rawPagesJson = _sanitizeJsonForJs(jsonEncode(_rawPages));
    final dynamicVaultKeysJson = jsonEncode(RuleKeyVaultService.instance.evalPrivateKeys);

    final moduleLoader = '''
      var global = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
      var \$ = (global && global.\$) ? global.\$ : {};

      global.getSecret = global.getSecret || function(serviceName) {
        try {
          var str = sendMessage('__native_getSecret', String(serviceName || ''));
          return (str && typeof str === 'string') ? JSON.parse(str) : {};
        } catch(e) {
          return {};
        }
      };
      \$.getSecret = global.getSecret;

      global.aesEncode = global.aesEncode || function(key, value) {
        return String(sendMessage('__native_aesEncode', JSON.stringify({ key: String(key || ''), value: String(value ?? '') })) || '');
      };

      global.aesDecode = global.aesDecode || function(key, value) {
        return String(sendMessage('__native_aesDecode', JSON.stringify({ key: String(key || ''), value: String(value ?? '') })) || '');
      };

      global.rsaEncrypt = global.rsaEncrypt || function(data, key, options) {
        return String(sendMessage('__native_rsaEncrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
      };

      global.rsaDecrypt = global.rsaDecrypt || function(data, key, options) {
        return String(sendMessage('__native_rsaDecrypt', JSON.stringify({ data: String(data ?? ''), key: String(key ?? ''), options: options })) || '');
      };

      \$.rsaEncrypt = global.rsaEncrypt;
      \$.rsaDecrypt = global.rsaDecrypt;

      global.evalPrivateJS = global.evalPrivateJS || function(encrypted) {
        if (!encrypted || typeof encrypted !== 'string') return null;

        var vaultKeys = $dynamicVaultKeysJson || [];
        var candidateKeys = [
          typeof getVar === 'function' ? getVar('PRIVATE_JS_KEY') : null,
          typeof getItem === 'function' ? getItem('PRIVATE_JS_KEY') : null,
          (typeof MY_RULE !== 'undefined' && MY_RULE) ? MY_RULE.privateKey : null,
          global.__lastSuccessfulEvalPrivateKey
        ].concat(vaultKeys).concat([

          'hk6666666109',

          '1234567890kkkk',

          'Juyue',

          'SrcJu',

          'Juying2',

          'Jujiexi',

          'Jujiexi2',

          'findItems',

          'expandSearch',

          '1234567890123456',

          'fysys',

          'hikerview',

          'HikerView',

          'daozhang',

          'DaoZhang',

          'haijiao',

          'yfree',

          'dy2020',

          'hdy',

          'hiker',

          'hiker666',

          'hiker888',

          '1234567890',

          '123456',

          '88888888',

          '66666666',
          '0000000000000000'
        ]);

        var seenKeys = {};

        var decryptedSource = null;

        for (var i = 0; i < candidateKeys.length; i++) {

          var k = candidateKeys[i];

          if (typeof k !== 'string' || !k.trim() || seenKeys[k]) continue;

          seenKeys[k] = true;

          try {

            var source = global.aesDecode(k, encrypted);

            if (source && typeof source === 'string' && source.length > 0) {

              if (/[\\u4e00-\\u9fa5a-zA-Z0-9_\$]/.test(source) && !/[\\u0000-\\u0008\\u000b\\u000c\\u000e-\\u001f]/.test(source.slice(0, 50))) {

                decryptedSource = source;

                global.__lastSuccessfulEvalPrivateKey = k;

                break;

              }

            }

          } catch (_) {}

        }

        if (!decryptedSource) {

          return null;

        }

        var srcToEval = String(decryptedSource);
        var trimmedSrc = srcToEval.trim();
        if (trimmedSrc.indexOf('js:') === 0) {
          srcToEval = trimmedSrc.substring(3);
        }

        return eval.call(global, srcToEval);

      };

      \$.evalPrivateJS = global.evalPrivateJS;

      \$.aesEncode = global.aesEncode;

      \$.aesDecode = global.aesDecode;

      global.__subPages = $subPagesJson;

      global.__rawPagesMap = $rawPagesJson;

      global.__moduleCache = global.__moduleCache || {};

      // \$.require 与全局 require 模块加载器 (支持 CommonJS、函数闭包、网络动态加载与依赖缓存)

      var _requireDepth = 0;

      global.require = function(path, options) {

        if (!path) return function() { return []; };

        var pathStr = String(path);

        var cleanPath = (pathStr.indexOf('hiker://page/') === 0 ? pathStr.substring(13) : pathStr).split('?')[0];

        if (global.__moduleCache[cleanPath]) {

          return global.__moduleCache[cleanPath];

        }

        if (_requireDepth > 35) {

          log('[Watchdog] require 递归调用深度超限: ' + cleanPath);

          return function() { return []; };

        }

        _requireDepth++;

        try {

        function _createDummyModule() {
          var dummy = function() { return []; };
          dummy.home = function() { return []; };
          dummy.search = function() { return []; };
          dummy.latestvideo = function() { return []; };
          dummy.findvideo = function() { return []; };
          dummy.cate = function() { return []; };
          dummy.microvod = function() { return []; };
          dummy.music = function() { return []; };
          dummy.live = function() { return []; };
          dummy.update = function() { return []; };
          dummy.rule = function() { return ''; };
          dummy.lazyRule = function() { return ''; };
          if (typeof Proxy !== 'undefined') {
            try {
              return new Proxy(dummy, {
                get: function(target, prop) {
                  if (prop in target) return target[prop];
                  return function() { return []; };
                }
              });
            } catch (_) {}
          }
          return dummy;
        }

        function _evalModuleSource(rawCode, cacheKey, modOptions, label) {
          var code = String(rawCode || '').trim();
          if (code.indexOf('js:') === 0) {
            code = code.substring(3).trim();
          }
          var initialExports = {};
          var module = { exports: initialExports };
          // 核心加固：提前占位缓存，彻底阻断循环依赖自递归打爆 C 堆栈
          global.__moduleCache[cacheKey] = initialExports;
          var prevExports = \$.exports;
          \$.exports = module.exports;
          var prevImportParam = \$.importParam;
          \$.importParam = (modOptions && typeof modOptions === "object") ? modOptions : {};

          // 设置全局模块上下文，确保 eval 内部访问 module 与 module.exports 绝对可用
          var prevGlobalModule = global.module;
          var prevGlobalExports = global.exports;
          global.module = module;
          global.exports = module.exports;

          var hasExportsKeyword = /(?:^|[^A-Za-z0-9_.\$])(?:\$|module)\s*\.\s*exports\b/.test(code);
          var evaluatedRes;
          try {
            if (hasExportsKeyword) {
              evaluatedRes = eval.call(global, "(function(module, exports, \$){\\n" + code + "\\n}).call(global, global.module, global.module.exports, global.\$);");
            } else {
              evaluatedRes = eval.call(global, code);
            }
          } catch(e) {
            try {
              if (hasExportsKeyword) {
                evaluatedRes = eval.call(global, code);
              } else {
                evaluatedRes = eval.call(global, "(function(module, exports, \$){\\n" + code + "\\n}).call(global, global.module, global.module.exports, global.\$);");
              }
            } catch(e2) {
              log((label || 'module') + ' eval error [' + cacheKey + ']: ' + (e2 && e2.stack ? (String(e2) + '\\n' + e2.stack) : String(e2)));
            }
          } finally {
            if (prevGlobalModule !== undefined) global.module = prevGlobalModule; else delete global.module;
            if (prevGlobalExports !== undefined) global.exports = prevGlobalExports; else delete global.exports;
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
          } else if (evaluatedRes !== undefined && evaluatedRes !== null) {
            res = evaluatedRes;
          } else {
            res = module.exports || \$.exports || {};
          }

          if (!res || (typeof res === 'object' && Object.keys(res).length === 0)) {
            res = _createDummyModule();
          } else if (typeof Proxy !== 'undefined' && typeof res === 'object' && res !== null) {
            try {
              var dummyFallback = _createDummyModule();
              res = new Proxy(res, {
                get: function(target, prop) {
                  if (prop in target) return target[prop];
                  if (typeof prop === 'string' && (prop === 'home' || prop === 'search' || prop === 'latestvideo' || prop === 'findvideo' || prop === 'cate' || prop === 'microvod' || prop === 'music' || prop === 'live' || prop === 'update' || prop === 'novelerji' || prop === 'rule' || prop === 'lazyRule' || prop === 'isauthor')) {
                    return dummyFallback[prop] || function() { return []; };
                  }
                  return target[prop];
                }
              });
            } catch (_) {}
          }

          \$.exports = prevExports;
          \$.importParam = prevImportParam;
          global.__moduleCache[cacheKey] = res;

          // 符号提升至全局作用域 (跳过模块核心入口名，杜绝 eng 等子模块篡改顶层 home/search/detail 导致劫持崩溃)
          if (res && typeof res === 'object') {
            for (var k in res) {
              if (res.hasOwnProperty(k) && typeof global[k] === 'undefined') {
                if (k === 'home' || k === 'search' || k === 'detail' || k === 'er' || k === 'sdetail' || k === 'searchFind') {
                  continue;
                }
                global[k] = res[k];
              }
            }
          }
          return res;
        }

        // 1. 如果在 subPages 中定义
        if (global.__subPages && global.__subPages[cleanPath]) {
          return _evalModuleSource(global.__subPages[cleanPath], cleanPath, options, 'subPage');
        }

        // 2. 如果是本地沙箱文件 (hiker://files/... 或 file://...)
        if (pathStr.indexOf('hiker://files/') === 0 || pathStr.indexOf('file://') === 0) {
          try {
            var localRaw = typeof global.readFile === 'function' ? global.readFile(pathStr) : '';
            var localCode = (localRaw !== null && localRaw !== undefined) ? String(localRaw) : '';
            var isBadHtml = localCode.indexOf('<!DOCTYPE') !== -1 ||
                            localCode.indexOf('<html') !== -1 ||
                            localCode.indexOf('404: Not Found') !== -1 ||
                            localCode.indexOf('403 Forbidden') !== -1;

            if ((localCode.trim().length === 0 || isBadHtml) &&
                !global.__preRuleMissingFileRetried &&
                typeof global.__preRuleSource === 'string' &&
                global.__preRuleSource.trim().length > 0) {

              if (isBadHtml && typeof global.writeFile === 'function') {
                global.writeFile(pathStr, '');
              }
              global.__preRuleMissingFileRetried = true;
              log('require local file missing, triggering preRule self-heal retry: ' + pathStr);
              var origGetItem = global.getItem;
              try {
                if (typeof origGetItem === 'function') {
                  global.getItem = function(k, def) {
                    if (k === 'time' || k === 'updateTime' || k === 'lastUpdate') {
                      return '0';
                    }
                    return origGetItem.apply(global, arguments);
                  };
                }
                (0, eval)(global.__preRuleSource);
              } catch (preRetryErr) {
                log('preRule self-heal retry error: ' + preRetryErr);
              } finally {
                if (typeof origGetItem === 'function') {
                  global.getItem = origGetItem;
                }
              }
              var retryRaw = typeof global.readFile === 'function' ? global.readFile(pathStr) : '';
              localCode = (retryRaw !== null && retryRaw !== undefined) ? String(retryRaw) : '';
            }

            if (localCode.trim().length > 0) {
              return _evalModuleSource(localCode, cleanPath, options, 'localFile');
            } else {
              log('require local file empty or missing: ' + pathStr);
            }
          } catch(le) {
            log('require local file error: ' + le);
          }
        }

        // 3. 如果是网络 URL
        if (pathStr.indexOf('http://') === 0 || pathStr.indexOf('https://') === 0) {
          try {
            var netRaw = global.fetch(path);
            var netCode = (netRaw !== null && netRaw !== undefined) ? String(netRaw) : '';
            if (netCode.trim().length > 0) {
              return _evalModuleSource(netCode, cleanPath, options, 'network');
            }
          } catch(e) {
            log('require network error: ' + e);
          }
        }

        return _createDummyModule();

        } finally {

          _requireDepth--;

        }

      };

      \$.require = global.require;

      global.\$.require = global.require;

      global.\$\$\$ = global.\$;

      window.\$ = global.\$;

      window.\$\$\$ = global.\$;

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

  /// 判断是否为海阔复合 CSS 选择器规则 (如: "body&&.item;a&&Text;img&&src")
  bool _isSelectorRule(String code) {
    if (code.isEmpty || code.startsWith('js:') || !code.contains(';')) {
      return false;
    }
    // 快速排除 JavaScript 语法特征
    if (code.contains('\n') ||
        code.contains('{') ||
        code.contains('}') ||
        code.contains('(') ||
        code.contains(')') ||
        code.contains('=') ||
        code.contains('"') ||
        code.contains("'") ||
        code.contains('`') ||
        code.contains('//') ||
        code.contains('/*')) {
      return false;
    }
    final lower = code.toLowerCase();
    if (lower.contains('var ') ||
        lower.contains('let ') ||
        lower.contains('const ') ||
        lower.contains('function') ||
        lower.contains('return') ||
        lower.contains('setresult') ||
        lower.contains('putmyvar') ||
        lower.contains('getmyvar') ||
        lower.contains('d.push')) {
      return false;
    }
    final parts = code.split(';');
    return parts.length >= 2 && parts.length <= 7;
  }

  /// 执行通用代码块并等待结果回传

  Future<List<RuleItem>> executeCode(String rawCode) async {

    if (!_preRuleExecuted) {

      await executePreRule();

    }

    String code = rawCode.trim();

    // 1. 海阔复合选择器规则快速通路 (仅对纯 CSS 选择器生效，严禁误判 JavaScript 代码)

    if (_isSelectorRule(code)) {

      return await _executeSelectorRule(code);

    }

    if (code.startsWith('js:')) {

      code = code.substring(3).trim();

    }

    if (code.isEmpty) {

      return [];

    }

    _resultItems.clear();

    collectedUiActions.clear();

    if (_resultCompleter.isCompleted) {

      _resultCompleter = Completer<List<RuleItem>>();

    }

    // 清除页面入口级模块缓存，确保规则每次重新求值或刷新时执行真实业务逻辑

    try {

      jsRuntime.evaluate('''

        (function() {

          var g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);

          if (g && g.__moduleCache) {

            delete g.__moduleCache["Main"];

            delete g.__moduleCache["main"];

            delete g.__moduleCache["sou"];

            delete g.__moduleCache["search"];

            delete g.__moduleCache["home"];

          }

        })();

      ''');

    } catch (_) {}

    // 海阔语法自愈：消除 QuickJS 形参与内部变量重复声明导致的致命语法错误 (invalid redefinition of parameter name)

    code = _healParameterRedefinitions(code);

    // 智能识别海阔规则求值模式 (仅当存在顶层 return 语句时包裹 IIFE，避免吞掉 (function(){...})() 等表达式返回值)

    final bool hasTopReturn = _hasTopLevelReturn(code);

    final String evalExpr;

    if (hasTopReturn) {

      evalExpr = '''

        (function() {

          $code

        })()

      ''';

    } else {

      final safeCode = _sanitizeJsonForJs(jsonEncode(code));

      evalExpr = 'eval.call(global, $safeCode)';

    }

    try {

      final evalRet = jsRuntime.evaluate('''

        (function() {

          var setResult = global.setResult || function(data) {

            global.d = Array.isArray(data) ? data : [data];

            sendMessage('__postResult', JSON.stringify(global.d));

          };

          var setPreResult = global.setPreResult || function(data) {
            global.d_ = Array.isArray(data) ? data : [data];
            sendMessage('__postResult', JSON.stringify(global.d_));
          };

          var setHomeResult = global.setHomeResult || setResult;

          var setPageParams = global.setPageParams || function() {};

          var getPageParams = global.getPageParams || function(k, d) { return d; };

          var setPageTitle = global.setPageTitle || function() {};

          var setPagePicUrl = global.setPagePicUrl || function() {};

          try {

            global.__hasSetResult = false;

            d = [];

            var __ret = $evalExpr;

            if (global.__hasSetResult) {

              if (global.__uiActions && global.__uiActions.length > 0 && Array.isArray(global.d) && global.d.length > 0) {

                sendMessage('__postResult', JSON.stringify(global.d));

              }

              return;

            }

            if (Array.isArray(__ret) && __ret.length > 0) {

              setResult(__ret);

            } else if (Array.isArray(d) && d.length > 0) {

              setResult(d);

            } else if (Array.isArray(global.d) && global.d.length > 0) {

              setResult(global.d);

            } else if (__ret && typeof __ret === 'object' && Array.isArray(__ret.urls) && __ret.urls.length > 0) {

              var __payloadStr = JSON.stringify(__ret);

              setResult([{ title: __payloadStr, url: __payloadStr, col_type: 'text_1' }]);

            } else if (__ret && typeof __ret === 'object' && (Array.isArray(__ret.data) || Array.isArray(__ret.list) || __ret.title || __ret.url)) {

              setResult(__ret);

            } else if (typeof __ret === 'string' && __ret.length > 0 && __ret.trim() !== 'hiker://empty') {

              setResult([{ title: __ret, url: __ret, col_type: 'text_1' }]);

            } else {

              sendMessage('__postResult', '[]');

            }

          } catch(e) {

            var errMsg = (e && (e.message || (typeof e === 'string' ? e : ''))) || '脚本执行异常';

            var errStack = (e && e.stack) ? (' ' + e.stack) : '';

            var errLine = (e && e.lineNumber) ? (' at line: ' + e.lineNumber) : '';

            sendMessage('__native_log', '执行报错: ' + errMsg + errStack + errLine);

            var errDesc = (e && e.lineNumber) ? ('位置: 第 ' + e.lineNumber + ' 行') : '请检查网络连接或规则脚本';

            setResult([{

              title: '⚠️ 规则执行异常: ' + errMsg,

              col_type: 'long_text',
              desc: errDesc + errStack

            }]);

          }

        })();

      ''');

      

      if (evalRet.isError) {

        // ignore: avoid_print

        print('[HikerJsEngine][${rule.title}] EVAL ERROR: ${evalRet.stringResult}');

      }

      final res = await _resultCompleter.future.timeout(

        const Duration(seconds: 12),

        onTimeout: () => _resultItems,

      );

      // 短暂让微任务队列泵入所有 pending 的 UI action 消息

      await Future.delayed(const Duration(milliseconds: 30));

      // 自动增量合并在同一个脚本求值周期内发出的所有 UI 操作 (如云盘君倒计时后直接变成"我同意以上要求")

      if (collectedUiActions.isNotEmpty) {

        return HikerUiActions.applyActions(res, collectedUiActions);

      }

      return res;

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

  /// 解析海阔虚拟文件路径 (hiker://files/... -> 本地沙箱缓存目录)

  File? _resolveHikerFile(String rawPath) {

    var rel = rawPath.trim();

    if (rel.isEmpty) return null;

    if (rel.startsWith('hiker://files/')) {

      rel = rel.substring('hiker://files/'.length);

    } else if (rel.startsWith('file://')) {

      try {

        final uri = Uri.parse(rel);

        if (uri.scheme == 'file') {

          return File(uri.toFilePath(windows: Platform.isWindows));

        }

      } catch (_) {}

      rel = rel.replaceFirst(RegExp(r'^file://+'), '');

    }

    rel = rel.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');

    final segments = rel.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').toList();

    if (segments.isEmpty) return null;

    final rootDir = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files');

    return File('${rootDir.path}${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');

  }

  /// 词法级判定脚本是否存在顶层 return 语句 (忽略函数体/箭头函数/字符串/注释内的 return)

  static bool _hasTopLevelReturn(String code) {

    if (!code.contains('return')) return false;

    final len = code.length;

    int funcDepth = 0;

    bool pendingFnBody = false;

    bool pendingArrowBrace = false;

    final List<bool> braceScopes = [];

    String prevToken = '';

    int i = 0;

    bool isIdentStart(int c) =>

        (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;

    bool isIdentPart(int c) => isIdentStart(c) || (c >= 48 && c <= 57);

    while (i < len) {

      final ch = code[i];

      // 跳过空白

      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {

        i++;

        continue;

      }

      // 跳过行注释

      if (ch == '/' && i + 1 < len && code[i + 1] == '/') {

        i += 2;

        while (i < len && code[i] != '\n') {

          i++;

        }

        continue;

      }

      // 跳过块注释

      if (ch == '/' && i + 1 < len && code[i + 1] == '*') {

        i += 2;

        while (i + 1 < len && !(code[i] == '*' && code[i + 1] == '/')) {

          i++;

        }

        i += 2;

        continue;

      }

      // 跳过单双引号字符串与模板字面量

      if (ch == "'" || ch == '"' || ch == '`') {

        final quote = ch;

        i++;

        while (i < len) {

          if (code[i] == '\\') {

            i += 2;

            continue;

          }

          if (code[i] == quote) {

            i++;

            break;

          }

          i++;

        }

        pendingArrowBrace = false;

        prevToken = 'str';

        continue;

      }

      // 识别箭头 =>

      if (ch == '=' && i + 1 < len && code[i + 1] == '>') {

        pendingArrowBrace = true;

        i += 2;

        prevToken = '=>';

        continue;

      }

      if (ch == '{') {

        final isFnScope = pendingFnBody || pendingArrowBrace;

        braceScopes.add(isFnScope);

        if (isFnScope) funcDepth++;

        pendingFnBody = false;

        pendingArrowBrace = false;

        i++;

        prevToken = '{';

        continue;

      }

      pendingArrowBrace = false;

      if (ch == '}') {

        if (braceScopes.isNotEmpty) {

          if (braceScopes.removeLast()) funcDepth--;

        }

        i++;

        prevToken = '}';

        continue;

      }

      final codeUnit = code.codeUnitAt(i);

      if (isIdentStart(codeUnit)) {

        final start = i;

        i++;

        while (i < len && isIdentPart(code.codeUnitAt(i))) {

          i++;

        }

        final word = code.substring(start, i);

        if (prevToken != '.') {

          if (word == 'function') {

            pendingFnBody = true;

          } else if (word == 'return' && funcDepth == 0) {

            return true;

          }

        }

        prevToken = word;

        continue;

      }

      prevToken = ch;

      i++;

    }

    return false;

  }

  /// 海阔语法兼容与容灾自愈：消除 QuickJS 中形参与块级变量重复声明 (SyntaxError: invalid redefinition of parameter name)
  static String _healParameterRedefinitions(String code) {
    if (!code.contains('function') && !code.contains('=>')) return code;

    final funcHeaderRegex = RegExp(
      r'(?:function(?:\s+[A-Za-z0-9_$]+)?\s*\(([^)]*)\)|(?:\(([^)]*)\)|([A-Za-z0-9_$]+))\s*=>)\s*\{',
    );

    final sb = StringBuffer();
    int lastIndex = 0;

    for (final match in funcHeaderRegex.allMatches(code)) {
      if (match.start < lastIndex) continue;
      sb.write(code.substring(lastIndex, match.end));
      lastIndex = match.end;

      final paramStr = (match.group(1) ?? match.group(2) ?? match.group(3) ?? '').trim();
      final params = paramStr
          .split(',')
          .map((p) => p.trim())
          .where((p) => RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(p))
          .toSet();

      if (params.isEmpty) continue;

      // 寻找当前函数的闭合大括号 '}'
      int depth = 1;
      int bodyEnd = lastIndex;
      bool inSingleQuote = false;
      bool inDoubleQuote = false;
      bool inBacktick = false;

      while (bodyEnd < code.length && depth > 0) {
        final ch = code[bodyEnd];
        final prev = bodyEnd > 0 ? code[bodyEnd - 1] : '';

        if (ch == "'" && prev != r'\' && !inDoubleQuote && !inBacktick) {
          inSingleQuote = !inSingleQuote;
        } else if (ch == '"' && prev != r'\' && !inSingleQuote && !inBacktick) {
          inDoubleQuote = !inDoubleQuote;
        } else if (ch == '`' && prev != r'\' && !inSingleQuote && !inDoubleQuote) {
          inBacktick = !inBacktick;
        } else if (!inSingleQuote && !inDoubleQuote && !inBacktick) {
          if (ch == '{') {
            depth++;
          } else if (ch == '}') {
            depth--;
            if (depth == 0) break;
          }
        }
        bodyEnd++;
      }

      String funcBody = code.substring(lastIndex, bodyEnd);
      for (final param in params) {
        final declRegex = RegExp('\\b(?:let|const)\\s+$param\\s*=');
        funcBody = funcBody.replaceAllMapped(declRegex, (m) => '$param =');
      }

      sb.write(funcBody);
      lastIndex = bodyEnd;
    }

    if (lastIndex < code.length) {
      sb.write(code.substring(lastIndex));
    }

    return sb.toString();
  }

  /// 释放引擎资源

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    // 延迟安全释放底层的 Native C 指针，确保调用栈上的所有 C 函数完全退出，
    // 彻底杜绝执行中心跳重入引发的 Double Free 与 Use-After-Free 堆损坏 (0xC0000374 STATUS_HEAP_CORRUPTION)
    Future.delayed(const Duration(milliseconds: 150), () {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });
  }











}

