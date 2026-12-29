import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:xpath_selector_html_parser/xpath_selector_html_parser.dart';

/// HTML selection and extraction for compound Hiker rules and JS builtins.
class HikerHtmlParser {
  /// 原生 XPath 查询支持 (支持 xpath / xpathArray / xpa)
  static dynamic xpathQuery(String html, String expression, {bool array = false}) {
    if (html.isEmpty || expression.trim().isEmpty) return array ? <String>[] : '';
    try {
      final xpathTree = HtmlXPath.html(normalizeXmlCdata(html));
      final result = xpathTree.query(expression);
      if (result.nodes.isEmpty) return array ? <String>[] : '';
      final items = result.nodes
          .map((node) => node.text?.trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      if (array) return items;
      return items.isNotEmpty ? items.first : '';
    } catch (_) {
      return array ? <String>[] : '';
    }
  }
  static final _position = RegExp(r',\s*(-?\d+|(-?\d*)\s*:\s*(-?\d*))$');
  static final _attributePrefix = RegExp(r'^Attr(?:No|Yes)?');
  static final _unsupportedScriptSyntax = RegExp(r'(^|&&)\s*(/|-)|\.js:');
  static final _jsoupPseudo = RegExp(
    r':(containsOwn|contains|matchesOwn|matches|eq|gt|lt|not)\(([^)]*)\)|:(first|last)(?![\w-])',
    caseSensitive: false,
  );
  static final _hasPseudo = RegExp(r':has\(([^()]*)\)', caseSensitive: false);
  static const _scriptAttributes = {
    'href',
    'src',
    'url',
    'value',
    'title',
    'content',
    'onclick',
    'style',
    'id',
    'class',
    'name',
    'poster',
    'alt',
  };

  // Each engine owns its documents. Neither rules nor transient responses
  // can grow the cache indefinitely.
  final _documents = <String, dom.Element>{};

  static String pd(dynamic elementOrHtml, String selector,
      [String baseUrl = '']) {
    return resolveUrl(pdfh(elementOrHtml, selector), baseUrl);
  }

  static String resolveUrl(String value, String baseUrl) {
    if (value.isEmpty) return '';
    final uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) return value;
    final base = Uri.tryParse(baseUrl.split(';').first.trim());
    if (value.startsWith('//') && (base == null || !base.hasScheme)) {
      return 'https:$value';
    }
    return base != null && base.hasScheme && uri != null
        ? base.resolveUri(uri).toString()
        : value;
  }

  static String pdfh(dynamic elementOrHtml, String selector) {
    final root = _root(elementOrHtml);
    if (root == null || selector.trim().isEmpty) return '';
    final parts = _parts(selector);
    final context = _context(root, parts.take(parts.length - 1));
    return context == null ? '' : _readField(context, parts.last);
  }

  static List<String> pdfa(dynamic elementOrHtml, String selector) {
    return selectElements(elementOrHtml, selector)
        .map((element) => element.outerHtml)
        .toList();
  }

  static List<dom.Element> selectElements(
      dynamic elementOrHtml, String selector) {
    final root = _root(elementOrHtml);
    if (root == null || selector.trim().isEmpty) return [];
    final parts = _parts(selector);
    final context = _context(root, parts.take(parts.length - 1));
    return context == null ? [] : _select(context, parts.last, first: false);
  }

  /// Returns null for syntax that the shared JS parser should still handle.
  Object? parseScript(String html, String selector, {required bool array}) {
    if (html.isEmpty || selector.trim().isEmpty) return array ? <String>[] : '';
    if (_unsupportedScriptSyntax.hasMatch(selector)) return null;

    final parts = _parts(selector);
    final field = parts.last;
    final extractsField = field.split('||').every((part) {
      final normalized = part.trim().toLowerCase();
      return const {'text', 'html', 'outerhtml'}.contains(normalized) ||
          _scriptAttributes.contains(normalized) ||
          normalized.startsWith('data-') ||
          normalized.startsWith('x-') ||
          part.trim().startsWith('Attr');
    });
    if (!array && !extractsField) return null;

    final root = _cachedRoot(html);
    if (root == null) return array ? <String>[] : '';
    if (extractsField && parts.length == 1) {
      final body = root.querySelector('body');
      final fragments = body?.children;
      final element = fragments?.length == 1 ? fragments!.first : root;
      final value = _readField(element, field);
      return array ? [value] : value;
    }
    if (!array) return pdfh(root, selector);

    var matches = [root];
    final selectors = extractsField ? parts.take(parts.length - 1) : parts;
    for (final step in selectors) {
      if (step.isEmpty) continue;
      final next = <dom.Element>{};
      for (final match in matches) {
        final children = _select(match, step, first: false);
        if (children.isEmpty && step.toLowerCase() == 'body') {
          next.add(match);
        } else {
          next.addAll(children);
        }
      }
      matches = next.toList();
      if (matches.isEmpty) break;
    }
    return matches
        .map((element) =>
            extractsField ? _readField(element, field) : element.outerHtml)
        .toList();
  }

  void clear() => _documents.clear();

  dom.Element? _cachedRoot(String html) {
    final cached = _documents.remove(html);
    final root = cached ?? _root(html);
    if (root != null && html.length <= 256 * 1024) {
      if (_documents.length == 8) _documents.remove(_documents.keys.first);
      _documents[html] = root;
    }
    return root;
  }

  static final _cdataPattern = RegExp(r'<!\[CDATA\[([\s\S]*?)\]\]>');

  /// 解包 XML/RSS 中的 `<![CDATA[...]]>` 文本块，防止 HTML5 解析器将其视作注释节点而丢失文本内容。
  static String normalizeXmlCdata(String source) {
    if (!source.contains('<![CDATA[')) return source;
    return source.replaceAllMapped(_cdataPattern, (match) {
      final inner = match.group(1) ?? '';
      return inner
          .replaceAll('&', '&amp;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;');
    });
  }

  static dom.Element? _root(dynamic source) {
    if (source is dom.Element) return source;
    return source is String
        ? html_parser.parse(normalizeXmlCdata(source)).documentElement
        : null;
  }

  static List<String> _parts(String selector) =>
      selector.split('&&').map((part) => part.trim()).toList();

  static dom.Element? _context(dom.Element root, Iterable<String> selectors) {
    var current = root;
    for (final selector in selectors) {
      if (selector.isEmpty) continue;
      final candidates = _select(current, selector, first: true);
      if (candidates.isNotEmpty) {
        current = candidates.first;
      } else if (selector.toLowerCase() != 'body') {
        return null;
      }
    }
    return current;
  }

  static List<dom.Element> _select(dom.Element root, String token,
      {required bool first}) {
    final selected = <dom.Element>[];
    for (final raw in token.split('||')) {
      final alternative = raw.trim();
      if (alternative.isEmpty) continue;
      var matches = _selectPosition(root, alternative, first);
      if (matches.isEmpty && alternative.contains('--')) {
        // Try the CSS spelling first so BEM class names remain valid.
        final segments = alternative.split('--');
        matches =
            _selectPosition(root, segments.first.trim(), first).map((element) {
          final copy = element.clone(true);
          for (final exclusion in segments.skip(1)) {
            for (final child
                in _query(copy, exclusion.trim(), false, includeSelf: false)) {
              child.remove();
            }
          }
          return copy;
        }).toList();
      }
      selected.addAll(matches);
      if (first && selected.isNotEmpty) break;
    }
    return selected;
  }

  static List<dom.Element> _selectPosition(
      dom.Element root, String selector, bool first) {
    final position = _position.firstMatch(selector);
    if (position == null) return _query(root, selector, first);

    final matches =
        _query(root, selector.substring(0, position.start).trim(), false);
    if (position.group(2) != null) {
      final start = int.tryParse(position.group(2)!) ?? 0;
      final end = int.tryParse(position.group(3)!) ?? 0;
      final from =
          (start < 0 ? matches.length + start : start).clamp(0, matches.length);
      final to =
          (end <= 0 ? matches.length + end : end).clamp(from, matches.length);
      return matches.sublist(from, to);
    }

    final index = int.tryParse(position.group(1)!);
    if (index == null) return [];
    final offset = index < 0 ? matches.length + index : index;
    return offset >= 0 && offset < matches.length ? [matches[offset]] : [];
  }

  static List<dom.Element> _query(dom.Element root, String selector, bool first,
      {bool includeSelf = true}) {
    if (selector.isEmpty) return [];
    if (_hasPseudo.hasMatch(selector)) {
      return _queryWithHas(root, selector, first, includeSelf: includeSelf);
    }
    if (_jsoupPseudo.hasMatch(selector)) {
      return _queryWithJsoupPseudos(root, selector, first, includeSelf: includeSelf);
    }
    return _queryCss(root, selector, first, includeSelf: includeSelf);
  }

  /// CSS `:has(...)`（如 `.thumbnail:has([data-spcode])`）：
  /// Dart html 的 csslib 选择器不支持 :has，先按基础选择器取候选，再按后代/子元素匹配过滤。
  static List<dom.Element> _queryWithHas(
    dom.Element root,
    String selector,
    bool first, {
    bool includeSelf = true,
  }) {
    final hasArgs = _hasPseudo
        .allMatches(selector)
        .map((m) => (m.group(1) ?? '').trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final baseCss = selector.replaceAll(_hasPseudo, '').trim();
    var candidates = _query(
      root,
      baseCss.isEmpty ? '*' : baseCss,
      false,
      includeSelf: includeSelf,
    );
    for (var arg in hasArgs) {
      var normalized = arg;
      while (normalized.startsWith('>') ||
          normalized.startsWith('+') ||
          normalized.startsWith('~')) {
        normalized = normalized.substring(1).trim();
      }
      if (normalized.isEmpty) continue;
      candidates = candidates
          .where((e) => _query(e, normalized, false, includeSelf: false).isNotEmpty)
          .toList();
    }
    return (first && candidates.length > 1) ? [candidates.first] : candidates;
  }

  static List<dom.Element> _queryWithJsoupPseudos(
    dom.Element root,
    String selector,
    bool first, {
    bool includeSelf = true,
  }) {
    final pseudos = _jsoupPseudo.allMatches(selector).toList();
    final baseCss = selector.replaceAll(_jsoupPseudo, '').trim();
    var candidates = _queryCss(
      root,
      baseCss.isEmpty ? '*' : baseCss,
      false,
      includeSelf: includeSelf,
    );
    for (final m in pseudos) {
      if (candidates.isEmpty) break;
      final name = (m.group(1) ?? m.group(3) ?? '').toLowerCase();
      final arg = (m.group(2) ?? '').trim().replaceAll(RegExp(r'''^['"]|['"]$'''), '');
      candidates = _applyJsoupPseudo(candidates, name, arg);
    }
    return (first && candidates.length > 1) ? [candidates.first] : candidates;
  }

  static List<dom.Element> _applyJsoupPseudo(
    List<dom.Element> elements,
    String name,
    String arg,
  ) {
    switch (name) {
      case 'contains':
        return elements.where((e) => e.text.contains(arg)).toList();
      case 'containsown':
        return elements.where((e) => _ownText(e).contains(arg)).toList();
      case 'matches':
        try {
          final re = RegExp(arg);
          return elements.where((e) => re.hasMatch(e.text)).toList();
        } catch (_) {
          return const [];
        }
      case 'matchesown':
        try {
          final re = RegExp(arg);
          return elements.where((e) => re.hasMatch(_ownText(e))).toList();
        } catch (_) {
          return const [];
        }
      case 'eq':
        final n = int.tryParse(arg);
        if (n == null) return const [];
        final idx = n < 0 ? elements.length + n : n;
        return (idx >= 0 && idx < elements.length) ? [elements[idx]] : const [];
      case 'gt':
        final n = int.tryParse(arg) ?? -1;
        return n + 1 < elements.length ? elements.sublist((n + 1).clamp(0, elements.length)) : const [];
      case 'lt':
        final n = int.tryParse(arg) ?? 0;
        return n > 0 ? elements.sublist(0, n.clamp(0, elements.length)) : const [];
      case 'first':
        return elements.isNotEmpty ? [elements.first] : const [];
      case 'last':
        return elements.isNotEmpty ? [elements.last] : const [];
      case 'not':
        if (arg.isEmpty) return elements;
        return elements.where((e) {
          final frag = dom.DocumentFragment()..append(e.clone(false));
          try {
            return frag.querySelector(arg) == null;
          } catch (_) {
            return true;
          }
        }).toList();
      default:
        return elements;
    }
  }

  static String _ownText(dom.Element el) =>
      el.nodes.whereType<dom.Text>().map((t) => t.text).join();

  static final _unquotedAttrSelector = RegExp(
    r'''(\[[\w:-]+\s*[~|^$*]?=\s*)([^\]"'\s]+)(\s*\])''',
  );
  static final _plainCssIdent = RegExp(r'^[A-Za-z0-9_-]+$');

  /// csslib 严格遵循 CSS 语法，`[property=og:image]` 这类未加引号且含冒号/斜杠的属性值会直接解析失败；
  /// 海阔规则普遍使用这种宽松写法，这里先自动补引号再交给 csslib。
  static String _normalizeAttributeSelectors(String selector) {
    if (!selector.contains('[')) return selector;
    return selector.replaceAllMapped(_unquotedAttrSelector, (match) {
      final value = match.group(2)!;
      if (_plainCssIdent.hasMatch(value)) return match.group(0)!;
      final escaped = value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
      return '${match.group(1)}"$escaped"${match.group(3)}';
    });
  }

  static List<dom.Element> _queryCss(dom.Element root, String selector, bool first,
      {bool includeSelf = true}) {
    if (selector.isEmpty) return [];
    final normalized = _normalizeAttributeSelectors(selector);
    try {
      final matches = first
          ? [
              if (root.querySelector(normalized) case final dom.Element child)
                child
            ]
          : root.querySelectorAll(normalized);
      if (matches.isNotEmpty || !includeSelf) return matches;

      // A rule may pass a row fragment and then select its outer tag again.
      final fragment = dom.DocumentFragment()..append(root.clone(false));
      return fragment.querySelector(normalized) != null ? [root] : [];
    } on Exception {
      return [];
    } on TypeError {
      // csslib can report malformed selectors with a failed null check.
      return [];
    } on UnimplementedError {
      return [];
    } on UnsupportedError {
      return [];
    }
  }

  static String _readField(dom.Element element, String expression) {
    for (final part in expression.split('||')) {
      final field = part.trim();
      final String value;
      switch (field.toLowerCase()) {
        case '':
        case 'text':
          value = element.text;
        case 'html':
          value = element.innerHtml;
        case 'outerhtml':
          value = element.outerHtml;
        default:
          final attr = field.replaceFirst(_attributePrefix, '');
          value = element.attributes[attr.toLowerCase()] ?? '';
      }
      if (value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }
}
