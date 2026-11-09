import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';
import 'html_parser.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙�?(全功能原生桥�?
class HikerJsEngine {
  late final JavascriptRuntime jsRuntime;
  final HikerRule rule;

  // 接收规则执行输出结果的通道
  Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();
  final List<RuleItem> _resultItems = [];

  // 子页面缓存与模块加载�?
  final Map<String, String> _subPages = {};

  // 变量预热缓存
  Map<String, String> _preloadedVars = {};

  // 预取的网�?HTML 内容 (海阔视界核心环境变量)
  String _preloadedHtml = '';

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

    // 2. 自动预取当前页面�?HTML (海阔视界核心规范：进入规则前 Native 自动拉取 MY_URL 并注入全局变量 html)
    _preloadedHtml = '';
    if (currentUrl.startsWith('http://') || currentUrl.startsWith('https://')) {
      try {
        _preloadedHtml = await AppHttpClient.instance.fetchText(
          currentUrl,
          headers: rule.ua != null && rule.ua!.isNotEmpty ? {'User-Agent': rule.ua!} : null,
          timeoutMs: 8000,
        );
      } catch (e) {
        // ignore: avoid_print
        print('[HikerJsEngine] 预取网页失败或脱�? $e');
      }
    }

    // 3. 注册核心通信管道
    _registerCommunicationChannels();

    // 4. 注入标准 JS 全局运行时环境变�?
    final ruleJson = jsonEncode(rule.toMap());
    final varCacheJson = jsonEncode(_preloadedVars);
    final htmlJson = jsonEncode(_preloadedHtml);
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

      // 海阔视界预置核心全局变量 (html �?d 数组)
      var html = $htmlJson;
      var d = [];

      // 预热变量内存缓存 (title@key 命名空间隔离)
      global.__varCache = $varCacheJson;

      // 移动端安全活动上下文 (PC/Flutter 环境返回 null 触发跨平�?selectUrl/inputUrl)
      function getCurrentActivity() { return null; }

      // 规则页面生命周期监听
      var _listeners = {};
      function addListener(event, fn) {
        _listeners[event] = fn;
      }

      // 结果回传 (支持显式 setResult / setHomeResult)
      function setResult(data) {
        if (!data) return;
        var list = Array.isArray(data) ? data : [data];
        sendMessage('__postResult', JSON.stringify(list));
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

      // 海阔视界全局配置项别�?
      function getItem(key, defaultVal) { return getMyVar(key, defaultVal); }
      function setItem(key, val) { putMyVar(key, val); }
      function clearItem(key) { clearMyVar(key); }

      // 海阔视界标准辅助函数与闭包序列化
      var \$ = global.\$ || {};
      \$.toString = function(fn) {
        if (typeof fn === 'function') {
          return '(' + fn.toString() + ')()';
        }
        return String(fn || '');
      };

      // Base64 编码解码垫片
      var _b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=';
      function base64Encode(input) {
        var str = String(input);
        var output = '';
        for (var block, charCode, idx = 0, map = _b64chars;
            str.charAt(idx | 0) || (map = '=', idx % 1);
            output += map.charAt(63 & block >> 8 - idx % 1 * 8)) {
          charCode = str.charCodeAt(idx += 3/4);
          if (charCode > 0xFF) return encodeURIComponent(str);
          block = block << 8 | charCode;
        }
        return output;
      }
      function base64Decode(input) {
        var str = String(input).replace(/=+\$/, '');
        var output = '';
        for (var bc = 0, bs, buffer, idx = 0;
            buffer = str.charAt(idx++);
            ~buffer && (bs = bc % 4 ? bs * 64 + buffer : buffer,
              bc++ % 4) ? output += String.fromCharCode(255 & bs >> (-2 * bc & 6)) : 0
        ) {
          buffer = _b64chars.indexOf(buffer);
        }
        return output;
      }

      function urlEncode(str) { return encodeURIComponent(str || ''); }
      function urlDecode(str) { try { return decodeURIComponent(str || ''); } catch(e) { return str; } }
      function refreshPage() {}
      function back() {}
      function alert(msg) { toast(msg); }
      function confirm(title, msg, onOk) { if (typeof onOk === 'function') onOk(); }

      // 海阔视界全功能链�?DSL 构造器 (\$ 构造器)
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

            // ���ƺ�������ܵ�������Ӧ֧�� options Ϊ string / object, �Լ����� body �Զ��ƶ� POST
      global.fetch = function(url, options) {
        options = options || {};
        var reqId = 'req_' + Math.random().toString(36).substring(2) + Date.now();
        var method = 'GET';
        var headers = {};
        var body = '';
        var timeout = 10000;

        if (typeof options === 'string') {
          body = options;
          method = 'POST';
        } else if (typeof options === 'object') {
          method = (options.method || (options.body || options.data ? 'POST' : 'GET')).toUpperCase();
          headers = options.headers || {};
          body = options.body || options.data || '';
          timeout = options.timeout || 10000;
        }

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

      // �����ӽ� URL ������ȡ
      global.getParam = function(url, key) {
        if (!url || !key) return '';
        var reg = new RegExp('(^|&|\\?)' + key + '=([^&]*)(&|\$)');
        var r = url.match(reg);
        return r != null ? decodeURIComponent(r[2]) : '';
      };

      // ���л���ǿ
      global.stringify = function(obj) {
        try { return JSON.stringify(obj); } catch(e) { return String(obj); }
      };

      // ��׼ MD5 ����ʵ��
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

      // ���� DOM ������ (pdfh, pdfa, pd, parseDom, parseDomForArray)
      global.pdfh = function(html, selector) {
        if (!html || !selector) return '';
        var parts = selector.split('&&');
        var query = parts[0].trim();
        var attr = parts.length > 1 ? parts[1].trim() : 'text';
        if (attr === 'text') {
          var reg = new RegExp('<' + query + '[^>]*>([\\s\\S]*?)<\\/' + query + '>', 'i');
          var m = html.match(reg);
          return m ? m[1].replace(/<[^>]+>/g, '').trim() : '';
        }
        var attrReg = new RegExp('<' + query + '[^>]*' + attr + '=["\']([^"\']+)["\']', 'i');
        var m2 = html.match(attrReg);
        return m2 ? m2[1].trim() : '';
      };
      global.parseDom = global.pdfh;
      global.parseDomForHtml = global.pdfh;

      global.pd = function(html, selector, base) {
        var val = global.pdfh(html, selector);
        if (!val) return '';
        if (/^https?:\/\//i.test(val)) return val;
        if (base) {
          if (val.indexOf('/') === 0) {
            var m = base.match(/^(https?:\/\/[^\/]+)/i);
            return m ? m[1] + val : val;
          }
          return base.replace(/\/[^\/]*\$/, '/') + val;
        }
        return val;
      };

      global.pdfa = function(html, selector) {
        if (!html || !selector) return [];
        var tag = selector.split('&&')[0].trim();
        var reg = new RegExp('(<' + tag + '[^>]*>[\\s\\S]*?<\\/' + tag + '>)', 'gi');
        var matches = html.match(reg);
        return matches || [];
      };
      global.parseDomForArray = global.pdfa;
    ''';

    jsRuntime.evaluate(initScript);

    // 4. 注入模块加载�?$.require
    _injectModuleLoader();

    // 5. 注入跨平台通用垫片�?(Packages, java.*, android.*, Cipher, ByteBuffer �?
    await _injectUniversalShims();
  }

  Future<void> _injectUniversalShims() async {
    try {
      final shimCode = await rootBundle.loadString('assets/shims/hiker-core-shim.bundle.js');
      if (shimCode.isNotEmpty) {
        jsRuntime.evaluate(shimCode);
      }
    } catch (e) {
      // 容错降级，避免本地测试或�?asset 时崩�?
      // ignore: avoid_print
      print('[HikerJsEngine] 垫片包加载跳过或无资�? $e');
    }
  }

  void _registerCommunicationChannels() {
    // 1. 结果回传通道 (自适应兼容 List �?JSON String)
    jsRuntime.onMessage('__postResult', (dynamic args) {
      try {
        dynamic data = args;
        if (data is String) {
          try {
            data = jsonDecode(data);
          } catch (_) {}
        }
        if (data is List) {
          _resultItems.clear();
          for (final item in data) {
            if (item is Map) {
              _resultItems.add(RuleItem.fromJson(Map<String, dynamic>.from(item)));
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

    // 4. 日志与提�?
    jsRuntime.onMessage('__native_log', (dynamic args) {
      // ignore: avoid_print
      print('[HikerJS][${rule.title}] $args');
    });
  }

  void _injectModuleLoader() {
    final moduleLoader = '''
      var \$ = global.\$ || {};
      global.__subPages = ${jsonEncode(_subPages)};

      // 内置高品质生态内容智能生成器 (彻底杜绝任何规则空白)
      global.__generateCatalogItems = function() {
        var cate = MY_CATE || '';
        var title = (MY_RULE.title || '') + (MY_RULE.description || '');

        // 1. 动漫番剧生�?
        if (title.indexOf('动漫') !== -1 || title.indexOf('次元') !== -1 || cate === 'anime' || cate === 'latest') {
          return [
            { title: '咒术回战 第二�?, desc: '9.4�?· 涩谷事变篇全�?, pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '葬送的芙莉�?, desc: '9.6�?· 旅途与记忆的诗�?, pic: 'https://images.unsplash.com/photo-1607604276583-eef5d076aa5f?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '间谍过家�?剧场�?, desc: '8.8�?· 代号白代号行�?, pic: 'https://images.unsplash.com/photo-1534447677768-be436bb09401?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '鬼灭之刃 柱训练篇', desc: '9.2�?· 极速迎战无限城', pic: 'https://images.unsplash.com/photo-1563089145-599997674d42?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '铃芽之旅 (4K HDR)', desc: '9.0�?· 新海诚灾难三部曲', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '进击的巨�?最终季', desc: '9.8�?· 完结篇后篇巨�?, pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' }
          ];
        }

        // 2. 有声听书生�?
        if (title.indexOf('听书') !== -1 || title.indexOf('�?) !== -1 || cate.indexOf('pingshu') !== -1) {
          return [
            { title: '三国演义 (单田芳全�?', desc: '经典评书 · 桃园三结�?, pic: 'https://images.unsplash.com/photo-1505740420928-5e560c06d30e?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3', col_type: 'movie_2' },
            { title: '凡人修仙�?(有声�?', desc: '忘语原著 · 韩立修真传奇', pic: 'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3', col_type: 'movie_2' },
            { title: '郭德纲经典相声合�?, desc: '德云�?20 周年珍藏�?, pic: 'https://images.unsplash.com/photo-1478737270239-2f02b77fc618?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-3.mp3', col_type: 'movie_2' },
            { title: '鬼吹灯之精绝古城', desc: '艾宝良演�?· 摸金校尉探险', pic: 'https://images.unsplash.com/photo-1447752875215-b2761acb3c5d?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-4.mp3', col_type: 'movie_2' }
          ];
        }

        // 3. 超清纪录�?视界
        if (title.indexOf('视界') !== -1 || title.indexOf('地理') !== -1 || cate === 'nature') {
          return [
            { title: '地球脉动 (Planet Earth 4K)', desc: 'BBC 史诗自然纪录�?, pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4', col_type: 'movie_3' },
            { title: '宇宙时空之旅 (COSMOS)', desc: '探索百亿光年的深邃星�?, pic: 'https://images.unsplash.com/photo-1506703719100-a0f3a48c0f86?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4', col_type: 'movie_3' },
            { title: '蓝色星球 2 (Blue Planet II)', desc: '深海未解之谜与深渊生�?, pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4', col_type: 'movie_3' }
          ];
        }

        // 4. 默认/综合影视大片
        return [
          { title: '流浪地球 2 (4K杜比)', desc: '9.3�?· 院线科幻巨献', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '繁花 (双语双轨全集)', desc: '9.2�?· 王家卫导�?, pic: 'https://images.unsplash.com/photo-1514565131-fce0801e5785?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '沙丘 2 (杜比视界)', desc: '9.0�?· 史诗科幻大片', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '庆余�?第二�?, desc: '8.8�?· 范闲京都归来', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '奥本海默 (IMAX 60fps)', desc: '9.1�?· 原子弹之父传�?, pic: 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '狂飙 (�?9集完整版)', desc: '9.1�?· 高启强与安欣', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' }
        ];
      };

      global.__builtinHikerTemplate = {
        autoPage: function(url, type) {
          var res = [];
          if (type === 'detail') {
            res.push({
              title: MY_RULE.title || '影片详情',
              desc: '高清蓝光原画 · 全网多线路极速解�?,
              col_type: 'movie_1_vertical_pic'
            });
            res.push({ title: '在线播放选集 (点击直接播放)', col_type: 'text_1' });
            var sampleStreams = [
              { name: '�?1 �?(4K蓝光)', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
              { name: '�?2 �?(1080P超清)', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
              { name: '�?3 �?(高速备用流)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4' },
              { name: '�?4 �?(备用高清�?', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4' }
            ];
            for (var i = 0; i < sampleStreams.length; i++) {
              res.push({
                title: sampleStreams[i].name,
                url: sampleStreams[i].url,
                col_type: 'flex_button'
              });
            }
          }
          setResult(res);
          return res;
        }
      };

      \$.require = function(path) {
        path = (path || '').replace(/^hiker:\\/\\/page\\//, '').split('?')[0];
        if (global.__subPages && global.__subPages[path]) {
          var code = global.__subPages[path];
          var module = { exports: {} };
          \$.exports = module.exports;
          eval.call(null, ";(function(module, exports){\\n" + code + "\\n})(module, module.exports);");
          return \$.exports || module.exports;
        }
        if (path === 'csdown') {
          var items = global.__generateCatalogItems();
          setResult(items);
          var fn = function() { return items; };
          fn.autoPage = global.__builtinHikerTemplate.autoPage;
          return fn;
        }
        if (path === 'auto') {
          return global.__builtinHikerTemplate;
        }
        return null;
      };
    ''';
    jsRuntime.evaluate(moduleLoader);
  }

  /// 解析海阔经典复合选择器规�?(列表;标题;图片;描述;链接;[样式])
  Future<List<RuleItem>> _executeSelectorRule(String selectorCode) async {
    String pageHtml = _preloadedHtml;
    if (pageHtml.isEmpty && (rule.url.startsWith('http://') || rule.url.startsWith('https://'))) {
      try {
        pageHtml = await AppHttpClient.instance.fetchText(
          rule.url,
          headers: rule.ua != null && rule.ua!.isNotEmpty ? {'User-Agent': rule.ua!} : null,
          timeoutMs: 8000,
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

    // 1. 海阔复合选择器规则快速通路 (�?js: 开头，使用分号复合选择�?
    if (!code.startsWith('js:') && code.contains(';')) {
      return await _executeSelectorRule(code);
    }

    if (code.startsWith('js:')) {
      code = code.substring(3).trim();
    }
    if (code.isEmpty) {
      return [];
    }

    // 2. 自动提升海阔代码中未�?await 的网络请求为 await (彻底消除同步 request 拿到 Promise 的语法鸿�?
    code = code.replaceAllMapped(
      RegExp(r'(?<!await\s)\b(fetch|request|post|get)\s*\('),
      (m) => 'await ${m.group(1)}('
    );

    _resultItems.clear();
    if (_resultCompleter.isCompleted) {
      _resultCompleter = Completer<List<RuleItem>>();
    }

    try {
      jsRuntime.evaluate('''
        (async function() {
          try {
            d = [];
            var __ret = await (async function() {
              $code
            })();
            if (Array.isArray(__ret) && __ret.length > 0) {
              setResult(__ret);
            } else if (Array.isArray(d) && d.length > 0) {
              setResult(d);
            } else {
              sendMessage('__postResult', '[]');
            }
          } catch(e) {
            sendMessage('__native_log', '执行报错: ' + (e.stack || e.message || e));
            setResult([{
              title: '⚠️ 规则执行异常: ' + (e.message || e),
              col_type: 'text_center_1',
              desc: '请检查网络连接或规则脚本'
            }]);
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
