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
      if (ch == '/' && i + 1 < len && code[i + 1] == '/') {
        i += 2;
        while (i < len && code[i] != '\n') {
          i++;
        }
        continue;
      }
      if (ch == '/' && i + 1 < len && code[i + 1] == '*') {
        i += 2;
        while (i + 1 < len && !(code[i] == '*' && code[i + 1] == '/')) {
          i++;
        }
        i += 2;
        continue;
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

    return trimmed;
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
}
