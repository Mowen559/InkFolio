import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../../engine/hiker_network_bridge.dart';
import '../../network/http_client.dart';
import '../../network/hybrid_cookie_bridge.dart';
import '../../player/local_ephemeral_html_handler.dart';
import '../../player/local_media_proxy_service.dart';
import '../headless_media_sniffer.dart';
import 'headless_media_url_sniffer.dart';
import 'headless_webview_eval_helper.dart';

/// 无头 WebView 渲染抓取器 (支持 executeWebRule / fetchCodeByWebView)
class HeadlessWebViewFetcher {
  HeadlessWebViewFetcher._();

  static Duration ruleWebViewTimeout(Map<String, dynamic> options) {
    final value = int.tryParse(options['timeout']?.toString() ?? '');
    return Duration(
      milliseconds:
          value != null && value >= 1000 && value <= 60000 ? value : 30000,
    );
  }

  static Duration ruleWebViewCheckInterval(Map<String, dynamic> options) {
    final value = int.tryParse(options['checkTime']?.toString() ?? '');
    return Duration(milliseconds: value != null ? value.clamp(50, 5000) : 100);
  }

  static bool isDataUriString(String raw) =>
      raw.trim().toLowerCase().startsWith('data:');

  static String? tryDecodeDataHtml(String rawDataUrl) {
    var trimmed = rawDataUrl.trim();
    if (!isDataUriString(trimmed)) return null;
    final commaIdx = trimmed.indexOf(',');
    if (commaIdx <= 0) return null;
    final trailingFragment = RegExp(r'#[A-Za-z0-9._-]{1,64}$').firstMatch(trimmed);
    if (trailingFragment != null && trailingFragment.start > commaIdx) {
      trimmed = trimmed.substring(0, trailingFragment.start);
    }
    try {
      final parsed = Uri.tryParse(trimmed);
      if (parsed?.data != null) {
        return parsed!.data!.contentAsString();
      }
    } catch (_) {}
    final meta = trimmed.substring(5, commaIdx).toLowerCase();
    final body = trimmed.substring(commaIdx + 1);
    try {
      if (meta.contains(';base64')) {
        return utf8.decode(base64Decode(body), allowMalformed: true);
      }
      return Uri.decodeComponent(body);
    } catch (_) {
      return body;
    }
  }

  static Future<({String html, String url, String cookie})> executeWebRule(
    String rawUrl,
    String rule,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) {
    final merged = Map<String, dynamic>.from(options);
    merged['isWebRule'] = true;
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
    void Function(String url)? onResourceUrl,
  }) async {
    const empty = (html: '', url: '', cookie: '');
    final target = AppHttpClient.parseHikerUrl(
      rawUrl.trim().replaceFirst(RegExp(r'^webview://', caseSensitive: false), ''),
    );
    final isDataUri = isDataUriString(target.url);
    final url = Uri.tryParse(target.url);
    if (!isDataUri &&
        (url == null ||
            !['http', 'https', 'about', 'blob'].contains(url.scheme.toLowerCase()) ||
            (url.scheme.startsWith('http') && url.host.isEmpty))) {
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
    final effectiveUa = HeadlessMediaSniffer.resolveEffectiveUserAgent(
      options,
      headers,
      fallbackUa: fallbackUa,
    );
    final allowRedirect =
        options['isRedirect'] != false && options['redirect'] != false;
    final observeMedia = options['observeMediaRequests'] == true;
    final earlyMediaSniff = options['earlyMediaSniff'] == true;
    final jsLoadingInject = options['jsLoadingInject'] == true;
    final isWebRule = options['isWebRule'] == true;
    final waitForDelay = HeadlessWebViewEvalHelper.resolveWaitForDuration(options);
    final checkInterval = ruleWebViewCheckInterval(options);
    final blockers = buildContentBlockers(options);
    final cleanPrefix = RegExp(r'^\s*\.?js:\s*', caseSensitive: false);
    final initJs = options['js']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final checkJs =
        options['checkJs']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final resources = <String>{};
    final completion = Completer<({String html, String url, String cookie})>();
    Timer? probe;
    Timer? earlyProbe;
    Timer? hitDebounce;
    bool reading = false;
    bool mainFrameLoaded = false;
    InAppWebViewController? activeController;
    WebUri? lastMainUri = WebUri(target.url);

    final isDesktopMobileEmulation =
        (Platform.isWindows || Platform.isMacOS) &&
            RegExp(r'Android|iPhone|iPad|iPod|Mobile', caseSensitive: false)
                .hasMatch(effectiveUa);
    final String? inlineDataHtml = isDataUri ? tryDecodeDataHtml(target.url) : null;

    void finishEmpty() {
      if (!completion.isCompleted) completion.complete(empty);
    }

    void cancelProbeTimers() {
      probe?.cancel();
      probe = null;
      earlyProbe?.cancel();
      earlyProbe = null;
      hitDebounce?.cancel();
      hitDebounce = null;
    }

    Future<void> read(InAppWebViewController controller, WebUri? navTarget) async {
      if (reading || completion.isCompleted) return;
      reading = true;
      try {
        final html = await HeadlessWebViewEvalHelper.evaluatePageResult(
          controller,
          checkJs,
          resources,
          isWebRule: isWebRule,
          requireDomParsed: !mainFrameLoaded && !isDataUri,
        );
        if (completion.isCompleted || html.isEmpty) return;
        if (isDataUri && checkJs.isEmpty && html.contains('>WVWAIT<')) return;
        if (isDataUri) {
          debugPrint(
            '[HikerBrowserService] dataUri ua=$effectiveUa mobilePatch=$isDesktopMobileEmulation html(${html.length}): ${html.length > 180 ? html.substring(0, 180) : html}',
          );
          if (html.contains('PLATFORM_NOT_ALLOWED') && inlineDataHtml != null) {
            final idx = inlineDataHtml.indexOf('PLATFORM_NOT_ALLOWED');
            final start = (idx - 350).clamp(0, inlineDataHtml.length);
            final end = (idx + 250).clamp(0, inlineDataHtml.length);
            debugPrint(
              '[HikerBrowserService] PLATFORM_NOT_ALLOWED context: ${inlineDataHtml.substring(start, end)}',
            );
          }
        }
        final current =
            await controller.getUrl() ?? navTarget ?? WebUri(target.url);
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

    void startPollingLoop(InAppWebViewController controller, WebUri? target) {
      if (completion.isCompleted || (checkJs.isEmpty && !isDataUri) || probe != null) return;
      probe = Timer.periodic(checkInterval, (_) {
        unawaited(read(controller, target ?? lastMainUri));
      });
    }

    final scriptsList = <UserScript>[
      UserScript(
        source: HeadlessMediaUrlSniffer.headlessAudioMuteJs,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
      ),
      if (isDesktopMobileEmulation)
        UserScript(
          source: HeadlessMediaUrlSniffer.mobileEnvironmentPatchJs,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      if (observeMedia)
        UserScript(
          source: HeadlessMediaSniffer.xhrFetchHookJs,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      if (jsLoadingInject && initJs.trim().isNotEmpty)
        UserScript(
          source: initJs,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
    ];
    final initialScripts =
        scriptsList.isNotEmpty ? UnmodifiableListView<UserScript>(scriptsList) : null;

    final preparedInlineHtml = (inlineDataHtml != null && isDesktopMobileEmulation)
        ? LocalEphemeralHtmlHandler.injectHeadScript(
            inlineDataHtml,
            HeadlessMediaUrlSniffer.mobileEnvironmentPatchJs,
          )
        : inlineDataHtml;
    String? ephemeralHtmlToken;
    String? ephemeralHtmlUrl;
    if (preparedInlineHtml != null) {
      try {
        final proxyPort = await LocalMediaProxyService.instance.start();
        ephemeralHtmlToken = LocalEphemeralHtmlHandler.registerHtml(preparedInlineHtml);
        ephemeralHtmlUrl =
            LocalEphemeralHtmlHandler.buildLocalUrl(proxyPort, ephemeralHtmlToken);
        lastMainUri = WebUri(ephemeralHtmlUrl);
      } catch (e) {
        debugPrint('[HikerBrowserService] 本地安全上下文托管失败，回退 initialData: $e');
      }
    }
    final effectiveLoadUrl = ephemeralHtmlUrl ?? target.url;
    final view = HeadlessInAppWebView(
      initialSize: const Size(1280, 720),
      initialData: inlineDataHtml != null && ephemeralHtmlUrl == null
          ? InAppWebViewInitialData(
              data: inlineDataHtml,
              mimeType: 'text/html',
              encoding: 'utf-8',
              baseUrl: WebUri('about:blank'),
            )
          : null,
      initialUrlRequest: inlineDataHtml != null && ephemeralHtmlUrl == null
          ? null
          : URLRequest(
              url: WebUri(effectiveLoadUrl),
              headers: isDataUri || headers.isEmpty ? null : headers,
            ),
      initialUserScripts: initialScripts,
      initialSettings: InAppWebViewSettings(
        userAgent: effectiveUa,
        javaScriptEnabled: true,
        domStorageEnabled: true,
        databaseEnabled: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
        useOnLoadResource: checkJs.isNotEmpty,
        useShouldInterceptRequest: !Platform.isWindows && observeMedia,
        mediaPlaybackRequiresUserGesture: options['allowMediaAutoplay'] == false,
        allowsInlineMediaPlayback: true,
        contentBlockers: blockers,
      ),
      onWebViewCreated: (controller) {
        activeController = controller;
      },
      onLoadStart: (controller, navUri) {
        cancelProbeTimers();
        mainFrameLoaded = false;
        resources.clear();
        if (navUri != null) lastMainUri = navUri;
        if (observeMedia) {
          unawaited(controller
              .evaluateJavascript(source: HeadlessMediaSniffer.xhrFetchHookJs)
              .catchError((_) {}));
        }
        final isTransientBlank = navUri?.toString() == 'about:blank' &&
            !isDataUri &&
            url?.scheme.toLowerCase() != 'about';
        if (!isTransientBlank &&
            checkJs.isNotEmpty &&
            (jsLoadingInject || initJs.trim().isEmpty)) {
          earlyProbe = Timer(const Duration(milliseconds: 2500), () {
            if (completion.isCompleted) return;
            unawaited(read(controller, navUri ?? lastMainUri));
            startPollingLoop(controller, navUri ?? lastMainUri);
          });
        }
      },
      shouldInterceptRequest: (controller, request) async {
        final resourceUrl = request.url.toString();
          if (observeMedia && resources.length < 256) {
            onResourceUrl?.call(resourceUrl);
            if (HeadlessMediaUrlSniffer.isMediaStream(resourceUrl)) {
              resources.add(resourceUrl);
              if (earlyMediaSniff && !completion.isCompleted && checkJs.isNotEmpty) {
                hitDebounce ??= Timer(const Duration(milliseconds: 45), () {
                  hitDebounce = null;
                  unawaited(read(controller, lastMainUri));
                });
              }
            }
          }
        return null;
      },
      onLoadResource: (controller, resource) {
        final resourceUrl = resource.url?.toString();
        if (resources.length < 256 && resourceUrl != null) {
          resources.add(resourceUrl);
          onResourceUrl?.call(resourceUrl);
          if (earlyMediaSniff &&
              observeMedia &&
              !completion.isCompleted &&
              checkJs.isNotEmpty &&
              HeadlessMediaUrlSniffer.isMediaStream(resourceUrl)) {
            hitDebounce ??= Timer(const Duration(milliseconds: 45), () {
              hitDebounce = null;
              unawaited(read(controller, lastMainUri));
            });
          }
        }
      },
      onLoadStop: (controller, target) async {
        if (completion.isCompleted) return;
        if (target?.toString() == 'about:blank' &&
            !isDataUri &&
            url?.scheme.toLowerCase() != 'about') {
          return;
        }
        mainFrameLoaded = true;
        if (target != null) lastMainUri = target;
        if (observeMedia) {
          try {
            await controller.evaluateJavascript(
              source: HeadlessMediaSniffer.xhrFetchHookJs,
            );
          } catch (_) {}
        }
        if (!jsLoadingInject && initJs.trim().isNotEmpty) {
          try {
            await controller.evaluateJavascript(source: initJs);
          } catch (error) {
            debugPrint('[HikerBrowserService] WebView js: $error');
          }
        }
        if (waitForDelay > Duration.zero) {
          await Future<void>.delayed(waitForDelay);
          if (completion.isCompleted) return;
        }
        await read(controller, target);
        startPollingLoop(controller, target);
      },
      shouldOverrideUrlLoading: (_, navigationAction) async {
        final uri = navigationAction.request.url;
        if (uri != null) {
          final scheme = uri.scheme.toLowerCase();
          if (scheme != 'http' &&
              scheme != 'https' &&
              scheme != 'about' &&
              scheme != 'blob' &&
              scheme != 'data') {
            debugPrint('[HikerBrowserService] 嗅探无头会话拦截恶意协议跳转: $uri');
            return NavigationActionPolicy.CANCEL;
          }
          if (!allowRedirect &&
              navigationAction.isForMainFrame == true &&
              uri.toString() != effectiveLoadUrl) {
            return NavigationActionPolicy.CANCEL;
          }
        }
        return NavigationActionPolicy.ALLOW;
      },
      onConsoleMessage: (_, consoleMessage) {
        if (isDataUri || consoleMessage.messageLevel == ConsoleMessageLevel.ERROR) {
          debugPrint(
            '[HikerBrowserService] WebView[${consoleMessage.messageLevel}]: ${consoleMessage.message}',
          );
        }
      },
      onReceivedError: (_, request, error) {
        if (request.isForMainFrame == true) {
          debugPrint('[HikerBrowserService] 规则 WebView 导航失败: ${error.description}');
          finishEmpty();
        }
      },
    );

    final timeout = Timer(ruleWebViewTimeout(options), () async {
      if (!completion.isCompleted && activeController != null) {
        await read(activeController!, lastMainUri);
      }
      if (!completion.isCompleted) {
        debugPrint(
          '[HikerBrowserService] WebView 抓取超时 ($lastMainUri): isWebRule=$isWebRule hasCheckJs=${checkJs.trim().isNotEmpty}',
        );
      }
      finishEmpty();
    });
    unawaited(cancelled.then((_) => finishEmpty()));
    try {
      unawaited(view.run().catchError((Object error, StackTrace stack) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      }));
      final webResult = await completion.future;
      // 部分站点（如 avtoday.io）在系统 WebView 中返回空 DOM，但普通 HTTP 请求可拿到
      // 完整 SSR 源码；仅当规则没有 checkJs（纯取源码）且结果为空时回退一次。
      if (!isWebRule &&
          checkJs.trim().isEmpty &&
          !isDataUri &&
          options['httpFallback'] != false &&
          isEffectivelyEmptyHtml(webResult.html)) {
        final fallback = await _httpFallbackFetch(
          target.url,
          headers,
          fallbackUa: effectiveUa,
          cancelled: cancelled,
        );
        if (fallback != null) return fallback;
      }
      return webResult;
    } finally {
      timeout.cancel();
      cancelProbeTimers();
      LocalEphemeralHtmlHandler.unregister(ephemeralHtmlToken);
      try {
        await view.dispose().timeout(const Duration(seconds: 2));
      } catch (error) {
        debugPrint('[HikerBrowserService] 规则 WebView 释放失败: $error');
      }
    }
  }

  /// 系统 WebView 在部分站点会返回仅含空 html/head/body 的壳 DOM（如 avtoday.io）。
  static bool isEffectivelyEmptyHtml(String? html) {
    final compact = (html ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (compact.isEmpty) return true;
    const shells = <String>{
      '<html><head></head><body></body></html>',
      '<html><body></body></html>',
      '<html></html>',
      '<head></head><body></body>',
    };
    if (shells.contains(compact)) return true;
    return compact.length <= 64 &&
        compact.startsWith('<html') &&
        compact.contains('<body></body>');
  }

  static Future<({String html, String url, String cookie})?>
      _httpFallbackFetch(
    String url,
    Map<String, String> headers, {
    required String fallbackUa,
    required Future<void> cancelled,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    final effectiveHeaders = <String, String>{...headers};
    if (!effectiveHeaders.keys
        .any((k) => k.toLowerCase() == 'user-agent')) {
      effectiveHeaders['User-Agent'] = fallbackUa;
    }
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final savedCookie = HybridCookieBridge.instance
          .getMergedCookieForHost(uri.host);
      if (savedCookie.isNotEmpty) effectiveHeaders['Cookie'] = savedCookie;
    }
    try {
      final response = await AppHttpClient.instance.directDio
          .get<String>(
            url,
            options: Options(
              headers: effectiveHeaders,
              responseType: ResponseType.plain,
              followRedirects: true,
              validateStatus: (s) => s != null && s >= 200 && s < 400,
            ),
          )
          .timeout(const Duration(seconds: 18));
      final body = response.data ?? '';
      if (body.trim().isEmpty) return null;
      final finalUrl = response.realUri.toString();
      final cookie = effectiveHeaders.entries
              .firstWhere(
                (e) => e.key.toLowerCase() == 'cookie',
                orElse: () => const MapEntry('Cookie', ''),
              )
              .value;
      debugPrint(
          '[HikerBrowserService] WebView 空页面，已回退 HTTP fetch: $url -> len=${body.length}');
      return (html: body, url: finalUrl, cookie: cookie);
    } catch (error) {
      debugPrint('[HikerBrowserService] WebView 空页面回退 HTTP 失败: $error');
      return null;
    }
  }

  /// Windows / Linux 的 `flutter_inappwebview` 未实现 ContentBlocker，访问 `ContentBlockerActionType.BLOCK` 会触发空值强转异常
  static bool get supportsContentBlockers =>
      !kIsWeb &&
      (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  static List<ContentBlocker> buildContentBlockers(Map<String, dynamic> options) {
    if (!supportsContentBlockers) return const <ContentBlocker>[];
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
            urlFilter: r'.*\.(?:png|jpe?g|gif|webp|ico|svg|ttf|woff2?|otf|mp4|m3u8|ts|webm|mov|mp3|aac|flac)(?:\?.*)?$',
          ),
          action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
        ),
      if (options['blockStaticAssets'] == true || options['blockAdTrackers'] == true)
        ContentBlocker(
          trigger: ContentBlockerTrigger(
            urlFilter:
                r'^https?:\/\/[^\/]*(?:doubleclick\.net|googlesyndication\.com|google-analytics\.com|googletagmanager\.com|hm\.baidu\.com|cnzz\.com|51\.la|umeng\.com|wheelroot\.com|tsyndicate\.com|mayzaent\.com|greentrafsa\.com|medialhot\.shop|recombee\.com|ec424\.com|es344\.com|juneworewyjyna\.com|myavlive\.com)\/.*',
          ),
          action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
        ),
    ];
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
