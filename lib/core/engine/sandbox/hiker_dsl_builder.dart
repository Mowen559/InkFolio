/// 海阔视界原生 DSL 链式语法与 URL 构造器 (HikerDslBuilder)
///
/// 专职负责：
/// 1. 提纯海阔规则前缀 (.js:, js:, @lazyRule=, @rule= 等)；
/// 2. 构造 select://, input://, confirm:// 与 @lazyRule= / @rule= 目标 URL；
/// 3. 生成 QuickJS 运行时内的 URLBuilder 与 $() 链式语法 JavaScript 垫片。
class HikerDslBuilder {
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

  /// 构建带有 @lazyRule= 的动态执行 URL
  static String buildLazyRule(String targetUrl, String jsCode, {String? subRule}) {
    final cleanCode = cleanJsCodePrefix(jsCode);
    if (subRule != null && subRule.isNotEmpty) {
      return '$targetUrl@lazyRule=$subRule.js:$cleanCode';
    }
    return '$targetUrl@lazyRule=.js:$cleanCode';
  }

  /// 构建带有 @rule= 的动态子页面路由 URL
  static String buildRule(String targetUrl, String jsCode) {
    final cleanCode = cleanJsCodePrefix(jsCode);
    return '$targetUrl@rule=.js:$cleanCode';
  }

  /// 构建 select:// 原生选择弹窗伪协议
  static String buildSelectUrl({
    required String title,
    required List<String> options,
    required String jsCallback,
  }) {
    final optsStr = options.join('&&');
    final cleanCode = cleanJsCodePrefix(jsCallback);
    return 'select://$title?$optsStr@lazyRule=.js:$cleanCode';
  }

  /// 构建 input:// 原生文本输入框伪协议
  static String buildInputUrl({
    required String hint,
    String defaultValue = '',
    required String jsCallback,
  }) {
    final cleanCode = cleanJsCodePrefix(jsCallback);
    return 'input://$hint?$defaultValue@lazyRule=.js:$cleanCode';
  }

  /// 构建 confirm:// 原生确认对话框伪协议
  static String buildConfirmUrl({
    required String hint,
    required String jsCallback,
  }) {
    final cleanCode = cleanJsCodePrefix(jsCallback);
    return 'confirm://$hint@lazyRule=.js:$cleanCode';
  }

  /// 判断 URL 是否命中海阔特有交互 DSL 或懒加载语法
  static bool isDslUrl(String url) {
    if (url.isEmpty) return false;
    return url.startsWith('select://') ||
        url.startsWith('input://') ||
        url.startsWith('confirm://') ||
        url.contains('@lazyRule=') ||
        url.contains('@rule=');
  }

  /// 生成 JavaScript 层的海阔 URLBuilder 与 $() 链式语法垫片脚本
  static String getJsDslShim() {
    return r'''
    (function(global) {
      function _serializeRule(rule, args) {
        if (typeof rule === 'function') {
          if (!args || args.length === 0) return '.js:(' + rule.toString() + ')()';
          var serializedArgs = args.map(function(a) {
            if (typeof a === 'function') return a.toString();
            if (a && a.__hikerUrl && typeof a.toString === 'function') {
              try {
                var s = a.toString();
                if (s && s !== '[object Object]') return JSON.stringify(s);
              } catch (_) {}
            }
            try {
              return JSON.stringify(a);
            } catch (_) {
              return 'null';
            }
          });
          return '.js:(' + rule.toString() + ')(' + serializedArgs.join(', ') + ')';
        }
        var code = String(rule || '');
        if (code.indexOf('.js:') !== 0 && code.indexOf('js:') !== 0) {
          code = '.js:' + code;
        }
        return code;
      }

      function _buildHikerUrlBuilder() {
        var args = Array.prototype.slice.call(arguments);
        var url = '';
        var title = '';
        var columns = 1;
        var defaultIndex = -1;

        if (args.length >= 3 && (typeof args[1] === 'number' || (typeof args[1] === 'string' && /^\d+$/.test(args[1])))) {
          url = args[0];
          columns = Number(args[1]);
          title = args[2] !== undefined ? args[2] : '';
          defaultIndex = args[3] !== undefined ? Number(args[3]) : -1;
        } else if (args.length === 2 && (typeof args[1] === 'number' || (typeof args[1] === 'string' && /^\d+$/.test(args[1])))) {
          url = args[0];
          columns = Number(args[1]);
        } else {
          url = args[0] !== undefined ? args[0] : '';
          title = args[1] !== undefined ? args[1] : '';
        }

        var isArrayInput = Array.isArray(url);
        var isEmptyArray = isArrayInput && url.length === 0;
        var rawOptions = isArrayInput
          ? url.map(function(it) {
              return (it && typeof it === 'object') ? (it.title || it.name || '') : String(it !== undefined && it !== null ? it : '');
            })
          : null;
        var normalizedUrl = rawOptions
          ? rawOptions.join(',')
          : (url !== undefined && url !== null ? String(url) : '');
        var normalizedTitle = title !== undefined && title !== null ? String(title) : '';

        function _encodeSelectOption(part, encodeAmp) {
          var s = String(part !== undefined && part !== null ? part : '');
          s = s.replace(/%/g, '%25')
               .replace(/\?/g, '%3F')
               .replace(/@/g, '%40')
               .replace(/#/g, '%23');
          if (encodeAmp) s = s.replace(/&/g, '%26');
          return s;
        }

        var builder = {
          __hikerUrl: true,
          url: normalizedUrl,
          title: normalizedTitle,
          columns: columns,
          defaultIndex: defaultIndex,
          actions: [],
          imageUrl: '',
          parameter: null,
          param: function() {
            this.parameter = Array.prototype.slice.call(arguments);
            return this;
          },
          lazyRule: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['lazyRule', _serializeRule(rule, a)]);
            return this;
          },
          rule: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['rule', _serializeRule(rule, a)]);
            return this;
          },
          select: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['select', _serializeRule(rule, a)]);
            return this;
          },
          confirm: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['confirm', _serializeRule(rule, a)]);
            return this;
          },
          input: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['input', _serializeRule(rule, a)]);
            return this;
          },
          x5Lazy: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['x5Lazy', _serializeRule(rule, a)]);
            return this;
          },
          webLazy: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['webLazy', _serializeRule(rule, a)]);
            return this;
          },
          x5Rule: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['x5Lazy', _serializeRule(rule, a)]);
            return this;
          },
          webRule: function(rule) {
            var a = this.parameter || Array.prototype.slice.call(arguments, 1);
            this.actions.push(['webLazy', _serializeRule(rule, a)]);
            return this;
          },
          image: function(ruleOrUrl) {
            var a = Array.prototype.slice.call(arguments, 1);
            if (typeof ruleOrUrl === 'function') {
              var candidate = a.length ? a[a.length - 1] : '';
              if (candidate !== null && candidate !== undefined && String(candidate).trim()) {
                this.imageUrl = String(candidate);
              }
              this.actions.push(['image', _serializeRule(ruleOrUrl, a)]);
            } else if (ruleOrUrl !== null && ruleOrUrl !== undefined) {
              this.imageUrl = String(ruleOrUrl);
            }
            return this;
          },
          b64: function() { return this; },
          toString: function() {
            if (this.imageUrl) return this.imageUrl;
            if (this.actions.some(function(it) { return it[0] === 'select'; }) && (isEmptyArray || !String(this.url || '').trim())) {
              return 'toast://未获取到可用资源链接，请稍后重试或切换其他来源';
            }
            var finalUrl = this.url;
            for (var i = 0; i < this.actions.length; i++) {
              var act = this.actions[i];
              var type = act[0];
              var code = act[1];
              if (type === 'rule') finalUrl += '@rule=' + code;
              else if (type === 'lazyRule') finalUrl += '@lazyRule=' + code;
              else if (type === 'image') finalUrl += '@image=' + code;
              else if (type === 'x5Lazy') finalUrl = 'x5Rule://' + finalUrl + '@' + code;
              else if (type === 'webLazy') finalUrl = 'webRule://' + finalUrl + '@' + code;
              else if (type === 'input') {
                var promptTitle = this.title || this.url || '';
                var defVal = (this.title && this.url) ? '?' + encodeURIComponent(this.url) : '';
                finalUrl = 'input://' + encodeURIComponent(promptTitle) + defVal + '@lazyRule=' + code;
              } else if (type === 'confirm') {
                var promptTitle = this.title || this.url || '';
                finalUrl = 'confirm://' + encodeURIComponent(promptTitle) + '@lazyRule=' + code;
              } else if (type === 'select') {
                var selectBody;
                if (rawOptions) {
                  var hasComma = rawOptions.some(function(it) { return it.indexOf(',') !== -1; });
                  var sep = hasComma ? '&&' : ',';
                  selectBody = rawOptions.map(function(it) {
                    return _encodeSelectOption(it, hasComma);
                  }).join(sep);
                } else {
                  selectBody = _encodeSelectOption(finalUrl, false);
                }
                var promptTitle = this.title ? (encodeURIComponent(this.title) + '?') : '?';
                finalUrl = 'select://' + promptTitle + selectBody + '@lazyRule=' + code;
              } else {
                finalUrl = type + '://' + finalUrl + '@' + code;
              }
            }
            return finalUrl;
          },
          toJSON: function() { return this.toString(); },
          valueOf: function() { return this.toString(); }
        };

        // 代理 String 原型常用方法
        var strMethods = ['replace', 'indexOf', 'lastIndexOf', 'includes', 'split', 'startsWith', 'endsWith', 'substring', 'slice', 'trim', 'toLowerCase', 'toUpperCase'];
        for (var m = 0; m < strMethods.length; m++) {
          (function(method) {
            builder[method] = function() {
              var s = this.toString();
              return s[method].apply(s, arguments);
            };
          })(strMethods[m]);
        }
        return builder;
      }

      var _oldDollarObj = global['$'];

      var hikerDollar = function() {
        return _buildHikerUrlBuilder.apply(null, arguments);
      };

      hikerDollar.buildUrl = function(url, title, col, defIdx) {
        return _buildHikerUrlBuilder(url, title, col, defIdx);
      };
      global.HikerUrlBuilder = _buildHikerUrlBuilder;

      hikerDollar.lazyRule = function(rule) {
        var b = _buildHikerUrlBuilder('');
        return b.lazyRule.apply(b, arguments);
      };

      hikerDollar.rule = function(rule) {
        var b = _buildHikerUrlBuilder('');
        return b.rule.apply(b, arguments);
      };

      hikerDollar.toString = function() {
        if (arguments.length === 0) {
          return 'function $() { [native code] }';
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

      hikerDollar.fn = hikerDollar.fn || {};
      hikerDollar.fn.lazyRule = hikerDollar.fn.lazyRule || function(r) { return this; };
      hikerDollar.fn.rule = hikerDollar.fn.rule || function(r) { return this; };

      if (_oldDollarObj && (typeof _oldDollarObj === 'object' || typeof _oldDollarObj === 'function')) {
        for (var k in _oldDollarObj) {
          if (k !== 'toString' && k !== 'rule' && k !== 'lazyRule' && Object.prototype.hasOwnProperty.call(_oldDollarObj, k)) {
            hikerDollar[k] = _oldDollarObj[k];
          }
        }
      }

      // 🌟 补齐海阔视界标准 $ 工具命名空间能力 (聚阅/源系列核心依赖)
      hikerDollar.stringify = function(obj) {
        try {
          return JSON.stringify(obj);
        } catch(e) {
          return String(obj);
        }
      };

      hikerDollar.parse = function(str) {
        try {
          return JSON.parse(str);
        } catch(e) {
          return null;
        }
      };

      hikerDollar.type = function(obj) {
        if (obj === null) return 'null';
        if (obj === undefined) return 'undefined';
        if (Array.isArray(obj)) return 'array';
        return typeof obj;
      };

      hikerDollar.itype = hikerDollar.type;

      hikerDollar.extend = function() {
        var options, name, src, copy, copyIsArray, clone;
        var target = arguments[0] || {};
        var i = 1;
        var length = arguments.length;
        var deep = false;
        if (typeof target === 'boolean') {
          deep = target;
          target = arguments[i] || {};
          i++;
        }
        if (typeof target !== 'object' && typeof target !== 'function') {
          target = {};
        }
        if (i === length) {
          target = hikerDollar;
          i--;
        }
        for (; i < length; i++) {
          if ((options = arguments[i]) != null) {
            for (name in options) {
              if (!Object.prototype.hasOwnProperty.call(options, name)) continue;
              src = target[name];
              copy = options[name];
              if (target === copy) continue;
              if (deep && copy && (typeof copy === 'object') && (Array.isArray(copy) || Object.prototype.toString.call(copy) === '[object Object]')) {
                if (Array.isArray(copy)) {
                  clone = src && Array.isArray(src) ? src : [];
                } else {
                  clone = src && typeof src === 'object' && !Array.isArray(src) ? src : {};
                }
                target[name] = hikerDollar.extend(deep, clone, copy);
              } else if (copy !== undefined) {
                target[name] = copy;
              }
            }
          }
        }
        return target;
      };

      hikerDollar.each = function(obj, fn) {
        if (!obj || typeof fn !== 'function') return;
        if (Array.isArray(obj)) {
          for (var i = 0; i < obj.length; i++) {
            if (fn.call(obj[i], i, obj[i]) === false) break;
          }
        } else {
          for (var k in obj) {
            if (Object.prototype.hasOwnProperty.call(obj, k)) {
              if (fn.call(obj[k], k, obj[k]) === false) break;
            }
          }
        }
      };

      hikerDollar.map = function(arr, fn) {
        if (!Array.isArray(arr) || typeof fn !== 'function') return [];
        return arr.map(fn);
      };

      hikerDollar.addCaseObj = hikerDollar.addCaseObj || function(obj) {
        return obj || {};
      };

      hikerDollar.danmudata = hikerDollar.danmudata || function(d) {
        return d || {};
      };

      hikerDollar.sskeyword = hikerDollar.sskeyword || function(k) {
        return k || '';
      };

      hikerDollar.require = (_oldDollarObj && _oldDollarObj.require) || global.require;
      hikerDollar.exports = (_oldDollarObj && _oldDollarObj.exports) || hikerDollar.exports || {};

      global['$'] = hikerDollar;
      global['$$$'] = hikerDollar;
      if (typeof window !== 'undefined') {
        window['$'] = hikerDollar;
        window['$$$'] = hikerDollar;
      }
    })(typeof globalThis !== 'undefined' ? globalThis : (typeof global !== 'undefined' ? global : this));
    ''';
  }
}
