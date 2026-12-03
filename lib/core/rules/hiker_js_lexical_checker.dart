/// 轻量 JS 词法与括号/字符串/模板/正则字面量平衡扫描器（零平台依赖）
class HikerJsLexicalChecker {
  HikerJsLexicalChecker._();

  static const Set<String> _regexLeadingKeywords = {
    'return',
    'throw',
    'case',
    'delete',
    'void',
    'typeof',
    'in',
    'instanceof',
    'new',
    'else',
    'do',
    'await',
    'yield',
    'of',
  };

  static String? checkBalance(String code) {
    final stack = <({String ch, int line, int col})>[];
    final templateExprDepth = <int>[];
    int line = 1;
    int col = 0;
    int i = 0;
    bool canStartRegex = true;

    while (i < code.length) {
      final ch = code[i];
      if (ch == '\n') {
        line++;
        col = 0;
        i++;
        continue;
      }
      col++;

      if (ch == ' ' || ch == '\t' || ch == '\r') {
        i++;
        continue;
      }

      if (ch == '/' && i + 1 < code.length && code[i + 1] == '/') {
        i += 2;
        while (i < code.length && code[i] != '\n') {
          i++;
        }
        continue;
      }

      if (ch == '/' && i + 1 < code.length && code[i + 1] == '*') {
        final commentRes = _consumeBlockComment(code, i: i, line: line, col: col);
        if (commentRes.error != null) return commentRes.error;
        i = commentRes.nextIndex;
        line = commentRes.line;
        col = commentRes.col;
        continue;
      }

      if (ch == '/' && canStartRegex) {
        final regexRes = _tryConsumeRegexLiteral(code, i: i, col: col);
        if (regexRes.matched) {
          i = regexRes.nextIndex;
          col = regexRes.col;
          canStartRegex = false;
          continue;
        }
      }

      if (ch == '\'' || ch == '"') {
        final quoteRes = _consumeQuotedString(code, i: i, line: line, col: col, quote: ch);
        if (quoteRes.error != null) return quoteRes.error;
        i = quoteRes.nextIndex;
        col = quoteRes.col;
        canStartRegex = false;
        continue;
      }

      if (ch == '`') {
        final tplRes = _consumeTemplateLiteral(
          code,
          startIndex: i,
          startLine: line,
          startCol: col,
          stack: stack,
          templateExprDepth: templateExprDepth,
        );
        if (tplRes.error != null) return tplRes.error;
        i = tplRes.nextIndex;
        line = tplRes.line;
        col = tplRes.col;
        canStartRegex = tplRes.endedAtTemplateClose ? false : true;
        continue;
      }

      if (ch == '{' || ch == '(' || ch == '[') {
        stack.add((ch: ch, line: line, col: col));
        canStartRegex = true;
        i++;
        continue;
      }

      if (ch == '}' || ch == ')' || ch == ']') {
        if (ch == '}' && templateExprDepth.isNotEmpty && stack.length == templateExprDepth.last) {
          templateExprDepth.removeLast();
          final resume = _consumeTemplateLiteral(
            code,
            startIndex: i,
            startLine: line,
            startCol: col,
            stack: stack,
            templateExprDepth: templateExprDepth,
            resumedFromExpr: true,
          );
          if (resume.error != null) return resume.error;
          i = resume.nextIndex;
          line = resume.line;
          col = resume.col;
          canStartRegex = resume.endedAtTemplateClose ? false : true;
          continue;
        }
        if (stack.isEmpty) {
          return '第 $line 行第 $col 列出现多余闭合符号 "$ch"';
        }
        final open = stack.removeLast();
        final expected = open.ch == '{'
            ? '}'
            : open.ch == '('
                ? ')'
                : ']';
        if (ch != expected) {
          return '第 $line 行第 $col 列括号不匹配: 预期 "$expected"（对应第 ${open.line} 行 "${open.ch}"），实际为 "$ch"';
        }
        canStartRegex = ch == '}';
        i++;
        continue;
      }

      if (_isIdentStart(ch)) {
        final identEnd = _scanIdentifierEnd(code, i + 1);
        final ident = code.substring(i, identEnd);
        col += identEnd - i - 1;
        i = identEnd;
        canStartRegex = _regexLeadingKeywords.contains(ident);
        continue;
      }

      if (_isDigit(ch)) {
        final numEnd = _scanNumberEnd(code, i + 1);
        col += numEnd - i - 1;
        i = numEnd;
        canStartRegex = false;
        continue;
      }

      canStartRegex = true;
      i++;
    }

    if (stack.isNotEmpty) {
      final unclosed = stack.last;
      return '第 ${unclosed.line} 行第 ${unclosed.col} 列的 "${unclosed.ch}" 缺少闭合括号';
    }
    return null;
  }

  static bool _isIdentStart(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c == 36;
  }

  static bool _isIdentPart(String ch) => _isIdentStart(ch) || _isDigit(ch);

  static bool _isDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 48 && c <= 57;
  }

  static int _scanIdentifierEnd(String code, int idx) {
    while (idx < code.length && _isIdentPart(code[idx])) {
      idx++;
    }
    return idx;
  }

  static int _scanNumberEnd(String code, int idx) {
    while (idx < code.length) {
      final ch = code[idx];
      if (_isDigit(ch) || ch == '.' || ch == 'x' || ch == 'X' || ch == 'e' || ch == 'E' || _isIdentStart(ch)) {
        idx++;
      } else {
        break;
      }
    }
    return idx;
  }

  static ({bool matched, int nextIndex, int col}) _tryConsumeRegexLiteral(
    String code, {
    required int i,
    required int col,
  }) {
    var idx = i + 1;
    var curCol = col;
    var inCharClass = false;
    var hasBody = false;

    while (idx < code.length) {
      final c = code[idx];
      if (c == '\n' || c == '\r') {
        return (matched: false, nextIndex: i, col: col);
      }
      if (c == '\\') {
        if (idx + 1 >= code.length || code[idx + 1] == '\n' || code[idx + 1] == '\r') {
          return (matched: false, nextIndex: i, col: col);
        }
        hasBody = true;
        idx += 2;
        curCol += 2;
        continue;
      }
      if (c == '[' && !inCharClass) {
        inCharClass = true;
        hasBody = true;
        idx++;
        curCol++;
        continue;
      }
      if (c == ']' && inCharClass) {
        inCharClass = false;
        idx++;
        curCol++;
        continue;
      }
      if (c == '/' && !inCharClass) {
        if (!hasBody) {
          return (matched: false, nextIndex: i, col: col);
        }
        idx++;
        curCol++;
        while (idx < code.length && _isIdentStart(code[idx])) {
          idx++;
          curCol++;
        }
        return (matched: true, nextIndex: idx, col: curCol);
      }
      hasBody = true;
      idx++;
      curCol++;
    }
    return (matched: false, nextIndex: i, col: col);
  }

  static ({int nextIndex, int line, int col, String? error}) _consumeBlockComment(
    String code, {
    required int i,
    required int line,
    required int col,
  }) {
    final startLine = line;
    var idx = i + 2;
    var curLine = line;
    var curCol = col + 2;
    while (idx + 1 < code.length) {
      if (code[idx] == '\n') {
        curLine++;
        curCol = 0;
      } else if (code[idx] == '*' && code[idx + 1] == '/') {
        return (nextIndex: idx + 2, line: curLine, col: curCol + 2, error: null);
      }
      idx++;
      curCol++;
    }
    return (
      nextIndex: idx,
      line: curLine,
      col: curCol,
      error: '第 $startLine 行存在未闭合的多行注释 /* ... */',
    );
  }

  static ({int nextIndex, int col, String? error}) _consumeQuotedString(
    String code, {
    required int i,
    required int line,
    required int col,
    required String quote,
  }) {
    var idx = i + 1;
    var curCol = col;
    while (idx < code.length) {
      final c = code[idx];
      if (c == '\\') {
        idx += 2;
        curCol += 2;
        continue;
      }
      if (c == '\n') {
        return (nextIndex: idx, col: curCol, error: '第 $line 行普通字符串 ($quote) 未闭合即换行');
      }
      if (c == quote) {
        return (nextIndex: idx + 1, col: curCol + 1, error: null);
      }
      idx++;
      curCol++;
    }
    return (nextIndex: idx, col: curCol, error: '第 $line 行字符串引号 ($quote) 未闭合');
  }

  static ({int nextIndex, int line, int col, bool endedAtTemplateClose, String? error}) _consumeTemplateLiteral(
    String code, {
    required int startIndex,
    required int startLine,
    required int startCol,
    required List<({String ch, int line, int col})> stack,
    required List<int> templateExprDepth,
    bool resumedFromExpr = false,
  }) {
    int i = startIndex + 1;
    int line = startLine;
    int col = startCol + (resumedFromExpr ? 1 : 0);
    while (i < code.length) {
      final c = code[i];
      if (c == '\\') {
        i += 2;
        col += 2;
        continue;
      }
      if (c == '\n') {
        line++;
        col = 0;
        i++;
        continue;
      }
      col++;
      if (c == r'$' && i + 1 < code.length && code[i + 1] == '{') {
        templateExprDepth.add(stack.length);
        return (nextIndex: i + 2, line: line, col: col + 1, endedAtTemplateClose: false, error: null);
      }
      if (c == '`') {
        return (nextIndex: i + 1, line: line, col: col, endedAtTemplateClose: true, error: null);
      }
      i++;
    }
    return (
      nextIndex: i,
      line: line,
      col: col,
      endedAtTemplateClose: true,
      error: '第 $startLine 行模板字符串 (`) 未闭合',
    );
  }
}
