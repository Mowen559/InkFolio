/// 模块加载器前导脚本：私密脚本解密、exports 传播、Proxy 兜底桩与声明规范化
class ModuleLoaderPreludeScript {
  ModuleLoaderPreludeScript._();

  static String build({
    required String subPagesJson,
    required String rawPagesJson,
    required String dynamicVaultKeysJson,
  }) {
    return '''
      var global = (typeof globalThis !== 'undefined') ? globalThis : (typeof global !== 'undefined' ? global : this);
      var window = (typeof window !== 'undefined') ? window : global;
      var \$ = (global && global.\$) ? global.\$ : {};
      if (typeof global.log !== 'function') {
        global.log = function(msg) {
          if (typeof print === 'function') { print(msg); }
          else if (typeof console !== 'undefined' && console.log) { console.log(msg); }
        };
      }

      global.getSecret = global.getSecret || function(serviceName) {
        try {
          var str = sendMessage('__native_getSecret', String(serviceName || ''));
          return (str && typeof str === 'string') ? JSON.parse(str) : {};
        } catch(e) {
          return {};
        }
      };
      \$.getSecret = global.getSecret;

      global.__dynamicEvalPrivateKeys = $dynamicVaultKeysJson || [];
      global.evalPrivateJS = function(encrypted, evalFn) {
        if (!encrypted || typeof encrypted !== 'string') return null;

        var evalTarget = (typeof evalFn === 'function' && evalFn !== global.eval && evalFn !== eval) ? evalFn : null;
        var runDecoded = function(codeStr) {
          return evalTarget ? evalTarget(codeStr) : eval.call(global, codeStr);
        };

        var directCode = typeof global.getPrivateJS === 'function' ? global.getPrivateJS(encrypted) : '';
        if (directCode) return runDecoded(String(directCode));

        var vaultKeys = Array.isArray(global.__dynamicEvalPrivateKeys)
            ? global.__dynamicEvalPrivateKeys
            : ($dynamicVaultKeysJson || []);
        var candidateKeys = [
          typeof getVar === 'function' ? getVar('PRIVATE_JS_KEY') : null,
          typeof getItem === 'function' ? getItem('PRIVATE_JS_KEY') : null,
          (typeof MY_RULE !== 'undefined' && MY_RULE) ? MY_RULE.privateKey : null,
          (typeof KEYS !== 'undefined' && KEYS) ? KEYS : (global.KEYS || null),
          global.__lastSuccessfulEvalPrivateKey
        ].concat(vaultKeys).concat([
          'hk6666666109', '1234567890kkkk', 'Juyue', 'SrcJu', 'Juying2',
          'Jujiexi', 'Jujiexi2', 'findItems', 'expandSearch', '1234567890123456',
          'fysys', 'hikerview', 'HikerView', 'daozhang', 'DaoZhang', 'haijiao',
          'yfree', 'dy2020', 'hdy', 'hiker', 'hiker666', 'hiker888',
          '1234567890', '123456', '88888888', '66666666', '0000000000000000'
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
          try {
            sendMessage('__native_log', '[evalPrivateJS] 未匹配到可用密钥 (keys=' + candidateKeys.length + ', len=' + encrypted.length + ')');
          } catch (_) {}
          return null;
        }

        var srcToEval = String(decryptedSource);
        var trimmedSrc = srcToEval.trim();
        if (trimmedSrc.indexOf('js:') === 0) {
          srcToEval = trimmedSrc.substring(3);
        }

        srcToEval = srcToEval.replace(/(^|[;\\r\\n])(\\s*)(?:const|let)\\s+([A-Za-z_\\\$][A-Za-z0-9_\\\$]*)\\s*=/g, function(m, p1, p2, varName) {
          return p1 + p2 + 'var ' + varName + ' = global.' + varName + ' = ';
        });

        return runDecoded(srcToEval);
      };

      \$.evalPrivateJS = global.evalPrivateJS;
      \$.aesEncode = global.aesEncode;
      \$.aesDecode = global.aesDecode;

      global.__subPages = JSON.parse("$subPagesJson");
      global.__rawPagesMap = JSON.parse("$rawPagesJson");
      global.__moduleCache = {};

      var _requireDepth = 0;

      function propagateExportsToParent(exported, parentExports, parentModule, isInlineRequire) {
        if (!exported || exported.__isDummyModule) return;
        if (typeof exported === 'function') {
          if (isInlineRequire && parentModule && parentModule.exports && typeof parentModule.exports === 'object' && Object.keys(parentModule.exports).length === 0) {
            parentModule.exports = exported;
            parentModule.__propagatedExports = exported;
          }
          return;
        }
        if (typeof exported === 'object' && Object.keys(exported).length > 0) {
          var parentModEmpty = !!(isInlineRequire && parentModule && parentModule.exports && typeof parentModule.exports === 'object' && Object.keys(parentModule.exports).length === 0);
          if (parentExports && typeof parentExports === 'object' && isInlineRequire) {
            Object.assign(parentExports, exported);
          }
          if (parentModEmpty) {
            parentModule.exports = exported;
            parentModule.__propagatedExports = exported;
          }
        }
      }

      function _createDummyModule() {
        var dummy = function() { return []; };
        dummy.__isDummyModule = true;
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
                if (typeof global[prop] !== 'undefined') return global[prop];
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

      function _healQuickJsSyntax(source, aggressiveVar) {
        if (!source || typeof source !== 'string') return source;
        var out = source;
        // 1. 修复导出畸形前导逗号 (如 let parse = {, host: ... )
        out = out.replace(/([=:(,\\[]\\s*\\{\\s*),+/g, '\$1')
                 .replace(/^(\\s*\\{\\s*),+/, '\$1');
        // 2. 仅当花括号净深度 < 0 且末尾存在连写 }} 时，才剔除多余闭合花括号 (如 DM5 末尾 }};)
        if (/\\}\\}\\s*;?\\s*(?:return\\s+parse\\s*;?\\s*)?\$/.test(out)) {
          var depth = 0, inS = false, inD = false, inT = false, inLC = false, inBC = false, inR = false, esc = false;
          for (var k = 0; k < out.length; k++) {
            var c = out[k], n = k + 1 < out.length ? out[k + 1] : '';
            if (esc) { esc = false; continue; }
            if (c === '\\\\' && (inS || inD || inT || inR)) { esc = true; continue; }
            if (inLC) { if (c === '\\n') inLC = false; continue; }
            if (inBC) { if (c === '*' && n === '/') { inBC = false; k++; } continue; }
            if (inS) { if (c === "'") inS = false; continue; }
            if (inD) { if (c === '"') inD = false; continue; }
            if (inT) { if (c === '`') inT = false; continue; }
            if (inR) { if (c === '/') inR = false; continue; }
            if (c === '/' && n === '/') { inLC = true; k++; continue; }
            if (c === '/' && n === '*') { inBC = true; k++; continue; }
            if (c === "'") { inS = true; continue; }
            if (c === '"') { inD = true; continue; }
            if (c === '`') { inT = true; continue; }
            if (c === '/') {
              var pIdx = k - 1;
              while (pIdx >= 0 && /\\s/.test(out[pIdx])) pIdx--;
              var pCh = pIdx >= 0 ? out[pIdx] : '';
              if (pIdx < 0 || /[=(:,;&|!?+*%\\-~^]/.test(pCh) || (pIdx >= 5 && /\\breturn\$/.test(out.slice(Math.max(0, pIdx - 12), pIdx + 1)))) {
                inR = true; continue;
              }
            }
            if (c === '{') depth++;
            else if (c === '}') depth--;
          }
          if (depth < 0) {
            out = out.replace(/\\}\\}(\\s*;?\\s*(?:return\\s+parse\\s*;?\\s*)?)\$/, '}\$1');
          }
        }
        // 3. 语法回退模式：安全跳过字符串/注释/正则，将 let/const 降级为 var，并修正箭头函数解构参数括号与回调后缺失分号
        if (aggressiveVar) {
          out = _safeNormalizeDeclarations(out, true)
                   .replace(/\\}\\)\\s+(var\\s+)/g, '}); \$1')
                   .replace(/(\\[[\\\$a-zA-Z0-9_,\\s]+\\]|\\{[\\\$a-zA-Z0-9_,:\\s]+\\})\\s*=>/g, '(\$1) =>');
        }
        return out;
      }
      global._healQuickJsSyntax = _healQuickJsSyntax;

      (function() {
        if (global.__functionHealed) return;
        global.__functionHealed = true;
        var _OrigFunction = Function;
        function _HealedFunction() {
          var args = Array.prototype.slice.call(arguments);
          try {
            return _OrigFunction.apply(null, args);
          } catch (err) {
            var msg = String(err || '');
            if (args.length > 0 && /SyntaxError|redefinition|invalid property name|expecting|duplicate/i.test(msg)) {
              var body = String(args[args.length - 1] || '');
              var healed = _healQuickJsSyntax(body, true);
              if (healed !== body) {
                args[args.length - 1] = healed;
                return _OrigFunction.apply(null, args);
              }
            }
            throw err;
          }
        }
        _HealedFunction.prototype = _OrigFunction.prototype;
        if (typeof Object.setPrototypeOf === 'function') {
          Object.setPrototypeOf(_HealedFunction, _OrigFunction);
        }
        global.Function = _HealedFunction;
        if (typeof window !== 'undefined') window.Function = _HealedFunction;
        if (typeof globalThis !== 'undefined') globalThis.Function = _HealedFunction;
      })();

      function _safeNormalizeDeclarations(source, allScopes) {
        if (!source || (source.indexOf('const') === -1 && source.indexOf('let') === -1)) {
          return source;
        }
        var len = source.length;
        var chunks = [];
        var lastFlush = 0;
        var inSingle = false, inDouble = false, inTemplate = false;
        var inLineComment = false, inBlockComment = false, inRegex = false;
        var escape = false;
        var braceDepth = 0;
        for (var i = 0; i < len; i++) {
          var ch = source[i];
          var next = (i + 1 < len) ? source[i + 1] : '';
          if (escape) { escape = false; continue; }
          if (ch === '\\\\' && (inSingle || inDouble || inTemplate || inRegex)) {
            escape = true; continue;
          }
          if (inLineComment) { if (ch === '\\n') inLineComment = false; continue; }
          if (inBlockComment) {
            if (ch === '*' && next === '/') { inBlockComment = false; i++; }
            continue;
          }
          if (inSingle) { if (ch === "'") inSingle = false; continue; }
          if (inDouble) { if (ch === '"') inDouble = false; continue; }
          if (inTemplate) { if (ch === '`') inTemplate = false; continue; }
          if (inRegex) { if (ch === '/') inRegex = false; continue; }
          if (ch === '/' && next === '/') { inLineComment = true; i++; continue; }
          if (ch === '/' && next === '*') { inBlockComment = true; i++; continue; }
          if (ch === "'") { inSingle = true; continue; }
          if (ch === '"') { inDouble = true; continue; }
          if (ch === '`') { inTemplate = true; continue; }
          if (ch === '/') {
            var prevIdx = i - 1;
            while (prevIdx >= 0 && /\\s/.test(source[prevIdx])) prevIdx--;
            var prevCh = prevIdx >= 0 ? source[prevIdx] : '';
            if (prevIdx < 0 || /[=(:,;&|!?+*%\\-~^]/.test(prevCh) || (prevIdx >= 5 && /\\breturn\$/.test(source.slice(Math.max(0, prevIdx - 12), prevIdx + 1)))) {
              inRegex = true; continue;
            }
          }
          if (ch === '{') {
            braceDepth++;
          } else if (ch === '}') {
            if (braceDepth > 0) braceDepth--;
          }
          var prevChar = (i > 0) ? source[i - 1] : ' ';
          if ((allScopes || braceDepth === 0) && !/[a-zA-Z0-9_\\\$]/.test(prevChar)) {
            if (ch === 'c' && source.indexOf('const', i) === i) {
              var afterConst = source.slice(i + 5, i + 40);
              var mConst = afterConst.match(/^(\\s+)([\\\$a-zA-Z{\\[])/);
              if (mConst && !/^\\s+(?:setResult|setPreResult|setHomeResult)\\b/.test(afterConst)) {
                chunks.push(source.slice(lastFlush, i), 'var', mConst[1]);
                i += 5 + mConst[1].length - 1;
                lastFlush = i + 1;
                continue;
              }
            } else if (ch === 'l' && source.indexOf('let', i) === i) {
              var afterLet = source.slice(i + 3, i + 40);
              var mLet = afterLet.match(/^(\\s+)([\\\$a-zA-Z{\\[])/);
              if (mLet && !/^\\s+(?:setResult|setPreResult|setHomeResult)\\b/.test(afterLet)) {
                chunks.push(source.slice(lastFlush, i), 'var', mLet[1]);
                i += 3 + mLet[1].length - 1;
                lastFlush = i + 1;
                continue;
              }
            }
          }
        }
        if (lastFlush === 0) return source;
        chunks.push(source.slice(lastFlush));
        return chunks.join('');
      }
      global.__safeNormalizeDeclarations = _safeNormalizeDeclarations;
    ''';
  }
}
