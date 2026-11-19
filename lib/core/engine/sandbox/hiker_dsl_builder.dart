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
            if (code.indexOf('.js:') !== 0 && code.indexOf('js:') !== 0) {
              code = '.js:' + code;
            }
            this.actions.push(['lazyRule', code]);
            return this;
          },
          rule: function(rule) {
            var args = Array.prototype.slice.call(arguments, 1);
            var code = typeof rule === 'function'
              ? '(' + rule.toString() + ')(' + args.map(function(a){ return JSON.stringify(a); }).join(',') + ')'
              : String(rule || '');
            if (code.indexOf('.js:') !== 0 && code.indexOf('js:') !== 0) {
              code = '.js:' + code;
            }
            this.actions.push(['rule', code]);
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

      var _existingDollar = (typeof global['$'] === 'function') ? global['$'] : null;
      var _existingToString = global['$'] && global['$'].toString;
      var _existingRequire = (global['$'] && global['$'].require) || global.require;

      var hikerDollar = function() {
        if (_existingDollar) {
          try {
            var r = _existingDollar.apply(global, arguments);
            if (r) return r;
          } catch(_) {}
        }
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

      var _oldDollarObj = global['$'];
      if (_oldDollarObj && (typeof _oldDollarObj === 'object' || typeof _oldDollarObj === 'function')) {
        for (var k in _oldDollarObj) {
          if (Object.prototype.hasOwnProperty.call(_oldDollarObj, k)) {
            hikerDollar[k] = _oldDollarObj[k];
          }
        }
      }

      hikerDollar.require = _existingRequire || global.require;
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
