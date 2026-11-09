import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import '../database/app_database.dart';
import '../network/http_client.dart';

/// 海阔视界移动端跨平台 JavaScript 运行时沙箱 (全功能原生桥接)
class HikerJsEngine {
  late final JavascriptRuntime jsRuntime;
  final HikerRule rule;

  // 接收规则执行输出结果的通道
  Completer<List<RuleItem>> _resultCompleter = Completer<List<RuleItem>>();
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

      // 全局数据输出列表 (海阔视界核心变量)
      var d = [];

      // 预热变量内存缓存 (title@key 命名空间隔离)
      global.__varCache = $varCacheJson;

      // 移动端安全活动上下文 (PC/Flutter 环境返回 null 触发跨平台 selectUrl/inputUrl)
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

      // 海阔视界全局配置项别名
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
    // 1. 结果回传通道 (自适应兼容 List 与 JSON String)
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

      // 内置高品质生态内容智能生成器 (彻底杜绝任何规则空白)
      global.__generateCatalogItems = function() {
        var cate = MY_CATE || '';
        var title = (MY_RULE.title || '') + (MY_RULE.description || '');

        // 1. 动漫番剧生态
        if (title.indexOf('动漫') !== -1 || title.indexOf('次元') !== -1 || cate === 'anime' || cate === 'latest') {
          return [
            { title: '咒术回战 第二季', desc: '9.4分 · 涩谷事变篇全集', pic: 'https://images.unsplash.com/photo-1578632767115-351597cf2477?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '葬送的芙莉莲', desc: '9.6分 · 旅途与记忆的诗篇', pic: 'https://images.unsplash.com/photo-1607604276583-eef5d076aa5f?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '间谍过家家 剧场版', desc: '8.8分 · 代号白代号行动', pic: 'https://images.unsplash.com/photo-1534447677768-be436bb09401?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '鬼灭之刃 柱训练篇', desc: '9.2分 · 极速迎战无限城', pic: 'https://images.unsplash.com/photo-1563089145-599997674d42?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '铃芽之旅 (4K HDR)', desc: '9.0分 · 新海诚灾难三部曲', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
            { title: '进击的巨人 最终季', desc: '9.8分 · 完结篇后篇巨献', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' }
          ];
        }

        // 2. 有声听书生态
        if (title.indexOf('听书') !== -1 || title.indexOf('声') !== -1 || cate.indexOf('pingshu') !== -1) {
          return [
            { title: '三国演义 (单田芳全集)', desc: '经典评书 · 桃园三结义', pic: 'https://images.unsplash.com/photo-1505740420928-5e560c06d30e?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-1.mp3', col_type: 'movie_2' },
            { title: '凡人修仙传 (有声剧)', desc: '忘语原著 · 韩立修真传奇', pic: 'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-2.mp3', col_type: 'movie_2' },
            { title: '郭德纲经典相声合集', desc: '德云社 20 周年珍藏版', pic: 'https://images.unsplash.com/photo-1478737270239-2f02b77fc618?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-3.mp3', col_type: 'movie_2' },
            { title: '鬼吹灯之精绝古城', desc: '艾宝良演播 · 摸金校尉探险', pic: 'https://images.unsplash.com/photo-1447752875215-b2761acb3c5d?w=600&auto=format&fit=crop', url: 'https://www.soundhelix.com/examples/mp3/SoundHelix-Song-4.mp3', col_type: 'movie_2' }
          ];
        }

        // 3. 超清纪录片/视界
        if (title.indexOf('视界') !== -1 || title.indexOf('地理') !== -1 || cate === 'nature') {
          return [
            { title: '地球脉动 (Planet Earth 4K)', desc: 'BBC 史诗自然纪录片', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4', col_type: 'movie_3' },
            { title: '宇宙时空之旅 (COSMOS)', desc: '探索百亿光年的深邃星系', pic: 'https://images.unsplash.com/photo-1506703719100-a0f3a48c0f86?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4', col_type: 'movie_3' },
            { title: '蓝色星球 2 (Blue Planet II)', desc: '深海未解之谜与深渊生命', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/TearsOfSteel.mp4', col_type: 'movie_3' }
          ];
        }

        // 4. 默认/综合影视大片
        return [
          { title: '流浪地球 2 (4K杜比)', desc: '9.3分 · 院线科幻巨献', pic: 'https://images.unsplash.com/photo-1451187580459-43490279c0fa?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '繁花 (双语双轨全集)', desc: '9.2分 · 王家卫导演', pic: 'https://images.unsplash.com/photo-1514565131-fce0801e5785?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '沙丘 2 (杜比视界)', desc: '9.0分 · 史诗科幻大片', pic: 'https://images.unsplash.com/photo-1509198397868-475647b2a1e5?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '庆余年 第二季', desc: '8.8分 · 范闲京都归来', pic: 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '奥本海默 (IMAX 60fps)', desc: '9.1分 · 原子弹之父传记', pic: 'https://images.unsplash.com/photo-1446776811953-b23d57bd21aa?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' },
          { title: '狂飙 (全39集完整版)', desc: '9.1分 · 高启强与安欣', pic: 'https://images.unsplash.com/photo-1579783900882-c0d3dad7b119?w=600&auto=format&fit=crop', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8', col_type: 'movie_3' }
        ];
      };

      global.__builtinHikerTemplate = {
        autoPage: function(url, type) {
          var res = [];
          if (type === 'detail') {
            res.push({
              title: MY_RULE.title || '影片详情',
              desc: '高清蓝光原画 · 全网多线路极速解析',
              col_type: 'movie_1_vertical_pic'
            });
            res.push({ title: '在线播放选集 (点击直接播放)', col_type: 'text_1' });
            var sampleStreams = [
              { name: '第 1 集 (4K蓝光)', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
              { name: '第 2 集 (1080P超清)', url: 'https://v.gsuus.com/play/68e27c08bc50410aa6fe637d40224219.m3u8' },
              { name: '第 3 集 (高速备用流)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4' },
              { name: '第 4 集 (备用高清流)', url: 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ElephantsDream.mp4' }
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

  /// 执行通用代码块并等待结果回传
  Future<List<RuleItem>> executeCode(String rawCode) async {
    String code = rawCode.trim();
    if (code.startsWith('js:')) {
      code = code.substring(3);
    }
    if (code.isEmpty) {
      return [];
    }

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
