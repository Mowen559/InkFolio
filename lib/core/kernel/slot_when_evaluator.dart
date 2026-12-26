/// 插槽 `when` 条件表达式轻量递归下降求值器
///
/// 支持：引号字符串（内部可含 `&&`/`||`/括号）、括号分组 `(...)`、
/// 逻辑 `!` / `&&` / `||`、比较 `==` / `!=` / `>` / `>=` / `<` / `<=`、
/// 布尔/数值字面量与点分路径 `a.b.c`。
class SlotWhenEvaluator {
  SlotWhenEvaluator._(this._tokens, this._ctx);

  final List<_WhenToken> _tokens;
  final Map<String, dynamic> _ctx;
  int _pos = 0;

  static bool evaluate(String? expr, Map<String, dynamic> ctx) {
    if (expr == null) return true;
    var clean = expr.trim();
    if (clean.isEmpty) return true;
    if (clean.startsWith(r'${') && clean.endsWith('}') && clean.length >= 4) {
      clean = clean.substring(2, clean.length - 1).trim();
    }
    if (clean.isEmpty) return true;
    final tokens = _tokenize(clean);
    if (tokens == null) return false;
    final evaluator = SlotWhenEvaluator._(tokens, ctx);
    final result = evaluator._parseOr();
    if (evaluator._pos != evaluator._tokens.length) return false;
    return result;
  }

  static List<_WhenToken>? _tokenize(String input) {
    final out = <_WhenToken>[];
    var i = 0;
    while (i < input.length) {
      final ch = input[i];
      if (ch.trim().isEmpty) {
        i++;
        continue;
      }
      if (ch == '(' || ch == ')') {
        out.add(_WhenToken(_TokenKind.paren, ch));
        i++;
        continue;
      }
      final two = i + 1 < input.length ? input.substring(i, i + 2) : '';
      if (two == '||' || two == '&&' || two == '==' || two == '!=' || two == '>=' || two == '<=') {
        out.add(_WhenToken(_TokenKind.op, two));
        i += 2;
        continue;
      }
      if (ch == '!' || ch == '>' || ch == '<') {
        out.add(_WhenToken(_TokenKind.op, ch));
        i++;
        continue;
      }
      if (ch == "'" || ch == '"') {
        final quote = ch;
        final sb = StringBuffer();
        i++;
        var closed = false;
        while (i < input.length) {
          final c = input[i++];
          if (c == r'\' && i < input.length) {
            sb.write(input[i++]);
          } else if (c == quote) {
            closed = true;
            break;
          } else {
            sb.write(c);
          }
        }
        if (!closed) return null;
        out.add(_WhenToken(_TokenKind.string, sb.toString()));
        continue;
      }
      final start = i;
      while (i < input.length && _isIdentOrNumberChar(input[i])) {
        i++;
      }
      if (start == i) return null;
      out.add(_WhenToken(_TokenKind.atom, input.substring(start, i)));
    }
    return out;
  }

  static bool _isIdentOrNumberChar(String ch) {
    final code = ch.codeUnitAt(0);
    return (code >= 48 && code <= 57) ||
        (code >= 65 && code <= 90) ||
        (code >= 97 && code <= 122) ||
        ch == '_' ||
        ch == '.' ||
        ch == '-';
  }

  _WhenToken? get _peek => _pos < _tokens.length ? _tokens[_pos] : null;
  _WhenToken _take() => _tokens[_pos++];

  bool _parseOr() {
    var left = _parseAnd();
    while (_peek?.kind == _TokenKind.op && _peek?.value == '||') {
      _take();
      final right = _parseAnd();
      left = left || right;
    }
    return left;
  }

  bool _parseAnd() {
    var left = _parseUnary();
    while (_peek?.kind == _TokenKind.op && _peek?.value == '&&') {
      _take();
      final right = _parseUnary();
      left = left && right;
    }
    return left;
  }

  bool _parseUnary() {
    if (_peek?.kind == _TokenKind.op && _peek?.value == '!') {
      _take();
      return !_parseUnary();
    }
    if (_peek?.kind == _TokenKind.paren && _peek?.value == '(') {
      _take();
      final value = _parseOr();
      if (_peek?.kind != _TokenKind.paren || _peek?.value != ')') {
        _pos = _tokens.length + 1;
        return false;
      }
      _take();
      return value;
    }
    final lhs = _parseValue();
    final op = _peek;
    if (op != null &&
        op.kind == _TokenKind.op &&
        const {'==', '!=', '>', '>=', '<', '<='}.contains(op.value)) {
      _take();
      final rhs = _parseValue();
      return _compare(lhs, op.value, rhs);
    }
    return lhs == true;
  }

  dynamic _parseValue() {
    final tok = _peek;
    if (tok == null) {
      _pos = _tokens.length + 1;
      return null;
    }
    _take();
    if (tok.kind == _TokenKind.string) return tok.value;
    if (tok.kind != _TokenKind.atom) {
      _pos = _tokens.length + 1;
      return null;
    }
    if (tok.value == 'true') return true;
    if (tok.value == 'false') return false;
    if (tok.value == 'null') return null;
    final numVal = num.tryParse(tok.value);
    if (numVal != null) return numVal;
    dynamic cur = _ctx;
    for (final seg in tok.value.split('.')) {
      if (cur is Map) {
        cur = cur[seg];
      } else {
        return null;
      }
    }
    return cur;
  }

  static bool _compare(dynamic lhs, String op, dynamic rhs) {
    if (op == '==') return _equals(lhs, rhs);
    if (op == '!=') return !_equals(lhs, rhs);
    final ln = lhs is num ? lhs : num.tryParse('$lhs');
    final rn = rhs is num ? rhs : num.tryParse('$rhs');
    if (ln == null || rn == null) return false;
    return switch (op) {
      '>' => ln > rn,
      '>=' => ln >= rn,
      '<' => ln < rn,
      '<=' => ln <= rn,
      _ => false,
    };
  }

  static bool _equals(dynamic lhs, dynamic rhs) {
    if (lhs == null || rhs == null) return lhs == rhs;
    if (lhs is num && rhs is num) return lhs == rhs;
    return '$lhs' == '$rhs';
  }
}

enum _TokenKind { paren, op, string, atom }

class _WhenToken {
  const _WhenToken(this.kind, this.value);
  final _TokenKind kind;
  final String value;
}
