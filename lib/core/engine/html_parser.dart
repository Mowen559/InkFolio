import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart' as dom;

/// 海阔视界 HTML 解析器引擎 (原生支撑 pdfh, pdfa, pd 语法)
class HikerHtmlParser {
  /// pd: 获取属性并解析相对 URL
  static String pd(dynamic elementOrHtml, String selector, [String baseUrl = '']) {
    final raw = pdfh(elementOrHtml, selector);
    if (raw.isEmpty) return '';
    if (raw.startsWith('http://') || raw.startsWith('https://') || raw.startsWith('hiker://')) {
      return raw;
    }
    if (raw.startsWith('//')) {
      return 'https:$raw';
    }
    if (baseUrl.isNotEmpty) {
      final cleanBase = baseUrl.split(';')[0].trim();
      final uri = Uri.tryParse(cleanBase);
      if (uri != null) {
        return uri.resolve(raw).toString();
      }
    }
    return raw;
  }

  /// pdfh: 解析单一元素的文本或属性 (支持 && 语法，如 "a&&href" 或 "img&&src")
  static String pdfh(dynamic elementOrHtml, String selector) {
    if (elementOrHtml == null || selector.isEmpty) return '';

    dom.Element? targetElement;
    if (elementOrHtml is dom.Element) {
      targetElement = elementOrHtml;
    } else if (elementOrHtml is String) {
      final doc = html_parser.parse(elementOrHtml);
      targetElement = doc.documentElement ?? doc.body;
    }

    if (targetElement == null) return '';

    final parts = selector.split('&&');
    dom.Element? current = targetElement;

    // 前面部分作为 CSS 选择器定位元素
    for (int i = 0; i < parts.length - 1; i++) {
      final query = parts[i].trim();
      if (query.isNotEmpty) {
        if (query.toLowerCase() == 'body' && current?.localName?.toLowerCase() == 'body') {
          continue;
        }
        final next = current?.querySelector(query);
        if (next == null && query.toLowerCase() == 'body') {
          continue; // 容错：局部片段无独立 body 标签，自动将当前容器作为上下文继续匹配
        }
        current = next;
        if (current == null) return '';
      }
    }

    final lastPart = parts.last.trim();
    if (lastPart.isEmpty) return current?.text.trim() ?? '';

    // 解析最后的提取字段 (Text / Html / 属性名)
    if (lastPart.toLowerCase() == 'text') {
      return current?.text.trim() ?? '';
    } else if (lastPart.toLowerCase() == 'html') {
      return current?.innerHtml.trim() ?? '';
    } else {
      // 提取属性 (href, src, title, data-original 等)
      return current?.attributes[lastPart]?.trim() ?? '';
    }
  }

  /// pdfa: 解析元素列表并返回各子元素 HTML 字符串数组
  static List<String> pdfa(dynamic elementOrHtml, String selector) {
    if (elementOrHtml == null || selector.isEmpty) return [];

    dom.Element? targetElement;
    if (elementOrHtml is dom.Element) {
      targetElement = elementOrHtml;
    } else if (elementOrHtml is String) {
      final doc = html_parser.parse(elementOrHtml);
      targetElement = doc.documentElement ?? doc.body;
    }

    if (targetElement == null) return [];

    final parts = selector.split('&&');
    dom.Element? current = targetElement;

    for (int i = 0; i < parts.length - 1; i++) {
      final query = parts[i].trim();
      if (query.isNotEmpty) {
        if (query.toLowerCase() == 'body' && current?.localName?.toLowerCase() == 'body') {
          continue;
        }
        final next = current?.querySelector(query);
        if (next == null && query.toLowerCase() == 'body') {
          continue; // 容错：局部片段无独立 body 标签，自动将当前容器作为上下文继续匹配
        }
        current = next;
        if (current == null) return [];
      }
    }

    final query = parts.last.trim();
    final elements = current?.querySelectorAll(query) ?? [];
    return elements.map((e) => e.outerHtml).toList();
  }
}
