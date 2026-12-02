/// JavaScript 源码词法切片与线性预处理辅助器
///
/// 通过单遍 O(N) 扫描精确跳过字符串、注释与正则字面量，
/// 彻底消除超长内联 Base64 载荷导致的正则二次方回溯与缓冲区全量拷贝。
class JsCodeLexicalScanner {
  JsCodeLexicalScanner._();

  static bool isIdentStart(int c) =>
      (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;

  static bool isIdentPart(int c) => isIdentStart(c) || (c >= 48 && c <= 57);

  static bool isWhitespace(int c) =>
      c == 32 || c == 9 || c == 10 || c == 13;

  static const Set<String> regexPrevTokens = {
    '', '(', '[', '{', ',', ';', ':', '=', '!', '?', '~', '&', '|',
    '+', '-', '*', '/', '%', '^', '=>', 'return', 'typeof', 'void',
  };

  /// 若 [i] 为字符串/注释/正则表达式起始，返回其结束后的下一个下标；否则返回 `-1`。
  static int skipLiteralOrComment(String code, int i, String prevToken) {
    final len = code.length;
    if (i >= len) return -1;
    final ch = code.codeUnitAt(i);
    if (ch == 47 && i + 1 < len) {
      final next = code.codeUnitAt(i + 1);
      if (next == 47 && (i == 0 || code.codeUnitAt(i - 1) != 92)) {
        var j = i + 2;
        while (j < len && code.codeUnitAt(j) != 10) {
          j++;
        }
        return j;
      }
      if (next == 42 && (i == 0 || code.codeUnitAt(i - 1) != 92)) {
        var j = i + 2;
        while (j + 1 < len &&
            !(code.codeUnitAt(j) == 42 && code.codeUnitAt(j + 1) == 47)) {
          j++;
        }
        return j + 2 <= len ? j + 2 : len;
      }
    }
    if (ch == 47 &&
        (i == 0 || code.codeUnitAt(i - 1) != 92) &&
        regexPrevTokens.contains(prevToken)) {
      var j = i + 1;
      while (j < len) {
        final c = code.codeUnitAt(j);
        if (c == 92) {
          j += 2;
          continue;
        }
        if (c == 47) {
          j++;
          while (j < len && isIdentPart(code.codeUnitAt(j))) {
            j++;
          }
          return j;
        }
        if (c == 10) return j;
        j++;
      }
      return j;
    }
    if (ch == 39 || ch == 34 || ch == 96) {
      var j = i + 1;
      while (j < len) {
        final c = code.codeUnitAt(j);
        if (c == 92) {
          j += 2;
          continue;
        }
        if (c == ch) return j + 1;
        j++;
      }
      return j;
    }
    return -1;
  }

  /// 对字符串/注释/正则字面量之外的纯代码片段执行 [transform]
  static String mapCodeOutsideLiterals(
    String source,
    String Function(String segment) transform,
  ) {
    final len = source.length;
    final sb = StringBuffer();
    var codeStart = 0;
    var prevToken = '';
    var i = 0;
    while (i < len) {
      final skipped = skipLiteralOrComment(source, i, prevToken);
      if (skipped > i) {
        if (i > codeStart) {
          sb.write(transform(source.substring(codeStart, i)));
        }
        final lit = source.substring(i, skipped);
        sb.write(lit);
        prevToken = lit.startsWith('/') ? 'regex' : 'str';
        i = skipped;
        codeStart = i;
        continue;
      }
      final ch = source.codeUnitAt(i);
      if (isWhitespace(ch)) {
        i++;
        continue;
      }
      if (isIdentStart(ch)) {
        final start = i;
        i++;
        while (i < len && isIdentPart(source.codeUnitAt(i))) {
          i++;
        }
        prevToken = source.substring(start, i);
        continue;
      }
      if (ch == 61 && i + 1 < len && source.codeUnitAt(i + 1) == 62) {
        prevToken = '=>';
        i += 2;
        continue;
      }
      prevToken = source[i];
      i++;
    }
    if (codeStart < len) {
      sb.write(transform(source.substring(codeStart, len)));
    }
    return sb.toString();
  }

  /// 仅在非字面量代码区提取函数体（含形参列表）并替换函数体内 `let`/`const param =` 为赋值，时间复杂度 O(N)
  static String healParameterRedefinitions(String code) {
    if (!code.contains('function') && !code.contains('=>')) return code;
    final len = code.length;
    final sb = StringBuffer();
    final scopeParams = <Set<String>?>[];
    var prevToken = '';
    var i = 0;

    bool hasEnclosingParam(String ident) {
      for (var s = scopeParams.length - 1; s >= 0; s--) {
        final p = scopeParams[s];
        if (p != null) return p.contains(ident);
      }
      return false;
    }

    while (i < len) {
      final skipped = skipLiteralOrComment(code, i, prevToken);
      if (skipped > i) {
        final lit = code.substring(i, skipped);
        sb.write(lit);
        prevToken = lit.startsWith('/') ? 'regex' : 'str';
        i = skipped;
        continue;
      }
      final ch = code.codeUnitAt(i);
      if (isWhitespace(ch)) {
        sb.writeCharCode(ch);
        i++;
        continue;
      }
      if (isIdentStart(ch)) {
        final start = i;
        i++;
        while (i < len && isIdentPart(code.codeUnitAt(i))) {
          i++;
        }
        final word = code.substring(start, i);
        if (prevToken != '.') {
          if (word == 'function') {
            final match = _parseKeywordFunctionHeader(code, i);
            if (match != null) {
              sb.write(code.substring(start, match.headerEnd));
              scopeParams.add(match.params.isEmpty ? null : match.params);
              i = match.headerEnd;
              prevToken = '{';
              continue;
            }
          } else if (word == 'let' || word == 'const') {
            var j = i;
            while (j < len && isWhitespace(code.codeUnitAt(j))) {
              j++;
            }
            if (j > i && j < len && isIdentStart(code.codeUnitAt(j))) {
              final idStart = j;
              j++;
              while (j < len && isIdentPart(code.codeUnitAt(j))) {
                j++;
              }
              final ident = code.substring(idStart, j);
              var eq = j;
              while (eq < len && isWhitespace(code.codeUnitAt(eq))) {
                eq++;
              }
              if (eq < len &&
                  code.codeUnitAt(eq) == 61 &&
                  (eq + 1 >= len ||
                      (code.codeUnitAt(eq + 1) != 61 &&
                          code.codeUnitAt(eq + 1) != 62)) &&
                  hasEnclosingParam(ident)) {
                sb.write(ident);
                i = j;
                prevToken = ident;
                continue;
              }
            }
          } else {
            var j = i;
            while (j < len && isWhitespace(code.codeUnitAt(j))) {
              j++;
            }
            if (j + 1 < len &&
                code.codeUnitAt(j) == 61 &&
                code.codeUnitAt(j + 1) == 62) {
              var k = j + 2;
              while (k < len && isWhitespace(code.codeUnitAt(k))) {
                k++;
              }
              if (k < len && code.codeUnitAt(k) == 123) {
                sb.write(code.substring(start, k + 1));
                scopeParams.add({word});
                i = k + 1;
                prevToken = '{';
                continue;
              }
            }
          }
        }
        sb.write(word);
        prevToken = word;
        continue;
      }
      if (ch == 40) {
        final closeIdx = _findMatchingParen(code, i);
        if (closeIdx > i) {
          var k = closeIdx + 1;
          while (k < len && isWhitespace(code.codeUnitAt(k))) {
            k++;
          }
          if (k + 1 < len &&
              code.codeUnitAt(k) == 61 &&
              code.codeUnitAt(k + 1) == 62) {
            k += 2;
            while (k < len && isWhitespace(code.codeUnitAt(k))) {
              k++;
            }
            if (k < len && code.codeUnitAt(k) == 123) {
              final params = extractParamNames(code.substring(i + 1, closeIdx));
              sb.write(code.substring(i, k + 1));
              scopeParams.add(params.isEmpty ? null : params);
              i = k + 1;
              prevToken = '{';
              continue;
            }
          }
        }
      }
      if (ch == 123) {
        scopeParams.add(null);
        sb.writeCharCode(ch);
        prevToken = '{';
        i++;
        continue;
      }
      if (ch == 125) {
        if (scopeParams.isNotEmpty) scopeParams.removeLast();
        sb.writeCharCode(ch);
        prevToken = '}';
        i++;
        continue;
      }
      if (ch == 61 && i + 1 < len && code.codeUnitAt(i + 1) == 62) {
        sb.write('=>');
        prevToken = '=>';
        i += 2;
        continue;
      }
      sb.writeCharCode(ch);
      prevToken = code[i];
      i++;
    }
    return sb.toString();
  }

  static ({int headerEnd, Set<String> params})? _parseKeywordFunctionHeader(
    String code,
    int afterKeyword,
  ) {
    final len = code.length;
    var i = afterKeyword;
    while (i < len && isWhitespace(code.codeUnitAt(i))) {
      i++;
    }
    if (i < len && isIdentStart(code.codeUnitAt(i))) {
      i++;
      while (i < len && isIdentPart(code.codeUnitAt(i))) {
        i++;
      }
      while (i < len && isWhitespace(code.codeUnitAt(i))) {
        i++;
      }
    }
    if (i >= len || code.codeUnitAt(i) != 40) return null;
    final closeIdx = _findMatchingParen(code, i);
    if (closeIdx < 0) return null;
    var k = closeIdx + 1;
    while (k < len && isWhitespace(code.codeUnitAt(k))) {
      k++;
    }
    if (k >= len || code.codeUnitAt(k) != 123) return null;
    return (
      headerEnd: k + 1,
      params: extractParamNames(code.substring(i + 1, closeIdx)),
    );
  }

  static Set<String> extractParamNames(String raw) {
    if (raw.trim().isEmpty) return const {};
    final result = <String>{};
    for (final part in raw.split(',')) {
      final name = part.split('=').first.trim();
      if (RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(name)) {
        result.add(name);
      }
    }
    return result;
  }

  static int _findMatchingParen(String code, int openIdx) {
    final len = code.length;
    var depth = 0;
    var i = openIdx;
    while (i < len) {
      final skipped = skipLiteralOrComment(code, i, '(');
      if (skipped > i) {
        i = skipped;
        continue;
      }
      final ch = code.codeUnitAt(i);
      if (ch == 40) {
        depth++;
      } else if (ch == 41) {
        depth--;
        if (depth == 0) return i;
      } else if (depth == 1 && ch == 59) {
        return -1;
      }
      i++;
    }
    return -1;
  }
}
