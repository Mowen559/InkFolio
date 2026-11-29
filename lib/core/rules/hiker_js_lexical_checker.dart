/// 轻量 JS 词法与括号/字符串/模板字面量平衡扫描器（零平台依赖）
class HikerJsLexicalChecker {
  HikerJsLexicalChecker._();

  static String? checkBalance(String code) {
    final stack = <({String ch, int line, int col})>[];
    final templateExprDepth = <int>[];
    int line = 1;
    int col = 0;
    int i = 0;

    while (i < code.length) {
      final ch = code[i];
      if (ch == '\n') {
        line++;
        col = 0;
        i++;
        continue;
      }
      col++;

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

      if (ch == '\'' || ch == '"') {
        final quoteRes = _consumeQuotedString(code, i: i, line: line, col: col, quote: ch);
        if (quoteRes.error != null) return quoteRes.error;
        i = quoteRes.nextIndex;
        col = quoteRes.col;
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
        continue;
      }

      if (ch == '{' || ch == '(' || ch == '[') {
        stack.add((ch: ch, line: line, col: col));
      } else if (ch == '}' || ch == ')' || ch == ']') {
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
      }
      i++;
    }

    if (stack.isNotEmpty) {
      final unclosed = stack.last;
      return '第 ${unclosed.line} 行第 ${unclosed.col} 列的 "${unclosed.ch}" 缺少闭合括号';
    }
    return null;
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

  static ({int nextIndex, int line, int col, String? error}) _consumeTemplateLiteral(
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
        return (nextIndex: i + 2, line: line, col: col + 1, error: null);
      }
      if (c == '`') {
        return (nextIndex: i + 1, line: line, col: col, error: null);
      }
      i++;
    }
    return (
      nextIndex: i,
      line: line,
      col: col,
      error: '第 $startLine 行模板字符串 (`) 未闭合',
    );
  }
}
