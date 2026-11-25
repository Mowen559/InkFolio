import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../engine/hiker_network_bridge.dart';
import '../../network/http_client.dart';
import '../../network/hybrid_cookie_bridge.dart';
import 'headless_media_url_sniffer.dart';

/// 无头 WebView 渲染抓取器 (支持 executeWebRule / fetchCodeByWebView)
class HeadlessWebViewFetcher {
  HeadlessWebViewFetcher._();

  static Duration ruleWebViewTimeout(Map<String, dynamic> options) {
    final value = int.tryParse(options['timeout']?.toString() ?? '');
    return Duration(
      milliseconds:
          value != null && value >= 1000 && value <= 30000 ? value : 12000,
    );
  }

  static Duration ruleWebViewCheckInterval(Map<String, dynamic> options) {
    final value = int.tryParse(options['checkTime']?.toString() ?? '');
    return Duration(milliseconds: value != null ? value.clamp(50, 5000) : 250);
  }

  static Future<({String html, String url, String cookie})> executeWebRule(
    String rawUrl,
    String rule,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) {
    final merged = Map<String, dynamic>.from(options);
    if (rule.trim().isNotEmpty) merged['checkJs'] = rule;
    return fetchCodeByWebView(
      rawUrl,
      merged,
      cancelled: cancelled,
      fallbackUa: fallbackUa,
    );
  }

  static Future<({String html, String url, String cookie})> fetchCodeByWebView(
    String rawUrl,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) async {
    const empty = (html: '', url: '', cookie: '');
    final target = AppHttpClient.parseHikerUrl(
      rawUrl.trim().replaceFirst(RegExp(r'^webview://', caseSensitive: false), ''),
    );
    final url = Uri.tryParse(target.url);
    if (url == null ||
        !['http', 'https'].contains(url.scheme) ||
        url.host.isEmpty) {
      return empty;
    }
    if (!(Platform.isAndroid ||
        Platform.isIOS ||
        Platform.isMacOS ||
        Platform.isWindows)) {
      throw UnsupportedError('当前平台没有无头 WebView');
    }

    final headerOption = options['headers'] ?? options['header'];
    final headers = <String, String>{
      for (final entry in target.headers.entries)
        entry.key: entry.value.toString(),
      if (headerOption is Map)
        for (final entry in headerOption.entries)
          entry.key.toString(): entry.value.toString(),
    };
    final normalizedHeaders = {
      for (final entry in headers.entries) entry.key.toLowerCase(): entry.value,
    };
    final explicitReferer = options['referer']?.toString().trim() ?? '';
    if (explicitReferer.isNotEmpty &&
        !normalizedHeaders.containsKey('referer')) {
      headers['Referer'] = explicitReferer;
    }
    final headerUa = normalizedHeaders['user-agent'] ??
        normalizedHeaders['ua'] ??
        normalizedHeaders['content-type'];
    final ua = (options['ua'] ?? headerUa ?? fallbackUa)?.toString();
    final effectiveUa =
        (ua != null && ua.trim().isNotEmpty) ? ua.trim() : AppHttpClient.defaultUa;
    final allowRedirect =
        options['isRedirect'] != false && options['redirect'] != false;
    final jsLoadingInject = options['jsLoadingInject'] == true;
    final checkInterval = ruleWebViewCheckInterval(options);
    final blockers = _buildContentBlockers(options);
    final cleanPrefix = RegExp(r'^\s*\.?js:\s*', caseSensitive: false);
    final initJs = options['js']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final checkJs =
        options['checkJs']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final resources = <String>{};
    final completion = Completer<({String html, String url, String cookie})>();
    Timer? probe;
    bool reading = false;

    void finishEmpty() {
      if (!completion.isCompleted) completion.complete(empty);
    }

    Future<void> read(InAppWebViewController controller, WebUri? target) async {
      if (reading || completion.isCompleted) return;
      reading = true;
      try {
        final html = await _evalPageHtml(controller, checkJs, resources);
        if (completion.isCompleted || html.isEmpty) return;
        final current =
            await controller.getUrl() ?? target ?? WebUri(url.toString());
        final cookie = await _readCookiesSafe(current);
        if (completion.isCompleted) return;
        if (current.host.isNotEmpty) {
          HybridCookieBridge.instance.saveHostUa(current.host, effectiveUa);
          if (cookie.isNotEmpty) {
            HikerNetworkBridge.setCookieForDomain(current.host, cookie);
            HybridCookieBridge.instance.saveCookie(current.host, cookie);
          }
        }
        completion.complete((html: html, url: current.toString(), cookie: cookie));
      } catch (error) {
        debugPrint('[HikerBrowserService] 规则 WebView 读取失败: $error');
      } finally {
        reading = false;
      }
    }

    final initialScripts = (jsLoadingInject && initJs.trim().isNotEmpty)
        ? UnmodifiableListView<UserScript>([
            UserScript(
              source: initJs,
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
            ),
          ])
        : null;

    final view = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(url.toString()), headers: headers),
      initialUserScripts: initialScripts,
      initialSettings: InAppWebViewSettings(
        userAgent: effectiveUa,
        javaScriptEnabled: true,
        useOnLoadResource: checkJs.isNotEmpty,
        useShouldInterceptRequest:
            !Platform.isWindows && options['observeMediaRequests'] == true,
        mediaPlaybackRequiresUserGesture: options['allowMediaAutoplay'] != true,
        allowsInlineMediaPlayback: true,
        contentBlockers: blockers,
      ),
      onLoadStart: (_, __) {
        probe?.cancel();
        probe = null;
        resources.clear();
      },
      shouldInterceptRequest: (_, request) async {
        final resourceUrl = request.url.toString();
        if (options['observeMediaRequests'] == true &&
            resources.length < 256 &&
            HeadlessMediaUrlSniffer.isMediaStream(resourceUrl)) {
          resources.add(resourceUrl);
        }
        return null;
      },
      onLoadResource: (_, resource) {
        final resourceUrl = resource.url?.toString();
        if (resources.length < 256 && resourceUrl != null) {
          resources.add(resourceUrl);
        }
      },
      onLoadStop: (controller, target) async {
        if (completion.isCompleted) return;
        if (!jsLoadingInject && initJs.trim().isNotEmpty) {
          try {
            await controller.evaluateJavascript(source: initJs);
          } catch (error) {
            debugPrint('[HikerBrowserService] WebView js: $error');
          }
        }
        await read(controller, target);
        if (!completion.isCompleted && checkJs.isNotEmpty) {
          probe?.cancel();
          probe = Timer.periodic(checkInterval, (_) {
            unawaited(read(controller, target));
          });
        }
      },
      shouldOverrideUrlLoading: (_, navigationAction) async {
        final uri = navigationAction.request.url;
        if (uri != null) {
          final scheme = uri.scheme.toLowerCase();
          if (scheme != 'http' &&
              scheme != 'https' &&
              scheme != 'about' &&
              scheme != 'data') {
            debugPrint('[HikerBrowserService] 嗅探无头会话拦截恶意协议跳转: $uri');
            return NavigationActionPolicy.CANCEL;
          }
          if (!allowRedirect &&
              navigationAction.isForMainFrame == true &&
              uri.toString() != url.toString()) {
            return NavigationActionPolicy.CANCEL;
          }
        }
        return NavigationActionPolicy.ALLOW;
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true) {
          debugPrint('[HikerBrowserService] 规则 WebView 导航失败: ${error.description}');
          finishEmpty();
        }
      },
    );

    final timeout = Timer(ruleWebViewTimeout(options), finishEmpty);
    unawaited(cancelled.then((_) => finishEmpty()));
    try {
      unawaited(view.run().catchError((Object error, StackTrace stack) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      }));
      return await completion.future;
    } finally {
      timeout.cancel();
      probe?.cancel();
      try {
        await view.dispose().timeout(const Duration(seconds: 2));
      } catch (error) {
        debugPrint('[HikerBrowserService] 规则 WebView 释放失败: $error');
      }
    }
  }

  static List<ContentBlocker> _buildContentBlockers(
      Map<String, dynamic> options) {
    final filters = options['blockRules'];
    return <ContentBlocker>[
      if (filters is List)
        ...filters
            .map((entry) => entry.toString())
            .where((entry) => entry.isNotEmpty)
            .map((entry) => ContentBlocker(
                  trigger: ContentBlockerTrigger(urlFilter: RegExp.escape(entry)),
                  action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
                )),
      if (options['blockStaticAssets'] == true)
        ContentBlocker(
          trigger: ContentBlockerTrigger(
            urlFilter: r'.*\.(?:png|jpe?g|gif|webp|ico|svg|ttf|woff2?)(?:\?.*)?$',
          ),
          action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
        ),
    ];
  }

  static Future<String> _evalPageHtml(
    InAppWebViewController controller,
    String checkJs,
    Set<String> resources,
  ) async {
    String html = '';
    if (checkJs.trim().isNotEmpty) {
      final checkResult = await controller.evaluateJavascript(source: '''
        (() => {
          window._capturedUrls = ${jsonEncode(resources.toList())};
          const source = ${jsonEncode(checkJs)};
          try {
            let value;
            try { value = (0, eval)(source); }
            catch (_) { value = new Function(source)(); }
            if (typeof value === 'function') value = value();
            return value == null ? null : value;
          } catch (_) { return null; }
        })()
      ''');
      if (checkResult == null ||
          checkResult == false ||
          checkResult == '' ||
          checkResult == 'false' ||
          checkResult == 'undefined' ||
          (checkResult is List && checkResult.isEmpty)) {
        return '';
      }
      if (checkResult != true && checkResult != 'true') {
        html = checkResult is String ? checkResult : jsonEncode(checkResult);
      }
    }
    if (html.isEmpty) {
      final rendered = await controller.evaluateJavascript(
        source: 'document.documentElement && document.documentElement.outerHTML',
      );
      if (rendered is String) html = rendered;
    }
    return html;
  }

  static Future<String> _readCookiesSafe(WebUri current) async {
    if (Platform.isWindows) return '';
    try {
      final cookies = await CookieManager.instance().getCookies(url: current);
      return cookies.map((item) => '${item.name}=${item.value}').join('; ');
    } catch (_) {
      return '';
    }
  }
}
