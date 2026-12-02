/// 词法化 HTML 片段（区分纯文本与标签结构，防属性内引号/`>`截断）
class HikerHtmlToken {
  final bool isTag;
  final String raw;
  final bool isClosing;
  final String tagName;
  final String rawAttrs;

  const HikerHtmlToken.text(this.raw)
      : isTag = false,
        isClosing = false,
        tagName = '',
        rawAttrs = '';

  const HikerHtmlToken.tag({
    required this.raw,
    required this.isClosing,
    required this.tagName,
    required this.rawAttrs,
  }) : isTag = true;
}

/// 海阔富文本线性 HTML 词法扫描器（O(N) 扫描，隔离 `<a href=...>` 内联脚本中的引号与 `>`）
class HikerRichHtmlTokenizer {
  HikerRichHtmlTokenizer._();

  static final RegExp _tagNameStartReg = RegExp(r'^[a-zA-Z][a-zA-Z0-9]*$');
  static final RegExp _hrefStartReg = RegExp(r'\bhref\s*=\s*', caseSensitive: false);
  static final RegExp _closeAnchorReg = RegExp(r'<\s*/\s*a\s*>', caseSensitive: false);
  static final RegExp _inlineHtmlOpenerReg = RegExp(r'<[a-zA-Z/]');

  static bool _isAsciiLetter(int code) =>
      (code >= 65 && code <= 90) || (code >= 97 && code <= 122);

  static bool _isAsciiAlnum(int code) =>
      _isAsciiLetter(code) || (code >= 48 && code <= 57);

  static bool _isWhitespace(int code) =>
      code == 32 || code == 9 || code == 10 || code == 13;

  /// 将含 HTML 的海阔富文本拆分为纯文本与标签词法流
  static List<HikerHtmlToken> tokenize(String input) {
    if (input.isEmpty || !input.contains('<') || !input.contains('>')) {
      return [HikerHtmlToken.text(input)];
    }

    final tokens = <HikerHtmlToken>[];
    final len = input.length;
    int i = 0;
    int textStart = 0;

    void flushText(int end) {
      if (end > textStart) {
        tokens.add(HikerHtmlToken.text(input.substring(textStart, end)));
      }
    }

    while (i < len) {
      final lt = input.indexOf('<', i);
      if (lt == -1) break;

      if (lt + 1 >= len) {
        i = lt + 1;
        continue;
      }

      final isClosing = input[lt + 1] == '/';
      int nameStart = isClosing ? lt + 2 : lt + 1;
      if (nameStart >= len || !_isAsciiLetter(input.codeUnitAt(nameStart))) {
        i = lt + 1;
        continue;
      }

      int nameEnd = nameStart + 1;
      while (nameEnd < len && _isAsciiAlnum(input.codeUnitAt(nameEnd))) {
        nameEnd++;
      }

      if (nameEnd >= len) {
        i = lt + 1;
        continue;
      }

      final nextCode = input.codeUnitAt(nameEnd);
      if (nextCode != 62 && nextCode != 47 && !_isWhitespace(nextCode)) {
        i = lt + 1;
        continue;
      }

      final tagName = input.substring(nameStart, nameEnd).toLowerCase();
      if (!_tagNameStartReg.hasMatch(tagName)) {
        i = lt + 1;
        continue;
      }

      int gt = -1;
      if (!isClosing && tagName == 'a') {
        final closeMatch = _closeAnchorReg.firstMatch(input.substring(nameEnd));
        if (closeMatch != null) {
          final closeAnchorIdx = nameEnd + closeMatch.start;
          gt = _findAnchorOpenTagEnd(input, nameEnd, closeAnchorIdx);
        }
      }
      gt = gt != -1 ? gt : _findSimpleTagEnd(input, nameEnd);

      if (gt == -1) {
        i = lt + 1;
        continue;
      }

      flushText(lt);
      tokens.add(HikerHtmlToken.tag(
        raw: input.substring(lt, gt + 1),
        isClosing: isClosing,
        tagName: tagName,
        rawAttrs: input.substring(nameEnd, gt),
      ));
      i = gt + 1;
      textStart = i;
    }

    flushText(len);
    return tokens;
  }

  static int _findSimpleTagEnd(String input, int start, {int? maxEnd}) {
    final end = maxEnd ?? input.length;
    String? quote;
    bool escaped = false;
    for (int p = start; p < end; p++) {
      final ch = input[p];
      if (quote != null) {
        if (escaped) {
          escaped = false;
        } else if (ch == '\\') {
          escaped = true;
        } else if (ch == quote) {
          quote = null;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        quote = ch;
      } else if (ch == '>') {
        return p;
      }
    }
    return -1;
  }

  static int _findAnchorOpenTagEnd(String input, int attrsStart, int closeAnchorIdx) {
    final slice = input.substring(attrsStart, closeAnchorIdx);
    final hrefMatch = _hrefStartReg.firstMatch(slice);
    if (hrefMatch == null) {
      return _findSimpleTagEnd(input, attrsStart, maxEnd: closeAnchorIdx);
    }

    final valStart = attrsStart + hrefMatch.end;
    if (valStart >= closeAnchorIdx) return -1;

    final firstChar = input[valStart];
    if (firstChar != '"' && firstChar != "'") {
      return _findSimpleTagEnd(input, attrsStart, maxEnd: closeAnchorIdx);
    }

    final quote = firstChar;
    final bodyStart = valStart + 1;
    final bodySlice = input.substring(bodyStart, closeAnchorIdx);
    final isJsAction = bodySlice.contains('@rule=') ||
        bodySlice.contains('@lazyRule') ||
        bodySlice.contains('.js:') ||
        bodySlice.contains('js:') ||
        bodySlice.contains('hiker://');

    if (!isJsAction) {
      return _findSimpleTagEnd(input, attrsStart, maxEnd: closeAnchorIdx);
    }

    bool escaped = false;
    String? otherQuote;
    int parenDepth = 0;
    int braceDepth = 0;
    int bracketDepth = 0;
    int lastCleanQuoteGt = -1;

    for (int p = bodyStart; p < closeAnchorIdx; p++) {
      final ch = input[p];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == '\\') {
        escaped = true;
        continue;
      }
      if (otherQuote != null) {
        if (ch == otherQuote) otherQuote = null;
        continue;
      }
      if (ch == quote) {
        int probe = p + 1;
        while (probe < closeAnchorIdx && _isWhitespace(input.codeUnitAt(probe))) {
          probe++;
        }
        final nextIsGt = probe < closeAnchorIdx && input[probe] == '>';
        if (parenDepth == 0 && braceDepth == 0 && bracketDepth == 0) {
          if (nextIsGt) return probe;
          final after = _findSimpleTagEnd(input, p + 1, maxEnd: closeAnchorIdx);
          if (after != -1) return after;
        } else if (nextIsGt) {
          final trailing = input.substring(probe + 1, closeAnchorIdx);
          if (!_inlineHtmlOpenerReg.hasMatch(trailing)) {
            lastCleanQuoteGt = probe;
          }
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        otherQuote = ch;
      } else if (ch == '(') {
        parenDepth++;
      } else if (ch == ')' && parenDepth > 0) {
        parenDepth--;
      } else if (ch == '{') {
        braceDepth++;
      } else if (ch == '}' && braceDepth > 0) {
        braceDepth--;
      } else if (ch == '[') {
        bracketDepth++;
      } else if (ch == ']' && bracketDepth > 0) {
        bracketDepth--;
      }
    }

    if (lastCleanQuoteGt != -1) return lastCleanQuoteGt;
    final lastGt = input.lastIndexOf('>', closeAnchorIdx - 1);
    return lastGt >= attrsStart ? lastGt : -1;
  }

  /// 安全提取 `<a>` 属性串中的 `href` 载荷（兼容内联 JS 中的引号与 HTML 实体）
  static String? extractHref(String rawAttrs) {
    final m = _hrefStartReg.firstMatch(rawAttrs);
    if (m == null) return null;
    final valStart = m.end;
    if (valStart >= rawAttrs.length) return null;

    String rawHref;
    final first = rawAttrs[valStart];
    if (first == '"' || first == "'") {
      final closeIdx = _findClosingHrefQuote(rawAttrs, valStart + 1, first);
      rawHref = closeIdx != -1
          ? rawAttrs.substring(valStart + 1, closeIdx)
          : rawAttrs.substring(valStart + 1);
    } else {
      int end = valStart;
      while (end < rawAttrs.length && !_isWhitespace(rawAttrs.codeUnitAt(end))) {
        end++;
      }
      rawHref = rawAttrs.substring(valStart, end);
    }

    return rawHref
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }

  static int _findClosingHrefQuote(String rawAttrs, int bodyStart, String quote) {
    final rest = rawAttrs.substring(bodyStart);
    final isJsAction = rest.contains('@rule=') ||
        rest.contains('@lazyRule') ||
        rest.contains('.js:') ||
        rest.contains('js:') ||
        rest.contains('hiker://');
    if (!isJsAction) {
      return rawAttrs.indexOf(quote, bodyStart);
    }

    bool escaped = false;
    String? otherQuote;
    int parenDepth = 0;
    int braceDepth = 0;
    int bracketDepth = 0;
    for (int p = bodyStart; p < rawAttrs.length; p++) {
      final ch = rawAttrs[p];
      if (escaped) {
        escaped = false;
        continue;
      }
      if (ch == '\\') {
        escaped = true;
        continue;
      }
      if (otherQuote != null) {
        if (ch == otherQuote) otherQuote = null;
        continue;
      }
      if (ch == quote) {
        if (parenDepth == 0 && braceDepth == 0 && bracketDepth == 0) {
          return p;
        }
        continue;
      }
      if (ch == '"' || ch == "'") {
        otherQuote = ch;
      } else if (ch == '(') {
        parenDepth++;
      } else if (ch == ')' && parenDepth > 0) {
        parenDepth--;
      } else if (ch == '{') {
        braceDepth++;
      } else if (ch == '}' && braceDepth > 0) {
        braceDepth--;
      } else if (ch == '[') {
        bracketDepth++;
      } else if (ch == ']' && bracketDepth > 0) {
        bracketDepth--;
      }
    }
    return rawAttrs.lastIndexOf(quote);
  }
}
