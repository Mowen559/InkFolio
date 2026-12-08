/// 词法感知的轻量海阔规则 JS 格式化与引用解析工具
class HikerJsFormatter {
  HikerJsFormatter._();

  static const Set<String> _nonBreakKeywords = {
    'else',
    'catch',
    'finally',
    'while',
  };

  /// 美化格式化海阔 JS 脚本（保留 `js:` 前缀与字符串/模板/正则字面量）
  static String formatJs(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    if (normalized.isEmpty) return '';

    var prefix = '';
    var body = normalized;
    if (body.length >= 3 && body.substring(0, 3).toLowerCase() == 'js:') {
      prefix = 'js:\n';
      body = body.substring(3).trimLeft();
    }
    if (body.isEmpty) return prefix.trimRight();

    final lines = <String>[];
    final buf = StringBuffer();
    var indent = 0;
    var parenDepth = 0;
    var prevNonSpace = '';

    void flushLine() {
      final trimmed = buf.toString().trim();
      if (trimmed.isNotEmpty) {
        lines.add('${'  ' * indent}$trimmed');
      }
      buf.clear();
    }

    var i = 0;
    while (i < body.length) {
      final ch = body[i];
      final next = i + 1 < body.length ? body[i + 1] : '';

      if (ch == '/' && next == '/') {
        final end = body.indexOf('\n', i);
        final comment = end < 0 ? body.substring(i) : body.substring(i, end);
        final cur = buf.toString().trimRight();
        buf
          ..clear()
          ..write(cur.isEmpty ? comment : '$cur $comment');
        flushLine();
        i = end < 0 ? body.length : end + 1;
        prevNonSpace = '\n';
        continue;
      }

      if (ch == '/' && next == '*') {
        final end = body.indexOf('*/', i + 2);
        final comment = end < 0 ? body.substring(i) : body.substring(i, end + 2);
        final cur = buf.toString().trimRight();
        buf
          ..clear()
          ..write(cur.isEmpty ? comment : '$cur $comment');
        if (comment.contains('\n')) flushLine();
        i = end < 0 ? body.length : end + 2;
        continue;
      }

      if (ch == '"' ||
          ch == "'" ||
          ch == '`' ||
          (ch == '/' && _canStartRegex(prevNonSpace))) {
        final end = _skipQuotedOrRegex(body, i);
        buf.write(body.substring(i, end));
        prevNonSpace = body[end - 1];
        i = end;
        continue;
      }

      if (ch == '\n') {
        if (parenDepth == 0) {
          final trimmed = buf.toString().trim();
          if (trimmed.isNotEmpty &&
              !RegExp(r'[{([,:+\-*/=<>!&|?]$').hasMatch(trimmed)) {
            flushLine();
          }
        }
        i++;
        continue;
      }

      if (ch.trim().isEmpty) {
        final cur = buf.toString();
        if (cur.isNotEmpty && !cur.endsWith(' ')) buf.write(' ');
        i++;
        continue;
      }

      if (ch == '(') {
        parenDepth++;
      } else if (ch == ')' && parenDepth > 0) {
        parenDepth--;
      }

      if (ch == '{') {
        final cur = '${buf.toString().trimRight()} {'.trimLeft();
        buf
          ..clear()
          ..write(cur);
        flushLine();
        indent++;
        prevNonSpace = '{';
        i++;
        continue;
      }

      if (ch == '}') {
        flushLine();
        if (indent > 0) indent--;
        buf.write('}');
        var peek = i + 1;
        while (peek < body.length && (body[peek] == ' ' || body[peek] == '\t')) {
          peek++;
        }
        final wordMatch = RegExp(r'^([A-Za-z_$]+)').firstMatch(body.substring(peek));
        if (wordMatch != null && _nonBreakKeywords.contains(wordMatch.group(1))) {
          buf.write(' ');
          i = peek;
        } else if (peek < body.length &&
            (body[peek] == ';' || body[peek] == ',' || body[peek] == ')')) {
          buf.write(body[peek]);
          i = peek + 1;
          if (body[peek] != ',') flushLine();
        } else {
          flushLine();
          i++;
        }
        prevNonSpace = '}';
        continue;
      }

      if (ch == ';' && parenDepth == 0) {
        final cur = buf.toString().trimRight();
        buf
          ..clear()
          ..write('$cur;');
        flushLine();
        prevNonSpace = ';';
        i++;
        continue;
      }

      buf.write(ch);
      prevNonSpace = ch;
      i++;
    }

    flushLine();
    return '$prefix${lines.join('\n')}';
  }

  /// 提取脚本内引用的子页面路径
  static List<String> extractPageRefs(String code) {
    if (code.isEmpty) return const [];
    final refs = <String>[];
    final seen = <String>{};
    void addRef(String raw) {
      final clean = raw.split('?').first.split('#').first.trim();
      if (clean.isEmpty || !seen.add(clean)) return;
      refs.add(clean);
    }

    final pagePattern = RegExp(r'hiker:\/\/page\/([A-Za-z0-9_\-.\/\u4e00-\u9fa5]+)');
    for (final m in pagePattern.allMatches(code)) {
      addRef(m.group(1) ?? '');
    }
    final reqPattern = RegExp(
      r'''\$\.require\(\s*["'](?:hiker:\/\/page\/)?([A-Za-z0-9_\-.\/\u4e00-\u9fa5]+)["']\s*\)''',
    );
    for (final m in reqPattern.allMatches(code)) {
      addRef(m.group(1) ?? '');
    }
    return refs;
  }

  /// 拆解包含 `@lazyRule=` 的动作 URL，返回 `actionCode` 与 `inputUrl`
  static ({String actionCode, String inputUrl})? extractLazyAction(String rawUrl) {
    final url = rawUrl.trim();
    const marker = '@lazyRule=';
    final idx = url.indexOf(marker);
    if (idx < 0) return null;
    final inputUrl = url.substring(0, idx);
    var actionCode = url.substring(idx + marker.length).trim();
    if (actionCode.startsWith('.js:')) {
      actionCode = 'js:\n${actionCode.substring(4)}';
    }
    return (actionCode: actionCode, inputUrl: inputUrl);
  }

  static bool _canStartRegex(String prev) =>
      prev.isEmpty || '(=,:;!?[{+-*%&|^~<>\n'.contains(prev);

  static int _skipQuotedOrRegex(String src, int start) {
    final quote = src[start];
    var i = start + 1;
    while (i < src.length) {
      final ch = src[i];
      if (ch == r'\') {
        i += 2;
        continue;
      }
      if (quote == '/' && ch == '[') {
        i++;
        while (i < src.length && src[i] != ']') {
          i += src[i] == r'\' ? 2 : 1;
        }
        i++;
        continue;
      }
      if (ch == quote) {
        i++;
        if (quote == '/') {
          while (i < src.length && RegExp(r'[gimsuvy]').hasMatch(src[i])) {
            i++;
          }
        }
        return i;
      }
      if (quote != '`' && (ch == '\n' || ch == '\r')) return i;
      i++;
    }
    return src.length;
  }
}
