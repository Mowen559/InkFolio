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

import '../util/hiker_url_resolver.dart';

import 'builtin_meta_templates.dart';
import 'hiker_js_shims.dart';
import 'hiker_network_bridge.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙箱 (全功能原生桥接，高兼容性)

class HikerJsEngine {

  /// 全局常驻变量内存缓存 (对齐 PC 端 HostAdapter 内存变量单例，消除 SQLite 异步写竞态，实现 0ms 跨沙箱即时继承)
  static final Map<String, String> _globalVarCache = {};

  /// 实时更新常驻内存变量缓存 (用于 UI 输入框、WebView 回传等即时同步，消除写库延迟)
  static void updateVarMemoryCache(String key, String value, [String? ruleTitle]) {
    _globalVarCache[key] = value;
    if (ruleTitle != null && ruleTitle.isNotEmpty) {
      final prefix = '$ruleTitle@';
      if (key.startsWith(prefix)) {
        final pureKey = key.substring(prefix.length);
        if (pureKey.isNotEmpty) {
          _globalVarCache[pureKey] = value;
        }
      } else if (!key.contains('@')) {
        _globalVarCache['$prefix$key'] = value;
      }
    }
  }
  final _htmlParser = HikerHtmlParser();

  /// 规则抓取过程中感知到的站点安全验证/人机过盾目标 URL
  String? _detectedCaptchaUrl;
  /// 规则抓取过程中感知到的站点安全验证/人机过盾目标 Host
  String? _detectedCaptchaHost;

  /// 对外暴露检测到的安全验证过盾地址
  String? get detectedCaptchaUrl => _detectedCaptchaUrl;
  String? get detectedCaptchaHost => _detectedCaptchaHost;



  /// 检测响应体是否命中站点安全验证 (MacCMS / Cloudflare / cdndefend / WAF 验证码拦截盾)
  static bool _isCaptchaOrWafResponse(String body) {
    if (body.isEmpty) return false;
    final lower = body.toLowerCase();
    return lower.contains('系统安全验证') ||
        lower.contains('mac_verify') ||
        lower.contains('请输入5位验证码') ||
        lower.contains('请先验证是真人') ||
        lower.contains('captcha.php?type=') ||
        lower.contains('cf-browser-verification') ||
        lower.contains('cf_clearance') ||
        lower.contains('challenge-form') ||
        lower.contains('turnstile') ||
        lower.contains('ddos-guard') ||
        lower.contains('just a moment...') ||
        lower.contains('attention required! | cloudflare') ||
        lower.contains('5秒盾') ||
        lower.contains('安全身份防爬验证') ||
        lower.contains('cdndefend') ||
        lower.contains('verifying your browser') ||
        lower.contains('checking your browser');
  }

  /// 清除海阔 JS 规则前缀标识 (.js:, js:, rule= 等)
  static String cleanJsCodePrefix(String raw) {
    String s = raw.trim();
    bool changed = true;
    while (changed && s.isNotEmpty) {
      changed = false;
      s = s.trim();
      if (s.startsWith('@lazyRule=')) { s = s.substring(10).trim(); changed = true; continue; }
      if (s.startsWith('@rule=')) { s = s.substring(6).trim(); changed = true; continue; }
      if (s.startsWith('lazyRule=')) { s = s.substring(9).trim(); changed = true; continue; }
      if (s.startsWith('rule=')) { s = s.substring(5).trim(); changed = true; continue; }
      if (s.startsWith('@webLazyRule=')) { s = s.substring(13).trim(); changed = true; continue; }
      if (s.startsWith('webLazyRule=')) { s = s.substring(12).trim(); changed = true; continue; }
      if (s.startsWith('.js:')) { s = s.substring(4).trim(); changed = true; continue; }
      if (s.startsWith('*js:')) { s = s.substring(4).trim(); changed = true; continue; }
      if (s.startsWith('#js:')) { s = s.substring(4).trim(); changed = true; continue; }
      if (s.startsWith('js:')) { s = s.substring(3).trim(); changed = true; continue; }
    }
    return s;
  }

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

  final List<Map<String, dynamic>> _parsedPageList = [];

  // 变量预热缓存

  Map<String, String> _preloadedVars = {};

  // 预取的网页 HTML 内容 (海阔视界核心环境变量)

  String _preloadedHtml = '';

  String _preloadedUrl = '';

  String get preloadedHtml => _preloadedHtml;

  String get preloadedUrl => _preloadedUrl;

  bool _isDisposed = false;

  final HikerRule? Function(String title)? findInstalledRule;
  final Future<void> Function(String key, String? value)? persistVariable;
  final String Function(String url, Map<String, dynamic> options)? webViewFetch;

  final ({String crypto, String shims, String template})? assets;
  final String? ruleFilesDirectory;
  final bool Function()? isCancelled;
  Future<void>? _disposal;

  HikerJsEngine({
    required this.rule,
    this.findInstalledRule,
    this.persistVariable,
    this.webViewFetch,
    this.assets,
    this.ruleFilesDirectory,
    this.isCancelled,
  }) {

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

    // 4. 针对通用公共库 (如 hs 页面)：自动自愈消除历史重复粘连导致的顶层孤立 return out 致命语法错误
    if (code.contains('marks.length') && code.contains('return out;')) {
      final duplicateBlockPattern = RegExp(
        r'return\s+out;\s*\}\s*for\s*\(\s*var\s+i\s*=\s*0;\s*i\s*<\s*marks\.length[\s\S]*?return\s+out;\s*\}',
      );
      if (duplicateBlockPattern.hasMatch(code)) {
        code = code.replaceFirstMapped(duplicateBlockPattern, (_) => 'return out;\n}');
      }
    }

    return code;
  }

  void _initSubPages() {
    _parsedPageList.clear();
    if (rule.pages != null && rule.pages!.isNotEmpty) {
      try {
        final dynamic parsed = jsonDecode(rule.pages!);
        if (parsed is List) {
          for (final item in parsed) {
            if (item is Map) {
              _parsedPageList.add({
                'name': item['name']?.toString() ?? '',
                'path': item['path']?.toString() ?? '',
                'url': item['url']?.toString() ?? '',
                'col_type': item['col_type']?.toString() ?? '',
                'rule': item['rule']?.toString() ?? '',
              });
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
              _parsedPageList.add({
                'name': v['name']?.toString() ?? k.toString(),
                'path': v['path']?.toString() ?? k.toString(),
                'url': v['url']?.toString() ?? '',
                'col_type': v['col_type']?.toString() ?? '',
                'rule': v['rule']?.toString() ?? '',
              });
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

    String myType = 'home',
    Map<String, String>? initialVariables,

  }) async {

    // 0. 异步触发远端密钥库增量同步（不阻塞沙箱初始化与首屏执行）
    if (initialVariables == null) {
      unawaited(RuleKeyVaultService.instance.syncVault());
    }

    // 0.1 确保内置元模板库（如《模板·Q》等）注册表就绪，为跨规则 require 提供 0ms 底层支撑
    await BuiltinMetaTemplateRegistry.instance.ensureInitialized(
      assetContent: assets?.template,
    );

    // 1. 预热该规则专属的前缀变量 (内存单例 _globalVarCache 优先 + 数据库持久化兜底)
    try {
      if (initialVariables != null) _globalVarCache.clear();
      Map<String, String> allStorage = initialVariables ?? const {};
      if (initialVariables == null && persistVariable == null) {
        try {
          allStorage = await AppDatabase.instance.getAllVars();
        } catch (_) {}
      }
      for (final entry in allStorage.entries) {
        if (!_globalVarCache.containsKey(entry.key)) {
          _globalVarCache[entry.key] = entry.value;
        }
      }
      _preloadedVars = Map<String, String>.from(_globalVarCache);
      final prefix = '${rule.title}@';
      for (final entry in _globalVarCache.entries) {
        final k = entry.key;
        final v = entry.value;
        if (k.startsWith(prefix)) {
          _preloadedVars[k] = v;
          final pureKey = k.substring(prefix.length);
          if (pureKey.isNotEmpty && !_preloadedVars.containsKey(pureKey)) {
            _preloadedVars[pureKey] = v;
          }
        } else if (!k.contains('@')) {
          _preloadedVars[k] = v;
          final prefixedKey = '$prefix$k';
          if (!_preloadedVars.containsKey(prefixedKey)) {
            _preloadedVars[prefixedKey] = v;
          }
        }
      }
    } catch (_) {
      _preloadedVars = Map<String, String>.from(_globalVarCache);
    }

    if (initialPageParams != null && initialPageParams.isNotEmpty) {

      pageParams.addAll(initialPageParams);

    }

    String defaultCate = '';
    if (rule.classUrl != null && rule.classUrl!.isNotEmpty) {
      final parts = rule.classUrl!.split('@@')[0].split('&');
      if (parts.isNotEmpty) {
        defaultCate = parts[0].trim();
      }
    }
    final effectiveCategory = myCate.isNotEmpty ? myCate : defaultCate;

    String fetchUrl = HikerUrlResolver.resolveHikerUrl(
      currentUrl,
      page: page,
      category: effectiveCategory,
      defaultCategory: defaultCate,
    );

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

    if (_parsedPageList.isEmpty && rule.pages != null && rule.pages!.isNotEmpty) {
      try {
        final decoded = jsonDecode(rule.pages!);
        if (decoded is List) {
          for (final it in decoded) {
            if (it is Map) {
              _parsedPageList.add({
                'name': it['name']?.toString() ?? '',
                'path': it['path']?.toString() ?? '',
                'url': it['url']?.toString() ?? '',
                'col_type': it['col_type']?.toString() ?? '',
                'rule': it['rule']?.toString() ?? '',
              });
            }
          }
        }
      } catch (_) {}
    }
    final pageListJson = _sanitizeJsonForJs(jsonEncode(jsonEncode(_parsedPageList)));

    final safeRuleMap = {
      'id': rule.id,
      'title': rule.title,
      'author': rule.author,
      'version': rule.version,
      'url': rule.url,
      'col_type': rule.colType,
      'type': rule.type,
      'group': rule.group,
      'class_name': rule.className,
      'class_url': rule.classUrl,
      'find_rule': rule.findRule,
      'detail_find_rule': rule.detailFindRule,
      'search_url': rule.searchUrl,
      'search_find': rule.searchFind,
      'searchFind': rule.searchFind,
      'searchfind': rule.searchFind,
      'detail_find': rule.detailFindRule,
      'sdetail_find_rule': rule.sdetailFindRule,
      'sdetail_find': rule.sdetailFindRule,
      'prerule': rule.preRule,
      'preRule': rule.preRule,
      'ua': rule.ua,
      'icon': rule.icon,
    };

    final ruleJson = _sanitizeJsonForJs(jsonEncode(safeRuleMap));

    final varCacheJson = _sanitizeJsonForJs(jsonEncode(_preloadedVars));

    final htmlJson = _sanitizeJsonForJs(jsonEncode(_preloadedHtml));

    final currentUrlJson = _sanitizeJsonForJs(jsonEncode(currentUrl));

    final myCateJson = _sanitizeJsonForJs(jsonEncode(myCate));

    final inputJson = _sanitizeJsonForJs(jsonEncode(input));
    final keywordJson = _sanitizeJsonForJs(jsonEncode(keyword));

    final effectiveMyType = (myType.trim().isNotEmpty)
        ? myType.trim()
        : (currentUrl.contains('search') ? 'search' : 'home');

    final myTypeJson = _sanitizeJsonForJs(jsonEncode(effectiveMyType));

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

            var errMsg = (e && (e.stack || e.message)) ? (e.stack || e.message) : String(e);
            sendMessage('__native_log', 'preRule 执行异常: ' + errMsg);

          } catch(_) {}

        }

        null;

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

    String cryptoCode = assets?.crypto ?? '';

    final cf = File('assets/shims/crypto-js.js');

    if (assets == null && cf.existsSync()) {

      cryptoCode = cf.readAsStringSync();

    } else if (assets == null) {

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

    String shimCode = assets?.shims ?? '';

    final f = File('assets/shims/hiker-core-shim.bundle.js');

    if (assets == null && f.existsSync()) {

      shimCode = f.readAsStringSync();

    } else if (assets == null) {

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

          if (typeof MY_RULE !== 'undefined' && MY_RULE) {
            if (!MY_RULE.pageList) {
              MY_RULE.pageList = Array.isArray(MY_RULE.pages) ? MY_RULE.pages : [];
            }
            if (!MY_RULE.pages) {
              MY_RULE.pages = MY_RULE.pageList;
            }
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

          hikerDollar.extend = (global['\$'] && global['\$'].extend) || hikerExtend;
          hikerDollar.type = (global['\$'] && global['\$'].type) || hikerType;
          hikerDollar.dateFormat = (global['\$'] && global['\$'].dateFormat) || hikerDateFormat;
          hikerDollar.formatDate = (global['\$'] && global['\$'].formatDate) || hikerDateFormat;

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

          global.parseDom = global.pd;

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

        function _wrapDomMethod(originalFn, array, resolveUrl) {
          return function(html, selector, baseUrl) {
            if (typeof html === 'string' && typeof selector === 'string') {
              var parsed = sendMessage('__native_parseDom', {
                html: html,
                selector: selector,
                array: array,
                baseUrl: resolveUrl && typeof baseUrl === 'string' ? baseUrl : ''
              });
              if (parsed != null) return parsed;
            }
            return originalFn ? originalFn(html, selector, baseUrl) : (array ? [] : '');
          };
        }

        global.pdfa = _wrapDomMethod(global.pdfa, true, false);
        global.pdfh = _wrapDomMethod(global.pdfh, false, false);
        global.pd = _wrapDomMethod(global.pd, false, true);
        global.parseDomForArray = global.pdfa;
        global.parseDomForHtml = global.pdfh;
        global.parseDom = global.pd;
        if (typeof window !== 'undefined') {
          window.pdfa = global.pdfa;
          window.pdfh = global.pdfh;
          window.pd = global.pd;
          window.parseDomForArray = global.pdfa;
          window.parseDomForHtml = global.pdfh;
          window.parseDom = global.pd;
        }

      ''');

      // ignore: avoid_print

      print('[_injectUniversalShims] post-shim evaluated, isError: ${res2.isError}, result: ${res2.stringResult}');
      final resCookieShim = jsRuntime.evaluate(HikerJsShims.getCookieAndFetchEnvelopeShim());
      if (resCookieShim.isError) {
        debugPrint('[HikerJsEngine] Cookie & FetchEnvelope Shim 挂载异常: ${resCookieShim.stringResult}');
      }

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

    jsRuntime.onMessage('__native_parseDom', (dynamic args) {
      final map = _safeMap(args);
      if (map == null || map['html'] is! String || map['selector'] is! String) {
        return null;
      }
      final result = _htmlParser.parseScript(
        map['html'] as String,
        map['selector'] as String,
        array: map['array'] == true,
      );
      final baseUrl = map['baseUrl'];
      return result is String && baseUrl is String && baseUrl.isNotEmpty
          ? HikerHtmlParser.resolveUrl(result, baseUrl)
          : result;
    });

    jsRuntime.onMessage('__native_fetchWebView', (dynamic args) {
      final map = _safeMap(args);
      final url = map?['url'];
      if (_isDisposed || url is! String || url.isEmpty) return '';
      final options = _safeMap(map?['options']) ?? {};
      return webViewFetch?.call(url, options) ?? '';
    });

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

        final cached = findInstalledRule?.call(queryTitle) ?? AppDatabase.getCachedRuleByTitle(queryTitle);

        if (cached != null) {

          return jsonEncode({

            'title': cached.title,

            'url': cached.url,

            'find_rule': cached.findRule ?? '',

          });

        }

        final builtin = BuiltinMetaTemplateRegistry.instance.findTemplate(queryTitle);
        if (builtin != null) {
          return jsonEncode({
            'title': builtin.title,
            'url': builtin.url,
            'find_rule': builtin.findRule ?? '',
          });
        }

      } catch (_) {}

      return '';

    });

    // 0.85 跨规则/内置元模板页面代码通道 (支持 $.require("hiker://page/auto?rule=模板·Q") 0ms 秒开)
    jsRuntime.onMessage('__native_getPageByRuleAndPath', (dynamic args) {
      try {
        if (_isDisposed) return '';
        Map<String, dynamic>? map;
        if (args is Map) {
          map = Map<String, dynamic>.from(args);
        } else if (args is String && args.isNotEmpty) {
          try {
            final decoded = jsonDecode(args);
            if (decoded is Map) {
              map = Map<String, dynamic>.from(decoded);
            }
          } catch (_) {}
        }
        if (map == null) return '';

        final ruleTitle = map['rule']?.toString().trim() ?? '';
        final pagePath = map['path']?.toString().trim() ?? '';
        if (pagePath.isEmpty) return '';

        // 1. 如果请求的是当前规则的页面
        if (ruleTitle.isEmpty || ruleTitle == rule.title) {
          if (rule.pages != null && rule.pages!.isNotEmpty) {
            try {
              final pagesList = jsonDecode(rule.pages!);
              if (pagesList is List) {
                for (final p in pagesList) {
                  if (p is Map) {
                    if (p['path'] == pagePath || p['name'] == pagePath || p['title'] == pagePath) {
                      return p['rule']?.toString() ?? '';
                    }
                  }
                }
              }
            } catch (_) {}
          }
        }

        // 2. 尝试从本地已安装规则缓存查找
        if (ruleTitle.isNotEmpty && ruleTitle != rule.title) {
          final cachedRule = findInstalledRule?.call(ruleTitle) ?? AppDatabase.getCachedRuleByTitle(ruleTitle);
          if (cachedRule != null && cachedRule.pages != null && cachedRule.pages!.isNotEmpty) {
            try {
              final pagesList = jsonDecode(cachedRule.pages!);
              if (pagesList is List) {
                for (final p in pagesList) {
                  if (p is Map) {
                    if (p['path'] == pagePath || p['name'] == pagePath || p['title'] == pagePath) {
                      return p['rule']?.toString() ?? '';
                    }
                  }
                }
              }
            } catch (_) {}
          }
        }

        // 3. 核心降级自愈：从内置元模板注册表读取 (支持未安装的 模板·Q 壳规则原生秒开)
        final effectiveRuleTitle = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
        final builtinCode = BuiltinMetaTemplateRegistry.instance.findPageCode(effectiveRuleTitle, pagePath);
        if (builtinCode != null && builtinCode.isNotEmpty) {
          return builtinCode;
        }

        // 4. 容错检索：尝试在 模板·Q 中回落检索
        if (effectiveRuleTitle != '模板·Q') {
          final fallbackCode = BuiltinMetaTemplateRegistry.instance.findPageCode('模板·Q', pagePath);
          if (fallbackCode != null && fallbackCode.isNotEmpty) {
            return fallbackCode;
          }
        }
      } catch (e) {
        debugPrint('[__native_getPageByRuleAndPath] error: $e');
      }
      return '';
    });

    // 0.86 跨规则/内置元模板页面完整对象通道 (支持 fetch("hiker://page/xxx?rule=模板·Q"))
    jsRuntime.onMessage('__native_getPageObjectByRuleAndPath', (dynamic args) {
      try {
        if (_isDisposed) return '';
        Map<String, dynamic>? map;
        if (args is Map) {
          map = Map<String, dynamic>.from(args);
        } else if (args is String && args.isNotEmpty) {
          try {
            final decoded = jsonDecode(args);
            if (decoded is Map) {
              map = Map<String, dynamic>.from(decoded);
            }
          } catch (_) {}
        }
        if (map == null) return '';

        final ruleTitle = map['rule']?.toString().trim() ?? '';
        final pagePath = map['path']?.toString().trim() ?? '';
        if (pagePath.isEmpty) return '';

        final effectiveRuleTitle = ruleTitle.isNotEmpty ? ruleTitle : '模板·Q';
        final pageObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRuleTitle, pagePath);
        if (pageObj != null) {
          return jsonEncode(pageObj);
        }
      } catch (e) {
        debugPrint('[__native_getPageObjectByRuleAndPath] error: $e');
      }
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

          // 智能感知与过盾自愈守护：若抓取时检测到目标站触发人机验证/MacCMS验证盾，且条目中未包含有效影视列表或盾条目
          if (_detectedCaptchaUrl != null) {
            final hasShieldItem = _resultItems.any((it) =>
                RegExp(r'(?:盾|Cookie失效|安全验证|重新验证|首次使用.*验证|拖动滑块|人机验证)', caseSensitive: false)
                    .hasMatch(it.title));
            final hasMediaItems = _resultItems.any((it) =>
                it.colType != ArticleColType.input &&
                it.colType != ArticleColType.blankBlock &&
                it.colType != ArticleColType.line &&
                it.colType != ArticleColType.lineBlank);

            if (!hasShieldItem && !hasMediaItems) {
              final shieldItem = RuleItem(
                title: '⚠️ 目标站点触发安全验证（点击过盾）',
                desc: '目标站点开启了安全验证，点击前往内置浏览器完成验证后将自动加载影视内容',
                url: _detectedCaptchaUrl!,
                colType: ArticleColType.richText,
                extra: {
                  'isCaptchaShield': true,
                  'captchaUrl': _detectedCaptchaUrl!,
                  'ruleTitle': rule.title,
                },
              );
              if (_resultItems.isNotEmpty && _resultItems.first.colType == ArticleColType.input) {
                _resultItems.insert(1, shieldItem);
              } else {
                _resultItems.insert(0, shieldItem);
              }
              // ignore: avoid_print
              print('[HikerJsEngine] 已智能注入安全验证过盾卡片: ${rule.title} -> $_detectedCaptchaUrl');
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
      if (isCancelled?.call() ?? false) return '';
      try {
        final map = _safeMap(args);
        if (map == null) return '';
        final rawUrl = map['url']?.toString() ?? '';
        if (rawUrl.isEmpty) return '';

        final hikerResolved = _resolveHikerProtocolSync(rawUrl);
        if (hikerResolved != null) {
          return hikerResolved;
        }

        final resp = HikerNetworkBridge.executeFetchSync(
          rawUrl: rawUrl,
          method: map['method']?.toString(),
          headers: map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null,
          body: map['body'],
          timeoutMs: (map['timeout'] is num) ? (map['timeout'] as num).toInt() : null,
          withHeaders: map['withHeaders'] == true,
          fallbackUa: rule.ua != null && rule.ua!.isNotEmpty ? rule.ua! : AppHttpClient.defaultUa,
          ruleTitle: rule.title,
          cookieJarDirectory: ruleFilesDirectory,
          preloadedCookie: _preloadedVars['${rule.title}@cookie'] ?? _preloadedVars['cookie'],
        );

        if (_isCaptchaOrWafResponse(resp)) {
          final uri = Uri.tryParse(rawUrl);
          _detectedCaptchaHost = uri?.host.toLowerCase();
          _detectedCaptchaUrl = rawUrl;
          debugPrint('[HikerJsEngine] 目标源站触发安全验证拦截 (MacCMS / WAF): $_detectedCaptchaHost, URL: $rawUrl');
        }

        return resp;
      } catch (e) {
        debugPrint('[HikerJsEngine] __native_fetch_sync 异常: $e');
        return '';
      }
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

          final hikerResolved = _resolveHikerProtocolSync(url);
          if (hikerResolved != null) {
            final safeResponse = _sanitizeJsonForJs(jsonEncode(hikerResolved));
            jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');
            return;
          }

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
            _globalVarCache[k] = v;
            final prefix = '${rule.title}@';
            if (k.startsWith(prefix)) {
              final pureKey = k.substring(prefix.length);
              if (pureKey.isNotEmpty) {
                _globalVarCache[pureKey] = v;
              }
            } else if (!k.contains('@')) {
              _globalVarCache['$prefix$k'] = v;
            }
            onVarChanged?.call(k, v);
            if (persistVariable != null) {
              unawaited(persistVariable!(k, v));
            } else {
              try {
                unawaited(AppDatabase.instance.putVar(k, v));
              } catch (_) {}
            }
          }

        }

      } catch (_) {}

      return null;

    });

    final Map<String, List<String?>> chunkBuffers = {};

    jsRuntime.onMessage('__native_putMyVar_chunk', (dynamic args) {


      try {

        if (_isDisposed) return null;

        final map = _safeMap(args);

        if (map == null) return null;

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
              _globalVarCache[k] = fullVal;
              final prefix = '${rule.title}@';
              if (k.startsWith(prefix)) {
                final pureKey = k.substring(prefix.length);
                if (pureKey.isNotEmpty) {
                  _globalVarCache[pureKey] = fullVal;
                }
              } else if (!k.contains('@')) {
                _globalVarCache['$prefix$k'] = fullVal;
              }
              if (persistVariable != null) {
                unawaited(persistVariable!(k, fullVal));
              } else {
                try {
                  unawaited(AppDatabase.instance.putVar(k, fullVal));
                } catch (_) {}
              }
              onVarChanged?.call(k, fullVal);

            }

          }

        }

      } catch (_) {}


      return null;

    });

    jsRuntime.onMessage('__native_clearMyVar', (dynamic args) {


      try {

        if (_isDisposed) return null;

        final map = _safeMap(args);

        if (map == null) return null;

        final k = map['key']?.toString();

        if (k != null) {
          _globalVarCache.remove(k);
          final prefix = '${rule.title}@';
          if (k.startsWith(prefix)) {
            _globalVarCache.remove(k.substring(prefix.length));
          } else if (!k.contains('@')) {
            _globalVarCache.remove('$prefix$k');
          }
          if (persistVariable != null) {
            unawaited(persistVariable!(k, null));
          } else {
            try {
              unawaited(AppDatabase.instance.clearVar(k));
            } catch (_) {}
          }
        }

      } catch (_) {}


      return null;

    });

    // 4. 日志与提示 (必须显式注册所有通知通道，且严格返回 null，严防 flutter_js 内部对未注册通道执行重入 jsEval 破坏 VM 栈)

    jsRuntime.onMessage('__native_log', (dynamic args) {

      final msg = args?.toString() ?? '';
      try {
        File('D:/mowen/deepcloud/deep_trace.log').writeAsStringSync('$msg\n', mode: FileMode.append);
      } catch (_) {}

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
          (typeof KEYS !== 'undefined' && KEYS) ? KEYS : (global.KEYS || null),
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

        // 提升顶层 const / let 至全局 global 作用域 (与 Android 原生 Rhino 作用域完全对齐，杜绝链式私钥与跨块变量丢失)
        srcToEval = srcToEval.replace(/(^|[;\\r\\n])(\\s*)(?:const|let)\\s+([A-Za-z_\\\$][A-Za-z0-9_\\\$]*)\\s*=/g, function(m, p1, p2, varName) {
          return p1 + p2 + 'var ' + varName + ' = global.' + varName + ' = ';
        });

        return eval.call(global, srcToEval);

      };

      \$.evalPrivateJS = global.evalPrivateJS;

      \$.aesEncode = global.aesEncode;

      \$.aesDecode = global.aesDecode;

      global.__subPages = $subPagesJson;

      global.__rawPagesMap = $rawPagesJson;

      global.__moduleCache = {};

      // \$.require 与全局 require 模块加载器 (支持 CommonJS、函数闭包、网络动态加载与依赖缓存)

      var _requireDepth = 0;

      global.require = function(path, options) {

        if (!path) return function() { return []; };

        var pathStr = String(path || '');
        if (pathStr === 'hiker://assets/crypto-java.js' && global.CryptoUtil) {
          return global.CryptoUtil;
        }
        var cleanPath = pathStr;
        var targetRuleTitle = '';
        var urlParams = {};

        if (pathStr.indexOf('hiker://page/') === 0) {
          var pagePart = pathStr.substring(13);
          var qIdx = pagePart.indexOf('?');
          if (qIdx !== -1) {
            cleanPath = pagePart.substring(0, qIdx);
            var qStr = pagePart.substring(qIdx + 1);
            var pairs = qStr.split('&');
            for (var pi = 0; pi < pairs.length; pi++) {
              var pair = pairs[pi].split('=');
              if (pair.length >= 2) {
                try {
                  var k = decodeURIComponent(pair[0]);
                  var v = decodeURIComponent(pair.slice(1).join('='));
                  urlParams[k] = v;
                  if (k === 'rule') {
                    targetRuleTitle = v;
                  }
                } catch(_) {}
              }
            }
          } else {
            cleanPath = pagePart;
          }
        } else {
          var normalQIdx = pathStr.indexOf('?');
          if (normalQIdx !== -1) {
            cleanPath = pathStr.substring(0, normalQIdx);
          }
        }

        var cacheKey = targetRuleTitle ? (targetRuleTitle + '@' + cleanPath) : cleanPath;

        if (global.__moduleCache[cacheKey]) {
          var _cached = global.__moduleCache[cacheKey];
          if (_cached && typeof _cached === 'object') {
            if (Object.keys(_cached).length === 0 && typeof _cached.home !== 'function') {
              return _createDummyModule();
            }
          }
          return _cached;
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
          dummy.detail = function() { return []; };
          dummy.recommend = function() { return []; };
          dummy.videoerji = function() { return []; };
          dummy.isauthor = function() { return true; };
          if (typeof Proxy !== 'undefined') {
            try {
              return new Proxy(dummy, {
                get: function(target, prop) {
                  if (prop in target) return target[prop];
                  return function() { return []; };
                },
                apply: function(target, thisArg, argArray) {
                  return [];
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
          // 核心加固：提前占位防御性 Dummy 缓存，彻底阻断循环依赖自递归打爆 C 堆栈
          global.__moduleCache[cacheKey] = _createDummyModule();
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
          } else if (module.exports && typeof module.exports === 'object' && Object.keys(module.exports).length > 0) {
            res = module.exports;
          } else if (\$.exports && typeof \$.exports === 'object' && Object.keys(\$.exports).length > 0) {
            res = \$.exports;
          } else if (evaluatedRes !== undefined && evaluatedRes !== null && evaluatedRes !== '') {
            res = evaluatedRes;
          } else {
            res = _createDummyModule();
          }

          if (!res || (typeof res === 'object' && Object.keys(res).length === 0)) {
            res = _createDummyModule();
          } else if (typeof Proxy !== 'undefined') {
            try {
              var dummyFallback = _createDummyModule();
              var targetObj = (typeof res === 'function' || (typeof res === 'object' && res !== null)) ? res : dummyFallback;
              // 针对具备 post 与 host_url 的海阔网络规则模块，进行底层请求与初始化自愈加固
              if (targetObj && typeof targetObj === 'object') {
                if (typeof targetObj.post === 'function' && !targetObj.__postGuarded) {
                  var rawPost = targetObj.post;
                  targetObj.__postGuarded = true;
                  targetObj.post = function(url, request_key) {
                    try {
                      var postRes = rawPost.apply(this, arguments);
                      if (postRes !== undefined && postRes !== null) {
                        return postRes;
                      }
                    } catch (postErr) {
                      log('[Module Guard] post error on ' + url + ': ' + postErr);
                    }
                    var safeFallback = Object.assign([], { token: '', app_user_id: '', list: [], names: [], urls: [] });
                    return safeFallback;
                  };
                }
              }
              var isCallable = typeof targetObj === 'function';
              var proxyHandler = {
                get: function(target, prop) {
                  var original = target[prop];
                  if (typeof original === 'function') {
                    return function() {
                      // 严格防重入与单次熔断自愈：仅在调用业务方法且未初始化 host 时前置自愈一次，绝不在 post 底层死循环递归
                      if (prop !== 'host_url' && prop !== 'post' && !target.__isAutoHealing && !target.__autoHealed && typeof target.host_url === 'function' && !global.getItem('host', '')) {
                        try {
                          target.__isAutoHealing = true;
                          target.__autoHealed = true;
                          target.host_url();
                        } catch (hErr) {
                          log('[Module AutoHeal] method host_url error: ' + hErr);
                        } finally {
                          target.__isAutoHealing = false;
                        }
                      }
                      if (target.d && Array.isArray(target.d) && (global.MY_PAGE === 1 || global.MY_PAGE === '1')) {
                        target.d.length = 0;
                      }
                      if (target.d_ && Array.isArray(target.d_) && (global.MY_PAGE === 1 || global.MY_PAGE === '1')) {
                        target.d_.length = 0;
                      }
                      try {
                        return original.apply(target, arguments);
                      } catch (execErr) {
                        var errStr = String(execErr && execErr.message ? execErr.message : execErr);
                        log('[Module Guard] Method ' + String(prop) + ' execution exception: ' + errStr);
                        if (typeof global.deleteItem === 'function') {
                          try { global.deleteItem('loading_'); } catch (_) {}
                        }
                        var fallbackItems = (target.d && Array.isArray(target.d)) ? target.d : [];
                        if (typeof global.setResult === 'function') {
                          try { global.setResult(fallbackItems); } catch (_) {}
                        }
                        return fallbackItems;
                      }
                    };
                  }
                  if (prop in target) return original;
                  if (typeof prop === 'string' && (prop === 'home' || prop === 'search' || prop === 'latestvideo' || prop === 'findvideo' || prop === 'cate' || prop === 'microvod' || prop === 'music' || prop === 'live' || prop === 'update' || prop === 'novelerji' || prop === 'rule' || prop === 'lazyRule' || prop === 'isauthor' || prop === 'detail' || prop === 'recommend' || prop === 'videoerji')) {
                    return dummyFallback[prop] || function() { return []; };
                  }
                  return target[prop];
                }
              };
              if (isCallable) {
                proxyHandler.apply = function(target, thisArg, argArray) {
                  if (typeof target === 'function') {
                    return Reflect.apply(target, thisArg, argArray);
                  }
                  if (target && typeof target.home === 'function') {
                    return target.home.apply(target, argArray);
                  }
                  return [];
                };
              }
              res = new Proxy(targetObj, proxyHandler);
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

        var mergedOptions = Object.assign({}, urlParams, (options && typeof options === "object") ? options : {});

        // 1. 优先在当前规则的 subPages 中查找 (无 targetRule 或指定当前规则)
        if ((!targetRuleTitle || targetRuleTitle === MY_RULE.title) && global.__subPages && global.__subPages[cleanPath]) {
          return _evalModuleSource(global.__subPages[cleanPath], cacheKey, mergedOptions, 'subPage');
        }

        // 1.5 跨规则页面与内置元模板页面加载 (核心解决 模板·Q 壳规则原生秒开)
        try {
          var crossCode = sendMessage('__native_getPageByRuleAndPath', JSON.stringify({
            rule: targetRuleTitle || '',
            path: cleanPath
          }));
          if (crossCode && typeof crossCode === 'string' && crossCode.trim().length > 0) {
            return _evalModuleSource(crossCode, cacheKey, mergedOptions, 'crossRuleOrBuiltin');
          }
        } catch (crossErr) {
          log('跨规则/内置元模板加载异常 [' + (targetRuleTitle || 'default') + '@' + cleanPath + ']: ' + crossErr);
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

      global.rc = global.requireCache = function(url, time) {
        return global.require(url);
      };
      \$.rc = \$.requireCache = global.rc;
      global.\$.rc = global.rc;
      global.\$.requireCache = global.rc;

      var _rootUrlPath = '';
      \$.setRoot = function(val) {
        _rootUrlPath = String(val || '');
        if (_rootUrlPath && !_rootUrlPath.endsWith('/')) _rootUrlPath += '/';
        return _rootUrlPath;
      };
      global.\$.setRoot = \$.setRoot;
      \$.getRoot = function() { return _rootUrlPath; };
      global.\$.getRoot = \$.getRoot;

      \$.setLib = function(obj) {
        if (obj && typeof obj === 'object') {
          global.config = global.config || {};
          global.config.lib = Object.assign(global.config.lib || {}, obj);
          \$.config = global.config;
          global.\$.config = global.config;
        }
      };
      global.\$.setLib = \$.setLib;

      var _extFn = (global.\$ && global.\$.extend) || global.extend || (typeof hikerExtend !== 'undefined' ? hikerExtend : undefined);
      if (!_extFn) {
        _extFn = function() {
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
                  _extFn(true, target[key], source[key]);
                } else if (source[key] !== undefined) {
                  target[key] = source[key];
                }
              }
            }
          }
          return target;
        };
      }
      \$.extend = _extFn;
      global.\$.extend = _extFn;

      if (global.\$ && global.\$.type) \$.type = global.\$.type;
      if (global.\$ && global.\$.dateFormat) {
        \$.dateFormat = global.\$.dateFormat;
        \$.formatDate = global.\$.dateFormat;
        global.dateFormat = global.\$.dateFormat;
      }

      global.\$\$\$ = global.\$;

      window.\$ = global.\$;

      window.\$\$\$ = global.\$;

    ''';

    final evalRet = jsRuntime.evaluate(moduleLoader);

    if (evalRet.isError) {

      debugPrint('[HikerJsEngine] _injectModuleLoader ERROR: ${evalRet.stringResult}');

    }

  }

  /// 执行海阔复合选择器规则 (列表;标题;图片;描述;链接[;展现样式])
  Future<List<RuleItem>> _executeSelectorRule(String selectorCode) async {
    String pageHtml = _preloadedHtml;
    final cleanedReq = AppHttpClient.parseHikerUrl(_preloadedUrl);

    debugPrint('[_executeSelectorRule][${rule.title}] _preloadedUrl: "$_preloadedUrl", initial pageHtml len: ${pageHtml.length}');

    if (pageHtml.isEmpty && (cleanedReq.url.startsWith('http://') || cleanedReq.url.startsWith('https://'))) {
      try {
        final reqHeaders = <String, dynamic>{};
        if (rule.ua != null && rule.ua!.isNotEmpty) {
          reqHeaders['User-Agent'] = rule.ua!;
        }
        reqHeaders.addAll(cleanedReq.headers);

        pageHtml = await AppHttpClient.instance.fetchText(
          cleanedReq.url,
          method: cleanedReq.method,
          headers: reqHeaders.isNotEmpty ? reqHeaders : null,
          timeoutMs: 12000,
        );
        debugPrint('[_executeSelectorRule][${rule.title}] secondary fetchText len: ${pageHtml.length}');
      } catch (e) {
        debugPrint('[_executeSelectorRule][${rule.title}] secondary fetchText error: $e');
      }
    }

    // 智能自愈：若抓取因宏占位符未传或路径异常返回空，自动通过默认分类进行容错补救抓取
    if (pageHtml.isEmpty) {
      String defaultCate = '';
      if (rule.classUrl != null && rule.classUrl!.isNotEmpty) {
        final parts = rule.classUrl!.split('@@')[0].split('&');
        if (parts.isNotEmpty) {
          defaultCate = parts[0].trim();
        }
      }

      final fallbackUrl = HikerUrlResolver.resolveHikerUrl(
        rule.url,
        page: 1,
        category: defaultCate,
        defaultCategory: defaultCate,
      );
      final cleanFallback = AppHttpClient.parseHikerUrl(fallbackUrl);
      if (cleanFallback.url != cleanedReq.url &&
          (cleanFallback.url.startsWith('http://') || cleanFallback.url.startsWith('https://'))) {
        try {
          final reqHeaders = <String, dynamic>{};
          if (rule.ua != null && rule.ua!.isNotEmpty) {
            reqHeaders['User-Agent'] = rule.ua!;
          }
          reqHeaders.addAll(cleanFallback.headers);

          pageHtml = await AppHttpClient.instance.fetchText(
            cleanFallback.url,
            method: cleanFallback.method,
            headers: reqHeaders.isNotEmpty ? reqHeaders : null,
            timeoutMs: 12000,
          );
          debugPrint('[_executeSelectorRule][${rule.title}] fallback fetchText len: ${pageHtml.length}');
        } catch (_) {}
      }
    }

    if (pageHtml.isEmpty) {
      debugPrint('[_executeSelectorRule][${rule.title}] pageHtml is empty, returning []');
      return [];
    }

    final parts = _splitSelectorParts(selectorCode);
    if (parts.length < 2) return [];

    final listSelector = parts[0].trim();
    final titleSelector = parts.length > 1 ? parts[1].trim() : '';
    final imgSelector = parts.length > 2 ? parts[2].trim() : '';
    final descSelector = parts.length > 3 ? parts[3].trim() : '';
    final urlSelector = parts.length > 4 ? parts[4].trim() : '';
    final colTypeStr = parts.length > 5 ? parts[5].trim() : 'movie_3';

    var elements = HikerHtmlParser.selectElements(pageHtml, listSelector);
    debugPrint('[_executeSelectorRule][${rule.title}] listSelector: "$listSelector", found elements: ${elements.length}');

    // 核心兜底自愈：若当前页面未匹配到任何元素，且规则定义了分类 (classUrl)，说明可能由于首次进入时未带分类参数加载了无列表的空页 (如 /radiopage/1)
    if (elements.isEmpty && rule.classUrl != null && rule.classUrl!.isNotEmpty) {
      String defaultCate = '';
      final parts = rule.classUrl!.split('@@')[0].split('&');
      if (parts.isNotEmpty) {
        defaultCate = parts[0].trim();
      }
      if (defaultCate.isNotEmpty) {
        final fallbackUrl = HikerUrlResolver.resolveHikerUrl(
          rule.url,
          page: 1,
          category: defaultCate,
          defaultCategory: defaultCate,
        );
        final cleanFallback = AppHttpClient.parseHikerUrl(fallbackUrl);
        if (cleanFallback.url != cleanedReq.url &&
            (cleanFallback.url.startsWith('http://') || cleanFallback.url.startsWith('https://'))) {
          try {
            final reqHeaders = <String, dynamic>{};
            if (rule.ua != null && rule.ua!.isNotEmpty) {
              reqHeaders['User-Agent'] = rule.ua!;
            }
            reqHeaders.addAll(cleanFallback.headers);

            final retryHtml = await AppHttpClient.instance.fetchText(
              cleanFallback.url,
              method: cleanFallback.method,
              headers: reqHeaders.isNotEmpty ? reqHeaders : null,
              timeoutMs: 12000,
            );
            if (retryHtml.isNotEmpty) {
              final retryElements = HikerHtmlParser.selectElements(retryHtml, listSelector);
              if (retryElements.isNotEmpty) {
                elements = retryElements;
                pageHtml = retryHtml;
                debugPrint('[_executeSelectorRule][${rule.title}] 默认分类自愈成功，匹配到 ${elements.length} 个元素');
              }
            }
          } catch (_) {}
        }
      }
    }
    final List<RuleItem> items = [];
    final effectiveBaseUrl = cleanedReq.url.isNotEmpty ? cleanedReq.url : rule.url;

    for (final el in elements) {
      final title = await _extractAndTransformField(el, titleSelector, isUrl: false, baseUrl: effectiveBaseUrl);
      final img = await _extractAndTransformField(el, imgSelector, isUrl: true, baseUrl: effectiveBaseUrl);
      final desc = await _extractAndTransformField(el, descSelector, isUrl: false, baseUrl: effectiveBaseUrl);
      final url = await _extractAndTransformField(el, urlSelector, isUrl: true, baseUrl: effectiveBaseUrl);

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

  /// 智能切分海阔复合选择器规则的分号段 (防止链接选择器等包含 .js: 的脚本内部存在分号导致段被破坏)
  List<String> _splitSelectorParts(String selectorCode) {
    final rawParts = selectorCode.split(';');
    final List<String> result = [];
    String buffer = '';
    bool inInlineJs = false;

    for (int i = 0; i < rawParts.length; i++) {
      final p = rawParts[i];
      if (inInlineJs) {
        // 如果前面段已经进入 .js: 代码块，检查当前段是否是合法的 colType (如 movie_3, text_1 等)
        if (i == rawParts.length - 1 && ArticleColType.values.any((c) => c.name.toLowerCase() == p.trim().toLowerCase())) {
          result.add(buffer.trim());
          result.add(p.trim());
          buffer = '';
          inInlineJs = false;
        } else {
          buffer += ';$p';
        }
      } else {
        if (p.contains('.js:')) {
          buffer = p;
          inInlineJs = true;
        } else {
          result.add(p.trim());
        }
      }
    }
    if (buffer.isNotEmpty) {
      result.add(buffer.trim());
    }
    return result;
  }

  /// 提取并处理字段选择器 (支持 DOM 规则、!排除词 以及 .js:行内转换)
  Future<String> _extractAndTransformField(
    dynamic element,
    String fieldRule, {
    bool isUrl = false,
    String baseUrl = '',
  }) async {
    var r = fieldRule.trim();
    if (r.isEmpty || r == '*') return '';

    String domRule = r;
    String? inlineJs;

    final jsIdx = r.indexOf('.js:');
    if (jsIdx != -1) {
      domRule = r.substring(0, jsIdx).trim();
      inlineJs = r.substring(jsIdx + 4).trim();
    }

    final excludeWords = <String>[];
    if (domRule.contains('!')) {
      final exParts = domRule.split('!');
      domRule = exParts[0].trim();
      for (int i = 1; i < exParts.length; i++) {
        final w = exParts[i].trim();
        if (w.isNotEmpty) {
          excludeWords.add(w);
        }
      }
    }

    String val = '';
    if (domRule.isNotEmpty) {
      // 提取属性/文本原始值（不提前污染 baseUrl，留待 .js: 求值后再统一做智能补全）
      val = HikerHtmlParser.pdfh(element, domRule);
    }

    for (final ex in excludeWords) {
      val = val.replaceAll(ex, '').trim();
    }

    if (inlineJs != null && inlineJs.isNotEmpty) {
      val = await _evaluateInlineJs(inlineJs, val);
    }

    // 若当前为 URL/图片字段，且转换后的结果为相对路径，再执行 baseUrl 自动补全
    if (isUrl && val.isNotEmpty) {
      if (val.startsWith('//')) {
        val = 'https:$val';
      } else if (!val.startsWith('http://') &&
          !val.startsWith('https://') &&
          !val.startsWith('hiker://') &&
          !val.startsWith('file://') &&
          !val.startsWith('toast://') &&
          baseUrl.isNotEmpty) {
        final cleanBase = baseUrl.split(';')[0].trim();
        final uri = Uri.tryParse(cleanBase);
        if (uri != null) {
          val = uri.resolve(val).toString();
        }
      }
    }

    return val;
  }

  /// 在沙箱中执行行内字段 JS 转换 (输入为 input，输出转换后的字符串)
  Future<String> _evaluateInlineJs(String inlineJs, String inputVal) async {
    try {
      final inputJson = jsonEncode(inputVal);
      final inlineJsJson = jsonEncode(inlineJs);
      final evalScript = '''
        (function() {
          var input = $inputJson;
          try {
            return (function(input) {
              return ($inlineJs);
            })(input);
          } catch(e) {
            try {
              var __res = eval($inlineJsJson);
              return __res !== undefined && __res !== null ? String(__res) : input;
            } catch(e2) {
              return input;
            }
          }
        })()
      ''';
      final res = jsRuntime.evaluate(evalScript);
      if (!res.isError && res.stringResult != 'null' && res.stringResult != 'undefined') {
        return res.stringResult;
      }
    } catch (_) {}
    return inputVal;
  }

  /// 判断是否为海阔复合 CSS 选择器规则 (如: ".contentSec&&.radio;span&&Text;img&&src;.descRadio&&Text!正在直播：;a&&href.js:...")
  bool _isSelectorRule(String code) {
    var c = code.trim();
    if (c.isEmpty ||
        c.startsWith('js:') ||
        c.startsWith('.js:') ||
        c.startsWith('*js:') ||
        c.startsWith('#js:') ||
        !c.contains(';')) {
      return false;
    }

    // 智能提取第一段（列表选择器）
    final firstSemicolonIdx = c.indexOf(';');
    final firstPart = c.substring(0, firstSemicolonIdx).trim();

    // 检查第一段是否为纯 JS 关键字或语句声明 (精准排除无 js: 前缀的 JavaScript 代码块，例如: var dd = []; ...)
    if (_hasJsStatementFeatures(firstPart)) {
      return false;
    }

    // 第一段必须具有选择器的特征 (以 .、#、*、常见 HTML 标签名开头，或包含 && 层级选择符)
    if (!_isValidListSelector(firstPart)) {
      return false;
    }

    // 提取第二段（标题提取选择器）做二次校验
    final remaining = c.substring(firstSemicolonIdx + 1).trim();
    final secondSemicolonIdx = remaining.indexOf(';');
    final secondPart = (secondSemicolonIdx != -1 ? remaining.substring(0, secondSemicolonIdx) : remaining).trim();

    // 第二段不能是明显的 JS 声明语句
    if (_hasJsStatementFeatures(secondPart)) {
      return false;
    }

    return true;
  }

  /// 判定代码片段是否包含明显的 JavaScript 语句特征 (变量声明、控制流、函数定义、赋值等)
  bool _hasJsStatementFeatures(String snippet) {
    var s = snippet.trim();
    if (s.isEmpty) return false;
    final lower = s.toLowerCase();

    // 关键字与控制流语句匹配
    final jsKeywords = [
      'var ',
      'let ',
      'const ',
      'function',
      'return ',
      'if (',
      'if(',
      'for (',
      'for(',
      'while (',
      'while(',
      'switch (',
      'switch(',
      'try {',
      'try{',
      'catch (',
      'catch(',
      'throw ',
      'd.push',
      'dd.push',
      'list.push',
      'items.push',
      'setresult',
      'sethomeresult',
      'setsearchresult',
      'putmyvar',
      'getmyvar',
      'getitem',
      'setitem',
      'eval(',
      '=>',
    ];

    for (final kw in jsKeywords) {
      if (lower.contains(kw)) {
        return true;
      }
    }

    // 含有赋值语句 (例如 "x = 1"，但排除 CSS 属性选择器如 "[attr=value]")
    if (s.contains('=') && !RegExp(r'\[[^\]]*=[^\]]*\]').hasMatch(s)) {
      return true;
    }

    return false;
  }

  /// 判定第一段是否符合海阔列表选择器形态
  bool _isValidListSelector(String selector) {
    var s = selector.trim();
    if (s.isEmpty) return false;

    // 含有海阔层级或属性连接符 &&
    if (s.contains('&&')) return true;

    // 以标准 CSS 选择器前缀开头: . (类), # (id), * (通配)
    if (s.startsWith('.') || s.startsWith('#') || s.startsWith('*')) {
      return true;
    }

    // 常见 HTML 标签开头 (如 body, div, ul, li, article, section, main, table, tr 等)
    final tagMatch = RegExp(
      r'^(body|div|ul|ol|li|article|section|main|table|tr|td|p|span|a|dl|dd|dt|header|footer|nav|form)\b',
      caseSensitive: false,
    );
    if (tagMatch.hasMatch(s)) {
      return true;
    }

    return false;
  }

  /// 暴露轻量级 JavaScript 原生求值通道 (返回原始字符串/对象，用于底层模块断言与单元测试)
  Future<String?> evaluateRaw(String rawCode) async {
    String code = rawCode.trim();
    if (code.startsWith('js:')) {
      code = code.substring(3).trim();
    }
    final evalRes = jsRuntime.evaluate(code);
    return evalRes.stringResult;
  }

  /// 执行通用代码块并等待结果回传
  Future<List<RuleItem>> executeCode(String rawCode, {bool fromAction = false}) async {
    if (!_preRuleExecuted) {
      await executePreRule();
    }

    String code = rawCode.trim();

    // 1. 海阔复合选择器规则快速通路 (仅对纯 CSS 选择器生效，严禁误判 JavaScript 代码)
    if (_isSelectorRule(code)) {
      return await _executeSelectorRule(code);
    }

    code = cleanJsCodePrefix(code);

    // ignore: avoid_print
    print('[HikerJsEngine][${rule.title}] executeCode (len: ${code.length}): ${code.length > 200 ? '${code.substring(0, 200)}...' : code}');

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

    final fallbackPageListJson = _sanitizeJsonForJs(jsonEncode(jsonEncode(_parsedPageList)));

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

            // 核心守护：确保运行时 MY_RULE 及全局 global.MY_RULE 绝对包含合法 pageList 与 pages 数组
            var g = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
            if (!g.MY_RULE || typeof g.MY_RULE !== 'object') {
              g.MY_RULE = {};
            }
            if (!Array.isArray(g.MY_RULE.pageList) || g.MY_RULE.pageList.length === 0) {
              try {
                var __fbList = JSON.parse($fallbackPageListJson);
                if (Array.isArray(__fbList) && __fbList.length > 0) {
                  g.MY_RULE.pageList = __fbList;
                } else if (!Array.isArray(g.MY_RULE.pageList)) {
                  g.MY_RULE.pageList = [];
                }
              } catch (_) {
                if (!Array.isArray(g.MY_RULE.pageList)) g.MY_RULE.pageList = [];
              }
            }
            if (!Array.isArray(g.MY_RULE.pages)) {
              g.MY_RULE.pages = g.MY_RULE.pageList;
            }
            global.MY_RULE = g.MY_RULE;

            // 核心守护：确保运行时 MY_TYPE 及环境关键变量在作用域链绝对存在
            if (!g.MY_TYPE) {
              g.MY_TYPE = 'home';
            }
            var MY_TYPE = g.MY_TYPE;
            var KEY = (typeof g.KEY !== 'undefined') ? g.KEY : (typeof g.input !== 'undefined' ? g.input : '');
            var MY_URL = (typeof g.MY_URL !== 'undefined') ? g.MY_URL : '';
            var MY_PAGE = (typeof g.MY_PAGE !== 'undefined') ? g.MY_PAGE : 1;
            var MY_HOME = (typeof g.MY_HOME !== 'undefined') ? g.MY_HOME : '';
            var input = (typeof g.input !== 'undefined') ? g.input : '';
            var params = (typeof g.MY_PARAMS !== 'undefined') ? g.MY_PARAMS : {};

            global.__hasSetResult = false;

            global.__uiActions = [];
            d = [];

            var __ret = $evalExpr;

            if (typeof __ret === 'function') {
              try {
                __ret = __ret();
              } catch (_) {}
            }

            if (global.__hasSetResult) {

              if (global.__uiActions && global.__uiActions.length > 0 && Array.isArray(global.d) && global.d.length > 0) {

                sendMessage('__postResult', JSON.stringify(global.d));

              }

              return;

            }

            var usePageItems = !$fromAction || global.__uiActions.length === 0;
            if (Array.isArray(__ret) && __ret.length > 0) {

              setResult(__ret);

            } else if (usePageItems && Array.isArray(d) && d.length > 0) {

              setResult(d);

            } else if (usePageItems && Array.isArray(global.d) && global.d.length > 0) {

              setResult(global.d);

            } else if (__ret && typeof __ret === 'object' && ((Array.isArray(__ret.urls) && __ret.urls.length > 0) ||
                ($fromAction && typeof __ret.url === 'string' && __ret.headers))) {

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

            var codePreview = (typeof safeCode === 'string') ? (safeCode.length > 200 ? safeCode.substring(0, 200) + '...' : safeCode) : '';

            sendMessage('__native_log', '执行报错: ' + errMsg + errStack + errLine + (codePreview ? (' [代码]: ' + codePreview) : ''));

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

      if (isCancelled?.call() ?? false) return [];
      final res = await _resultCompleter.future.timeout(

        const Duration(seconds: 12),

        onTimeout: () => _resultItems,

      );

      // 短暂让微任务队列泵入所有 pending 的 UI action 消息

      await Future.delayed(const Duration(milliseconds: 30));

      // 自动增量合并在同一个脚本求值周期内发出的所有 UI 操作 (如云盘君倒计时后直接变成"我同意以上要求")

      if (!fromAction && collectedUiActions.isNotEmpty) {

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

    final rootDir = Directory(ruleFilesDirectory ?? '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files');

    return File('${rootDir.path}${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');

  }

  /// 同步解析海阔协议 (支持 hiker://page/xxx、hiker://files/xxx、hiker://empty)
  String? _resolveHikerProtocolSync(String rawUrl) {
    if (!rawUrl.startsWith('hiker://')) return null;
    if (rawUrl == 'hiker://empty') return '';

    if (rawUrl.startsWith('hiker://page/')) {
      final pagePart = rawUrl.substring('hiker://page/'.length);
      final qIdx = pagePart.indexOf('?');
      final cleanPath = (qIdx != -1 ? pagePart.substring(0, qIdx) : pagePart).split('#')[0].trim();
      String? targetRuleTitle;
      if (qIdx != -1) {
        final qStr = pagePart.substring(qIdx + 1);
        final pairs = qStr.split('&');
        for (final pair in pairs) {
          final kv = pair.split('=');
          if (kv.length >= 2 && kv[0] == 'rule') {
            targetRuleTitle = Uri.decodeComponent(kv.sublist(1).join('='));
          }
        }
      }

      // 1. 若没有指定其他 rule，优先在当前规则的子页面列表中查找
      if (targetRuleTitle == null || targetRuleTitle.isEmpty || targetRuleTitle == rule.title) {
        final pageObj = _parsedPageList.firstWhere(
          (p) => p['path'] == cleanPath || p['name'] == cleanPath,
          orElse: () => {},
        );
        if (pageObj.isNotEmpty) {
          return jsonEncode(pageObj);
        }
      }

      // 2. 跨规则或内置元模板查找
      final effectiveRule = (targetRuleTitle != null && targetRuleTitle.isNotEmpty)
          ? targetRuleTitle
          : (rule.title.isNotEmpty ? rule.title : '模板·Q');
      final metaObj = BuiltinMetaTemplateRegistry.instance.findPageObject(effectiveRule, cleanPath);
      if (metaObj != null) {
        return jsonEncode(metaObj);
      }
      return '';
    }

    if (rawUrl.startsWith('hiker://files/')) {
      final target = _resolveHikerFile(rawUrl);
      if (target != null && target.existsSync()) {
        try {
          return target.readAsStringSync();
        } catch (_) {}
      }
      return '';
    }

    return null;
  }

  /// 词法级判定脚本是否存在顶层 return 语句 (忽略函数体/箭头函数/字符串/注释/正则表达式内的 return)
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

      // 跳过行注释 (确保斜杠未被奇数个反斜杠转义，如 \//)
      if (ch == '/' && i + 1 < len && code[i + 1] == '/') {
        int backslashes = 0;
        int k = i - 1;
        while (k >= 0 && code[k] == '\\') {
          backslashes++;
          k--;
        }
        if (backslashes % 2 == 0) {
          i += 2;
          while (i < len && code[i] != '\n') {
            i++;
          }
          continue;
        }
      }

      // 跳过块注释 (确保斜杠未被奇数个反斜杠转义)
      if (ch == '/' && i + 1 < len && code[i + 1] == '*') {
        int backslashes = 0;
        int k = i - 1;
        while (k >= 0 && code[k] == '\\') {
          backslashes++;
          k--;
        }
        if (backslashes % 2 == 0) {
          i += 2;
          while (i + 1 < len && !(code[i] == '*' && code[i + 1] == '/')) {
            i++;
          }
          i += 2;
          continue;
        }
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

      // 跳过正则表达式字面量 (/.../)
      if (ch == '/') {
        final isRegexStart = prevToken == '' ||
            prevToken == '(' ||
            prevToken == '[' ||
            prevToken == '{' ||
            prevToken == ',' ||
            prevToken == ';' ||
            prevToken == ':' ||
            prevToken == '=' ||
            prevToken == '!' ||
            prevToken == '&' ||
            prevToken == '|' ||
            prevToken == '?' ||
            prevToken == '+' ||
            prevToken == '-' ||
            prevToken == '*' ||
            prevToken == '%' ||
            prevToken == '&&' ||
            prevToken == '||' ||
            prevToken == '=>' ||
            prevToken == 'return' ||
            prevToken == 'typeof' ||
            prevToken == 'case';
        if (isRegexStart) {
          i++;
          bool inCharClass = false;
          while (i < len) {
            if (code[i] == '\\') {
              i += 2;
              continue;
            }
            if (code[i] == '[') {
              inCharClass = true;
            } else if (code[i] == ']' && inCharClass) {
              inCharClass = false;
            } else if (code[i] == '/' && !inCharClass) {
              i++;
              while (i < len &&
                  ((code.codeUnitAt(i) >= 97 && code.codeUnitAt(i) <= 122) ||
                      (code.codeUnitAt(i) >= 65 && code.codeUnitAt(i) <= 90))) {
                i++;
              }
              break;
            } else if (code[i] == '\n') {
              break;
            }
            i++;
          }
          prevToken = 'regex';
          pendingArrowBrace = false;
          continue;
        }
      }

      // 识别箭头 =>
      if (ch == '=' && i + 1 < len && code[i + 1] == '>') {
        pendingArrowBrace = true;
        i += 2;
        prevToken = '=>';
        continue;
      }

      // 识别多字符操作符
      if ((ch == '&' && i + 1 < len && code[i + 1] == '&') ||
          (ch == '|' && i + 1 < len && code[i + 1] == '|') ||
          (ch == '=' && i + 1 < len && code[i + 1] == '=') ||
          (ch == '!' && i + 1 < len && code[i + 1] == '=') ||
          (ch == '<' && i + 1 < len && code[i + 1] == '=') ||
          (ch == '>' && i + 1 < len && code[i + 1] == '=')) {
        prevToken = code.substring(i, i + 2);
        i += 2;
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

  void dispose() => unawaited(close());

  Future<void> close() {
    final existing = _disposal;
    if (existing != null) return existing;
    _isDisposed = true;
    _htmlParser.clear();
    // 延迟安全释放底层的 Native C 指针，确保调用栈上的所有 C 函数完全退出，
    // 彻底杜绝执行中心跳重入引发的 Double Free 与 Use-After-Free 堆损坏 (0xC0000374 STATUS_HEAP_CORRUPTION)
    return _disposal = Future<void>.delayed(const Duration(milliseconds: 150), () {
      try {
        jsRuntime.dispose();
      } catch (_) {}
    });
  }
}
