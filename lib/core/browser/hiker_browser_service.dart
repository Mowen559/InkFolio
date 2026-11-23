import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../database/app_database.dart';
import '../engine/hiker_network_bridge.dart';
import '../router/hiker_action_parser.dart';
import '../router/hiker_media_router.dart';

/// 移动端内嵌浏览器与无头嗅探过盾中枢 (HikerBrowserService)
///
/// 具备三大核心能力：
/// 1. 人机验证过盾门禁 (Captcha Pass-Gate)：Cloudflare 5秒盾 / 滑动拼图半屏浮层，滑完秒关并回填 Cookie；
/// 2. 无头嗅探引擎 (Headless Media Sniffer)：静默加载抓包，毫秒级提取混淆隐藏的 .m3u8 / .mp4 直链；
/// 3. 单网页小程序与完整网页浏览模式 (In-App Browser)。
class HikerBrowserService {
  static final HikerBrowserService instance = HikerBrowserService._init();

  HikerBrowserService._init();

  /// 1. 人机验证过盾弹窗：以底部 Modal 或大屏对话框呈现，探针实时感知，过盾后自动捕获 Cookie 并关闭
  Future<bool> openCaptchaModal(
    BuildContext context, {
    required String url,
    String title = '安全人机验证',
    String? ruleTitle,
    String? ua,
    VoidCallback? onVerified,
  }) async {
    final completer = Completer<bool>();
    final effectiveUa = AppHttpClient.resolveUserAgent(
      ua,
      preferDesktopFallback: Platform.isWindows || Platform.isMacOS || Platform.isLinux,
    );

    final normalizedUrl = HikerNetworkBridge.normalizeCaptchaUrl(url);
    final targetUrl = normalizedUrl.isNotEmpty ? normalizedUrl : url.trim();

    InAppWebViewController? webViewController;
    Timer? probeTimer;
    bool isCompleted = false;

    // 前置环境伪装与防 404 恶意跳转注入脚本（无条件伪装为移动端指纹，杜绝 MacCMS 等脚本因 platform === 'Win32' 恶意跳转 404.html）
    final initialScripts = UnmodifiableListView<UserScript>([
      UserScript(
        source: '''
          (function() {
            try {
              // 1. 全局移动端指纹伪装
              try { Object.defineProperty(navigator, 'platform', { get: function() { return 'Linux armv8l'; }, configurable: true }); } catch (_) {}
              try { Object.defineProperty(navigator, 'maxTouchPoints', { get: function() { return 5; }, configurable: true }); } catch (_) {}

              // 2. 防御与拦截前端 JS 主动跳转 404.html
              var isBadRedirect = function(u) {
                if (!u) return false;
                var s = String(u).toLowerCase();
                return s.indexOf('404.html') !== -1 || s.indexOf('/404') !== -1 || s.indexOf('403.html') !== -1;
              };
              var rawReplace = window.location.replace;
              var rawAssign = window.location.assign;
              window.location.replace = function(u) {
                if (isBadRedirect(u)) {
                  console.warn('[ShieldGuard] 拦截恶意 404 重定向:', u);
                  return;
                }
                return rawReplace.apply(window.location, arguments);
              };
              window.location.assign = function(u) {
                if (isBadRedirect(u)) {
                  console.warn('[ShieldGuard] 拦截恶意 404 重定向:', u);
                  return;
                }
                return rawAssign.apply(window.location, arguments);
              };
            } catch (e) {}
          })();
        ''',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
    ]);

    Future<void> handlePassVerified(InAppWebViewController controller, WebUri? uri, BuildContext modalContext) async {
      if (isCompleted) return;
      isCompleted = true;
      probeTimer?.cancel();
      probeTimer = null;

      try {
        final targetUri = uri ?? await controller.getUrl();
        if (targetUri != null) {
          final cookieStr = await HybridCookieBridge.instance.syncFromWebview(
            Uri.parse(targetUri.toString()),
            ruleTitle: ruleTitle,
            userAgent: effectiveUa,
          );
          if (cookieStr.isNotEmpty) {
            await AppDatabase.instance.putVar('cookie', cookieStr);
            if (ruleTitle != null && ruleTitle.isNotEmpty) {
              await AppDatabase.instance.putVar('$ruleTitle@cookie', cookieStr);
            }
            if (cookieStr.contains('captcha_login_sign')) {
              await AppDatabase.instance.putVar('qv_ck', cookieStr);
              if (ruleTitle != null && ruleTitle.isNotEmpty) {
                await AppDatabase.instance.putVar('$ruleTitle@qv_ck', cookieStr);
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[HikerBrowserService] Cookie 持久化异常: $e');
      }

      if (modalContext.mounted && Navigator.of(modalContext).canPop()) {
        Navigator.of(modalContext).pop();
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('安全人机验证已通过，凭证已自动同步'),
            duration: Duration(seconds: 2),
            backgroundColor: Colors.green,
          ),
        );
      }
      if (onVerified != null) onVerified();
      if (!completer.isCompleted) completer.complete(true);
    }

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      enableDrag: false,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        String? blockedError; // '403' | '404' | '50x'
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return Container(
              height: MediaQuery.of(ctx).size.height * 0.85,
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                children: [
                  // 顶部状态栏与关闭按钮
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        Icon(
                          blockedError != null ? Icons.warning_amber_rounded : Icons.security,
                          color: blockedError != null ? Colors.amber.shade700 : Colors.indigo,
                          size: 22,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                blockedError == '403'
                                    ? '源站返回 403 Forbidden（当前 IP 或环境被源站拒绝，非人机验证）'
                                    : (blockedError == '404'
                                        ? '源站返回 404 Not Found（请求接口已失效，非人机验证）'
                                        : (blockedError != null
                                            ? '源站返回服务器异常 ($blockedError)，非人机验证'
                                            : '检测到 Cloudflare / WAF 验证盾，请在下方点击完成验证')),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: blockedError != null ? Colors.amber.shade900 : Colors.grey,
                                  fontWeight: blockedError != null ? FontWeight.w500 : FontWeight.normal,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close),
                          tooltip: '关闭',
                          onPressed: () {
                            probeTimer?.cancel();
                            Navigator.of(ctx).pop();
                            if (!completer.isCompleted) completer.complete(false);
                          },
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),

                  // 真实 WebView 视口
                  Expanded(
                    child: InAppWebView(
                      initialUrlRequest: URLRequest(url: WebUri(targetUrl)),
                      initialUserScripts: initialScripts,
                      initialSettings: InAppWebViewSettings(
                        userAgent: effectiveUa,
                        javaScriptEnabled: true,
                        mixedContentMode: MixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                        isInspectable: true,
                      ),
                      shouldOverrideUrlLoading: (controller, navigationAction) async {
                        final uri = navigationAction.request.url;
                        if (uri != null) {
                          final uriStr = uri.toString().toLowerCase();
                          if (uriStr.contains('404.html') || uriStr.endsWith('/404')) {
                            debugPrint('[HikerBrowserService] 拦截恶意 404.html 重定向: $uri');
                            return NavigationActionPolicy.CANCEL;
                          }
                          final scheme = uri.scheme.toLowerCase();
                          if (scheme != 'http' && scheme != 'https' && scheme != 'about' && scheme != 'data') {
                            return NavigationActionPolicy.CANCEL;
                          }
                        }
                        return NavigationActionPolicy.ALLOW;
                      },
                      onReceivedHttpError: (controller, request, errorResponse) async {
                        if (request.isForMainFrame == true) {
                          if (errorResponse.statusCode == 403) {
                            setModalState(() => blockedError = '403');
                          } else if (errorResponse.statusCode == 404 || errorResponse.statusCode == 405) {
                            setModalState(() => blockedError = '404');
                          }
                        }
                      },
                      onWebViewCreated: (c) {
                        webViewController = c;

                        // 启动动态探针看门狗：每 800ms 探测一次 Cookie 与页面 DOM 状态
                        probeTimer?.cancel();
                        probeTimer = Timer.periodic(const Duration(milliseconds: 800), (_) async {
                          if (isCompleted || webViewController == null) return;
                          try {
                            final currUri = await webViewController!.getUrl();
                            if (currUri == null) return;

                            // 1. 探测 Cookie 状态
                            final cookies = await CookieManager.instance().getCookies(url: currUri);
                            final hasCfClearance = cookies.any((c) =>
                                c.name == 'cf_clearance' ||
                                c.name == '__cf_bm' ||
                                c.name.contains('verify_back_url'));

                            // 2. 探测页面标题与 DOM 状态
                            final pageTitle = await webViewController!.getTitle() ?? '';
                            final isStillShieldTitle = pageTitle.contains('Just a moment') ||
                                pageTitle.contains('Checking your browser') ||
                                pageTitle.contains('Attention Required') ||
                                pageTitle.contains('系统安全验证');

                            // 3. 执行轻量 JS 探针探测（严格区分人机盾与 403/404 错误页）
                            bool domPassed = false;
                            try {
                              final evalRes = await webViewController!.evaluateJavascript(source: '''
                                (function() {
                                  var t = document.title || '';
                                  var b = document.body ? (document.body.innerText || '') : '';
                                  var lowerT = t.toLowerCase();
                                  var lowerB = b.toLowerCase();

                                  var is403 = lowerT.indexOf('403 forbidden') !== -1 ||
                                              lowerB.indexOf('403 forbidden') !== -1 ||
                                              lowerT.trim() === '403' ||
                                              (lowerT.indexOf('403') !== -1 && lowerB.indexOf('nginx') !== -1);

                                  var is404 = lowerT.indexOf('404 not found') !== -1 ||
                                              lowerB.indexOf('404 not found') !== -1 ||
                                              lowerT.trim() === '404' ||
                                              (lowerT.indexOf('404') !== -1 && (lowerB.indexOf('nginx') !== -1 || lowerB.indexOf('cloudflare') !== -1));

                                  var is50x = lowerT.indexOf('502 bad gateway') !== -1 ||
                                              lowerT.indexOf('521 web server') !== -1 ||
                                              lowerB.indexOf('bad gateway') !== -1 ||
                                              lowerB.indexOf('web server is down') !== -1;

                                  var running = document.querySelector('#challenge-running') ||
                                                document.querySelector('#cf-challenge-running') ||
                                                document.querySelector('.cf-turnstile') ||
                                                document.querySelector('iframe[src*="challenges.cloudflare.com"]');

                                  var isShield = lowerT.indexOf('just a moment') !== -1 ||
                                                 lowerT.indexOf('checking your browser') !== -1 ||
                                                 lowerB.indexOf('checking your browser') !== -1 ||
                                                 lowerB.indexOf('verify you are human') !== -1 ||
                                                 lowerB.indexOf('请完成安全验证') !== -1 ||
                                                 lowerB.indexOf('请完成滑动验证') !== -1;

                                  var isError = (is403 || is404 || is50x) && !running;
                                  var passed = (!isShield && !isError && b.length > 50 && !running);

                                  return {
                                    passed: passed,
                                    isShield: !!isShield,
                                    isError: isError,
                                    errorType: is403 ? '403' : (is404 ? '404' : (is50x ? '50x' : ''))
                                  };
                                })()
                              ''');
                              if (evalRes is Map) {
                                domPassed = evalRes['passed'] == true;
                                final isError = evalRes['isError'] == true;
                                final errType = evalRes['errorType']?.toString() ?? '';
                                if (isError && errType.isNotEmpty) {
                                  if (blockedError != errType) {
                                    setModalState(() => blockedError = errType);
                                  }
                                }
                              } else {
                                domPassed = evalRes == true || evalRes == 'true';
                              }
                            } catch (_) {}

                            // 判定过盾成功：只要具备 cf_clearance 或 (DOM 内容饱满且脱离了盾标题，且绝不是 403/404 错误页)
                            if (modalCtx.mounted && blockedError == null && (hasCfClearance || (domPassed && !isStillShieldTitle))) {
                              await handlePassVerified(webViewController!, currUri, modalCtx);
                            }
                          } catch (_) {}
                        });
                      },
                      onLoadStop: (controller, uri) async {
                        if (uri == null || isCompleted) return;
                        try {
                          final pageTitle = await controller.getTitle() ?? '';
                          final lowerTitle = pageTitle.toLowerCase();
                          if (lowerTitle.contains('403 forbidden') || lowerTitle == '403') {
                            if (modalCtx.mounted) setModalState(() => blockedError = '403');
                            return;
                          }
                          if (lowerTitle.contains('404 not found') || lowerTitle == '404') {
                            if (modalCtx.mounted) setModalState(() => blockedError = '404');
                            return;
                          }

                          final cookies = await CookieManager.instance().getCookies(url: uri);
                          final hasPassedCookie = cookies.any((c) =>
                              c.name.contains('cf_clearance') ||
                              c.name.contains('__cf_bm') ||
                              c.name.contains('verify_back_url') ||
                              c.name.contains('captcha_login_sign'));
                          final isVerifyPage = pageTitle.contains('系统安全验证') ||
                              uri.toString().contains('challenge') ||
                              uri.toString().contains('captcha');

                          if (modalCtx.mounted && blockedError == null && hasPassedCookie && !isVerifyPage) {
                            await handlePassVerified(controller, uri, modalCtx);
                          }
                        } catch (_) {}
                      },
                    ),
                  ),

                  // 底部辅助控制栏 (支持手动触发与重载)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: Theme.of(ctx).cardColor,
                      border: Border(top: BorderSide(color: Theme.of(ctx).dividerColor.withOpacity(0.1))),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.refresh, size: 20),
                          tooltip: '重新加载页面',
                          onPressed: () {
                            setModalState(() => blockedError = null);
                            webViewController?.reload();
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.home_outlined, size: 20),
                          tooltip: '返回源站主页',
                          onPressed: () async {
                            final curr = await webViewController?.getUrl();
                            if (curr != null) {
                              setModalState(() => blockedError = null);
                              final rootUri = Uri(
                                scheme: curr.scheme,
                                host: curr.host,
                                port: curr.hasPort ? curr.port : null,
                                path: '/',
                              );
                              await webViewController?.loadUrl(urlRequest: URLRequest(url: WebUri.uri(rootUri)));
                            }
                          },
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            blockedError != null
                                ? '源站已阻断或接口不存在，无需继续验证'
                                : '若已手动点击验证完成，可点击右侧按钮直接放行',
                            style: TextStyle(
                              fontSize: 11,
                              color: blockedError != null ? Colors.red.shade400 : Colors.grey,
                            ),
                          ),
                        ),
                        FilledButton.tonalIcon(
                          icon: Icon(
                            blockedError != null ? Icons.close : Icons.check_circle_outline,
                            size: 16,
                          ),
                          label: Text(blockedError != null ? '源站受阻，关闭' : '我已完成验证'),
                          style: blockedError != null
                              ? FilledButton.styleFrom(
                                  backgroundColor: Colors.red.withOpacity(0.12),
                                  foregroundColor: Colors.red.shade700,
                                )
                              : null,
                          onPressed: () async {
                            if (blockedError != null) {
                              probeTimer?.cancel();
                              Navigator.of(modalCtx).pop();
                              if (!completer.isCompleted) completer.complete(false);
                              return;
                            }
                            if (webViewController != null) {
                              await handlePassVerified(webViewController!, null, modalCtx);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );

    probeTimer?.cancel();
    return completer.isCompleted ? await completer.future : false;
  }

  static Duration ruleWebViewTimeout(Map<String, dynamic> options) {
    final value = int.tryParse(options['timeout']?.toString() ?? '');
    return Duration(milliseconds: value != null && value >= 1000 && value <= 30000
        ? value : 12000);
  }

  static Duration ruleWebViewCheckInterval(Map<String, dynamic> options) {
    final value = int.tryParse(options['checkTime']?.toString() ?? '');
    return Duration(milliseconds: value != null ? value.clamp(50, 5000) : 250);
  }

  /// 对齐海阔 V8.81 `executeWebRule(url, rule, options)` / `ewr`：
  /// 在真实 WebView 中加载页面并按 `checkTime` 轮询执行 `rule` 直至返回有效结果或超时。
  Future<({String html, String url, String cookie})> executeWebRule(
    String rawUrl,
    String rule,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) {
    final merged = Map<String, dynamic>.from(options);
    if (rule.trim().isNotEmpty) {
      merged['checkJs'] = rule;
    }
    return fetchCodeByWebView(
      rawUrl,
      merged,
      cancelled: cancelled,
      fallbackUa: fallbackUa,
    );
  }

  /// Loads a rule URL in the platform WebView and returns the rendered source
  /// (or a result produced by its checkJs callback).
  Future<({String html, String url, String cookie})> fetchCodeByWebView(
    String rawUrl,
    Map<String, dynamic> options, {
    required Future<void> cancelled,
    String? fallbackUa,
  }) async {
    const empty = (html: '', url: '', cookie: '');
    final target = AppHttpClient.parseHikerUrl(rawUrl.trim().replaceFirst(
      RegExp(r'^webview://', caseSensitive: false), '',
    ));
    final url = Uri.tryParse(target.url);
    if (url == null || !['http', 'https'].contains(url.scheme) || url.host.isEmpty) {
      return empty;
    }
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows)) {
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
    if (explicitReferer.isNotEmpty && !normalizedHeaders.containsKey('referer')) {
      headers['Referer'] = explicitReferer;
    }
    final headerUa = normalizedHeaders['user-agent'] ??
        normalizedHeaders['ua'] ?? normalizedHeaders['content-type'];
    final ua = (options['ua'] ?? headerUa ?? fallbackUa)?.toString();
    final effectiveUa =
        (ua != null && ua.trim().isNotEmpty) ? ua.trim() : AppHttpClient.defaultUa;
    final allowRedirect =
        options['isRedirect'] != false && options['redirect'] != false;
    final jsLoadingInject = options['jsLoadingInject'] == true;
    final checkInterval = ruleWebViewCheckInterval(options);
    final filters = options['blockRules'];
    final blockers = <ContentBlocker>[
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
    final cleanPrefix = RegExp(r'^\s*\.?js:\s*', caseSensitive: false);
    final initJs = options['js']?.toString().replaceFirst(cleanPrefix, '') ?? '';
    final checkJs = options['checkJs']?.toString().replaceFirst(cleanPrefix, '') ?? '';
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
          if (checkResult == null || checkResult == false || checkResult == '' ||
              checkResult == 'false' || checkResult == 'undefined' ||
              (checkResult is List && checkResult.isEmpty)) return;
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
        if (completion.isCompleted || html.isEmpty) return;
        final current = await controller.getUrl() ?? target ?? WebUri(url.toString());
        String cookie = '';
        if (!Platform.isWindows) {
          try {
            final cookies = await CookieManager.instance().getCookies(url: current);
            cookie = cookies.map((item) => '${item.name}=${item.value}').join('; ');
          } catch (_) {
            // The page can render on platforms without a CookieManager bridge.
          }
        }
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
        useShouldInterceptRequest: !Platform.isWindows && options['observeMediaRequests'] == true,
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
            resources.length < 256 && _isMediaStream(resourceUrl)) {
          resources.add(resourceUrl);
        }
        return null;
      },
      onLoadResource: (_, resource) {
        final resourceUrl = resource.url?.toString();
        if (resources.length < 256 && resourceUrl != null) resources.add(resourceUrl);
      },
      onLoadStop: (controller, target) async {
        if (completion.isCompleted) return;
        if (!jsLoadingInject && initJs.trim().isNotEmpty) {
          try { await controller.evaluateJavascript(source: initJs); }
          catch (error) { debugPrint('[HikerBrowserService] WebView js: $error'); }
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
          if (scheme != 'http' && scheme != 'https' && scheme != 'about' && scheme != 'data') {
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

  /// Resolves video URLs that require a page to run before issuing media requests.
  Future<({String url, Map<String, String> headers})?> sniffMediaUrl({
    required String targetUrl,
    required Map<String, String> headers,
    required Future<void> cancelled,
  }) async {
    final result = await fetchCodeByWebView(targetUrl, {
      'headers': headers,
      'timeout': 12000,
      'allowMediaAutoplay': true,
      'observeMediaRequests': true,
      'blockStaticAssets': true,
      'checkJs': r'''
        (() => {
          const streams = [];
          function extractNested(raw) {
            if (!raw || typeof raw !== 'string') return null;
            let cur = raw.trim();
            for (let d = 0; d < 3; d++) {
              const m = cur.match(/[?&](?:url|play|playurl|video|media|file|src|target)=((?:https?%3A%2F%2F|https?:\/\/)[^&]+)/i);
              if (!m || !m[1]) break;
              try {
                const dec = decodeURIComponent(m[1]).trim();
                if (/\.(?:m3u8|mp4|flv|ts|mov|mkv|webm)(?:[?#;@]|$)/i.test(dec) || dec.includes('/m3u8/') || dec.includes('getm3u8')) {
                  cur = dec;
                  continue;
                }
              } catch (_) {}
              break;
            }
            return cur !== raw ? cur : null;
          }

          function collect(w) {
            try {
              if (!w) return;
              if (w.document) {
                for (const video of w.document.querySelectorAll('video, video source')) {
                  streams.push(video.currentSrc || video.src || '');
                  try { video.muted = true; video.play?.(); } catch(_) {}
                }
                const btn = w.document.querySelector('.dplayer-play-icon, .vjs-big-play-button, .play-button, .btn-play-trigger, .fed-play-btns, [class*="play-btn"], #play-btn');
                if (btn) try { btn.click(); } catch(_) {}
              }
              if (w.player_aaaa && w.player_aaaa.url) streams.push(w.player_aaaa.url);
              if (w.player_data && w.player_data.url) streams.push(w.player_data.url);
              if (w.MacPlayer && w.MacPlayer.PlayUrl) streams.push(w.MacPlayer.PlayUrl);
              if (w.performance && typeof w.performance.getEntriesByType === 'function') {
                streams.push(...w.performance.getEntriesByType('resource').map(r => r.name));
              }
              if (w.frames && w.frames.length) {
                for (let i = 0; i < w.frames.length; i++) {
                  collect(w.frames[i]);
                }
              }
            } catch (_) {}
          }
          collect(window);
          streams.push(...(window._capturedUrls || []));

          for (const raw of streams) {
            if (!raw || typeof raw !== 'string') continue;
            const nested = extractNested(raw);
            if (nested) streams.push(nested);
          }

          const PROBE_REG = /(?:speed_?test|probe|stat_|beacon|ping|test_speed|check_stream|blank\.mp4)/i;
          const STREAM_REG = /(?:\.m3u8|\/m3u8\/|getm3u8|\/hls\/|\.mp4|\.flv|\.mkv|\.webm)(?:$|[?#&])/i;

          return streams.find(url => {
            try {
              if (!url || typeof url !== 'string') return false;
              if (PROBE_REG.test(url)) return false;
              const uri = new URL(url);
              return /^https?:$/.test(uri.protocol) && (
                STREAM_REG.test(uri.pathname) || STREAM_REG.test(uri.search) || STREAM_REG.test(url)
              );
            } catch (_) { return false; }
          }) || null;
        })()
      ''',
    }, cancelled: cancelled);
    final stream = Uri.tryParse(result.html);
    if (stream == null || stream.host.isEmpty || !const {'http','https'}.contains(stream.scheme)) {
      return null;
    }
    final page = Uri.tryParse(result.url);
    final requestHeaders = <String, String>{...headers};
    if (page != null && page.origin != stream.origin) {
      requestHeaders.removeWhere((key, _) =>
        const {'cookie', 'authorization', 'host'}.contains(key.toLowerCase()));
    }
    if (!requestHeaders.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      requestHeaders['User-Agent'] = AppHttpClient.defaultUa;
    }
    if (!requestHeaders.keys.any((key) => key.toLowerCase() == 'referer') && page != null) {
      requestHeaders['Referer'] = page.origin == stream.origin ? result.url : page.origin + '/';
    }
    if (page?.origin == stream.origin && result.cookie.isNotEmpty &&
        !requestHeaders.keys.any((key) => key.toLowerCase() == 'cookie')) {
      requestHeaders['Cookie'] = result.cookie;
    }
    return (url: stream.toString(), headers: requestHeaders);
  }

  /// 3. 打开全屏内嵌浏览器 (InAppBrowser)
  void openInAppBrowser(
    BuildContext context, {
    required String url,
    String? title,
    Function(String mediaUrl)? onMediaDetected,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _InAppBrowserScaffold(
          url: url,
          title: title,
          onMediaDetected: onMediaDetected,
        ),
      ),
    );
  }

  static bool _isMediaStream(String url) =>
      HikerActionParser.parseMediaNavigation(url) != null;
}

/// 沉浸式内嵌浏览器页面
class _InAppBrowserScaffold extends StatefulWidget {
  final String url;
  final String? title;
  final Function(String mediaUrl)? onMediaDetected;

  const _InAppBrowserScaffold({
    required this.url,
    this.title,
    this.onMediaDetected,
  });

  @override
  State<_InAppBrowserScaffold> createState() => _InAppBrowserScaffoldState();
}

class _InAppBrowserScaffoldState extends State<_InAppBrowserScaffold> {
  InAppWebViewController? _webViewController;
  double _progress = 0;
  String? _detectedMediaUrl;
  String _pageTitle = '';

  @override
  void initState() {
    super.initState();
    _pageTitle = widget.title ?? '网页浏览';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_pageTitle, style: const TextStyle(fontSize: 16)),
            Text(
              widget.url,
              style: TextStyle(fontSize: 11, color: theme.hintColor),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _webViewController?.reload(),
          ),
        ],
      ),
      body: Stack(
        children: [
          InAppWebView(
            initialUrlRequest: URLRequest(url: WebUri(widget.url)),
            initialSettings: InAppWebViewSettings(
              userAgent: AppHttpClient.defaultUa,
              javaScriptEnabled: true,
              allowsInlineMediaPlayback: true,
            ),
            onWebViewCreated: (c) => _webViewController = c,
            onTitleChanged: (c, t) {
              if (t != null && t.isNotEmpty) setState(() => _pageTitle = t);
            },
            onProgressChanged: (c, p) {
              setState(() => _progress = p / 100);
            },
            onLoadResource: (c, res) {
              final u = res.url.toString();
              if (HikerBrowserService._isMediaStream(u)) {
                setState(() => _detectedMediaUrl = u);
              }
            },
          ),
          if (_progress < 1.0)
            LinearProgressIndicator(value: _progress, minHeight: 3),
        ],
      ),
      bottomNavigationBar: _detectedMediaUrl != null
          ? Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              color: theme.colorScheme.primaryContainer,
              child: SafeArea(
                child: Row(
                  children: [
                    const Icon(Icons.play_circle_fill, color: Colors.green, size: 28),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        '已嗅探到可播放音视频流！',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    ElevatedButton(
                      onPressed: () {
                        if (widget.onMediaDetected != null) {
                          widget.onMediaDetected!(_detectedMediaUrl!);
                        } else {
                          HikerMediaRouter.openDetected(
                            context,
                            _detectedMediaUrl!,
                            title: _pageTitle,
                            detailUrl: widget.url,
                          );
                        }
                      },
                      child: const Text('立即播放'),
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}
