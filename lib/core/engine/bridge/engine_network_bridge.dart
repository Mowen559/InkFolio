import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../../network/http_client.dart';
import '../hiker_network_bridge.dart';
import 'engine_rule_lookup_bridge.dart';
import 'js_code_sanitizer.dart';

/// 沙箱网络通信与代理通道桥接器
///
/// 专职负责同步网络请求、异步 Promise 拦截、WebViewFetch 中继与安全 WAF/滑块验证码嗅探。
class EngineNetworkBridge {
  EngineNetworkBridge._();

  /// 检查响应正文是否包含 WAF 拦截或滑块人机验证特征
  static bool isCaptchaOrWafResponse(String? text) {
    if (text == null || text.isEmpty) return false;
    final lower = text.toLowerCase();
    return lower.contains('cloudflare') ||
        lower.contains('challenge-running') ||
        lower.contains('ray id:') ||
        lower.contains('waf-block') ||
        lower.contains('人机验证') ||
        lower.contains('滑块验证') ||
        lower.contains('安全验证') ||
        lower.contains('shield.html') ||
        lower.contains('cf-chl-widget');
  }

  /// 注册网络相关 Native 通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required HikerRule currentRule,
    required List<Map<String, String>> parsedPageList,
    required String? ruleFilesDirectory,
    required Map<String, String> preloadedVars,
    required bool Function()? isCancelled,
    required bool Function() isDisposed,
    required String Function(String url, Map<String, dynamic> options)? webViewFetch,
    required void Function(String host, String url) onCaptchaDetected,
  }) {
    jsRuntime.onMessage('__native_fetchWebView', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url'];
      if (isDisposed() || url is! String || url.isEmpty) return '';
      final options = JsCodeSanitizer.safeMap(map?['options']) ?? {};
      return webViewFetch?.call(url, options) ?? '';
    });

    jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
      if (isCancelled?.call() ?? false) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return '';
        final rawUrl = map['url']?.toString() ?? '';
        if (rawUrl.isEmpty) return '';

        final hikerResolved = EngineRuleLookupBridge.resolveHikerProtocolSync(
          rawUrl,
          currentRule: currentRule,
          parsedPageList: parsedPageList,
          ruleFilesDirectory: ruleFilesDirectory,
        );
        if (hikerResolved != null) return hikerResolved;

        final resp = HikerNetworkBridge.executeFetchSync(
          rawUrl: rawUrl,
          method: map['method']?.toString(),
          headers: map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null,
          body: map['body'],
          timeoutMs: (map['timeout'] is num) ? (map['timeout'] as num).toInt() : null,
          withHeaders: map['withHeaders'] == true,
          fallbackUa: currentRule.ua != null && currentRule.ua!.isNotEmpty
              ? currentRule.ua!
              : AppHttpClient.defaultUa,
          ruleTitle: currentRule.title,
          cookieJarDirectory: ruleFilesDirectory,
          preloadedCookie:
              preloadedVars['${currentRule.title}@cookie'] ?? preloadedVars['cookie'],
        );

        if (isCaptchaOrWafResponse(resp)) {
          final uri = Uri.tryParse(rawUrl);
          final host = uri?.host.toLowerCase() ?? '';
          onCaptchaDetected(host, rawUrl);
        }

        return resp;
      } catch (e) {
        debugPrint('[EngineNetworkBridge] __native_fetch_sync error: $e');
        return '';
      }
    });

    jsRuntime.onMessage('__native_fetch', (dynamic args) {
      Future(() async {
        try {
          if (isDisposed()) return;
          final map = JsCodeSanitizer.safeMap(args);
          if (map == null) return;
          final reqId = map['reqId']?.toString() ?? '';
          final url = map['url']?.toString() ?? '';

          final hikerResolved = EngineRuleLookupBridge.resolveHikerProtocolSync(
            url,
            currentRule: currentRule,
            parsedPageList: parsedPageList,
            ruleFilesDirectory: ruleFilesDirectory,
          );
          if (hikerResolved != null) {
            final safeResponse = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(hikerResolved));
            jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');
            return;
          }

          final method = (map['method'] ?? 'GET').toString();
          final headers = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null;
          final body = map['body'];
          final timeout = (map['timeout'] is num) ? (map['timeout'] as num).toInt() : 12000;

          final responseText = await AppHttpClient.instance.fetchText(
            url,
            method: method,
            headers: headers,
            data: body,
            timeoutMs: timeout,
          );

          if (isCaptchaOrWafResponse(responseText)) {
            final uri = Uri.tryParse(url);
            final host = uri?.host.toLowerCase() ?? '';
            onCaptchaDetected(host, url);
          }

          final safeResponse = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(responseText));
          jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse);');
        } catch (e) {
          final map = JsCodeSanitizer.safeMap(args);
          final reqId = map?['reqId']?.toString() ?? '';
          final safeErr = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(e.toString()));
          jsRuntime.evaluate('global.__rejectRequest("$reqId", $safeErr);');
        }
      });
      return null;
    });
  }
}
