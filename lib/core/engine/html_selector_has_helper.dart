import 'package:html/dom.dart' as dom;

/// CSS `:has(...)` 平衡括号解析（支持嵌套与复合选择器、直接子代 `>`）与引号感知属性选择器规范化
class HtmlSelectorHasHelper {
  HtmlSelectorHasHelper._();

  static final _unquotedAttrSelector = RegExp(r'''(\[[\w:-]+\s*[~|^$*]?=\s*)([^\]"'\s]+)(\s*\])''');
  static final _plainCssIdent = RegExp(r'^[A-Za-z0-9_-]+$');

  static ({int start, int end, String arg})? findFirstHasPseudo(String selector) {
    final idx = selector.toLowerCase().indexOf(':has(');
    if (idx < 0) return null;
    final openIdx = idx + 4;
    var depth = 0;
    for (var i = openIdx; i < selector.length; i++) {
      final ch = selector[i];
      if (ch == '(') depth++;
      if (ch == ')') {
        depth--;
        if (depth == 0) {
          return (start: idx, end: i + 1, arg: selector.substring(openIdx + 1, i).trim());
        }
      }
    }
    return null;
  }

  static ({String head, String tail, bool directChild}) splitAfterHas(String after) {
    final trimmed = after.trimLeft();
    if (trimmed.isEmpty) return (head: '', tail: '', directChild: false);
    if (trimmed.startsWith('>')) return (head: '', tail: trimmed.substring(1).trim(), directChild: true);
    if (after.length != trimmed.length) return (head: '', tail: trimmed, directChild: false);
    var depth = 0;
    for (var i = 0; i < after.length; i++) {
      final ch = after[i];
      if (ch == '(' || ch == '[') depth++;
      if (ch == ')' || ch == ']') depth = depth > 0 ? depth - 1 : 0;
      if (depth == 0 && (ch == ' ' || ch == '>')) {
        final tail = after.substring(i).trimLeft();
        final isDirect = tail.startsWith('>');
        return (head: after.substring(0, i), tail: isDirect ? tail.substring(1).trim() : tail, directChild: isDirect);
      }
    }
    return (head: after, tail: '', directChild: false);
  }

  static bool _matchesDirectSelf(dom.Element el, String selector) {
    final frag = dom.DocumentFragment()..append(el.clone(false));
    try {
      return frag.querySelector(normalizeAttributeSelectors(selector)) != null;
    } catch (_) {
      return false;
    }
  }

  static bool matchesHasArg(
    dom.Element el,
    String arg,
    List<dom.Element> Function(dom.Element root, String sel, bool first, {bool includeSelf}) query,
  ) {
    final trimmed = arg.trim();
    if (trimmed.isEmpty) return true;
    if (trimmed.startsWith('>')) {
      final sub = trimmed.substring(1).trim();
      return el.children.any((c) => _matchesDirectSelf(c, sub));
    }
    return query(el, trimmed, false, includeSelf: false).isNotEmpty;
  }

  static List<dom.Element> queryWithHas(
    dom.Element root,
    String selector,
    bool first, {
    required bool includeSelf,
    required List<dom.Element> Function(dom.Element root, String sel, bool first, {bool includeSelf}) query,
    required List<dom.Element> Function(dom.Element root, String sel, bool first, {bool includeSelf}) queryCss,
  }) {
    final found = findFirstHasPseudo(selector);
    if (found == null) return queryCss(root, selector, first, includeSelf: includeSelf);
    final before = selector.substring(0, found.start);
    final split = splitAfterHas(selector.substring(found.end));
    final baseSel = '$before${split.head}'.trim();
    final filtered = query(root, baseSel.isEmpty ? '*' : baseSel, false, includeSelf: includeSelf)
        .where((e) => matchesHasArg(e, found.arg, query))
        .toList();
    if (split.tail.isEmpty) return (first && filtered.length > 1) ? [filtered.first] : filtered;
    final out = <dom.Element>[];
    for (final parent in filtered) {
      final matches = split.directChild
          ? parent.children.where((c) => _matchesDirectSelf(c, split.tail)).toList()
          : query(parent, split.tail, false, includeSelf: false);
      for (final m in matches) {
        if (!out.contains(m)) out.add(m);
        if (first) return [m];
      }
    }
    return out;
  }

  static String normalizeAttributeSelectors(String selector) {
    if (!selector.contains('[')) return selector;
    final out = StringBuffer();
    String? quote;
    var parenDepth = 0;
    var i = 0;
    while (i < selector.length) {
      final ch = selector[i];
      if (quote != null) {
        out.write(ch);
        if (ch == r'\' && i + 1 < selector.length) {
          out.write(selector[++i]);
        } else if (ch == quote) {
          quote = null;
        }
        i++;
        continue;
      }
      if (ch == '"' || ch == "'") { quote = ch; out.write(ch); i++; continue; }
      if (ch == '(') { parenDepth++; out.write(ch); i++; continue; }
      if (ch == ')') { parenDepth = parenDepth > 0 ? parenDepth - 1 : 0; out.write(ch); i++; continue; }
      if (ch == '[' && parenDepth == 0) {
        final close = selector.indexOf(']', i + 1);
        if (close > i) {
          final chunk = selector.substring(i, close + 1);
          out.write(chunk.replaceAllMapped(_unquotedAttrSelector, (m) {
            final value = m.group(2)!;
            if (_plainCssIdent.hasMatch(value)) return m.group(0)!;
            final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
            return '${m.group(1)}"$escaped"${m.group(3)}';
          }));
          i = close + 1;
          continue;
        }
      }
      out.write(ch);
      i++;
    }
    return out.toString();
  }
}
