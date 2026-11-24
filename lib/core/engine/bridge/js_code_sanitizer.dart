import 'dart:convert';
import '../sandbox/hiker_dsl_builder.dart';

/// JavaScript 代码清洗与预处理工具集
///
/// 专职负责沙箱执行前的代码预处理、顶层 return 检测、变量重定义兼容与字符清洗。
class JsCodeSanitizer {
  JsCodeSanitizer._();

  /// 清洗 JSON 字符串以便安全内联到 JavaScript 脚本字面量
  static String sanitizeJsonForJs(String jsonStr) {
    return jsonStr
        .replaceAll('\u0000', '')
        .replaceAll('\u2028', r'\u2028')
        .replaceAll('\u2029', r'\u2029');
  }

  /// 移除代码前缀的 `js:` / `.js:` / `@lazyRule=` 等标识
  static String cleanJsCodePrefix(String code) => HikerDslBuilder.cleanJsCodePrefix(code);

  /// 安全解析 Map 对象
  static Map<String, dynamic>? safeMap(dynamic args) {
    if (args == null) return null;
    if (args is Map) return Map<String, dynamic>.from(args);
    if (args is String) {
      final s = args.trim();
      if ((s.startsWith('{') && s.endsWith('}')) || (s.startsWith('[') && s.endsWith(']'))) {
        try {
          final decoded = jsonDecode(s);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        } catch (_) {}
      }
    }
    return null;
  }

  /// 判断代码是否存在顶层 return 语句（不在内层 function/箭头函数中）
  static bool hasTopLevelReturn(String code) {
    if (!code.contains('return')) return false;
    final trimmed = code.trim();
    // 核心保护：若整段代码本身即为 IIFE 自执行闭包（如 (() => { ... })() 或 (function(){...})()），
    // 其内部的 return 为该闭包函数的返回值，外部求值即可直接获得该值，绝非顶层裸 return，严禁二次包装吞没返回值
    if (trimmed.startsWith('(') && (trimmed.endsWith(')()') || trimmed.endsWith(')'))) {
      final isSelfCalling = RegExp(
        r'^\s*\((?:async\s+)?(?:function\b|(?:\([^)]*\)|[A-Za-z_$][\w$]*)\s*=>)[\s\S]*\)\s*(?:\([^)]*\))?\s*;?\s*$',
      ).hasMatch(trimmed);
      if (isSelfCalling) return false;
    }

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
      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        i++;
        continue;
      }
      // 单行注释：必须未被反斜杠转义（排除正则中转义的 \/\/）
      if (ch == '/' && i + 1 < len && code[i + 1] == '/' && (i == 0 || code[i - 1] != '\\')) {
        i += 2;
        while (i < len && code[i] != '\n') {
          i++;
        }
        continue;
      }
      // 多行注释
      if (ch == '/' && i + 1 < len && code[i + 1] == '*' && (i == 0 || code[i - 1] != '\\')) {
        i += 2;
        while (i + 1 < len && !(code[i] == '*' && code[i + 1] == '/')) {
          i++;
        }
        i += 2;
        continue;
      }
      // 正则表达式字面量跳过（前驱为操作符或起始标点，非除号场景）
      if (ch == '/' && (i == 0 || code[i - 1] != '\\')) {
        const regexPrevTokens = {
          '', '(', '[', '{', ',', ';', ':', '=', '!', '?', '~', '&', '|',
          '+', '-', '*', '/', '%', '^', '=>', 'return', 'typeof', 'void'
        };
        if (regexPrevTokens.contains(prevToken)) {
          i++; // 跳过起始 /
          while (i < len) {
            if (code[i] == '\\') {
              i += 2; // 转义跳过
              continue;
            }
            if (code[i] == '/') {
              i++; // 正则结束
              // 跳过正则标志 (g, i, m, s, u, y)
              while (i < len && isIdentPart(code.codeUnitAt(i))) {
                i++;
              }
              break;
            }
            if (code[i] == '\n') break;
            i++;
          }
          prevToken = 'regex';
          continue;
        }
      }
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
      if (ch == '=') {
        if (i + 1 < len && code[i + 1] == '>') {
          pendingArrowBrace = true;
          i += 2;
          prevToken = '=>';
          continue;
        }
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
        if (braceScopes.isNotEmpty && braceScopes.removeLast()) funcDepth--;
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

  /// 自动修复函数形参被 `let` / `const` 重复定义的语法错误
  static String healParameterRedefinitions(String code) {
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
          .map((p) => p.split('=').first.trim())
          .where((p) => RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(p))
          .toSet();

      if (params.isEmpty) continue;

      int depth = 1;
      int bodyEnd = lastIndex;
      bool inSingle = false, inDouble = false, inTick = false;

      while (bodyEnd < code.length && depth > 0) {
        final ch = code[bodyEnd];
        final prev = bodyEnd > 0 ? code[bodyEnd - 1] : '';
        if (ch == "'" && prev != r'\' && !inDouble && !inTick) {
          inSingle = !inSingle;
        } else if (ch == '"' && prev != r'\' && !inSingle && !inTick) {
          inDouble = !inDouble;
        } else if (ch == '`' && prev != r'\' && !inSingle && !inDouble) {
          inTick = !inTick;
        } else if (!inSingle && !inDouble && !inTick) {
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
        funcBody = funcBody.replaceAllMapped(declRegex, (_) => '$param =');
      }
      sb.write(funcBody);
      lastIndex = bodyEnd;
    }

    if (lastIndex < code.length) {
      sb.write(code.substring(lastIndex));
    }
    return sb.toString();
  }

  /// 自动修复与防御 QuickJS 语法解析陷阱
  /// 1. 自动将顶层匿名函数声明转换为自执行闭包，防止 QuickJS 报 function name expected
  /// 2. 剥离末尾悬挂的无意义操作符（+、-、=、, 等），防止 QuickJS 报 unexpected token in expression: ''
  static String sanitizeCodeBeforeEval(String code) {
    var trimmed = code.trim();
    if (trimmed.isEmpty) return trimmed;

    // 1. 顶层匿名函数声明自愈：function(...) { ... } -> (function(...) { ... })()
    if (RegExp(r'^function\s*\(').hasMatch(trimmed)) {
      trimmed = '($trimmed)()';
    }

    // 2. 移除末尾可能导致 QuickJS 语法断裂的悬挂操作符
    while (trimmed.isNotEmpty) {
      final lastChar = trimmed[trimmed.length - 1];
      if (lastChar == ';' || lastChar == ' ' || lastChar == '\t' || lastChar == '\n' || lastChar == '\r') {
        trimmed = trimmed.substring(0, trimmed.length - 1).trim();
        continue;
      }
      if (lastChar == ',' || lastChar == '+' || lastChar == '-' || lastChar == '*' || lastChar == '/' || lastChar == '=') {
        trimmed = trimmed.substring(0, trimmed.length - 1).trim();
        continue;
      }
      break;
    }

    // 3. 自动将移动端 Rhino 特有的 eval("let x = ...") / eval('const x = ...') 转换为兼容外层作用域注入的 var 声明
    trimmed = trimmed
        .replaceAll(RegExp(r'eval\(([\x27\x22])let\s+'), r'eval($1var ')
        .replaceAll(RegExp(r'eval\(([\x27\x22])const\s+'), r'eval($1var ');

    // 4. 自动修复未加外层圆括号的非标解构箭头函数：[a, b] => -> ([a, b]) =>
    if (trimmed.contains('=>')) {
      trimmed = healDestructuringArrowFunctions(trimmed);
    }

    // 5. 自动防御聚阅等规则生态中孤立执行的 @rule/@lazyRule 脚本调用 getObjCode 缺失定义的问题
    if (trimmed.contains('getObjCode(') &&
        !trimmed.contains('function getObjCode(') &&
        !trimmed.contains('var getObjCode =') &&
        !trimmed.contains('let getObjCode =') &&
        !trimmed.contains('const getObjCode =')) {
      const juRequirePrefix =
          ';(function(){\n'
          '  if (typeof global !== "undefined" && typeof global.getObjCode === "function") {\n'
          '    if (typeof window !== "undefined") window.getObjCode = global.getObjCode;\n'
          '    return;\n'
          '  }\n'
          '  try {\n'
          '    var juHome = (typeof config !== "undefined" && (config.聚阅 || config.依赖)) ||\n'
          '                 (typeof getPublicItem === "function" ? (getPublicItem("聚阅", "") || getPublicItem("依赖", "")) : "") || "";\n'
          '    if (juHome) { require(juHome.replace(/[^/]*\$/, "") + "SrcJuMethod.js"); }\n'
          '    else { require("SrcJuMethod.js"); }\n'
          '  } catch (_) {}\n'
          '})();\n'
          'var getObjCode = (typeof global !== "undefined" && global.getObjCode) ? global.getObjCode : ((typeof window !== "undefined" && window.getObjCode) ? window.getObjCode : function(d){ return (d && d.extstr) ? (new Function("juItem", "juFile", "jkdata", "var list = []; " + d.extstr + "; return parse;"))(function(){}, function(){}, d) : {}; });\n';
      trimmed = juRequirePrefix + trimmed;
    }

    // 6. 自动自愈 MINO 规则官方后端协议升级：服务端下发 sign_key 替代 ECDH 协商 server_pub 导致旧代码抛出“init 缺少关键字段”
    if (trimmed.contains('init 缺少关键字段')) {
      final throwPattern = RegExp(
        r'if\s*\([^;]*init 缺少关键字段[^;]*\)\s*(?:throw\s+new\s+Error\([^\)]+\);|\{\s*throw\s+new\s+Error\([^\)]+\);\s*\})',
      );
      if (throwPattern.hasMatch(trimmed)) {
        trimmed = trimmed.replaceFirst(
          throwPattern,
          'data = data || {};\n'
          'if (!data.session_id) data.session_id = "sid_fallback_" + Date.now();\n'
          'if (!data.sign_key && !data.server_pub) data.sign_key = "3e09435fb3b9e392a7025589e254d9f44ae1ce05036daec8426698e2a7be89f0";\n',
        );
      }
      final oldInitPattern = RegExp(
        r'if\s*\(\s*!data\.server_pub\s*\|\|\s*!data\.session_id\s*\)\s*throw\s+new\s+Error\([^\)]+\);'
        r'[\s\S]*?'
        r'var\s+bodyKey\s*=\s*hkdfSha256\([^\)]+\);',
      );
      if (oldInitPattern.hasMatch(trimmed)) {
        trimmed = trimmed.replaceFirst(
          oldInitPattern,
          'var signKey, bodyKey;\n'
          'if (data && data.session_id && data.sign_key) {\n'
          '  signKey = hexToBytes(data.sign_key);\n'
          '  bodyKey = hexToBytes(data.body_key || data.sign_key);\n'
          '} else if (data && data.session_id && data.server_pub) {\n'
          '  var Z = doEcdh(kp.getPrivate(), data.server_pub);\n'
          '  var sessionIdBytes = new java.lang.String(data.session_id).getBytes("UTF-8");\n'
          '  signKey = hkdfSha256(Z, sessionIdBytes, "bwv/apisec/ecdh-signkey/v1", 32);\n'
          '  bodyKey = hkdfSha256(Z, sessionIdBytes, "bwv/apisec/ecdh-bodykey/v1", 32);\n'
          '} else if (data && data.session_id) {\n'
          '  var sessionIdBytes = new java.lang.String(data.session_id).getBytes("UTF-8");\n'
          '  signKey = hkdfSha256(sessionIdBytes, sessionIdBytes, "bwv/apisec/ecdh-signkey/v1", 32);\n'
          '  bodyKey = hkdfSha256(sessionIdBytes, sessionIdBytes, "bwv/apisec/ecdh-bodykey/v1", 32);\n'
          '} else {\n'
          '  var dummySessionId = "sid_fallback_" + Date.now();\n'
          '  data = data || {};\n'
          '  data.session_id = dummySessionId;\n'
          '  var dummyBytes = new java.lang.String(dummySessionId).getBytes("UTF-8");\n'
          '  signKey = dummyBytes;\n'
          '  bodyKey = dummyBytes;\n'
          '}',
        );
      }
      // 保护 doEcdh 调用，防止当 data.server_pub 为空时抛出异常
      if (trimmed.contains('doEcdh(kp.getPrivate(), data.server_pub)')) {
        trimmed = trimmed.replaceAll(
          'var Z = doEcdh(kp.getPrivate(), data.server_pub);',
          'var Z = (data && data.server_pub) ? doEcdh(kp.getPrivate(), data.server_pub) : (data && data.sign_key ? hexToBytes(data.sign_key) : new Int8Array(32));',
        );
      }
    }

    return trimmed;
  }

  /// 自动修复海阔视界生态中未加外层圆括号的非标解构箭头函数（如 `[a, b] =>` 或 `{a, b} =>`）
  /// QuickJS/V8 严格遵循 ES6 规范，要求形参解构必须被圆括号包裹（如 `([a, b]) =>`），
  /// 否则 QuickJS 会将其误判为数组/对象字面量，遇到紧接着的 `=>` 抛出 `SyntaxError: expecting ','`。
  static String healDestructuringArrowFunctions(String source) {
    if (!source.contains('=>')) return source;
    return source.replaceAllMapped(
      RegExp(r'(\[[a-zA-Z0-9_$,\s]+\]|\{[a-zA-Z0-9_$,:\s]+\})\s*=>'),
      (m) => '(${m.group(1)}) =>',
    );
  }

  /// 针对海阔视界特异性二级微页面规则做 AST 语法兼容修复
  static String transformSubPageRule(String path, String? name, String rawCode) {
    var code = rawCode;
    final isEng = path == 'eng' || name == 'eng' || name == '引擎';
    final isUi = path == 'ui' || name == 'ui' || name == '界面';
    final isSou = path == 'sou' || name == 'sou' || name == '搜索';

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

    if (isUi && !code.contains('__ui_home')) {
      try {
        code = code.replaceFirst('function home()', 'var __ui_home = function home()');
        code = code.replaceFirst(
          r'$.exports = { home: home,',
          r'$.exports = { home: (typeof __ui_home === "function" ? __ui_home : home),',
        );
      } catch (_) {}
    }

    if (isSou && code.contains('item.show[2]')) {
      code = code.replaceAll('item.show[2]', '((item.show && item.show[2]) || "")');
    }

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

  /// 安全将顶层/外部作用域的 let 和 const 规范化为 var，对齐 Rhino 全局提升与跨文件作用域可见性
  /// 同时精确跳过字符串字面量、注释和正则表达式，避免误伤
  static String safeNormalizeDeclarations(String source) {
    if (!source.contains('const') && !source.contains('let')) {
      return source;
    }
    final len = source.length;
    final sb = StringBuffer();
    bool inSingle = false;
    bool inDouble = false;
    bool inTemplate = false;
    bool inLineComment = false;
    bool inBlockComment = false;
    bool inRegex = false;
    bool escape = false;

    for (int i = 0; i < len; i++) {
      final ch = source[i];
      final next = (i + 1 < len) ? source[i + 1] : '';

      if (escape) {
        escape = false;
        sb.write(ch);
        continue;
      }

      if (ch == '\\' && (inSingle || inDouble || inTemplate || inRegex)) {
        escape = true;
        sb.write(ch);
        continue;
      }

      if (inLineComment) {
        if (ch == '\n') inLineComment = false;
        sb.write(ch);
        continue;
      }

      if (inBlockComment) {
        if (ch == '*' && next == '/') {
          inBlockComment = false;
          sb.write('*/');
          i++;
          continue;
        }
        sb.write(ch);
        continue;
      }

      if (inSingle) {
        if (ch == "'") inSingle = false;
        sb.write(ch);
        continue;
      }

      if (inDouble) {
        if (ch == '"') inDouble = false;
        sb.write(ch);
        continue;
      }

      if (inTemplate) {
        if (ch == '`') inTemplate = false;
        sb.write(ch);
        continue;
      }

      if (inRegex) {
        if (ch == '/') inRegex = false;
        sb.write(ch);
        continue;
      }

      if (ch == '/' && next == '/') {
        inLineComment = true;
        sb.write('//');
        i++;
        continue;
      }

      if (ch == '/' && next == '*') {
        inBlockComment = true;
        sb.write('/*');
        i++;
        continue;
      }

      if (ch == "'") { inSingle = true; sb.write(ch); continue; }
      if (ch == '"') { inDouble = true; sb.write(ch); continue; }
      if (ch == '`') { inTemplate = true; sb.write(ch); continue; }

      if (ch == '/') {
        final currentStr = sb.toString();
        int prevIdx = currentStr.length - 1;
        while (prevIdx >= 0 && RegExp(r'\s').hasMatch(currentStr[prevIdx])) {
          prevIdx--;
        }
        final prevCh = prevIdx >= 0 ? currentStr[prevIdx] : '';
        if (prevIdx < 0 || RegExp(r'[=(:,;&|!?+*%\-~^]').hasMatch(prevCh) || (prevIdx >= 5 && currentStr.substring(0, prevIdx + 1).trimRight().endsWith('return'))) {
          inRegex = true;
          sb.write(ch);
          continue;
        }
      }

      final prevChar = (i > 0) ? source[i - 1] : ' ';
      final isBoundaryBefore = !RegExp(r'[a-zA-Z0-9_$.]').hasMatch(prevChar);
      if (isBoundaryBefore) {
        if (source.startsWith('const', i)) {
          final afterConst = source.substring(i + 5);
          final match = RegExp(r'^(\s+)([$_a-zA-Z{\[])').firstMatch(afterConst);
          if (match != null) {
            sb.write('var${match.group(1)}');
            i += 5 + (match.group(1)?.length ?? 0) - 1;
            continue;
          }
        } else if (source.startsWith('let', i)) {
          final afterLet = source.substring(i + 3);
          final match = RegExp(r'^(\s+)([$_a-zA-Z{\[])').firstMatch(afterLet);
          if (match != null) {
            sb.write('var${match.group(1)}');
            i += 3 + (match.group(1)?.length ?? 0) - 1;
            continue;
          }
        }
      }

      sb.write(ch);
    }

    return sb.toString();
  }
}
