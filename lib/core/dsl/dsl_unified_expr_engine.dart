import 'dsl_unified_pipes_and_when.dart';

class DslTemplateSpan {
  final int start;
  final int end;
  final String expr;
  const DslTemplateSpan(this.start, this.end, this.expr);
}

class _Tok {
  final String type; // str, num, bool, null, id, op, punc
  final dynamic value;
  const _Tok(this.type, this.value);
}

/// 统一 DSL v4 安全表达式 AST 求值器、35+ 管道滤镜、ReDoS 防护与统一条件求值器
class DslUnifiedExprEngine {
  DslUnifiedExprEngine._();

  static const Set<String> _protoKeys = {'__proto__', 'prototype', 'constructor'};
  static const int maxRegexLen = 256;
  static final RegExp _dangerousRedosRe = RegExp(
    r'\((?:[^()\\]|\\.)*[+*](?:[^()\\]|\\.)*\)[+*?{]|\((?:[^()\\]|\\.)*\|(?:[^()\\]|\\.)*\)[+*]{1,}|\.\*\.\*',
  );

  static bool isForbiddenProtoKey(String key) => _protoKeys.contains(key);

  static RegExp? compileSafeRegex(String pattern, {bool caseSensitive = true}) {
    if (pattern.isEmpty || pattern.length > maxRegexLen) return null;
    if (_dangerousRedosRe.hasMatch(pattern)) return null;
    try {
      return RegExp(pattern, caseSensitive: caseSensitive);
    } catch (_) {
      return null;
    }
  }

  /// 平衡扫描 `${...}`，正确处理引号内文本与嵌套 `{}`（例如 `\d{4}`）
  static List<DslTemplateSpan> findTemplateExpressions(String str) {
    final spans = <DslTemplateSpan>[];
    var i = 0;
    while (i < str.length) {
      if (str[i] == r'$' && i + 1 < str.length && str[i + 1] == '{') {
        final start = i;
        var j = i + 2;
        var depth = 1;
        String? quote;
        while (j < str.length && depth > 0) {
          final ch = str[j];
          if (quote != null) {
            if (ch == r'\' && j + 1 < str.length) { j += 2; continue; }
            if (ch == quote) quote = null;
          } else if (ch == "'" || ch == '"') {
            quote = ch;
          } else if (ch == '{') {
            depth++;
          } else if (ch == '}') {
            depth--;
          }
          j++;
        }
        if (depth == 0) {
          spans.add(DslTemplateSpan(start, j, str.substring(start + 2, j - 1)));
          i = j;
          continue;
        }
        break;
      }
      i++;
    }
    return spans;
  }

  /// 词法感知切分顶层单竖线管道 `|`（忽略引号与括号内部，保留 `||`）
  static List<String> splitTopLevelPipes(String expr) {
    final parts = <String>[];
    final buf = StringBuffer();
    String? quote;
    var paren = 0;
    var bracket = 0;
    for (var i = 0; i < expr.length; i++) {
      final ch = expr[i];
      if (quote != null) {
        buf.write(ch);
        if (ch == r'\' && i + 1 < expr.length) { buf.write(expr[++i]); continue; }
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') { quote = ch; buf.write(ch); continue; }
      if (ch == '(') { paren++; buf.write(ch); continue; }
      if (ch == ')') { paren = paren > 0 ? paren - 1 : 0; buf.write(ch); continue; }
      if (ch == '[') { bracket++; buf.write(ch); continue; }
      if (ch == ']') { bracket = bracket > 0 ? bracket - 1 : 0; buf.write(ch); continue; }
      if (ch == '|' && paren == 0 && bracket == 0) {
        if (i + 1 < expr.length && expr[i + 1] == '|') {
          buf.write('||');
          i++;
          continue;
        }
        final seg = buf.toString().trim();
        if (seg.isNotEmpty) parts.add(seg);
        buf.clear();
        continue;
      }
      buf.write(ch);
    }
    final last = buf.toString().trim();
    if (last.isNotEmpty) parts.add(last);
    return parts;
  }

  static List<String> splitTopLevelOr(String head) {
    final parts = <String>[];
    final buf = StringBuffer();
    String? quote;
    var paren = 0;
    var bracket = 0;
    for (var i = 0; i < head.length; i++) {
      final ch = head[i];
      if (quote != null) {
        buf.write(ch);
        if (ch == r'\' && i + 1 < head.length) { buf.write(head[++i]); continue; }
        if (ch == quote) quote = null;
        continue;
      }
      if (ch == "'" || ch == '"') { quote = ch; buf.write(ch); continue; }
      if (ch == '(') { paren++; buf.write(ch); continue; }
      if (ch == ')') { paren = paren > 0 ? paren - 1 : 0; buf.write(ch); continue; }
      if (ch == '[') { bracket++; buf.write(ch); continue; }
      if (ch == ']') { bracket = bracket > 0 ? bracket - 1 : 0; buf.write(ch); continue; }
      if (ch == '|' && i + 1 < head.length && head[i + 1] == '|' && paren == 0 && bracket == 0) {
        final seg = buf.toString().trim();
        if (seg.isNotEmpty) parts.add(seg);
        buf.clear();
        i++;
        continue;
      }
      buf.write(ch);
    }
    final last = buf.toString().trim();
    if (last.isNotEmpty) parts.add(last);
    return parts;
  }

  static List<_Tok> _tokenize(String src) {
    final tokens = <_Tok>[];
    var i = 0;
    while (i < src.length) {
      final ch = src[i];
      if (ch.trim().isEmpty) { i++; continue; }
      if (ch == "'" || ch == '"') {
        final q = ch;
        final sb = StringBuffer();
        i++;
        while (i < src.length && src[i] != q) {
          if (src[i] == r'\' && i + 1 < src.length) { sb.write(src[i + 1]); i += 2; continue; }
          sb.write(src[i++]);
        }
        i++;
        tokens.add(_Tok('str', sb.toString()));
        continue;
      }
      final two = i + 2 <= src.length ? src.substring(i, i + 2) : '';
      final three = i + 3 <= src.length ? src.substring(i, i + 3) : '';
      if (three == '===' || three == '!==') { tokens.add(_Tok('op', three)); i += 3; continue; }
      if (const {'||', '&&', '??', '==', '!=', '>=', '<='}.contains(two)) {
        tokens.add(_Tok('op', two)); i += 2; continue;
      }
      if ('?:+-*/%!<>().[]'.contains(ch)) { tokens.add(_Tok('punc', ch)); i++; continue; }
      final numM = RegExp(r'^\d+(?:\.\d+)?').firstMatch(src.substring(i));
      if (numM != null) {
        final raw = numM.group(0)!;
        tokens.add(_Tok('num', raw.contains('.') ? double.parse(raw) : int.parse(raw)));
        i += raw.length;
        continue;
      }
      final idM = RegExp(r'^[a-zA-Z_$][a-zA-Z0-9_$]*').firstMatch(src.substring(i));
      if (idM != null) {
        final w = idM.group(0)!;
        if (w == 'true' || w == 'false') {
          tokens.add(_Tok('bool', w == 'true'));
        } else if (w == 'null') {
          tokens.add(const _Tok('null', null));
        } else {
          tokens.add(_Tok('id', w));
        }
        i += w.length;
        continue;
      }
      i++;
    }
    return tokens;
  }

  static bool isEmptyFallback(dynamic v) => v == null || v == '' || v == false;

  static num _toNum(dynamic v) {
    if (v is num) return v;
    if (v is bool) return v ? 1 : 0;
    return num.tryParse(v?.toString().trim() ?? '') ?? 0;
  }

  static dynamic safeMemberRead(dynamic obj, dynamic key) {
    if (obj == null) return null;
    final k = '$key';
    if (isForbiddenProtoKey(k)) return null;
    if (obj is String && k == 'length') return obj.length;
    if (obj is List) {
      if (k == 'length') return obj.length;
      final idx = int.tryParse(k);
      if (idx != null && idx >= 0 && idx < obj.length) return obj[idx];
      return null;
    }
    if (obj is Map) return obj[k];
    return null;
  }

  static dynamic evalAstExpr(String expr, Map<String, dynamic> scope) {
    final tokens = _tokenize(expr);
    if (tokens.isEmpty) return null;
    var pos = 0;
    _Tok? peek() => pos < tokens.length ? tokens[pos] : null;
    _Tok? consume() => pos < tokens.length ? tokens[pos++] : null;
    bool match(String type, dynamic val) {
      final t = peek();
      if (t != null && t.type == type && t.value == val) { pos++; return true; }
      return false;
    }

    late dynamic Function() parseTernary;

    dynamic parsePrimary() {
      final t = peek();
      if (t == null) return null;
      if (t.type == 'str' || t.type == 'num' || t.type == 'bool' || t.type == 'null') {
        consume();
        return t.value;
      }
      if (match('punc', '(')) {
        final inner = parseTernary();
        match('punc', ')');
        return inner;
      }
      if (t.type == 'id') {
        consume();
        if (t.value == r'$') return scope;
        return safeMemberRead(scope, t.value);
      }
      consume();
      return null;
    }

    dynamic parseMember() {
      var val = parsePrimary();
      while (peek() != null) {
        if (match('punc', '.')) {
          final k = consume();
          val = k != null ? safeMemberRead(val, k.value) : null;
        } else if (match('punc', '[')) {
          final idx = parseTernary();
          match('punc', ']');
          val = safeMemberRead(val, idx);
        } else {
          break;
        }
      }
      return val;
    }

    dynamic parseUnary() {
      if (match('punc', '!')) return isEmptyFallback(parseUnary());
      if (match('punc', '-')) return -_toNum(parseUnary());
      if (match('punc', '+')) return _toNum(parseUnary());
      return parseMember();
    }

    dynamic parseMul() {
      var left = parseUnary();
      while (peek()?.type == 'punc' && const {'*', '/', '%'}.contains(peek()!.value)) {
        final op = consume()!.value as String;
        final rn = _toNum(parseUnary());
        if (op == '*') {
          left = _toNum(left) * rn;
        } else if (op == '/') {
          left = rn == 0 ? 0 : _toNum(left) / rn;
        } else {
          left = rn == 0 ? 0 : _toNum(left) % rn;
        }
      }
      return left;
    }

    dynamic parseAdd() {
      var left = parseMul();
      while (peek()?.type == 'punc' && (peek()!.value == '+' || peek()!.value == '-')) {
        final op = consume()!.value as String;
        final right = parseMul();
        if (op == '+') {
          left = (left is String || right is String)
              ? '${left ?? ''}${right ?? ''}'
              : _toNum(left) + _toNum(right);
        } else {
          left = _toNum(left) - _toNum(right);
        }
      }
      return left;
    }

    dynamic parseRel() {
      var left = parseAdd();
      while ((peek()?.type == 'punc' && (peek()!.value == '>' || peek()!.value == '<')) ||
          (peek()?.type == 'op' && (peek()!.value == '>=' || peek()!.value == '<='))) {
        final op = consume()!.value as String;
        final ln = _toNum(left);
        final rn = _toNum(parseAdd());
        if (op == '>') {
          left = ln > rn;
        } else if (op == '<') {
          left = ln < rn;
        } else if (op == '>=') {
          left = ln >= rn;
        } else {
          left = ln <= rn;
        }
      }
      return left;
    }

    dynamic parseEq() {
      var left = parseRel();
      while (peek()?.type == 'op' && const {'==', '===', '!=', '!=='}.contains(peek()!.value)) {
        final op = consume()!.value as String;
        final right = parseRel();
        final eq = (op == '===' || op == '!==')
            ? (left == right)
            : ('$left' == '$right' || left == right);
        left = (op == '==' || op == '===') ? eq : !eq;
      }
      return left;
    }

    dynamic parseAnd() {
      var left = parseEq();
      while (match('op', '&&')) {
        final right = parseEq();
        left = (!isEmptyFallback(left) && left != 0) ? right : left;
      }
      return left;
    }

    dynamic parseOr() {
      var left = parseAnd();
      while (peek()?.type == 'op' && (peek()!.value == '||' || peek()!.value == '??')) {
        final op = consume()!.value as String;
        final right = parseAnd();
        left = op == '??' ? (left ?? right) : (!isEmptyFallback(left) ? left : right);
      }
      return left;
    }

    parseTernary = () {
      final cond = parseOr();
      if (match('punc', '?')) {
        final t = parseTernary();
        match('punc', ':');
        final e = parseTernary();
        return (!isEmptyFallback(cond) && cond != 0) ? t : e;
      }
      return cond;
    };

    return parseTernary();
  }

  static dynamic applyExtendedPipe(dynamic rawValue, String pipeExpr, {String baseUrl = ''}) =>
      DslUnifiedPipesAndWhen.applyExtendedPipe(rawValue, pipeExpr, baseUrl: baseUrl);

  static bool matchesUnifiedCondition(
    dynamic rawWhen,
    Map<String, dynamic> scope,
    dynamic Function(dynamic, Map<String, dynamic>) evalFn, {
    int depth = 0,
  }) =>
      DslUnifiedPipesAndWhen.matchesUnifiedCondition(rawWhen, scope, evalFn, depth: depth);
}
