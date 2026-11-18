import 'dart:convert';
import 'dart:io';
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
    String Function(Map<String, dynamic> request)? httpFetchSync,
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

        final reqHeaders = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null;
        final timeoutMs = (map['timeout'] is num) ? (map['timeout'] as num).toInt() : null;
        final withHeaders = map['withHeaders'] == true;
        final followRedirects = map['redirect'] != false;
        final toHex = map['toHex'] == true;
        final fallbackUa = currentRule.ua != null && currentRule.ua!.isNotEmpty
            ? currentRule.ua!
            : AppHttpClient.defaultUa;
        final preloadedCookie =
            preloadedVars['${currentRule.title}@cookie'] ?? preloadedVars['cookie'];

        String resp = '';
        if (httpFetchSync != null) {
          // 全端优先走纯 Dart 零 curl 宿主通道（彻底根治 Android 不同机型缺失 curl / SELinux 拦截）
          resp = httpFetchSync({
            'rawUrl': rawUrl,
            'method': map['method']?.toString(),
            'headers': reqHeaders,
            'body': map['body'],
            'timeoutMs': timeoutMs,
            'withHeaders': withHeaders,
            'followRedirects': followRedirects,
            'toHex': toHex,
            'fallbackUa': fallbackUa,
            'ruleTitle': currentRule.title,
            'preloadedCookie': preloadedCookie,
          });
        }

        // 仅在非移动端且纯 Dart 通道未命中（或未注入宿主通道）时回退系统 curl
        final canFallbackCurl = !Platform.isAndroid &&
            !Platform.isIOS &&
            followRedirects &&
            !toHex;
        if (resp.isEmpty && (httpFetchSync == null || canFallbackCurl)) {
          resp = HikerNetworkBridge.executeFetchSync(
            rawUrl: rawUrl,
            method: map['method']?.toString(),
            headers: reqHeaders,
            body: map['body'],
            timeoutMs: timeoutMs,
            withHeaders: withHeaders,
            fallbackUa: fallbackUa,
            ruleTitle: currentRule.title,
            cookieJarDirectory: ruleFilesDirectory,
            preloadedCookie: preloadedCookie,
          );
        }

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
