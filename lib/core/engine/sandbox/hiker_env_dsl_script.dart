import '../hiker_js_shims.dart';

/// 海阔视界链式 DSL 构造器、fy_bridge_app 与网络管道垫片脚本生成器 (HikerEnvDslScript)
///
/// 专职负责：
/// 1. String.prototype 原生 HTML 包装方法垫片 (bold, small, fontcolor, link, strike 等)；
/// 2. \$ 全功能链式 DSL 构造器 (lazyRule, rule, input, confirm, select, extend, dateFormat 等)；
/// 3. getHome(url) 核心域名提取函数；
/// 4. fy_bridge_app 移动端通信桥梁沙箱垫片；
/// 5. 混合网络请求管道 (__resolveRequest, __rejectRequest, getCookieAndFetchEnvelopeShim)；
/// 6. getParam(key, defaultValue, targetUrl) 参数提取；
/// 7. getSearchMode / setSearchMode 搜索模式存取与 stringify 容错。
class HikerEnvDslScript {
  /// 生成全功能 DSL、移动端桥梁与网络管道脚本
  static String build() {
    return '''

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
        if (arguments.length === 0) {
          return 'function \$() { [native code] }';
        }
        var args = Array.prototype.slice.call(arguments);
        var fn = args[0];
        if (typeof fn === 'function') {
          var passArgs = args.slice(1).map(function(a) {
            if (typeof a === 'function') return a.toString();
            try { return JSON.stringify(a); } catch(_) { return 'null'; }
          }).join(',');
          return '(' + fn.toString() + ')(' + passArgs + ')';
        }
        return String(fn !== undefined && fn !== null ? fn : '');
      };

      \$.fn = \$.fn || {};
      \$.fn.lazyRule = \$.fn.lazyRule || function(r) { return this; };
      \$.fn.rule = \$.fn.rule || function(r) { return this; };

      \$.stringify = function(obj) {
        try { return JSON.stringify(obj); } catch(e) { return String(obj); }
      };

      \$.parse = function(str) {
        try { return JSON.parse(str); } catch(e) { return null; }
      };

      \$.type = function(obj) {
        if (obj === null) return 'null';
        if (obj === undefined) return 'undefined';
        if (Array.isArray(obj)) return 'array';
        return typeof obj;
      };

      \$.itype = \$.type;

      \$.addCaseObj = \$.addCaseObj || function(obj) { return obj || {}; };
      \$.danmudata = \$.danmudata || function(d) { return d || {}; };
      \$.sskeyword = \$.sskeyword || function(k) { return k || ''; };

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
        parseLazyRule: function(r, inputOverride) {
          var raw = String(r || '').trim();
          if (!raw) return '';
          var idx = raw.indexOf('@lazyRule='), tagLen = 10;
          if (idx < 0) { idx = raw.indexOf('@lazy='); tagLen = 6; }
          if (idx >= 0) {
            var target = raw.slice(0, idx).trim();
            var ruleBody = raw.slice(idx + tagLen).trim();
            var fetched = (inputOverride !== undefined && inputOverride !== null && String(inputOverride) !== '')
              ? String(inputOverride)
              : (target && target !== 'hiker://empty' && target.indexOf('http') === 0 ? String(request(target) || '') : target);
            if (ruleBody.indexOf('js:') === 0 || ruleBody.indexOf('.js:') === 0) {
              var code = ruleBody.indexOf('.js:') === 0 ? ruleBody.slice(4) : ruleBody.slice(3);
              var prevInput = global.input;
              try {
                global.input = fetched;
                try { return String((0, eval)(code) || ''); } catch (e) {
                  if (/\\breturn\\b/.test(code)) return String((0, eval)('(function(input){\\n' + code + '\\n})')(fetched) || '');
                }
              } finally { global.input = prevInput; }
            } else if (fetched && typeof pd === 'function') {
              return String(pd(fetched, ruleBody, target) || '');
            }
          }
          sendMessage('__native_log', 'parseLazyRule: ' + r);
          return raw;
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
