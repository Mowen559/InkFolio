/// 海阔视界首屏微内核垫片脚本生成器 (HikerMicroKernelScript)
///
/// 专职负责：
/// 1. QuickJS 运行时全局 window / global / globalThis 根对象挂载；
/// 2. QuickJS BigInt 原生垫片与安全防护；
/// 3. JSON.parse 与 Function 构造器容错加固；
/// 4. ES2022+ 垫片 (Array.prototype.at, String.prototype.at, Object.hasOwn 等)；
/// 5. 结果回传基本回调 (setResult, setPreResult, setHomeResult, setError)。
class HikerMicroKernelScript {
  /// 生成首屏微内核垫片脚本
  static String build() {
    return '''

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

      global.getCryptoJS = global.getCryptoJS || function() { return (typeof globalThis!=='undefined'&&globalThis.CryptoJS) ? globalThis.CryptoJS : (typeof global!=='undefined'?global.CryptoJS:undefined); };

      window.getCryptoJS = global.getCryptoJS;

      // 全局 JSON.parse 鲁棒性加固与标准 Rhino / ECMAScript 契约对齐（幂等 IIFE 防止非热复用二次注入自递归溢出）
      (function() {
        var nativeParse = global.__hkNativeJSONParse || global.JSON.parse;
        global.__hkNativeJSONParse = nativeParse;
        if (global.JSON.parse && global.JSON.parse.__hkGuarded) return;
        var safeParse = function(text, reviver) {
          if (text === null || text === undefined) {
            throw new SyntaxError('Unexpected end of JSON input');
          }
          if (typeof text === 'object') return text;
          if (typeof text === 'string') {
            var cleaned = text.replace(/^[\\uFEFF\\u200B-\\u200D]+/, '').trim();
            if (cleaned === '') {
              throw new SyntaxError('Unexpected end of JSON input');
            }
            if (cleaned === 'null') return null;
            if (cleaned === 'undefined') return undefined;
            return nativeParse.call(global.JSON, cleaned, reviver);
          }
          return nativeParse.call(global.JSON, text, reviver);
        };
        safeParse.__hkGuarded = true;
        global.JSON.parse = safeParse;
      })();

      // 全局非枚举 Object.prototype 数组方法弹性防御垫片
      // 专为兜底第三方规则从异常接口、文件读取出空对象 {} 并链式调用 .map/.forEach/.filter/.find 等数组方法时提供防爆破防护
      (function() {
        var methods = {
          map: function(fn) { return Array.isArray(this) ? Array.prototype.map.call(this, fn) : []; },
          forEach: function(fn) { if (Array.isArray(this)) Array.prototype.forEach.call(this, fn); },
          filter: function(fn) { return Array.isArray(this) ? Array.prototype.filter.call(this, fn) : []; },
          find: function(fn) { return Array.isArray(this) ? Array.prototype.find.call(this, fn) : undefined; },
          findIndex: function(fn) { return Array.isArray(this) ? Array.prototype.findIndex.call(this, fn) : -1; }
        };
        for (var name in methods) {
          if (!Object.prototype.hasOwnProperty(name)) {
            Object.defineProperty(Object.prototype, name, {
              value: methods[name],
              enumerable: false,
              writable: true,
              configurable: true
            });
          }
        }
      })();

      // 100% 对齐 PC 端 Function 构造器兼容性（幂等 IIFE 防止二次注入自递归溢出）
      (function() {
        var nativeFn = global.__hkNativeFunction || global.Function;
        global.__hkNativeFunction = nativeFn;
        if (global.Function && global.Function.__hkGuarded) return;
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
            return nativeFn.apply(this, args);
          } catch (error) {
            var body = bodyIndex >= 0 ? args[bodyIndex] : '';
            var isSyntax = error instanceof SyntaxError || (error && error.name === 'SyntaxError');
            if (!isSyntax || typeof body !== 'string' || !body.trim().endsWith('}')) throw error;
            args[bodyIndex] = body.trim().slice(0, -1);
            return nativeFn.apply(this, args);
          }
        };
        CompatibleFunction.__hkGuarded = true;
        CompatibleFunction.prototype = nativeFn.prototype;
        global.Function = CompatibleFunction;
        if (typeof globalThis !== 'undefined') globalThis.Function = CompatibleFunction;
      })();

      (function() {

        var origToString = Function.prototype.toString;

        Function.prototype.toString = function() {

          var s = origToString.call(this);

          if (typeof s === 'string') {

            var openParenIdx = s.indexOf('(');

            if (openParenIdx > 0) {

              var name = s.substring(0, openParenIdx).trim();

              if (name && name !== 'function' && name !== 'async' && name !== 'class' && name.indexOf('=>') === -1 && /^[A-Za-z_\$][\\w\$]*\$/.test(name)) {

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

      // ES2022+ 垫片 (必须设为 enumerable: false，防止破坏旧规则的 `for (var k in array)` 索引遍历)
      function _defNonEnum(proto, key, fn) {
        if (typeof proto[key] === 'function') return;
        try {
          Object.defineProperty(proto, key, {
            value: fn,
            writable: true,
            configurable: true,
            enumerable: false,
          });
        } catch (_) {
          proto[key] = fn;
        }
      }
      _defNonEnum(Array.prototype, 'at', function(n) {
        n = Math.trunc(n) || 0;
        if (n < 0) n += this.length;
        if (n < 0 || n >= this.length) return undefined;
        return this[n];
      });
      _defNonEnum(String.prototype, 'at', function(n) {
        n = Math.trunc(n) || 0;
        if (n < 0) n += this.length;
        if (n < 0 || n >= this.length) return undefined;
        return this.charAt(n);
      });
      _defNonEnum(Array.prototype, 'findLast', function(predicate, thisArg) {
        for (var i = this.length - 1; i >= 0; i--) {
          if (predicate.call(thisArg, this[i], i, this)) return this[i];
        }
        return undefined;
      });
      _defNonEnum(Array.prototype, 'findLastIndex', function(predicate, thisArg) {
        for (var i = this.length - 1; i >= 0; i--) {
          if (predicate.call(thisArg, this[i], i, this)) return i;
        }
        return -1;
      });
      _defNonEnum(Object, 'hasOwn', function(obj, prop) {
        return Object.prototype.hasOwnProperty.call(obj, prop);
      });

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

          sendMessage('__postResult', JSON.stringify(global.__hasPreResult ? { __afterPreResult: true, items: list } : list));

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
        global.__hasPreResult = true;
        global.d_ = list;
        if (typeof sendMessage !== 'undefined') {
          sendMessage('__postResult', JSON.stringify({ __preResult: true, items: list }));
        }
      };

      global.setHomeResult = global.setResult;

      global.setError = global.setError || function(err) { log('setError: ' + err); };

    ''';
  }
}
