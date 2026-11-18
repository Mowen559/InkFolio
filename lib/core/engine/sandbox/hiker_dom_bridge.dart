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

  /// 原生解析 HTML 文本
  dynamic parseDom({
    required String html,
    required String selector,
    bool array = false,
    String? baseUrl,
  }) {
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
        baseUrl: map['baseUrl']?.toString(),
      );
    });
  }

  /// 生成 JavaScript 层的 DOM / XPath 垫片包装代码
  static String getJsDomShim() {
    return r'''
      (function(global) {
        function _wrapDomMethod(originalFn, array, resolveUrl) {
          return function(html, selector, baseUrl) {
            if (typeof html === 'string' && typeof selector === 'string') {
              var parsed = sendMessage('__native_parseDom', {
                html: html,
                selector: selector,
                array: array,
                baseUrl: resolveUrl && typeof baseUrl === 'string' ? baseUrl : ''
              });
              if (parsed != null) return parsed;
            }
            return originalFn ? originalFn(html, selector, baseUrl) : (array ? [] : '');
          };
        }

        global.pdfa = _wrapDomMethod(global.pdfa, true, false);
        global.pdfh = _wrapDomMethod(global.pdfh, false, false);
        global.pd = _wrapDomMethod(global.pd, false, true);
        global.parseDomForArray = global.pdfa;
        global.parseDomForHtml = global.pdfh;
        global.parseDom = global.pd;

        if (typeof window !== 'undefined') {
          window.pdfa = global.pdfa;
          window.pdfh = global.pdfh;
          window.pd = global.pd;
          window.parseDomForArray = global.pdfa;
          window.parseDomForHtml = global.pdfh;
          window.parseDom = global.pd;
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
