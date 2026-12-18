import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../../network/http_client.dart';
import 'engine_network_bridge.dart';
import 'engine_rule_lookup_bridge.dart';
import 'quickjs_direct_ffi_binder.dart';
import 'shield_webview_fallback.dart';

typedef HikerRawHttpFetchSyncFn = ({
  int statusCode,
  Map<String, String> headers,
  String url,
  Uint8List bytes,
})? Function(Map<String, dynamic> spec);

/// QuickJS 原生 `__native_fetch_raw` FFI 通道注册器
///
/// 通过 `QuickJsRuntime2` 直接返回 `{statusCode, code, headers, url, body: ArrayBuffer}`，
/// 彻底绕过同步 HTTP 二进制响应的 Base64 编解码与 JSON 大字符串往返开销。
class QuickJsRawFetchFfiBridge {
  QuickJsRawFetchFfiBridge._();

  static void register(
    JavascriptRuntime jsRuntime, {
    required HikerRule currentRule,
    required List<Map<String, String>> parsedPageList,
    required String? ruleFilesDirectory,
    required Map<String, String> preloadedVars,
    required bool Function()? isCancelled,
    required bool Function() isDisposed,
    required String Function(String url, Map<String, dynamic> options)? webViewFetch,
    required HikerRawHttpFetchSyncFn? httpFetchRawHandler,
    required String Function(Map<String, dynamic> request)? httpFetchSync,
    required void Function(String host, String url) onCaptchaDetected,
  }) {
    if (!QuickJsDirectFfiBinder.isSupported(jsRuntime)) return;

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_fetch_raw',
      (
        dynamic urlRaw,
        dynamic methodRaw,
        dynamic headersJsonRaw,
        dynamic bodyRaw,
        dynamic timeoutRaw,
        dynamic redirectRaw,
      ) {
        if (isDisposed() || (isCancelled?.call() ?? false)) return null;
        try {
          final rawUrl = urlRaw?.toString() ?? '';
          if (rawUrl.isEmpty) return null;

          final hikerResolved = EngineRuleLookupBridge.resolveHikerProtocolSync(
            rawUrl,
            currentRule: currentRule,
            parsedPageList: parsedPageList,
            ruleFilesDirectory: ruleFilesDirectory,
            allowAsyncDataFallback: httpFetchRawHandler == null && httpFetchSync == null,
          );
          if (hikerResolved != null) {
            final isMissing = hikerResolved.isEmpty &&
                (rawUrl.startsWith('hiker://home@') || rawUrl.startsWith('rule://'));
            final status = isMissing ? 404 : 200;
            return <String, dynamic>{
              'statusCode': status,
              'code': status,
              'headers': const <String, String>{'content-type': 'application/json; charset=utf-8'},
              'url': rawUrl,
              'body': Uint8List.fromList(utf8.encode(hikerResolved)),
            };
          }

          Map<String, dynamic>? reqHeaders;
          if (headersJsonRaw is String && headersJsonRaw.isNotEmpty) {
            final decoded = jsonDecode(headersJsonRaw);
            if (decoded is Map) reqHeaders = Map<String, dynamic>.from(decoded);
          } else if (headersJsonRaw is Map) {
            reqHeaders = Map<String, dynamic>.from(headersJsonRaw);
          }

          final method = methodRaw?.toString();
          final timeoutMs = timeoutRaw is num ? timeoutRaw.toInt() : null;
          final followRedirects = redirectRaw != false;
          final fallbackUa = currentRule.ua != null && currentRule.ua!.isNotEmpty
              ? currentRule.ua!
              : AppHttpClient.defaultUa;
          final preloadedCookie =
              preloadedVars['${currentRule.title}@cookie'] ?? preloadedVars['cookie'];
          final bodyB64 = bodyRaw is Uint8List && bodyRaw.isNotEmpty
              ? base64Encode(bodyRaw)
              : '';

          final spec = <String, dynamic>{
            'url': rawUrl,
            'rawUrl': rawUrl,
            if (method != null) 'method': method,
            if (reqHeaders != null) 'headers': reqHeaders,
            if (bodyRaw is! Uint8List && bodyRaw != null) 'body': bodyRaw.toString(),
            if (bodyB64.isNotEmpty) 'bodyBase64': bodyB64,
            if (timeoutMs != null) 'timeout': timeoutMs,
            if (timeoutMs != null) 'timeoutMs': timeoutMs,
            'redirect': followRedirects,
            'followRedirects': followRedirects,
            'fallbackUa': fallbackUa,
            'ruleTitle': currentRule.title,
            if (preloadedCookie != null) 'preloadedCookie': preloadedCookie,
          };

          ({
            int statusCode,
            Map<String, String> headers,
            String url,
            Uint8List bytes,
          })? rawResult = httpFetchRawHandler?.call(spec);

          if (rawResult == null && httpFetchSync != null) {
            final jsonStr = httpFetchSync({
              ...spec,
              'withHeaders': true,
              'withStatusCode': true,
              'toBase64': true,
            });
            if (jsonStr.isNotEmpty) {
              final decoded = jsonDecode(jsonStr);
              if (decoded is Map) {
                final b64 = decoded['body']?.toString() ?? '';
                final hdrs = <String, String>{};
                if (decoded['headers'] is Map) {
                  (decoded['headers'] as Map).forEach((k, v) {
                    if (k != null && v != null) hdrs[k.toString()] = v.toString();
                  });
                }
                rawResult = (
                  statusCode: (decoded['statusCode'] is num)
                      ? (decoded['statusCode'] as num).toInt()
                      : 200,
                  headers: hdrs,
                  url: decoded['url']?.toString() ?? rawUrl,
                  bytes: b64.isEmpty ? Uint8List(0) : base64Decode(b64),
                );
              }
            }
          }

          if (rawResult == null || (isCancelled?.call() ?? false)) return null;

          // 仅对疑似 HTML 挑战页小载荷做 WAF 嗅探，彻底跳过大体积音视频二进制流 UTF-8 解码
          final ct = (rawResult.headers['content-type'] ?? '').toLowerCase();
          if (rawResult.bytes.length <= 65536 &&
              (rawResult.bytes.isEmpty ||
                  rawResult.statusCode == 403 ||
                  rawResult.statusCode == 404 ||
                  rawResult.statusCode == 503 ||
                  ct.contains('html'))) {
            final preview = rawResult.bytes.isEmpty
                ? ''
                : utf8.decode(rawResult.bytes, allowMalformed: true);
            if (EngineNetworkBridge.isCaptchaOrWafResponse(preview)) {
              final host = Uri.tryParse(rawUrl)?.host.toLowerCase() ?? '';
              onCaptchaDetected(host, rawUrl);
            } else if (rawResult.bytes.isEmpty && webViewFetch != null) {
              final wrapped = jsonEncode({
                'statusCode': rawResult.statusCode,
                'headers': rawResult.headers,
                'body': preview,
                'url': rawResult.url,
              });
              final healed = ShieldWebViewFallback.tryResolveSync(
                url: rawUrl,
                method: method,
                requestHeaders: reqHeaders,
                rawResponse: wrapped,
                onlyHeaders: false,
                toHex: true,
                withHeaders: true,
                withStatusCode: true,
                fallbackUa: fallbackUa,
                isCancelled: isCancelled,
                webViewFetch: webViewFetch,
              );
              if (healed != wrapped && healed.isNotEmpty) {
                final m = jsonDecode(healed);
                if (m is Map && m['body'] is String) {
                  return <String, dynamic>{
                    'statusCode': m['statusCode'] ?? rawResult.statusCode,
                    'code': m['statusCode'] ?? rawResult.statusCode,
                    'headers': m['headers'] ?? rawResult.headers,
                    'url': m['url'] ?? rawResult.url,
                    'body': Uint8List.fromList(utf8.encode(m['body'] as String)),
                  };
                }
              }
            }
          }

          return <String, dynamic>{
            'statusCode': rawResult.statusCode,
            'code': rawResult.statusCode,
            'headers': rawResult.headers,
            'url': rawResult.url,
            'body': rawResult.bytes,
          };
        } catch (e) {
          debugPrint('[QuickJsRawFetchFfiBridge] __native_fetch_raw error: $e');
          return null;
        }
      },
    );
  }
}
