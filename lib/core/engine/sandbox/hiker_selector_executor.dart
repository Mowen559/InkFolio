import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../network/http_client.dart';
import '../../util/hiker_url_resolver.dart';
import '../html_parser.dart';

/// 海阔视界复合选择器规则执行引擎 (HikerSelectorExecutor)
///
/// 专职负责：
/// 1. 判断规则代码是否为 CSS 复合选择器（格式：列表;标题;图片;描述;链接[;展现样式]）；
/// 2. DOM 元素提取、过滤、!排除词与 .js: 行内动态求值转换；
/// 3. 网络回退与默认分类容错自愈。
class HikerSelectorExecutor {
  final HikerRule rule;
  final String preloadedHtml;
  final String preloadedUrl;
  final JavascriptRuntime jsRuntime;

  HikerSelectorExecutor({
    required this.rule,
    required this.preloadedHtml,
    required this.preloadedUrl,
    required this.jsRuntime,
  });

  /// 判断是否为海阔复合 CSS 选择器规则 (如: ".contentSec&&.radio;span&&Text;img&&src;.descRadio&&Text!正在直播：;a&&href.js:...")
  static bool isSelectorRule(String code) {
    final c = code.trim();
    if (c.isEmpty ||
        c.startsWith('js:') ||
        c.startsWith('.js:') ||
        c.startsWith('*js:') ||
        c.startsWith('#js:') ||
        !c.contains(';')) {
      return false;
    }

    final firstSemicolonIdx = c.indexOf(';');
    final firstPart = c.substring(0, firstSemicolonIdx).trim();

    if (hasJsStatementFeatures(firstPart) || !isValidListSelector(firstPart)) {
      return false;
    }

    final remaining = c.substring(firstSemicolonIdx + 1).trim();
    final secondSemicolonIdx = remaining.indexOf(';');
    final secondPart = (secondSemicolonIdx != -1 ? remaining.substring(0, secondSemicolonIdx) : remaining).trim();

    if (hasJsStatementFeatures(secondPart)) {
      return false;
    }

    return true;
  }

  /// 判定代码片段是否包含明显的 JavaScript 语句特征
  static bool hasJsStatementFeatures(String snippet) {
    final s = snippet.trim();
    if (s.isEmpty) return false;
    final lower = s.toLowerCase();

    const jsKeywords = [
      'var ', 'let ', 'const ', 'function', 'return ', 'if (', 'if(',
      'for (', 'for(', 'while (', 'while(', 'switch (', 'switch(',
      'try {', 'try{', 'catch (', 'catch(', 'throw ', 'd.push', 'dd.push',
      'list.push', 'items.push', 'setresult', 'sethomeresult', 'setsearchresult',
      'putmyvar', 'getmyvar', 'getitem', 'setitem', 'eval(', '=>',
    ];

    for (final kw in jsKeywords) {
      if (lower.contains(kw)) return true;
    }

    if (s.contains('=') && !RegExp(r'\[[^\]]*=[^\]]*\]').hasMatch(s)) {
      return true;
    }

    return false;
  }

  /// 判定第一段是否符合海阔列表选择器形态
  static bool isValidListSelector(String selector) {
    final s = selector.trim();
    if (s.isEmpty) return false;
    if (s.contains('&&')) return true;
    if (s.startsWith('.') || s.startsWith('#') || s.startsWith('*')) return true;

    final tagMatch = RegExp(
      r'^(body|div|ul|ol|li|article|section|main|table|tr|td|p|span|a|dl|dd|dt|header|footer|nav|form)\b',
      caseSensitive: false,
    );
    return tagMatch.hasMatch(s);
  }

  /// 执行海阔复合选择器规则
  Future<List<RuleItem>> execute(String selectorCode) async {
    String pageHtml = preloadedHtml;
    final cleanedReq = AppHttpClient.parseHikerUrl(preloadedUrl);

    if (pageHtml.isEmpty && (cleanedReq.url.startsWith('http://') || cleanedReq.url.startsWith('https://'))) {
      try {
        final reqHeaders = <String, dynamic>{};
        if (rule.ua != null && rule.ua!.isNotEmpty) {
          reqHeaders['User-Agent'] = rule.ua!;
        }
        reqHeaders.addAll(cleanedReq.headers);

        pageHtml = await AppHttpClient.instance.fetchText(
          cleanedReq.url,
          method: cleanedReq.method,
          headers: reqHeaders.isNotEmpty ? reqHeaders : null,
          timeoutMs: 12000,
        );
      } catch (e) {
        debugPrint('[HikerSelectorExecutor] secondary fetchText error: $e');
      }
    }

    if (pageHtml.isEmpty) {
      pageHtml = await _tryFallbackCategoryFetch(cleanedReq.url);
    }

    if (pageHtml.isEmpty) return [];

    final parts = splitSelectorParts(selectorCode);
    if (parts.length < 2) return [];

    final listSelector = parts[0].trim();
    final titleSelector = parts.length > 1 ? parts[1].trim() : '';
    final imgSelector = parts.length > 2 ? parts[2].trim() : '';
    final descSelector = parts.length > 3 ? parts[3].trim() : '';
    final urlSelector = parts.length > 4 ? parts[4].trim() : '';
    final colTypeStr = parts.length > 5 ? parts[5].trim() : 'movie_3';

    var elements = HikerHtmlParser.selectElements(pageHtml, listSelector);

    final List<RuleItem> items = [];
    final effectiveBaseUrl = cleanedReq.url.isNotEmpty ? cleanedReq.url : rule.url;

    for (final el in elements) {
      final title = await _extractAndTransformField(el, titleSelector, isUrl: false, baseUrl: effectiveBaseUrl);
      final img = await _extractAndTransformField(el, imgSelector, isUrl: true, baseUrl: effectiveBaseUrl);
      final desc = await _extractAndTransformField(el, descSelector, isUrl: false, baseUrl: effectiveBaseUrl);
      final url = await _extractAndTransformField(el, urlSelector, isUrl: true, baseUrl: effectiveBaseUrl);

      if (title.isNotEmpty || img.isNotEmpty) {
        items.add(RuleItem(
          title: title.isNotEmpty ? title : '未知标题',
          img: img.isNotEmpty ? img : null,
          desc: desc.isNotEmpty ? desc : null,
          url: url.isNotEmpty ? url : null,
          colType: ArticleColType.fromString(colTypeStr),
        ));
      }
    }

    return items;
  }

  /// 分类容错补救请求
  Future<String> _tryFallbackCategoryFetch(String originalUrl) async {
    if (rule.classUrl == null || rule.classUrl!.isEmpty) return '';
    final parts = rule.classUrl!.split('@@')[0].split('&');
    if (parts.isEmpty) return '';
    final defaultCate = parts[0].trim();

    final fallbackUrl = HikerUrlResolver.resolveHikerUrl(
      rule.url,
      page: 1,
      category: defaultCate,
      defaultCategory: defaultCate,
    );
    final cleanFallback = AppHttpClient.parseHikerUrl(fallbackUrl);
    if (cleanFallback.url != originalUrl &&
        (cleanFallback.url.startsWith('http://') || cleanFallback.url.startsWith('https://'))) {
      try {
        final reqHeaders = <String, dynamic>{};
        if (rule.ua != null && rule.ua!.isNotEmpty) reqHeaders['User-Agent'] = rule.ua!;
        reqHeaders.addAll(cleanFallback.headers);
        return await AppHttpClient.instance.fetchText(
          cleanFallback.url,
          method: cleanFallback.method,
          headers: reqHeaders.isNotEmpty ? reqHeaders : null,
          timeoutMs: 12000,
        );
      } catch (_) {}
    }
    return '';
  }

  /// 智能切分海阔复合选择器规则的分号段
  static List<String> splitSelectorParts(String selectorCode) {
    final rawParts = selectorCode.split(';');
    final List<String> result = [];
    String buffer = '';
    bool inInlineJs = false;

    for (int i = 0; i < rawParts.length; i++) {
      final p = rawParts[i];
      if (inInlineJs) {
        if (i == rawParts.length - 1 && ArticleColType.values.any((c) => c.name.toLowerCase() == p.trim().toLowerCase())) {
          result.add(buffer.trim());
          result.add(p.trim());
          buffer = '';
          inInlineJs = false;
        } else {
          buffer += ';$p';
        }
      } else {
        if (p.contains('.js:')) {
          buffer = p;
          inInlineJs = true;
        } else {
          result.add(p.trim());
        }
      }
    }
    if (buffer.isNotEmpty) result.add(buffer.trim());
    return result;
  }

  /// 提取并处理字段选择器
  Future<String> _extractAndTransformField(
    dynamic element,
    String fieldRule, {
    bool isUrl = false,
    String baseUrl = '',
  }) async {
    var r = fieldRule.trim();
    if (r.isEmpty || r == '*') return '';

    String domRule = r;
    String? inlineJs;

    final jsIdx = r.indexOf('.js:');
    if (jsIdx != -1) {
      domRule = r.substring(0, jsIdx).trim();
      inlineJs = r.substring(jsIdx + 4).trim();
    }

    final excludeWords = <String>[];
    if (domRule.contains('!')) {
      final exParts = domRule.split('!');
      domRule = exParts[0].trim();
      for (int i = 1; i < exParts.length; i++) {
        final w = exParts[i].trim();
        if (w.isNotEmpty) excludeWords.add(w);
      }
    }

    String val = '';
    if (domRule.isNotEmpty) {
      val = HikerHtmlParser.pdfh(element, domRule);
    }

    for (final ex in excludeWords) {
      val = val.replaceAll(ex, '').trim();
    }

    if (inlineJs != null && inlineJs.isNotEmpty) {
      val = await _evaluateInlineJs(inlineJs, val);
    }

    if (isUrl && val.isNotEmpty) {
      if (val.startsWith('//')) {
        val = 'https:$val';
      } else if (!val.startsWith('http://') &&
          !val.startsWith('https://') &&
          !val.startsWith('hiker://') &&
          !val.startsWith('file://') &&
          !val.startsWith('toast://') &&
          baseUrl.isNotEmpty) {
        final cleanBase = baseUrl.split(';')[0].trim();
        final uri = Uri.tryParse(cleanBase);
        if (uri != null) {
          val = uri.resolve(val).toString();
        }
      }
    }

    return val;
  }

  /// 在沙箱中执行行内字段 JS 转换
  Future<String> _evaluateInlineJs(String inlineJs, String inputVal) async {
    try {
      final inputJson = jsonEncode(inputVal);
      final inlineJsJson = jsonEncode(inlineJs);
      final evalScript = '''
        (function() {
          var input = $inputJson;
          try {
            return (function(input) {
              return ($inlineJs);
            })(input);
          } catch(e) {
            try {
              var __res = eval($inlineJsJson);
              return __res !== undefined && __res !== null ? String(__res) : input;
            } catch(e2) {
              return input;
            }
          }
        })()
      ''';
      final res = jsRuntime.evaluate(evalScript);
      if (!res.isError && res.stringResult != 'null' && res.stringResult != 'undefined') {
        return res.stringResult;
      }
    } catch (_) {}
    return inputVal;
  }
}
