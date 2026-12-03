import 'js_code_lexical_scanner.dart';

/// 海阔 Rhino 遗留语法按需修复器
///
/// 专职处理现代 JS 引擎（QuickJS / JSC / V8）不兼容的 Rhino 语法：
/// 1. `if (...) let x = ...` / `else let x = ...` 单语句词法声明；
/// 2. 同一块级作用域内重复 `let` / `const` 声明；
/// 3. 非严格模式下 `eval("let|const x = ...")` 变量泄漏。
class JsLegacySyntaxRepairer {
  JsLegacySyntaxRepairer._();

  static final RegExp _evalLexicalRe = RegExp(
    r'''\beval\s*\(\s*(['"])(\s*)(?:let|const)(\s+[A-Za-z_$\u0080-\uffff][A-Za-z0-9_$\u0080-\uffff]*\s*=)''',
  );

  /// 一键执行适用于沙箱预处理的 Rhino 语法兼容修复
  static String repairBeforeEval(String source) {
    if (source.trim().isEmpty) return source;
    var out = repairDirectEvalBindings(source);
    if (_needsConditionalLetCheck(out)) {
      out = repairSingleStatementLet(out);
    }
    if (_needsDuplicateDeclCheck(out)) {
      out = repairDuplicateBlockDeclarations(out);
    }
    return out;
  }

  static bool _needsConditionalLetCheck(String src) =>
      src.contains('let ') && (src.contains('if') || src.contains('else'));

  static bool _needsDuplicateDeclCheck(String src) =>
      src.contains('let ') || src.contains('const ');

  /// 修复非严格模式下 direct eval("let|const x = ...") 词法作用域泄漏（跳过注释与字符串字面量外误判）
  static String repairDirectEvalBindings(String source) {
    if (!_evalLexicalRe.hasMatch(source)) return source;
    final trimmed = source.trimLeft();
    if (trimmed.startsWith("'use strict'") || trimmed.startsWith('"use strict"')) {
      return source;
    }
    final tokens = _tokenize(source);
    final edits = <_Span>[];
    for (var i = 0; i + 3 < tokens.length; i++) {
      final tok = tokens[i];
      if (!tok.isIdent || tok.value != 'eval') continue;
      if (tokens[i + 1].value != '(' || tokens[i + 2].value != 'lit') continue;
      final litSpan = tokens[i + 2];
      final rawLit = source.substring(litSpan.start, litSpan.end);
      final m = RegExp(r'''^(['"])(\s*)(let|const)(\s+[A-Za-z_$\u0080-\uffff][A-Za-z0-9_$\u0080-\uffff]*\s*=)''').firstMatch(rawLit);
      if (m != null) {
        final kwStart = litSpan.start + m[1]!.length + m[2]!.length;
        edits.add(_Span(kwStart, kwStart + m[3]!.length));
      }
    }
    if (edits.isEmpty) return source;
    final sb = StringBuffer();
    var cursor = 0;
    for (final span in edits) {
      sb.write(source.substring(cursor, span.start));
      sb.write('var');
      cursor = span.end;
    }
    sb.write(source.substring(cursor));
    return sb.toString();
  }

  /// 修复 `if (...) let x = ...` 与 `else let x = ...` 单语句词法声明
  static String repairSingleStatementLet(String source) {
    final tokens = _tokenize(source);
    final edits = <int>[];
    for (var i = 1; i < tokens.length - 1; i++) {
      final tok = tokens[i];
      if (!tok.isIdent || tok.value != 'let') continue;
      if (!tokens[i + 1].isIdent) continue;
      final prev = tokens[i - 1];
      var isConditional = prev.isIdent && prev.value == 'else';
      if (!isConditional && prev.value == ')') {
        var depth = 1;
        var j = i - 2;
        for (; j >= 0 && depth > 0; j--) {
          if (tokens[j].value == ')') depth++;
          if (tokens[j].value == '(') depth--;
        }
        isConditional = j >= 0 && tokens[j].isIdent && tokens[j].value == 'if';
      }
      if (isConditional) edits.add(tok.start);
    }
    if (edits.isEmpty) return source;
    final sb = StringBuffer();
    var cursor = 0;
    for (final at in edits) {
      sb.write(source.substring(cursor, at));
      sb.write('var');
      cursor = at + 3;
    }
    sb.write(source.substring(cursor));
    return sb.toString();
  }

  /// 修复同块作用域内重复的 `let`/`const` 声明（带初始化赋值时剥离声明关键字）
  static String repairDuplicateBlockDeclarations(String source) {
    final tokens = _tokenize(source);
    final scopes = <Set<String>>[<String>{}];
    final removals = <_Span>[];

    for (var i = 0; i < tokens.length; i++) {
      final tok = tokens[i];
      if (tok.value == '{') {
        scopes.add(<String>{});
        continue;
      }
      if (tok.value == '}') {
        if (scopes.length > 1) scopes.removeLast();
        continue;
      }
      if (tok.isIdent && (tok.value == 'let' || tok.value == 'const')) {
        if (i + 1 >= tokens.length || !tokens[i + 1].isIdent) continue;
        final name = tokens[i + 1].value;
        final current = scopes.last;
        if (current.contains(name) && i + 2 < tokens.length && tokens[i + 2].value == '=') {
          removals.add(_Span(tok.start, tok.end));
        } else {
          current.add(name);
        }
      }
    }
    if (removals.isEmpty) return source;
    final sb = StringBuffer();
    var cursor = 0;
    for (final span in removals) {
      sb.write(source.substring(cursor, span.start));
      sb.write(' ' * (span.end - span.start));
      cursor = span.end;
    }
    sb.write(source.substring(cursor));
    return sb.toString();
  }

  static List<_Token> _tokenize(String src) {
    final tokens = <_Token>[];
    final len = src.length;
    var i = 0;
    var prev = '';
    while (i < len) {
      final ch = src.codeUnitAt(i);
      if (JsCodeLexicalScanner.isWhitespace(ch)) {
        i++;
        continue;
      }
      final skipped = JsCodeLexicalScanner.skipLiteralOrComment(src, i, prev);
      if (skipped > i) {
        final isComment = ch == 47 && i + 1 < len && (src.codeUnitAt(i + 1) == 47 || src.codeUnitAt(i + 1) == 42);
        if (!isComment) {
          tokens.add(_Token(false, 'lit', i, skipped));
          prev = 'lit';
        }
        i = skipped;
        continue;
      }
      if (JsCodeLexicalScanner.isIdentStart(ch)) {
        final start = i;
        i++;
        while (i < len && JsCodeLexicalScanner.isIdentPart(src.codeUnitAt(i))) {
          i++;
        }
        final word = src.substring(start, i);
        tokens.add(_Token(true, word, start, i));
        prev = word;
        continue;
      }
      final chStr = src[i];
      tokens.add(_Token(false, chStr, i, i + 1));
      prev = chStr;
      i++;
    }
    return tokens;
  }
}

class _Token {
  final bool isIdent;
  final String value;
  final int start;
  final int end;
  const _Token(this.isIdent, this.value, this.start, this.end);
}

class _Span {
  final int start;
  final int end;
  const _Span(this.start, this.end);
}
