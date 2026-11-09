import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as encrypt_pkg;
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'html_parser.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙箱 (全功能原生桥接)
class HikerJsEngine {
  late final JavascriptRuntime jsRuntime;
  final HikerRule rule;

  // 接收规则执行输出结果的通道
  final Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();
  final List<RuleItem> _resultItems = [];

  // 子页面缓存与模块加载池
  final Map<String, String> _subPages = {};

  // 变量预热缓存
  Map<String, String> _preloadedVars = {};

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
            if (item is Map && item['path'] != null && item['rule'] != null) {
              _subPages[item['path'].toString()] = item['rule'].toString();
            }
          }
        } else if (parsed is Map) {
          parsed.forEach((k, v) {
            if (v is Map && v['path'] != null && v['rule'] != null) {
              _subPages[v['path'].toString()] = v['rule'].toString();
            }
          });
        }
      } catch (_) {}
    }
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

    // 2. 注册核心通信管道
    _registerCommunicationChannels();

    // 3. 注入标准 JS 全局运行时环境变量
    final ruleJson = jsonEncode(rule.toMap());
    final varCacheJson = jsonEncode(_preloadedVars);
    final initScript = '''
      var global = this;
      var window = this;
      var MY_RULE = $ruleJson;
      var MY_URL = "$currentUrl";
      var MY_PAGE = $page;
      var MY_CATE = "$myCate";
      var input = "$input";
      var MY_HOME = "${rule.url}";
      var PC_UA = "${AppHttpClient.defaultUa}";

      // 预热变量内存缓存 (title@key 命名空间隔离)
      global.__varCache = $varCacheJson;

      // 移动端安全活动上下文 (PC/Flutter 环境返回 null 触发跨平台 selectUrl/inputUrl)
      function getCurrentActivity() { return null; }

      // 规则页面生命周期监听
      var _listeners = {};
      function addListener(event, fn) {
        _listeners[event] = fn;
      }

      // 结果回传
      function setResult(data) {
        if (Array.isArray(data)) {
          sendMessage('__postResult', JSON.stringify(data));
        }
      }
      function setHomeResult(data) { setResult(data); }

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

      // 海阔视界动态选择框与链式 DSL 构造器
      function \$(options, col_type, title, defaultIndex) {
        return {
          options: options || [],
          col_type: col_type || 1,
          title: title || '请选择',
          defaultIndex: defaultIndex || 0,
          select: function(callback) {
            var optsStr = Array.isArray(this.options) ? this.options.join(',') : '';
            var titleStr = encodeURIComponent(this.title);
            var cbStr = callback ? callback.toString() : '';
            return 'select://' + titleStr + '?' + optsStr + '@lazyRule=.js:(' + cbStr + ')()';
          }
        };
      }

      // 异步网络请求管道 (fetch / request)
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
        options = options || {};
        var reqId = 'req_' + Math.random().toString(36).substring(2) + Date.now();
        return new Promise(function(resolve, reject) {
          global.__pendingRequests[reqId] = { resolve: resolve, reject: reject };
          sendMessage('__native_fetch', JSON.stringify({
            reqId: reqId,
            url: url,
            method: options.method || 'GET',
            headers: options.headers || {},
            body: options.body || options.data || '',
            timeout: options.timeout || 10000
          }));
        });
      };
      global.request = global.fetch;

      // 经典 DOM 解析器 (pdfh, pdfa, pd)
      global.pdfh = function(html, selector) {
        if (!html || !selector) return '';
        var parts = selector.split('&&');
        var query = parts[0].trim();
        var attr = parts.length > 1 ? parts[1].trim() : 'text';
        if (attr === 'text') {
          var reg = new RegExp('<' + query + '[^>]*>([\\\\s\\\\S]*?)<\\/' + query + '>', 'i');
          var m = html.match(reg);
          return m ? m[1].replace(/<[^>]+>/g, '').trim() : '';
        }
        var attrReg = new RegExp('<' + query + '[^>]*' + attr + '=["\\\']([^"\\\']+)["\\\']', 'i');
        var m2 = html.match(attrReg);
        return m2 ? m2[1].trim() : '';
      };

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
        var reg = new RegExp('(<' + tag + '[^>]*>[\\\\s\\\\S]*?<\\/' + tag + '>)', 'gi');
        var matches = html.match(reg);
        return matches || [];
      };
    ''';

    jsRuntime.evaluate(initScript);

    // 4. 注入模块加载器 $.require
    _injectModuleLoader();

    // 5. 注入跨平台通用垫片包 (Packages, java.*, android.*, Cipher, ByteBuffer 等)
    await _injectUniversalShims();
  }

  Future<void> _injectUniversalShims() async {
    try {
      final shimCode = await rootBundle.loadString('assets/shims/hiker-core-shim.bundle.js');
      if (shimCode.isNotEmpty) {
        jsRuntime.evaluate(shimCode);
      }
    } catch (e) {
      // 容错降级，避免本地测试或无 asset 时崩溃
      // ignore: avoid_print
      print('[HikerJsEngine] 垫片包加载跳过或无资源: $e');
    }
  }

  void _registerCommunicationChannels() {
    // 1. 结果回传通道
    jsRuntime.onMessage('__postResult', (dynamic args) {
      if (args is List) {
        _resultItems.clear();
        for (final item in args) {
          if (item is Map) {
            _resultItems.add(RuleItem.fromJson(Map<String, dynamic>.from(item)));
          }
        }
        if (!_resultCompleter.isCompleted) {
          _resultCompleter.complete(_resultItems);
        }
      }
    });

    // 2. 异步网络通道
    jsRuntime.onMessage('__native_fetch', (dynamic args) async {
      try {
        final map = args is String ? jsonDecode(args) : (args as Map);
        final reqId = map['reqId'].toString();
        final url = map['url'].toString();
        final method = (map['method'] ?? 'GET').toString();
        final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null;
        final body = map['body'];
        final timeout = map['timeout'] is int ? map['timeout'] as int : 10000;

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
        final map = args is String ? jsonDecode(args) : (args as Map);
        final k = map['key'].toString();
        final v = map['value'].toString();
        await AppDatabase.instance.putVar(k, v);
      } catch (_) {}
    });

    jsRuntime.onMessage('__native_clearMyVar', (dynamic args) async {
      try {
        final map = args is String ? jsonDecode(args) : (args as Map);
        final k = map['key'].toString();
        await AppDatabase.instance.clearVar(k);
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
      var \$ = \$ || {};
      \$.require = function(path) {
        path = (path || '').replace(/^hiker:\\/\\/page\\//, '').split('?')[0];
        if (global.__subPages && global.__subPages[path]) {
          var code = global.__subPages[path];
          var module = { exports: {} };
          \$.exports = module.exports;
          eval.call(null, ";(function(module, exports){\\n" + code + "\\n})(module, module.exports);");
          return \$.exports || module.exports;
        }
        return null;
      };
      global.__subPages = ${jsonEncode(_subPages)};
    ''';
    jsRuntime.evaluate(moduleLoader);
  }

  /// 执行通用代码块并等待结果回传
  Future<List<RuleItem>> executeCode(String rawCode) async {
    String code = rawCode;
    if (code.startsWith('js:')) {
      code = code.substring(3);
    }

    try {
      jsRuntime.evaluate('''
        (async function() {
          try {
            $code
          } catch(e) {
            setResult([{ title: '⚠️ 执行异常: ' + e.message, col_type: 'text_center_1' }]);
          }
        })();
      ''');

      return await _resultCompleter.future.timeout(
        const Duration(seconds: 10),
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
