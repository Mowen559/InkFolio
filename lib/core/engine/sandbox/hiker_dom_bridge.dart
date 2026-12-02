import 'dart:convert';
import 'package:flutter_js/flutter_js.dart';
import '../html_parser.dart';

/// 海阔视界 DOM 与 XPath 原生解析桥接中枢 (HikerDomBridge)
///
/// 专职负责：
/// 1. 代理执行 pdfh, pdfa, pd, xpath, xpathArray 原生快速解析；
/// 2. 映射 `__native_parseDom` 通道并完成相对链接向绝对 URL 的转换；
/// 3. 提供 QuickJS 运行时的 DOM 挂载垫片脚本。
class HikerDomBridge {
  final HikerHtmlParser htmlParser;

  HikerDomBridge({HikerHtmlParser? parser}) : htmlParser = parser ?? HikerHtmlParser();

  /// 原生解析 HTML / XPath 文本
  dynamic parseDom({
    required String html,
    required String selector,
    bool array = false,
    bool isXpath = false,
    String? baseUrl,
  }) {
    if (isXpath) {
      return HikerHtmlParser.xpathQuery(html, selector, array: array);
    }
    final result = htmlParser.parseScript(html, selector, array: array);
    if (result is String && baseUrl != null && baseUrl.isNotEmpty) {
      return HikerHtmlParser.resolveUrl(result, baseUrl);
    }
    return result;
  }

  /// 注册原生 DOM 解析通道到 QuickJS 运行时
  void registerChannels(JavascriptRuntime jsRuntime) {
    jsRuntime.onMessage('__native_parseDom', (dynamic args) {
      final map = _safeMap(args);
      if (map == null || map['html'] is! String || map['selector'] is! String) {
        return null;
      }
      return parseDom(
        html: map['html'] as String,
        selector: map['selector'] as String,
        array: map['array'] == true,
        isXpath: map['isXpath'] == true,
        baseUrl: map['baseUrl']?.toString(),
      );
    });
  }

  /// 生成 JavaScript 层的 DOM / XPath 垫片包装代码
  static String getJsDomShim() {
    return r'''
      (function(global) {
        function _resolveDefaultBaseUrl(baseUrl) {
          if (typeof baseUrl === 'string' && baseUrl.trim().length > 0) {
            return baseUrl.trim();
          }
          var candidate = '';
          if (typeof global.MY_URL === 'string' && global.MY_URL.trim().length > 0) {
            candidate = global.MY_URL.trim().replace(/^hiker:\/\/empty##/i, '').split(';')[0].split('#')[0].trim();
          }
          if (/^https?:\/\/[^\/?#]+/i.test(candidate)) {
            return candidate;
          }
          if (typeof global.MY_HOME === 'string' && /^https?:\/\/[^\/?#]+/i.test(global.MY_HOME.trim())) {
            return global.MY_HOME.trim();
          }
          return '';
        }

        function _wrapDomMethod(originalFn, array, resolveUrl) {
          return function(html, selector, baseUrl) {
            var effectiveBase = resolveUrl ? _resolveDefaultBaseUrl(baseUrl) : '';
            if (typeof html === 'string' && typeof selector === 'string') {
              var parsed = sendMessage('__native_parseDom', {
                html: html,
                selector: selector,
                array: array,
                baseUrl: effectiveBase
              });
              if (parsed != null) return parsed;
            }
            return originalFn ? originalFn(html, selector, resolveUrl ? effectiveBase : baseUrl) : (array ? [] : '');
          };
        }

        global.pdfa = _wrapDomMethod(global.pdfa, true, false);
        global.pdfh = _wrapDomMethod(global.pdfh, false, false);
        global.pd = _wrapDomMethod(global.pd, false, true);
        global.parseDomForArray = global.pdfa;
        global.parseDomForHtml = global.pdfh;
        global.parseDom = global.pd;
        global._pdfa = global.pdfa;
        global._pdfh = global.pdfh;
        global._pd = global.pd;
        global._pdfl = function(html, r1, r2, r3, r4, r5) {
          var list = global.pdfa(html, r1);
          if (!Array.isArray(list)) return [];
          return list.map(function(item) {
            return {
              v1: r2 ? global.pdfh(item, r2) : '',
              v2: r3 ? global.pdfh(item, r3) : '',
              v3: r4 ? global.pdfh(item, r4) : '',
              v4: r5 ? global.pdfh(item, r5) : ''
            };
          });
        };
        global.pdfl = global._pdfl;

        global.joinUrl = function(base, rel) {
          if (!rel) return String(base || '');
          if (!base) return String(rel || '');
          try {
            if (/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(rel)) return rel;
            if (rel.indexOf('//') === 0) {
              var scheme = base.indexOf('https:') === 0 ? 'https:' : 'http:';
              return scheme + rel;
            }
            var cleanBase = String(base).split(';')[0].trim();
            var bUrl = cleanBase.match(/^https?:\/\/[^\/]+/i);
            var root = bUrl ? bUrl[0] : '';
            if (rel.charAt(0) === '/') return root + rel;
            var pathPart = cleanBase.replace(/\?.*$/, '').replace(/#.*$/, '');
            var lastSlash = pathPart.lastIndexOf('/');
            var dir = lastSlash > 8 ? pathPart.substring(0, lastSlash + 1) : cleanBase + '/';
            return dir + rel;
          } catch (_) {
            return rel;
          }
        };
        global.combinPath = global.joinUrl;
        global.combinePath = global.joinUrl;

        if (typeof window !== 'undefined') {
          window.pdfa = global.pdfa;
          window.pdfh = global.pdfh;
          window.pd = global.pd;
          window.parseDomForArray = global.pdfa;
          window.parseDomForHtml = global.pdfh;
          window.parseDom = global.pd;
          window._pdfa = global._pdfa;
          window._pdfh = global._pdfh;
          window._pd = global._pd;
          window._pdfl = global._pdfl;
          window.pdfl = global.pdfl;
          window.joinUrl = global.joinUrl;
          window.combinPath = global.combinPath;
          window.combinePath = global.combinePath;
        }
      })(typeof globalThis !== 'undefined' ? globalThis : (typeof global !== 'undefined' ? global : this));
    ''';
  }

  static Map<String, dynamic>? _safeMap(dynamic args) {
    if (args == null) return null;
    if (args is Map) return Map<String, dynamic>.from(args);
    if (args is String) {
      final s = args.trim();
      if (s.startsWith('{') && s.endsWith('}')) {
        try {
          final decoded = jsonDecode(s);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        } catch (_) {}
      }
    }
    return null;
  }
}
