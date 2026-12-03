import 'dart:convert';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// 无头 WebView 页面脚本求值与结果规范化助手（对齐海阔 V8.81 `WebkitFetcher` vs `WebkitExecutor` 契约）
class HeadlessWebViewEvalHelper {
  HeadlessWebViewEvalHelper._();

  /// 解析 `options['waitFor']` 页面稳态等待预算（上限 5000ms）
  static Duration resolveWaitForDuration(Map<String, dynamic> options) {
    final value = int.tryParse(options['waitFor']?.toString() ?? '');
    if (value == null || value <= 0) return Duration.zero;
    return Duration(milliseconds: value.clamp(0, 5000));
  }

  /// 构造页面内就绪探测 / 规则提取脚本（暂存屏蔽 `window.define` 并在 `finally` 恢复；可选拦截未解析 `loading` DOM）
  static String buildCheckJsSource(
    String checkJs,
    Set<String> resources, {
    bool requireDomParsed = false,
  }) {
    final domGuard = requireDomParsed
        ? "if (typeof document !== 'undefined' && document.readyState === 'loading') return null;\n        "
        : '';
    return '''
      (() => {
        ${domGuard}window._capturedUrls = ${jsonEncode(resources.toList())};
        if (typeof performance !== 'undefined' && typeof performance.getEntriesByType === 'function' && !performance.__dcPatched) {
          const origGetEntries = performance.getEntriesByType.bind(performance);
          performance.getEntriesByType = function(type) {
            const list = origGetEntries(type) || [];
            if (type !== 'resource' || !Array.isArray(window._capturedUrls) || window._capturedUrls.length === 0) return list;
            const seen = new Set(list.map((e) => e && e.name));
            const merged = list.slice();
            for (const u of window._capturedUrls) {
              if (u && !seen.has(u)) {
                seen.add(u);
                merged.push({ name: u, entryType: 'resource', initiatorType: 'xmlhttprequest' });
              }
            }
            return merged;
          };
          performance.__dcPatched = true;
        }
        const source = ${jsonEncode(checkJs)};
        const hadDefine = Object.prototype.hasOwnProperty.call(window, 'define');
        const prevDefine = window.define;
        try {
          window.define = undefined;
          let value;
          try { value = (0, eval)(source); }
          catch (_) { value = new Function(source)(); }
          if (typeof value === 'function') value = value();
          return value == null ? null : value;
        } catch (_) {
          return null;
        } finally {
          if (hadDefine) {
            window.define = prevDefine;
          } else {
            try { delete window.define; } catch (_) { window.define = prevDefine; }
          }
        }
      })()
    ''';
  }

  /// 判定脚本返回值是否表示「已就绪」（未就绪则返回 `false` 继续轮询）
  static bool isCheckResultReady(dynamic checkResult) {
    if (checkResult == null ||
        checkResult == false ||
        checkResult == '' ||
        checkResult == 'false' ||
        checkResult == 'undefined' ||
        checkResult == 'null') {
      return false;
    }
    if (checkResult is List && checkResult.isEmpty) {
      return false;
    }
    return true;
  }

  /// 根据 `isWebRule` 语义解析 `checkJs` 结果：
  /// - 返回 `null`：尚未就绪，需继续轮询；
  /// - 返回 `''`：已就绪且需要由宿主继续读取 `document.documentElement.outerHTML`；
  /// - 返回非空字符串：`isWebRule == true` 下直接提取到的目标结果。
  static String? resolveExtractedResult(
    dynamic checkResult, {
    required bool isWebRule,
  }) {
    if (!isCheckResultReady(checkResult)) return null;
    if (!isWebRule) return '';
    if (checkResult == true || checkResult == 'true') return '';
    return checkResult is String ? checkResult : jsonEncode(checkResult);
  }

  /// 执行可选 `checkJs` 检测并在需要时提取整页 rendered HTML
  static Future<String> evaluatePageResult(
    InAppWebViewController controller,
    String checkJs,
    Set<String> resources, {
    bool isWebRule = false,
    bool requireDomParsed = false,
  }) async {
    if (checkJs.trim().isNotEmpty) {
      final checkResult = await controller.evaluateJavascript(
        source: buildCheckJsSource(
          checkJs,
          resources,
          requireDomParsed: requireDomParsed,
        ),
      );
      final resolved = resolveExtractedResult(checkResult, isWebRule: isWebRule);
      if (resolved == null) return '';
      if (resolved.isNotEmpty) return resolved;
    }
    final rendered = await controller.evaluateJavascript(
      source: 'document.documentElement && document.documentElement.outerHTML',
    );
    return rendered is String ? rendered : '';
  }
}
