import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../../domain/models/rule.dart';
import '../../network/http_client.dart';
import '../hiker_network_bridge.dart';
import 'engine_rule_lookup_bridge.dart';
import 'js_code_sanitizer.dart';
import 'quickjs_raw_fetch_ffi_bridge.dart';
import 'shield_webview_fallback.dart';
import 'sync_fetch_chunk_store.dart';

/// 沙箱网络通信与代理通道桥接器
///
/// 专职负责同步网络请求、异步 Promise 拦截、WebViewFetch 中继与安全 WAF/滑块验证码嗅探。
class EngineNetworkBridge {
  EngineNetworkBridge._();

  /// 检查响应正文是否包含真实的 WAF 交互式人机验证或盾挑战特征（彻底杜绝 403/404/502 等纯错误页假阳性）
  static bool isCaptchaOrWafResponse(String? text) {
    if (text == null || text.isEmpty) return false;
    final lower = text.toLowerCase();

    // 1. 明确的交互式人机验证/滑块/Turnstile 强特征（具备真实质询组件，最高优先级判定）
    // 注意：'challenge-platform' 只是 Cloudflare 脚本路径片段，正常网页也会引用，不能单独作为盾页依据
    final hasInteractiveChallenge = lower.contains('cf-turnstile') ||
        lower.contains('challenges.cloudflare.com') ||
        lower.contains('cf-challenge-running') ||
        lower.contains('challenge-running') ||
        lower.contains('cf-chl-widget') ||
        lower.contains('cf_chl_') ||
        lower.contains('cf-browser-verification') ||
        lower.contains('checking your browser') ||
        lower.contains('verify you are human') ||
        lower.contains('just a moment...') ||
        lower.contains('滑块验证') ||
        lower.contains('滑动验证') ||
        lower.contains('拖动滑块') ||
        lower.contains('人机验证') ||
        lower.contains('waf-block') ||
        lower.contains('waf_verify') ||
        lower.contains('shield.html') ||
        lower.contains('captcha.php?type=') ||
        lower.contains('mac_verify');

    if (hasInteractiveChallenge) {
      return true;
    }

    // 2. 前置排除明确的纯 HTTP 错误页（404 Not Found / 403 Forbidden / 502 / 521 等基础设施阻断）
    final isPureErrorPage = lower.contains('404 not found') ||
        lower.contains('404 - not found') ||
        lower.contains('page not found') ||
        lower.contains('<h1>404</h1>') ||
        lower.contains('<title>404</title>') ||
        lower.contains('403 forbidden') ||
        lower.contains('<h1>403</h1>') ||
        lower.contains('<title>403</title>') ||
        lower.contains('502 bad gateway') ||
        lower.contains('503 service unavailable') ||
        lower.contains('521 web server is down') ||
        lower.contains('522 connection timed out') ||
        lower.contains('524 a timeout occurred');

    if (isPureErrorPage) {
      return false;
    }

    // 3. 弱特征兜底（仅在非纯错误页且具备安全验证意图时命中，严禁单一匹配 cloudflare / ray id）
    return lower.contains('安全验证') ||
        lower.contains('访问此数据需要输入验证码') ||
        lower.contains('系统安全检测');
  }

  /// 同步通道返回值封装：超过安全阈值时改走分块中转，消除引擎侧 256 KiB 静默截断
  static String _finalizeSyncPayload(String payload) {
    if (!SyncFetchChunkStore.needsChunking(payload)) return payload;
    try {
      return jsonEncode(SyncFetchChunkStore.enqueue(payload));
    } catch (e) {
      debugPrint('[EngineNetworkBridge] chunk enqueue error: $e');
      return payload;
    }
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
    HikerRawHttpFetchSyncFn? httpFetchRawHandler,
    List<String> Function(List<Map<String, dynamic>> tasks)? batchFetchHandler,
    required void Function(String host, String url) onCaptchaDetected,
  }) {
    QuickJsRawFetchFfiBridge.register(
      jsRuntime,
      currentRule: currentRule,
      parsedPageList: parsedPageList,
      ruleFilesDirectory: ruleFilesDirectory,
      preloadedVars: preloadedVars,
      isCancelled: isCancelled,
      isDisposed: isDisposed,
      webViewFetch: webViewFetch,
      httpFetchRawHandler: httpFetchRawHandler,
      httpFetchSync: httpFetchSync,
      onCaptchaDetected: onCaptchaDetected,
    );

    jsRuntime.onMessage('__native_fetchWebView', (dynamic args) {
      final map = JsCodeSanitizer.safeMap(args);
      final url = map?['url'];
      if (isDisposed() || url is! String || url.isEmpty) return '';
      final options = JsCodeSanitizer.safeMap(map?['options']) ?? {};
      return webViewFetch?.call(url, options) ?? '';
    });

    // 256 KiB 静默截断根治：超长正文改走分块中转，JS 侧按 token/index 逐块取回后自校验拼接
    jsRuntime.onMessage('__native_fetch_chunk', (dynamic args) {
      final req = SyncFetchChunkStore.parseRequest(args);
      final token = req.token;
      final index = req.index;
      if (token == null || token.isEmpty || index < 0) return '';
      return SyncFetchChunkStore.slice(token, index) ?? '';
    });

    jsRuntime.onMessage('__native_fetch_sync', (dynamic args) {
      if (isCancelled?.call() ?? false) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return '';
        final rawUrl = map['url']?.toString() ?? '';
        if (rawUrl.isEmpty) return '';

        final toHex = map['toHex'] == true;
        final toBase64 = map['toBase64'] == true;
        final withHeaders = map['withHeaders'] == true;
        final withStatusCode = map['withStatusCode'] == true;
        final onlyHeaders = map['onlyHeaders'] == true;

        final hikerResolved = EngineRuleLookupBridge.resolveHikerProtocolSync(
          rawUrl,
          currentRule: currentRule,
          parsedPageList: parsedPageList,
          ruleFilesDirectory: ruleFilesDirectory,
          toHex: toHex,
          allowAsyncDataFallback: httpFetchSync == null,
        );
        if (hikerResolved != null) {
          if (withHeaders || withStatusCode || onlyHeaders) {
            final isMissingTarget = hikerResolved.isEmpty &&
                (rawUrl.startsWith('hiker://home@') || rawUrl.startsWith('rule://'));
            final statusCode = isMissingTarget ? 404 : 200;
            return _finalizeSyncPayload(jsonEncode({
              'statusCode': statusCode,
              'code': statusCode,
              'headers': {'content-type': 'application/json; charset=utf-8'},
              'body': onlyHeaders ? '' : hikerResolved,
              'url': rawUrl,
            }));
          }
          return _finalizeSyncPayload(hikerResolved);
        }

        final reqHeaders = map['headers'] is Map ? Map<String, dynamic>.from(map['headers']) : null;
        final timeoutMs = (map['timeout'] is num) ? (map['timeout'] as num).toInt() : null;
        final followRedirects = map['redirect'] != false;
        final fallbackUa = currentRule.ua != null && currentRule.ua!.isNotEmpty
            ? currentRule.ua!
            : AppHttpClient.defaultUa;
        final preloadedCookie =
            preloadedVars['${currentRule.title}@cookie'] ?? preloadedVars['cookie'];

        final rawBodyB64 = map['bodyBase64']?.toString() ?? '';
        final dynamic reqBody = rawBodyB64.isNotEmpty
            ? base64Decode(rawBodyB64)
            : map['body'];

        String resp = '';
        bool dartTimedOut = false;
        if (httpFetchSync != null) {
          final sw = Stopwatch()..start();
          // 全端优先走纯 Dart 零 curl 宿主通道（彻底根治 Android 不同机型缺失 curl / SELinux 拦截）
          resp = httpFetchSync({
            'url': rawUrl,
            'rawUrl': rawUrl,
            'method': map['method']?.toString(),
            'headers': reqHeaders,
            'body': reqBody,
            if (rawBodyB64.isNotEmpty) 'bodyBase64': rawBodyB64,
            'timeout': timeoutMs,
            'timeoutMs': timeoutMs,
            'withHeaders': withHeaders,
            'withStatusCode': withStatusCode,
            'onlyHeaders': onlyHeaders,
            'redirect': followRedirects,
            'followRedirects': followRedirects,
            'toHex': toHex,
            'toBase64': toBase64,
            if (map['http2'] == true) 'http2': true,
            if (map['protocols'] is List) 'protocols': map['protocols'],
            'fallbackUa': fallbackUa,
            'ruleTitle': currentRule.title,
            'preloadedCookie': preloadedCookie,
          });
          final elapsed = sw.elapsedMilliseconds;
          final effectiveWait = (timeoutMs ?? 8000).clamp(1500, 35000);
          if (resp.isEmpty && elapsed >= (effectiveWait * 0.75)) {
            dartTimedOut = true;
          }
        }

        if (isCancelled?.call() ?? false) return '';

        // 仅在非移动端、未取消且宿主 HTTP 未触发超时/熔断时回退系统 curl，严禁超时后再叠跑 24s 同步 curl
        final host = Uri.tryParse(rawUrl)?.host.toLowerCase() ?? '';
        final isVirtualScheme = rawUrl.startsWith('hiker://') || rawUrl.startsWith('rule://');
        final hostBlockedAfterDartFetch =
            httpFetchSync != null && host.isNotEmpty && HikerNetworkBridge.isHostBlocked(host);
        final canFallbackCurl = !isVirtualScheme &&
            !Platform.isAndroid &&
            !Platform.isIOS &&
            followRedirects &&
            !toHex &&
            !toBase64 &&
            !hostBlockedAfterDartFetch &&
            !dartTimedOut;
        if (resp.isEmpty && !isVirtualScheme && (httpFetchSync == null || canFallbackCurl)) {
          resp = HikerNetworkBridge.executeFetchSync(
            rawUrl: rawUrl,
            method: map['method']?.toString(),
            headers: reqHeaders,
            body: reqBody,
            timeoutMs: httpFetchSync != null ? ((timeoutMs ?? 5000).clamp(1500, 5000)) : timeoutMs,
            withHeaders: withHeaders,
            withStatusCode: withStatusCode,
            onlyHeaders: onlyHeaders,
            redirect: followRedirects,
            toHex: toHex,
            fallbackUa: fallbackUa,
            ruleTitle: currentRule.title,
            cookieJarDirectory: ruleFilesDirectory,
            preloadedCookie: preloadedCookie,
            isCancelled: isCancelled,
          );
        }

        // 若直连命中伪装 404 / Cloudflare 盾拦截，静默切入无头 WebView 自动兜底取回真实源码
        resp = ShieldWebViewFallback.tryResolveSync(
          url: rawUrl,
          method: map['method']?.toString(),
          requestHeaders: reqHeaders,
          rawResponse: resp,
          onlyHeaders: onlyHeaders,
          toHex: toHex || toBase64,
          withHeaders: withHeaders,
          withStatusCode: withStatusCode,
          fallbackUa: fallbackUa,
          isCancelled: isCancelled,
          webViewFetch: webViewFetch,
        );

        if (isCaptchaOrWafResponse(resp)) {
          final uri = Uri.tryParse(rawUrl);
          final host = uri?.host.toLowerCase() ?? '';
          onCaptchaDetected(host, rawUrl);
        }

        if (resp.isNotEmpty && !withHeaders && !withStatusCode && !onlyHeaders &&
            (rawUrl.endsWith('.js') || rawUrl.contains('.js?') || rawUrl.contains('/raw/'))) {
          resp = JsCodeSanitizer.healParameterRedefinitions(resp);
        }

        return _finalizeSyncPayload(resp);
      } catch (e) {
        debugPrint('[EngineNetworkBridge] __native_fetch_sync error: $e');
        return '';
      }
    });

    String handleBatchFetch(dynamic args) {
      if (isCancelled?.call() ?? false) return '[]';
      try {
        dynamic rawList = args;
        if (rawList is String && rawList.trim().isNotEmpty) {
          try {
            rawList = jsonDecode(rawList);
          } catch (_) {}
        }
        if (rawList is Map && rawList['tasks'] is List) {
          rawList = rawList['tasks'];
        }
        if (rawList is! List || rawList.isEmpty) return '[]';

        final tasks = <Map<String, dynamic>>[];
        final preResolved = <int, String>{};
        for (int i = 0; i < rawList.length; i++) {
          final item = rawList[i];
          final taskMap = item is Map
              ? Map<String, dynamic>.from(item)
              : <String, dynamic>{'url': item?.toString() ?? ''};
          final u = taskMap['url']?.toString() ?? '';
          final hikerResolved = EngineRuleLookupBridge.resolveHikerProtocolSync(
            u,
            currentRule: currentRule,
            parsedPageList: parsedPageList,
            ruleFilesDirectory: ruleFilesDirectory,
            allowAsyncDataFallback: batchFetchHandler == null,
          );
          if (hikerResolved != null) {
            preResolved[i] = hikerResolved;
            tasks.add({'url': ''});
          } else {
            tasks.add(taskMap);
          }
        }

        List<String> results;
        if (batchFetchHandler != null) {
          results = List<String>.from(batchFetchHandler(tasks));
        } else {
          results = List<String>.filled(tasks.length, '');
          final fallbackUa = currentRule.ua != null && currentRule.ua!.isNotEmpty
              ? currentRule.ua!
              : AppHttpClient.defaultUa;
          final preloadedCookie =
              preloadedVars['${currentRule.title}@cookie'] ?? preloadedVars['cookie'];

          for (int i = 0; i < tasks.length; i++) {
            final u = tasks[i]['url']?.toString() ?? '';
            if (u.isEmpty) continue;
            final opts = tasks[i]['options'] is Map
                ? Map<String, dynamic>.from(tasks[i]['options'] as Map)
                : tasks[i];
            final reqHeaders = opts['headers'] is Map
                ? Map<String, dynamic>.from(opts['headers'])
                : null;
            final timeoutMs = (opts['timeout'] is num) ? (opts['timeout'] as num).toInt() : null;
            final withHeaders = opts['withHeaders'] == true;
            final followRedirects = opts['redirect'] != false;
            final toHex = opts['toHex'] == true;
            final toBase64 = opts['toBase64'] == true;

            final withStatusCode = opts['withStatusCode'] == true;
            final onlyHeaders = opts['onlyHeaders'] == true;

            String resp = '';
            if (httpFetchSync != null) {
              resp = httpFetchSync({
                'url': u,
                'rawUrl': u,
                'method': opts['method']?.toString(),
                'headers': reqHeaders,
                'body': opts['body'],
                'timeout': timeoutMs,
                'timeoutMs': timeoutMs,
                'withHeaders': withHeaders,
                'withStatusCode': withStatusCode,
                'onlyHeaders': onlyHeaders,
                'redirect': followRedirects,
                'followRedirects': followRedirects,
                'toHex': toHex,
                'toBase64': toBase64,
                'fallbackUa': fallbackUa,
                'ruleTitle': currentRule.title,
                'preloadedCookie': preloadedCookie,
              });
            }
            if (resp.isEmpty) {
              resp = HikerNetworkBridge.executeFetchSync(
                rawUrl: u,
                method: opts['method']?.toString(),
                headers: reqHeaders,
                body: opts['body'],
                timeoutMs: timeoutMs,
                withHeaders: withHeaders,
                withStatusCode: opts['withStatusCode'] == true,
                onlyHeaders: opts['onlyHeaders'] == true,
                redirect: followRedirects,
                fallbackUa: fallbackUa,
                ruleTitle: currentRule.title,
                cookieJarDirectory: ruleFilesDirectory,
                preloadedCookie: preloadedCookie,
              );
            }
            results[i] = resp;
          }
        }

        for (final entry in preResolved.entries) {
          if (entry.key < results.length) {
            results[entry.key] = entry.value;
          }
        }
        return _finalizeSyncPayload(jsonEncode(results));
      } catch (e) {
        debugPrint('[EngineNetworkBridge] __native_batchFetch 异常: $e');
        return '[]';
      }
    }

    jsRuntime.onMessage('__native_batchFetch', handleBatchFetch);
    jsRuntime.onMessage('__native_batch_fetch', handleBatchFetch);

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
            jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse); null;');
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

          var finalResponse = responseText;
          if (finalResponse.isNotEmpty && (url.endsWith('.js') || url.contains('.js?') || url.contains('/raw/'))) {
            finalResponse = JsCodeSanitizer.healParameterRedefinitions(finalResponse);
          }

          final safeResponse = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(finalResponse));
          jsRuntime.evaluate('global.__resolveRequest("$reqId", $safeResponse); null;');
        } catch (e) {
          final map = JsCodeSanitizer.safeMap(args);
          final reqId = map?['reqId']?.toString() ?? '';
          final safeErr = JsCodeSanitizer.sanitizeJsonForJs(jsonEncode(e.toString()));
          jsRuntime.evaluate('global.__rejectRequest("$reqId", $safeErr); null;');
        }
      });
      return null;
    });
  }
}
