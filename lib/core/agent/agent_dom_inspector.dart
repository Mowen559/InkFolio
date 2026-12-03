import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// 目标页面 DOM 精简提取结果
class DomInspectionResult {
  final String url;
  final int statusCode;
  final String title;
  final String? selector;
  final int matchedCount;
  final bool truncated;
  final bool needsManualAction;
  final String? manualActionReason;
  final String domSnippet;
  final List<Map<String, dynamic>> listCandidates;

  const DomInspectionResult({
    required this.url,
    required this.statusCode,
    required this.title,
    required this.selector,
    required this.matchedCount,
    required this.truncated,
    required this.needsManualAction,
    this.manualActionReason,
    required this.domSnippet,
    required this.listCandidates,
  });

  Map<String, dynamic> toJson() => {
        'url': url,
        'statusCode': statusCode,
        'title': title,
        if (selector != null && selector!.isNotEmpty) 'selector': selector,
        if (selector != null && selector!.isNotEmpty) 'matchedCount': matchedCount,
        'truncated': truncated,
        'needsManualAction': needsManualAction,
        if (manualActionReason != null) 'manualActionReason': manualActionReason,
        'listCandidates': listCandidates,
        'domSnippet': domSnippet,
      };
}

/// 面向海阔规则 AI 创作的纯 Dart DOM 清洗与结构提取器
class AgentDomInspector {
  static const int defaultMaxLength = 12000;
  static const int minMaxLength = 500;
  static const int maxAllowedLength = 40000;

  static const Set<String> _strippedTags = {
    'script',
    'style',
    'noscript',
    'svg',
    'canvas',
    'template',
  };

  static const Set<String> _keptAttrs = {
    'id',
    'class',
    'href',
    'src',
    'data-src',
    'data-original',
    'data-url',
    'alt',
    'title',
    'type',
    'name',
    'value',
    'action',
    'method',
    'placeholder',
    'role',
  };

  static const List<String> _challengeMarkers = [
    'cf-browser-verification',
    'cf-challenge-running',
    'challenges.cloudflare.com',
    'g-recaptcha',
    'h-captcha',
    'turnstile',
    'verify you are human',
    'just a moment...',
    '人机验证',
    '请完成安全验证',
  ];

  static DomInspectionResult inspectHtml({
    required String html,
    required String url,
    int statusCode = 200,
    String? selector,
    int maxLength = defaultMaxLength,
  }) {
    final safeMax = maxLength.clamp(minMaxLength, maxAllowedLength);
    final doc = html_parser.parse(html);
    final title = (doc.querySelector('title')?.text ?? '').trim();

    final lower = html.toLowerCase();
    final challengeHit = _detectManualActionReason(
      lowerHtml: lower,
      title: title.toLowerCase(),
      statusCode: statusCode,
    );

    _sanitizeTree(doc.documentElement);

    final trimmedSelector = selector?.trim();
    var matchedCount = 0;
    String rawOutput;

    if (trimmedSelector != null && trimmedSelector.isNotEmpty) {
      final matches = _safeQuerySelectorAll(doc, trimmedSelector);
      matchedCount = matches.length;
      if (matches.isEmpty) {
        rawOutput = '';
      } else {
        rawOutput = matches.take(20).map((e) => e.outerHtml).join('\n');
      }
    } else {
      final root = doc.body ?? doc.documentElement;
      rawOutput = root?.outerHtml ?? '';
    }

    final normalized = _compactWhitespace(rawOutput);
    final truncated = normalized.length > safeMax;
    final snippet = truncated ? '${normalized.substring(0, safeMax)}\n<!-- truncated -->' : normalized;

    return DomInspectionResult(
      url: url,
      statusCode: statusCode,
      title: title,
      selector: trimmedSelector,
      matchedCount: matchedCount,
      truncated: truncated,
      needsManualAction: challengeHit != null,
      manualActionReason: challengeHit,
      domSnippet: snippet,
      listCandidates: _collectListCandidates(doc),
    );
  }

  static String? _detectManualActionReason({
    required String lowerHtml,
    required String title,
    required int statusCode,
  }) {
    if (statusCode == 401) {
      return '目标站点返回 401 未登录，需用户在可见网页中手动完成登录';
    }
    for (final marker in _challengeMarkers) {
      if (lowerHtml.contains(marker) || title.contains(marker)) {
        return '检测到人机验证或反爬挑战（$marker），请用户在可见网页中手动完成后重试';
      }
    }
    if (statusCode == 403 && lowerHtml.length < 4000) {
      return '目标站点返回 403 拦截页面，需用户在可见网页中确认访问状态';
    }
    return null;
  }

  static List<dom.Element> _safeQuerySelectorAll(dom.Document doc, String selector) {
    try {
      return doc.querySelectorAll(selector);
    } catch (_) {
      return const [];
    }
  }

  static void _sanitizeTree(dom.Node? node) {
    if (node == null) return;
    final children = List<dom.Node>.from(node.nodes);
    for (final child in children) {
      if (child is dom.Comment) {
        child.remove();
        continue;
      }
      if (child is dom.Element) {
        final tag = child.localName?.toLowerCase() ?? '';
        if (_strippedTags.contains(tag)) {
          child.remove();
          continue;
        }
        final attrsToRemove = <Object>[];
        for (final key in child.attributes.keys) {
          final name = key.toString().toLowerCase();
          if (!_keptAttrs.contains(name)) {
            attrsToRemove.add(key);
          }
        }
        for (final key in attrsToRemove) {
          child.attributes.remove(key);
        }
        _sanitizeTree(child);
      }
    }
  }

  static List<Map<String, dynamic>> _collectListCandidates(dom.Document doc) {
    final counts = <String, int>{};
    final elements = doc.body?.querySelectorAll('li, article, div, tr, dd') ?? const <dom.Element>[];
    for (final el in elements) {
      final cls = el.classes.where((c) => c.trim().isNotEmpty).take(2).join('.');
      if (cls.isEmpty) continue;
      final tag = el.localName ?? 'div';
      final key = '$tag.$cls';
      counts[key] = (counts[key] ?? 0) + 1;
    }

    final sorted = counts.entries.where((e) => e.value >= 3).toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return sorted
        .take(8)
        .map((e) => {'selector': e.key, 'count': e.value})
        .toList();
  }

  static String _compactWhitespace(String input) {
    return input
        .replaceAll(RegExp(r'\r\n?'), '\n')
        .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
        .replaceAll(RegExp(r'\n{2,}'), '\n')
        .trim();
  }
}
