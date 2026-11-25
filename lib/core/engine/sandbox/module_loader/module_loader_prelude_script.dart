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

        if (!decryptedSource) return null;

        var srcToEval = String(decryptedSource);
        var trimmedSrc = srcToEval.trim();
        if (trimmedSrc.indexOf('js:') === 0) {
          srcToEval = trimmedSrc.substring(3);
        }

        srcToEval = srcToEval.replace(/(^|[;\\r\\n])(\\s*)(?:const|let)\\s+([A-Za-z_\\\$][A-Za-z0-9_\\\$]*)\\s*=/g, function(m, p1, p2, varName) {
          return p1 + p2 + 'var ' + varName + ' = global.' + varName + ' = ';
        });

        return eval.call(global, srcToEval);
      };

      \$.evalPrivateJS = global.evalPrivateJS;
      \$.aesEncode = global.aesEncode;
      \$.aesDecode = global.aesDecode;

      global.__subPages = JSON.parse("$subPagesJson");
      global.__rawPagesMap = JSON.parse("$rawPagesJson");
      global.__moduleCache = {};

      var _requireDepth = 0;

      function propagateExportsToParent(exported, parentExports, parentModule, isInlineRequire) {
        if (!exported) return;
        if (typeof exported === 'function') {
          if (isInlineRequire && parentModule && parentModule.exports && typeof parentModule.exports === 'object' && Object.keys(parentModule.exports).length === 0) {
            parentModule.exports = exported;
          }
          return;
        }
        if (typeof exported === 'object' && Object.keys(exported).length > 0) {
          if (parentExports && typeof parentExports === 'object' && isInlineRequire) {
            Object.assign(parentExports, exported);
          }
          if (isInlineRequire && parentModule && parentModule.exports && typeof parentModule.exports === 'object' && Object.keys(parentModule.exports).length === 0) {
            parentModule.exports = exported;
          }
        }
      }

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

      function _safeNormalizeDeclarations(source) {
        if (!source || (source.indexOf('const') === -1 && source.indexOf('let') === -1)) {
          return source;
        }
        var len = source.length;
        var out = '';
        var inSingle = false, inDouble = false, inTemplate = false;
        var inLineComment = false, inBlockComment = false, inRegex = false;
        var escape = false;
        var braceDepth = 0;
        for (var i = 0; i < len; i++) {
          var ch = source[i];
          var next = (i + 1 < len) ? source[i + 1] : '';
          if (escape) { escape = false; out += ch; continue; }
          if (ch === '\\\\' && (inSingle || inDouble || inTemplate || inRegex)) {
            escape = true; out += ch; continue;
          }
          if (inLineComment) {
            if (ch === '\\n') inLineComment = false;
            out += ch; continue;
          }
          if (inBlockComment) {
            if (ch === '*' && next === '/') {
              inBlockComment = false; out += '*/'; i++; continue;
            }
            out += ch; continue;
          }
          if (inSingle) { if (ch === "'") inSingle = false; out += ch; continue; }
          if (inDouble) { if (ch === '"') inDouble = false; out += ch; continue; }
          if (inTemplate) { if (ch === '`') inTemplate = false; out += ch; continue; }
          if (inRegex) { if (ch === '/') inRegex = false; out += ch; continue; }
          if (ch === '/' && next === '/') { inLineComment = true; out += '//'; i++; continue; }
          if (ch === '/' && next === '*') { inBlockComment = true; out += '/*'; i++; continue; }
          if (ch === "'") { inSingle = true; out += ch; continue; }
          if (ch === '"') { inDouble = true; out += ch; continue; }
          if (ch === '`') { inTemplate = true; out += ch; continue; }
          if (ch === '/') {
            var prevIdx = out.length - 1;
            while (prevIdx >= 0 && /\\s/.test(out[prevIdx])) prevIdx--;
            var prevCh = prevIdx >= 0 ? out[prevIdx] : '';
            if (prevIdx < 0 || /[=(:,;&|!?+*%\\-~^]/.test(prevCh) || (prevIdx >= 5 && /\\breturn\$/.test(out.slice(0, prevIdx + 1).trim()))) {
              inRegex = true; out += ch; continue;
            }
          }
          if (ch === '{') {
            braceDepth++;
          } else if (ch === '}') {
            if (braceDepth > 0) braceDepth--;
          }
          var prevChar = (i > 0) ? source[i - 1] : ' ';
          var isBoundary = !/[a-zA-Z0-9_\\\$]/.test(prevChar);
          if (isBoundary && braceDepth === 0) {
            if (source.indexOf('const', i) === i) {
              var afterConst = source.slice(i + 5);
              var mConst = afterConst.match(/^(\\s+)([\\\$a-zA-Z{\\[])/);
              if (mConst && !/^\\s+(?:setResult|setPreResult|setHomeResult)\\b/.test(afterConst)) {
                out += 'var' + mConst[1];
                i += 5 + mConst[1].length - 1;
                continue;
              }
            } else if (source.indexOf('let', i) === i) {
              var afterLet = source.slice(i + 3);
              var mLet = afterLet.match(/^(\\s+)([\\\$a-zA-Z{\\[])/);
              if (mLet && !/^\\s+(?:setResult|setPreResult|setHomeResult)\\b/.test(afterLet)) {
                out += 'var' + mLet[1];
                i += 3 + mLet[1].length - 1;
                continue;
              }
            }
          }
          out += ch;
        }
        return out;
      }
    ''';
  }
}
